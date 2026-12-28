// The tools Claude gets from Luna: notify, the ticket tools of a session Luna
// started, and the session tools Luna lists.

import type { EngineInterface, HttpResponse, On } from 'claude-code'
import { DELIVER_TIMEOUT_MS, deliver, fetchLimit, post, within } from './socket'
import { state, toolArgs } from './state'

// A tool call's arguments, each checked before it is used.
type Arguments = { readonly [name: string]: unknown }

// A session Luna started for a board ticket carries the ticket and the run's
// token: then the ticket tools exist, and every report names both.
const TICKET_TOOLS = {
  task_read: {
    description: 'Read the Luna board ticket this session was started for: its title, notes, subtasks and recent comments.',
    inputSchema: { type: 'object', properties: {} },
  },
  task_comment: {
    description: 'Post a comment on the Luna board ticket this session works on, for the user to read on the board. '
      + 'Use it to say where things stand: what was done, what is next, what you need. Markdown; a few short paragraphs or a list.',
    inputSchema: {
      type: 'object',
      properties: { body: { type: 'string', description: 'The comment, in Markdown.' } },
      required: ['body'],
    },
  },
  task_status: {
    description: 'Tell the Luna board where this ticket stands. waitingOnYou or blocked puts a "Waiting on you" frame on the ticket; '
      + 'say why in reason. phase names the step of your workflow. This never approves, answers or moves anything.',
    inputSchema: {
      type: 'object',
      properties: {
        state: { type: 'string', enum: ['working', 'waitingOnYou', 'blocked', 'done', 'failed'] },
        reason: { type: 'string', description: 'Why it waits or is blocked, in a sentence.' },
        phase: { type: 'string', description: 'The workflow step, e.g. plan, implement, qa.' },
      },
      required: ['state'],
    },
  },
  task_check: {
    description: "Tick (or untick) one of the Luna ticket's subtasks, by its position from 0.",
    inputSchema: {
      type: 'object',
      properties: { index: { type: 'number' }, done: { type: 'boolean' } },
      required: ['index'],
    },
  },
}

// Luna's session tools (Labs, with the Luna machine's tickets): what a session
// outside Luna may read and propose. Luna answers the session's start with
// their list and this session's capability, kept here in memory; off, or no
// Luna, there are none. A proposal sends nothing: the user reads it as a card
// in Luna and only their click sends.
const SESSION_TOOLS = [
  'luna_search', 'ticket_list', 'ticket_read', 'pr_list', 'pr_read', 'inbox_read', 'jira_search', 'jira_read',
  'backlog_list', 'ticket_propose', 'jira_propose', 'github_propose', 'proposal_status',
]
// The start waits for Luna this long at most: a Luna that is there answers in milliseconds.
const GREET_TIMEOUT_MS = 1_000
// A read answers as the machine does; a proposal is held for the user's click, five minutes at most.
const READ_TIMEOUT_MS = 30_000
const PROPOSE_TIMEOUT_MS = 310_000

// A name the mod writes in the terminal: letters, digits, spaces and a few
// marks, forty at most. A tip refuses a control or an invisible character.
function named(value: unknown) {
  if (typeof value !== 'string') return null
  return value.replace(/[^\p{L}\p{N} .'_-]/gu, '').trim().slice(0, 40) || null
}

// What Luna says of itself: its buddy's name, and the version of the mod it
// carries. An older Luna says neither.
function takeLuna(luna: { buddy?: unknown; bundledMod?: unknown } | null | undefined) {
  state.luna = luna && typeof luna === 'object' ? { buddy: named(luna.buddy), bundledMod: named(luna.bundledMod) } : null
}

// What Luna answered a start or a hello with: what it says of itself, this
// session's capability, and the tools it has. Only names the mod knows are
// registered, each once.
export async function takeAnswer($: EngineInterface, response: HttpResponse | null) {
  // No answer in time: what the mod knows of Luna stays.
  if (!response) return
  let tools
  try {
    const answer = JSON.parse(response.text || '{}')
    takeLuna(answer?.luna)
    tools = answer?.tools
  } catch { return }
  if (!tools || typeof tools.capability !== 'string' || !Array.isArray(tools.list)) return
  state.capability = tools.capability
  for (const tool of tools.list) {
    if (!SESSION_TOOLS.includes(tool?.name) || toolArgs.has(tool.name)) continue
    try {
      await $.tool.register({ name: tool.name, description: String(tool.description ?? ''), inputSchema: tool.inputSchema })
      toolArgs.set(tool.name, Object.keys(tool.inputSchema?.properties ?? {}))
    } catch {
      // A name another plugin took.
    }
  }
}

// Announces the session and hears which tools it has; without an answer in time, it has none.
export async function greet($: EngineInterface, event: object) {
  if (!state.socketPath) return
  try {
    await takeAnswer($, await within($, GREET_TIMEOUT_MS, post($, '/v1/event', { cwd: state.cwd, ...event })))
  } catch {
    // No Luna: the session goes on as without it.
  }
}

// A session tool's call. Luna gone, off or wedged: the tool says so and the session carries on.
async function askTool($: EngineInterface, name: string, e: Arguments) {
  if (!state.socketPath || !state.capability) return 'Luna is not running, or its session tools are off. Carry on without it.'
  const args: Record<string, unknown> = {}
  for (const key of toolArgs.get(name) ?? []) if (e[key] !== undefined) args[key] = e[key]
  const waitMs = name.endsWith('_propose') ? PROPOSE_TIMEOUT_MS : READ_TIMEOUT_MS
  try {
    const response = await within($, waitMs, $.http.fetch('http://luna/v1/tools/' + name, {
      method: 'POST',
      socketPath: state.socketPath,
      // Both waits reach Claude Code's 30 s for a fetch: the fetch gets longer than the wait.
      timeoutMs: fetchLimit(waitMs),
      headers: { 'content-type': 'application/json', 'x-luna-session': state.sessionId ?? '', 'x-luna-capability': state.capability },
      body: JSON.stringify(args),
    }))
    if (!response) return 'Luna did not answer. Carry on without it.'
    const parsed = JSON.parse(response.text || '{}')
    return response.ok ? String(parsed.text ?? '') : String(parsed.error ?? 'Luna refused it.')
  } catch {
    return 'Luna is not running. Carry on without it.'
  }
}

// A ticket tool's request, answered within the time a Luna that is there takes.
// Luna gone or wedged: the tool says so and the session carries on.
async function askTicket($: EngineInterface, action: string, body?: object): Promise<{ error?: string; value?: unknown }> {
  if (!state.socketPath || !state.ticket) return { error: 'Luna is not running, so the ticket was not updated. Carry on and say it in your reply.' }
  const path = '/v1/tasks/' + encodeURIComponent(state.ticket.id) + (action === 'read' ? '' : '/' + action)
  try {
    const response = await within($, DELIVER_TIMEOUT_MS, $.http.fetch('http://luna' + path, {
      method: action === 'read' ? 'GET' : 'POST',
      socketPath: state.socketPath,
      headers: { 'content-type': 'application/json', 'x-luna-token': state.ticket.token },
      body: action === 'read' ? undefined : JSON.stringify(body),
    }))
    if (!response) return { error: 'Luna did not answer, so the ticket was not updated. Carry on.' }
    const parsed = JSON.parse(response.text || '{}')
    return response.ok ? { value: parsed } : { error: parsed.error ?? 'Luna refused it.' }
  } catch {
    return { error: 'Luna is not running, so the ticket was not updated. Carry on and say it in your reply.' }
  }
}

// The ticket tools of a session Luna started for a ticket, then notify. Called
// as the session starts.
export async function offerTools($: EngineInterface) {
  const task = await $.env.get('LUNA_TASK')
  const token = await $.env.get('LUNA_TASK_TOKEN')
  state.ticket = task && token ? { id: task, token } : null
  if (state.ticket) {
    for (const [name, tool] of Object.entries(TICKET_TOOLS)) {
      try { await $.tool.register({ name, ...tool }) } catch {}
    }
  }

  try {
    await $.tool.register({
      name: 'notify',
      description: 'Show a short message to the user in Luna, the companion that lives in the notch of their Mac. '
        + 'Use it when a long task finishes or when you need the user and they may not be watching the terminal. '
        + 'One or two plain sentences; it is not a substitute for your reply.',
      inputSchema: {
        type: 'object',
        properties: { message: { type: 'string', description: 'What the user should read in the notch.' } },
        required: ['message'],
      },
    })
  } catch {}
}

export function toolHooks(on: On) {
  on('tool.call', { tool: 'mcp__luna__notify' }, async ($, e) => {
    const shown = await deliver($, { hook_event_name: 'LunaNotify', message: String(e.message ?? '') })
    return {
      result: shown
        ? 'Shown in the notch.'
        : 'Luna is not running, so the message was not shown. Tell the user in your reply instead.',
    }
  })

  on('tool.call', { tool: 'mcp__luna__task_read' }, async ($) => {
    const out = await askTicket($, 'read')
    return { result: out.error ?? JSON.stringify(out.value) }
  })

  on('tool.call', { tool: 'mcp__luna__task_comment' }, async ($, e) => {
    const out = await askTicket($, 'comment', { body: String(e.body ?? '') })
    return { result: out.error ?? 'Posted on the ticket.' }
  })

  on('tool.call', { tool: 'mcp__luna__task_status' }, async ($, e) => {
    const body: { state: string; reason?: string; phase?: string } = { state: String(e.state ?? '') }
    if (e.reason) body.reason = String(e.reason)
    if (e.phase) body.phase = String(e.phase)
    const out = await askTicket($, 'status', body)
    return { result: out.error ?? 'The ticket shows it.' }
  })

  on('tool.call', { tool: 'mcp__luna__task_check' }, async ($, e) => {
    const out = await askTicket($, 'check', { index: Number(e.index), done: e.done !== false })
    return { result: out.error ?? 'Ticked.' }
  })

  for (const name of SESSION_TOOLS) {
    on('tool.call', { tool: `mcp__luna__${name}` }, async ($, e) => ({ result: await askTool($, name, e) }))
  }
}
