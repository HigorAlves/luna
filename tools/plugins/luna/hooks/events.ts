// What Luna hears of a hook event: which events, and which fields of each.

import type { EngineInterface } from 'claude-code'
import { report } from './socket'
import { state } from './state'

// A hook event, or a tool call's envelope, as this module reads it: fields by
// name, each checked before it is used.
export type HookEvent = { readonly [field: string]: unknown }
type Fields = Record<string, unknown>

// The settings-hook events Luna reacts to. PreToolUse and SessionStart are
// rebuilt by hand; PermissionRequest is held for the user's click.
export const FORWARDED = new Set<unknown>([
  'UserPromptSubmit', 'PostToolUse', 'PostToolUseFailure', 'Notification',
  'Stop', 'StopFailure', 'SessionEnd', 'PreCompact', 'SubagentStart', 'SubagentStop',
])

// What Luna reads of a hook event; the rest stays in Claude Code. A tool event
// carries the tool's whole input and response — a file's contents, a command's
// output, megabytes at times — and Luna reads none of that. The reader is
// HookServer.processEvent: a field it starts reading has to be added here, or
// it never arrives. PermissionRequest is not cut: the notch shows its content.
const EVERY_EVENT = ['hook_event_name', 'session_id', 'cwd', 'transcript_path', 'permission_mode']
// Of those, what Luna keeps on the session and loses when it restarts.
const REMEMBERED = ['transcript_path', 'permission_mode']
// Luna shows the start of these — 60 characters of a prompt, the first line of
// a reply, 40 of a command — so a long one is cut, well past what is shown.
const TEXT_CAP = 2000
const WHOLE = Infinity
const READS: Record<string, Record<string, number>> = {
  UserPromptSubmit: { prompt: TEXT_CAP },
  // Whole: Luna looks at how it ends, and shows all of one that asks.
  Notification: { message: WHOLE },
  Stop: { last_assistant_message: TEXT_CAP, message: TEXT_CAP },
  PreCompact: { trigger: WHOLE },
}

// What Stop says beyond those: how much background work is still running.
// A stop with some is a pause; the work wakes the session again.
export function stopFields(e: HookEvent) {
  const fields = hookFields(e)
  if (Array.isArray(e.background_tasks) && e.background_tasks.length > 0) fields.background_tasks = e.background_tasks.length
  return fields
}

// Never through a surrogate pair: half of one is JSON Luna's parser refuses,
// and the whole event would be lost with it.
export function head(text: string, max: number) {
  if (text.length <= max) return text
  const high = text.charCodeAt(max - 1) >= 0xd800 && text.charCodeAt(max - 1) <= 0xdbff
  return text.slice(0, high ? max - 1 : max)
}

function tail(text: string, max: number) {
  if (text.length <= max) return text
  const start = text.length - max
  const low = text.charCodeAt(start) >= 0xdc00 && text.charCodeAt(start) <= 0xdfff
  return text.slice(low ? start + 1 : start)
}

export function hookFields(e: HookEvent) {
  const fields: Fields = {}
  for (const name of EVERY_EVENT) {
    if (typeof e[name] === 'string') fields[name] = e[name]
  }
  const reads = READS[String(e.hook_event_name)] ?? {}
  for (const [name, max] of Object.entries(reads)) {
    if (typeof e[name] === 'string') fields[name] = head(e[name], max)
  }
  return fields
}

// The envelope carries the tool and its arguments, without the session.
export function toolCallFields(e: HookEvent) {
  return { hook_event_name: 'PreToolUse', session_id: state.sessionId, tool_name: e.tool, tool_input: toolInput(e.tool, e) }
}

// The step Luna writes for a tool call — "Run · npm test", "Read · App.swift" —
// is the start of a command or a query, or the last component of a path.
function toolInput(tool: unknown, args: HookEvent) {
  if (tool === 'AskUserQuestion') return { questions: questions(args.questions) }
  const input: Fields = {}
  if (typeof args.command === 'string') input.command = head(args.command, TEXT_CAP)
  if (typeof args.path === 'string') input.path = tail(args.path, TEXT_CAP)
  if (typeof args.file_path === 'string') input.file_path = tail(args.file_path, TEXT_CAP)
  if (typeof args.query === 'string') input.query = head(args.query, TEXT_CAP)
  return input
}

// A question the notch shows: its text, its header and its options' labels.
function questions(asked: unknown) {
  if (!Array.isArray(asked)) return undefined
  return asked.map((q) => ({
    question: q?.question,
    header: q?.header,
    multiSelect: q?.multiSelect,
    options: Array.isArray(q?.options) ? q.options.map((option: any) => ({ label: option?.label })) : undefined,
  }))
}

// A hook event, cut down by `fields` to what Luna reads of it. Nothing in here
// may reach Claude Code as a throw: an event Luna misses costs a stale pill.
export function forward($: EngineInterface, e: HookEvent, fields: (e: HookEvent) => Fields = hookFields) {
  if (!state.socketPath) return
  try {
    const sent = fields(e)
    for (const name of REMEMBERED) if (sent[name]) state.remembered[name] = sent[name]
    report($, sent)
  } catch {
    // Not an event in the shape Luna reads.
  }
}
