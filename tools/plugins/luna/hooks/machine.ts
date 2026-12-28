// The Luna machine on this Mac: one read of a repository's health, through
// the machine's MCP server (`POST /agent/mcp`, RFC 0019). The plugin's options
// name the address and hold a token that opens only the machine's setup tools.
// The token goes only to an address that is safe for it, and no text of the
// machine is printed as it came.

import type { EngineInterface } from 'claude-code'
import { within } from './socket'
import { state } from './state'

// The machine answers a read in milliseconds. A wedged one must not hold
// /luna: the wait ends here.
const MACHINE_TIMEOUT_MS = 5_000
// The repository's row in /luna status and in the pane: the first line of the
// machine's report, no longer than this.
const ROW_CAP = 160

// What the machine said of the repository, or why it said nothing.
export type Health =
  // The plugin has no token: it is not connected to a machine.
  | { is: 'off' }
  // The address is not one the token goes to: nothing was asked.
  | { is: 'barred' }
  // No machine at the address, or no answer in time.
  | { is: 'silent' }
  // The machine does not take the token.
  | { is: 'refused' }
  // The machine has no `repo_health` tool: it is older than the plugin.
  | { is: 'older' }
  // The machine answered, and not as its MCP server does.
  | { is: 'wrong'; text: string }
  // The tool ran, and said what is wrong in place of a report.
  | { is: 'failed'; text: string }
  // The tool ran, and reported. The machine reports every state so, a
  // repository that it does not see too: `stands` says which report is a fault.
  | { is: 'ok'; text: string; stands: Stands }

// How the machine says its report stands, beside the text (the result's
// `structuredContent`). `machine: problems`: it reports problems, or has no
// sandbox. `repository: unseen`: it sees no repository there. `attention`: an
// image waits for approval, an image build failed, or a ticket stopped on the
// environment. Null: an older machine, or a word this mod does not know.
export type Stands = { machine: 'ok' | 'problems' | null; repository: 'ok' | 'attention' | 'unseen' | null }

const MACHINE_STANDS = ['ok', 'problems'] as const
const REPOSITORY_STANDS = ['ok', 'attention', 'unseen'] as const

// `said` when it is one of `known`. Each word is read on its own.
function oneOf<Word extends string>(known: readonly Word[], said: unknown) {
  return known.find((word) => word === said) ?? null
}

function standsOf(marks: unknown): Stands {
  const said: { machine?: unknown; repository?: unknown } = marks && typeof marks === 'object' ? marks : {}
  return { machine: oneOf(MACHINE_STANDS, said.machine), repository: oneOf(REPOSITORY_STANDS, said.repository) }
}

// This Mac, as an address names it.
const THIS_MAC = new Set(['127.0.0.1', 'localhost', '[::1]'])

// Where `repo_health` is asked, or null for an address the token must not go
// to. The token opens the machine's setup tools, and the request names the
// session's folder: both go over http only to this Mac, and to another host
// only over https. Luna holds its own machine to the same rule. Only the
// address's origin and path are asked: a user name in it is no host.
function endpointOf(address: string) {
  let url
  try { url = new URL(address) } catch { return null }
  const isSafe = url.protocol === 'https:' || (url.protocol === 'http:' && THIS_MAC.has(url.hostname))
  return isSafe ? url.origin + url.pathname.replace(/\/+$/, '') + '/agent/mcp' : null
}

// Whether the mod asks the machine at all: it has a token, and an address
// the token goes to.
export function asksMachine() {
  return state.machine.token !== '' && endpointOf(state.machine.url) !== null
}

// A terminal obeys the control characters of a line it prints: an escape
// sequence can clear the screen, or write over what was said. The machine's
// texts hold what other people wrote (a branch, a build's output), so none
// stays but the newline and the tab: not the rest of C0, DEL or C1.
const CONTROL = /[\u0000-\u0008\u000b-\u001f\u007f-\u009f]/g

// A text of the machine as the mod may print and keep it: no control
// character, and no token, whatever the machine repeats. The characters go
// first: a token that one of them cut in two is whole again.
function scrub(text: string) {
  const plain = text.replace(CONTROL, '')
  return state.machine.token ? plain.split(state.machine.token).join('[token]') : plain
}

// The machine's address as the mod prints it: the option's text, on one line.
export function address() {
  return firstLine(state.machine.url.replace(CONTROL, ''))
}

// github.com as the whole host of a remote, in the forms git writes (https,
// ssh, git, and `git@github.com:`), then exactly `owner/name`. A URL of
// another host that names github.com in its path is no GitHub remote.
const GITHUB_REMOTE = /^(?:(?:https?|ssh|git):\/\/(?:[^@/\s]+@)?github\.com(?::\d+)?\/|(?:[^@/:\s]+@)?github\.com:)([A-Za-z0-9][A-Za-z0-9-]*)\/([A-Za-z0-9._-]+?)(?:\.git)?\/?$/i

// How the machine is told which repository. It knows a checkout by its name
// on GitHub, and runs no git in a folder that it does not know: so
// `owner/name` when the session's repository has a GitHub remote, and the
// session's folder when it has none. The name goes in lower case: GitHub and
// the machine compare names without case.
async function repoNamed($: EngineInterface) {
  try {
    const found = GITHUB_REMOTE.exec(((await $.session.repo())?.remote ?? '').trim())
    if (found && found[2] !== '.' && found[2] !== '..') return `${found[1]}/${found[2]}`.toLowerCase()
  } catch {
    // A host that does not say: the folder stands for the repository.
  }
  return state.cwd
}

// One `repo_health` call. No redirect is followed: a machine sends its client
// nowhere else, and a redirect would carry the token past `endpointOf`.
async function ask($: EngineInterface, endpoint: string, token: string) {
  return $.http.fetch(endpoint, {
    method: 'POST',
    redirect: 'manual',
    headers: { 'content-type': 'application/json', accept: 'application/json, text/event-stream', authorization: 'Bearer ' + token },
    body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name: 'repo_health', arguments: { repo: await repoNamed($) } } }),
  })
}

// The machine's endpoint keeps nothing between two requests, and answers a
// read as JSON. A stream's last `data:` line is read too, in case it answers
// as one.
function rpc(text: string) {
  const body = text.trimStart().startsWith('{') ? text : (text.split('\n').filter((line) => line.startsWith('data:')).pop() ?? '').slice(5)
  try { return JSON.parse(body) } catch { return null }
}

// The machine's MCP server answers a tool it does not have as a failed call
// ("Tool repo_health not found"). Another server may answer a JSON-RPC error.
const NO_TOOL = /\btool\b.*\bnot found\b|\bmethod not found\b/i

export async function repoHealth($: EngineInterface): Promise<Health> {
  const { url, token } = state.machine
  if (!token) return { is: 'off' }
  const endpoint = endpointOf(url)
  if (!endpoint) return { is: 'barred' }
  let response
  try {
    response = await within($, MACHINE_TIMEOUT_MS, ask($, endpoint, token))
  } catch {
    return { is: 'silent' }
  }
  if (!response) return { is: 'silent' }
  if (response.status === 401) return { is: 'refused' }
  // A machine from before it had an MCP server.
  if (response.status === 404) return { is: 'older' }
  const message = rpc(response.text)
  const failure = message?.error
  if (failure) {
    // A JSON-RPC error is an object. The machine's own refusal is a word, with its message beside it.
    const said = String((typeof failure === 'object' ? failure.message : message.message ?? failure) ?? '')
    return NO_TOOL.test(said) ? { is: 'older' } : { is: 'wrong', text: scrub(said ? 'it answered: ' + said : 'it answered an error') }
  }
  const content = message?.result?.content
  if (!response.ok || !Array.isArray(content)) return { is: 'wrong', text: 'it answered HTTP ' + response.status }
  const text = scrub(content.filter((block) => block?.type === 'text').map((block) => String(block.text ?? '')).join('\n'))
  if (!message.result.isError) return { is: 'ok', text, stands: standsOf(message.result.structuredContent) }
  return NO_TOOL.test(text) ? { is: 'older' } : { is: 'failed', text }
}

// The first line of a report: the repository in a few words.
export function firstLine(text: string) {
  const line = text.split('\n').map((one) => one.trim()).find((one) => one !== '') ?? ''
  return line.length > ROW_CAP ? line.slice(0, ROW_CAP - 1) + '…' : line
}
