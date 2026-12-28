// What the mod's tests share: a Luna that answers on its socket, a machine
// that answers on its address, and what the mod wrote in the terminal.

import type { CommandRunInput, HttpResponse, On } from 'claude-code'
import { mock, type Engine } from 'claude-code/testing'

export const HOME = '/Users/tester'
export const SOCKET = HOME + '/Library/Application Support/Luna/luna.sock'
export const APP_STORE_SOCKET = HOME + '/Library/Containers/dev.higoralves.LunaAppStore/Data/luna.sock'

// A request's JSON, as Luna or the machine would parse it. It is `any`: a
// test reads only the fields it checks.
export type Json = any

/// `timeoutMs` and `redirect` are what the mod asked of the fetch itself:
/// how long Claude Code may let it take, and what it does with a redirect.
export type Call = {
  url: string; method: string; socketPath?: string; headers?: Record<string, string>; body: Json
  timeoutMs?: number; redirect?: string
}

/// What the engine answers an `http.fetch` with.
export type Fetched = { value: HttpResponse } | { deny: string }

/// What a test's Luna answers a request with: a text and a status, a refused
/// connection, or an answer that comes when the test says, if ever.
export type Answer = { text?: string; status?: number; deny?: string; held?: Promise<Fetched> }

export const answered = (text: string, status = 200): Fetched => ({ value: { status, ok: status < 300, headers: {}, text } })

/// The session's repository as a test says it: its root and its `origin`
/// remote. Null: the folder is in no repository.
export type Repo = { root: string; remote: string | null } | null

/// Answers the calls the mod makes at session start, and records every
/// request it sends to Luna. `luna` decides what Luna answers. `repo` is asked
/// at each call, so a test can change its answer.
export function stubLuna($: Engine, on: On, luna: (call: Call) => Answer = () => ({ text: '{}' }),
                         { sockets = [SOCKET], env = {}, version = '2.1.352', base = version, mod, repo = () => null }:
                         { sockets?: string[], env?: Record<string, string>, version?: string, base?: string, mod?: string, repo?: () => Repo } = {}) {
  const calls: Call[] = []
  const registered: { tools: { name: string }[], commands: { name: string }[] } = { tools: [], commands: [] }
  const clock = mock.clock(on)
  mock.env(on, { HOME, TERM_PROGRAM: 'ghostty', __CFBundleIdentifier: 'com.mitchellh.ghostty', ...env })
  on('session.start', () => ({ cwd: '/work/demo' }))
  on('session.id', () => ({ value: 'sess-1' }))
  on('session.cwd', () => ({ value: '/work/demo' }))
  on('session.version', () => ({ value: { version, base } }))
  on('session.repo', () => {
    const found = repo()
    return { value: found && { ...found, internal: false, name: null } }
  })
  // The mod reads its version from its manifest. Without `mod` it cannot.
  if (mod) on('fs.read', () => ({ value: JSON.stringify({ name: 'luna', version: mod }) }))
  on('fs.exists', ($, e) => ({ value: sockets.includes(e.path) }))
  on('tool.register', ($, e) => { registered.tools.push(e); return { value: { tool: 'mcp__luna__' + e.name } } })
  on('command.register', ($, e) => { registered.commands.push(e); return { value: { command: e.name } } })
  on('http.fetch', ($, e) => {
    const call: Call = {
      url: e.url,
      method: e.init?.method ?? 'GET',
      socketPath: e.init?.socketPath,
      headers: e.init?.headers,
      body: typeof e.init?.body === 'string' ? JSON.parse(e.init.body) : undefined,
      timeoutMs: e.init?.timeoutMs,
      redirect: e.init?.redirect,
    }
    calls.push(call)
    const answer = luna(call)
    if (answer.deny) return { deny: answer.deny }
    // Luna holding the request: the answer comes when the test says, if ever.
    if (answer.held) return answer.held
    return answered(answer.text ?? '', answer.status)
  })
  return { calls, clock, registered }
}

export async function start($: Engine) {
  await $.session.start({ surface: 'terminal', isInteractive: true, cwd: '/work/demo' })
}

/// `/luna <args>`, as the person types it in the terminal.
export function typed(args: string): CommandRunInput {
  return { command: 'luna', args, origin: { kind: 'composer' }, presentation: { isFullscreen: false, columns: 120 } }
}

export const events = (calls: Call[]) => calls.filter(c => c.url === 'http://luna/v1/event').map(c => c.body)
export const sent = (calls: Call[], name: string) => events(calls).filter(b => b.hook_event_name === name)

/// What the mod wrote in the terminal, one dim line each.
export function terminalLines(on: On) {
  const lines: string[] = []
  on('ui.log', ($, e) => { if (e.to === 'transcript') lines.push(e.text); return { value: undefined } })
  return lines
}

/// One command from the notch, served on the first poll.
export function lunaAsking(command: object) {
  let served = false
  return (c: Call): Answer => {
    if (!c.url.endsWith('/commands') || served) return { text: c.method === 'GET' ? '[]' : '{}' }
    served = true
    return { text: JSON.stringify([{ id: '1', ...command }]) }
  }
}

/// What `stubLuna`'s environment adds to every request.
export const TERMINAL = { term_program: 'ghostty', bundle_id: 'com.mitchellh.ghostty' }
/// The fields Luna reads of every hook event.
export const BASE = { session_id: 'sess-1', cwd: '/work/demo', transcript_path: '/t/sess-1.jsonl', permission_mode: 'plan' }

/// The machine's address in a test, and the options that connect the plugin
/// to it. The token is a word a test can look for in what the mod prints.
export const MACHINE = 'http://127.0.0.1:4318'
export const TOKEN = 'luna_agent_SECRET'
export const CONNECTED = { machine_url: MACHINE, machine_token: TOKEN }

export const toMachine = (c: Call) => c.url.startsWith(MACHINE)

/// The machine's answer to a `tools/call`, as its stateless MCP endpoint
/// writes it: one JSON-RPC result with one text block. `marks` is how it says
/// the machine and the repository stand (`structuredContent`): an older
/// machine sends none.
export const machineSays = (text: string, isError = false, marks?: object): Answer =>
  ({ text: JSON.stringify({ jsonrpc: '2.0', id: 1, result: { content: [{ type: 'text', text }], isError, ...(marks ? { structuredContent: marks } : {}) } }) })

/// A Luna that says who it is as it answers a start or a hello, and a machine
/// that answers `machine`.
export function lunaAnd(machine: (call: Call) => Answer, luna: object | null = { buddy: 'Mochi', bundledMod: '1.0.0' }) {
  return (c: Call): Answer => {
    if (toMachine(c)) return machine(c)
    if (c.method === 'GET') return { text: '[]' }
    const greets = ['SessionStart', 'LunaHello'].includes(c.body?.hook_event_name)
    return { text: greets && luna ? JSON.stringify({ luna }) : '{}' }
  }
}

/// What the session keeps of the mod from before a reload. A change of an
/// option loads the modules again: their variables start over, and the values
/// in the session (`$.state`) stay. `value` stands under `key` until the mod
/// writes there, at version 0 so that its first write lands.
export function kept(on: On, key: 'view' | 'checks' | 'sent', value: object) {
  let stands = true
  const here = (e: { plugin: string; key: string }) => e.plugin === 'luna' && e.key === key
  on('state.set', ($, e, next) => {
    if (here(e)) stands = false
    return next(e)
  })
  on('state.get', ($, e, next) => stands && here(e) ? { value: { value, version: 0 } } : next(e))
}

/// What the mod wrote last under each key of its values in the session.
export function written(on: On) {
  const last: Record<string, unknown> = {}
  on('state.set', ($, e, next) => {
    if (e.plugin === 'luna') last[e.key] = e.value
    return next(e)
  })
  return last
}
