// Permission requests held for the user's click in the notch, and how the mod
// hears that the terminal answered one first.

import type { EngineInterface, On, PermissionRequestDecision } from 'claude-code'
import type { HookEvent } from './events'
import { record } from './record'
import { fetchLimit, post, within } from './socket'
import { held, state } from './state'

// Luna leaves an unanswered request to the terminal at 115 s. If Luna itself
// is wedged, this is the backstop luna-hook's socket timeout used to be.
const PERMISSION_TIMEOUT_MS = 118_000

// A tool input as one comparable string: the same call has the same text.
// A question answered in the terminal runs with its answers added to its
// input, so a question is its questions alone.
function same(tool: unknown, input: unknown) {
  try {
    return JSON.stringify((tool === 'AskUserQuestion' ? (input as { questions?: unknown } | undefined)?.questions : input) ?? null)
  } catch {
    return ''
  }
}

// A call that ran, failed or was refused was answered already: if the notch
// still holds it, the terminal answered it. Only the same thread's (a
// subagent's identical call is another call).
export const SETTLES = new Set<unknown>(['PostToolUse', 'PostToolUseFailure', 'PermissionDenied'])

export function settledElsewhere($: EngineInterface, e: HookEvent) {
  const input = same(e.tool_name, e.tool_input)
  for (const [id, request] of held) {
    if (request.tool === e.tool_name && request.input === input && request.agent === (e.agent_id ?? null)) letGo($, id)
  }
}

// The terminal answered a request the notch holds: Luna drops its card, and
// the hook gives the request back to Claude Code, which has moved on.
function letGo($: EngineInterface, id: string) {
  const request = held.get(id)
  if (!request) return
  held.delete(id)
  request.settle()
  if (state.socketPath) post($, '/v1/permission/cancel', { luna_request: id }).catch(() => {})
}

// What the terminal's record says of a decision that came from the notch.
function said(tool: string, decision: PermissionRequestDecision) {
  if (decision.behavior === 'deny') return `Luna denied ${tool} from the notch.`
  if (decision.behavior !== 'allow') return null
  return tool === 'AskUserQuestion' ? 'Luna answered the question from the notch.' : `Luna approved ${tool} from the notch.`
}

export function permissionHooks(on: On) {
  // Held until the user clicks in the notch. A decision is final, and nothing
  // beneath this hook runs — luna-hook included. Anything else falls through
  // to the terminal, exactly as if the mod were not installed.
  on('classic.PermissionRequest', async ($, e, next) => {
    if (!state.socketPath) return next(e)
    const id = (state.sessionId ?? 'session') + ':' + (++state.requests)
    let settle = () => {}
    const settled = new Promise<null>((resolve) => { settle = () => resolve(null) })
    held.set(id, { tool: e.tool_name, input: same(e.tool_name, e.tool_input), agent: e.agent_id ?? null, settle })
    // Answered in the terminal with a No, or the turn interrupted.
    const aborted = () => letGo($, id)
    next.signal?.addEventListener?.('abort', aborted)
    let reply: { decision?: PermissionRequestDecision } = {}
    try {
      const response = await Promise.race([
        within($, PERMISSION_TIMEOUT_MS, post($, '/v1/permission', { ...e, luna_request: id }, state.socketPath, fetchLimit(PERMISSION_TIMEOUT_MS))),
        settled,
      ])
      if (response?.ok && held.has(id)) reply = JSON.parse(response.text || '{}')
    } catch {
      // Luna is not running.
    } finally {
      held.delete(id)
      next.signal?.removeEventListener?.('abort', aborted)
    }
    if (!reply.decision) return next(e)
    const line = said(e.tool_name, reply.decision)
    if (line) record($, line)
    return { decision: reply.decision }
  }).catch(($, e, next) => next(e))
}
