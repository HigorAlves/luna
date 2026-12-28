// The poll: how the notch's commands reach the session, and how the mod finds
// a Luna that started, or restarted, after the session did.

import type { EngineInterface } from 'claude-code'
import { takeFacts } from './facts'
import { record } from './record'
import { answers, post, socketFiles } from './socket'
import { state } from './state'
import { takeAnswer } from './tools'
import { publish } from './view'

// What the notch asks of the session, one command of the poll's answer.
type Command = { kind?: string; text: string; facts?: unknown }

// The poll waits up to 1 s inside Luna (Claude Code takes the next queued
// prompt only once it returns); these only pace the next one.
export const POLL_GAP_MS = 100
const RETRY_MS = 10_000

// The first socket whose Luna answers a hello. The hello also puts the session
// back in the notch of a Luna that restarted, with what it had forgotten of
// it, and without the sound SessionStart gets: the session is not new.
export async function findLuna($: EngineInterface) {
  const hello = { cwd: state.cwd, hook_event_name: 'LunaHello', session_id: state.sessionId, ...state.remembered }
  for (const socket of await socketFiles($)) {
    const answer = post($, '/v1/event', hello, socket)
    if (!await answers($, answer)) continue
    // A Luna that restarted forgot what it gave this session: it says it again.
    await takeAnswer($, await answer)
    return socket
  }
  return null
}

async function run($: EngineInterface, command: Command) {
  try {
    switch (command.kind) {
      // The user typed it in the notch, so it is their prompt. Not awaited:
      // it resolves only once the session is idle and the turn starts.
      case 'submit':
        void $.prompt.submit({ text: command.text, asUser: true }).catch(() => {})
        record($, 'Luna sent a prompt from the notch.')
        break
      case 'fill':
        await $.prompt.fill({ text: command.text })
        record($, 'Luna put a draft in the prompt box.')
        break
      case 'abort':
        if (!state.turnId) break
        await $.turn.abort({ turnId: state.turnId })
        record($, 'Luna stopped the turn.')
        break
      // Not awaited: a compaction can outlast the heartbeat the poll keeps.
      case 'compact':
        void $.session.compact({}).catch(() => {})
        record($, 'Luna started a compaction.')
        break
      case 'facts':
        takeFacts(command.facts)
        break
    }
  } catch {
    // A command that no longer applies, such as abort after the turn ended.
  }
}

export function poll($: EngineInterface) {
  const again = (ms: number) => $.clock.after(ms, () => poll($))
  if (!state.sessionId) return
  // The poll is the mod's one loop: the pane's values follow it.
  publish($)
  if (!state.socketPath || state.lost) {
    // No Luna when the session started, or a poll failed since.
    findLuna($).then((found) => {
      state.socketPath = found
      state.lost = false
      again(found ? POLL_GAP_MS : RETRY_MS)
    }, () => again(RETRY_MS))
    return
  }
  // No clock of the mod's own: Luna answers within a second, and Claude Code
  // ends the fetch of a wedged one at 30 s.
  $.http.fetch('http://luna/v1/sessions/' + encodeURIComponent(state.sessionId) + '/commands', { socketPath: state.socketPath })
    .then(async (response) => {
      // A Luna that refuses the poll is asked again like one that is not there.
      if (!response.ok) return again(RETRY_MS)
      for (const command of JSON.parse(response.text || '[]')) await run($, command)
      again(POLL_GAP_MS)
    })
    .catch(() => {
      // Events keep going to this socket, in case Luna is there after all.
      // The next retry finds out, and looks for the other build too.
      state.lost = true
      again(RETRY_MS)
    })
}
