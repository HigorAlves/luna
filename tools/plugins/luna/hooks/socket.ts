// Luna's socket: where it is, how the mod posts to it, and how long the mod
// waits for an answer.

import type { EngineInterface, HttpResponse } from 'claude-code'
import { state } from './state'

// Where each build of Luna listens, relative to HOME: the direct build, then
// the App Store build's container (its root — Application Support there is
// too long a path for a Unix socket).
const SOCKETS = [
  '/Library/Application Support/Luna/luna.sock',
  '/Library/Containers/dev.higoralves.LunaAppStore/Data/luna.sock',
]

// Luna answers an event at once, before acting on it. The notify tool and
// /luna wait for that answer, and no longer than this on a wedged Luna.
export const DELIVER_TIMEOUT_MS = 3_000

// Where a Luna may be listening. One that quit leaves its socket file behind,
// so a file is not yet a Luna.
export async function socketFiles($: EngineInterface) {
  const home = await $.env.get('HOME')
  if (!home) return []
  const found = []
  for (const relative of SOCKETS) {
    if (await $.fs.exists(home + relative)) found.push(home + relative)
  }
  return found
}

// Whether the mod has a Luna to talk to: a socket, and no poll failed since.
export function linked() {
  return state.socketPath !== null && !state.lost
}

// Claude Code ends a fetch at 30 s unless the call says how long it may take,
// ten minutes at most. A call that the mod waits longer for says so: its own
// wait and this much more, so that `within` ends the wait, and never the
// fetch under it.
const FETCH_MARGIN_MS = 5_000

// The `timeoutMs` of a fetch that the mod waits `waitMs` for.
export function fetchLimit(waitMs: number) {
  return waitMs + FETCH_MARGIN_MS
}

// `timeoutMs` is for a request that Luna holds: without it the fetch has
// Claude Code's 30 s, enough for what Luna answers at once.
export function post($: EngineInterface, path: string, body: object, socket = state.socketPath, timeoutMs?: number) {
  return $.http.fetch('http://luna' + path, {
    method: 'POST',
    socketPath: socket ?? undefined,
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ ...body, ...state.sender }),
    ...(timeoutMs === undefined ? {} : { timeoutMs }),
  })
}

// Fire and forget: Claude Code never waits on Luna for an event.
export function report($: EngineInterface, event: object) {
  if (!state.socketPath) return
  post($, '/v1/event', { cwd: state.cwd, ...event }).catch(() => {})
}

// For the few calls whose outcome the user or Claude should hear about.
export async function deliver($: EngineInterface, event: object) {
  return state.socketPath ? answers($, post($, '/v1/event', { cwd: state.cwd, session_id: state.sessionId, ...event })) : false
}

// Resolves with `promise`, or with null once `ms` pass. This is the mod's own
// clock on every wait: a fetch's `timeoutMs` only keeps Claude Code from
// ending the request first.
export function within<T>($: EngineInterface, ms: number, promise: Promise<T>) {
  return new Promise<T | null>((resolve, reject) => {
    const timer = $.clock.after(ms, () => resolve(null))
    promise.then(
      (value) => { timer.cancel(); resolve(value) },
      (error) => { timer.cancel(); reject(error) },
    )
  })
}

// Whether Luna answered, within the time a Luna that is there takes.
export async function answers($: EngineInterface, request: Promise<HttpResponse>) {
  try {
    return (await within($, DELIVER_TIMEOUT_MS, request))?.ok ?? false
  } catch {
    return false
  }
}
