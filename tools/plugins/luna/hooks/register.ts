// The luna mod: reports this Claude Code session to Luna, the notch companion
// for macOS, and carries out what the notch asks for — approve, answer, send a
// prompt. It talks to Luna's local socket and to the Luna machine on this Mac,
// and to nothing else: no telemetry.
//
// Luna's side is HookServer + ModBridge; docs/notch/MODS.md has the protocol.
//
// This file is the session's life and the order of the hooks. A hook that
// belongs to one concern is in that concern's module, beside what it calls;
// state.ts holds what the modules share.

import type { EngineInterface, Register } from 'claude-code'
import { buddyHooks } from './buddy'
import { commandHooks, offerCommand } from './commands'
import { FORWARDED, type HookEvent, forward, hookFields, stopFields, toolCallFields } from './events'
import { factHooks } from './facts'
import { paneHooks } from './pane'
import { SETTLES, permissionHooks, settledElsewhere } from './permission'
import { POLL_GAP_MS, poll } from './poll'
import { report, socketFiles } from './socket'
import { state, toolArgs } from './state'
import { greet, offerTools, toolHooks } from './tools'
import { publish, recall } from './view'

// Luna.app carries a mod of its own and a session may still run an older
// one. The manifest is the one place the version is written.
async function modVersion($: EngineInterface) {
  try {
    const { version } = JSON.parse(await $.fs.read($.plugin.root + '/.claude-plugin/plugin.json'))
    return typeof version === 'string' ? version : undefined
  } catch {
    return undefined
  }
}

export const register: Register = (on, options) => {
  // The plugin's options. A change in the config menu loads the module again
  // with the new ones.
  const chosen = options ?? {}
  state.machine = { url: String(chosen.machine_url ?? ''), token: String(chosen.machine_token ?? '') }
  state.factsOn = {
    pr_checks: chosen.fact_pr_checks !== false,
    other_session: chosen.fact_other_sessions !== false,
    focus: chosen.fact_focus === true,
  }

  on('session.start', async ($, e, next) => {
    // First, before anything publishes: after a reload the session still has
    // what this mod measured and which facts it sent.
    await recall($)
    state.socketPath = (await socketFiles($))[0] ?? null
    state.sessionId = await $.session.id()
    state.cwd = await $.session.cwd()
    state.sender = {
      term_program: (await $.env.get('TERM_PROGRAM')) ?? '',
      bundle_id: (await $.env.get('__CFBundleIdentifier')) ?? '',
      mod_version: await modVersion($),
    }
    await greet($, { hook_event_name: 'SessionStart', session_id: state.sessionId })
    if (!state.polling) {
      state.polling = true
      $.clock.after(POLL_GAP_MS, () => poll($))
    }

    // Each on its own: a name another plugin took must not cost the other.
    await offerTools($)
    await offerCommand($)
    publish($)
    return next(e)
  })

  on('turn.start', async ($, e, next) => {
    state.turnId = e.turnId
    return next(e)
  })

  on('turn.complete', async ($, e, next) => {
    if (!e.agentId) {
      state.turnId = null
      if (e.usage?.model) state.measured.model = e.usage.model
      publish($)
      report($, {
        hook_event_name: 'LunaTurn', session_id: state.sessionId,
        durationMs: e.durationMs, usage: { model: e.usage?.model },
      })
    }
    return next(e)
  })

  // Context fill, rate limits and cost, as the status line has them — pushed
  // after each turn, so Luna never has to estimate them from transcripts.
  on('session.measure', async ($, e, next) => {
    if (typeof e.context?.percent === 'number') state.measured.percent = e.context.percent
    if (typeof e.cost?.usd === 'number') state.measured.usd = e.cost.usd
    publish($)
    report($, {
      hook_event_name: 'LunaMeasure', session_id: state.sessionId,
      context: e.context, rateLimits: e.rateLimits, cost: e.cost,
    })
    return next(e)
  })

  toolHooks(on)
  commandHooks(on)
  factHooks(on)
  buddyHooks(on)
  paneHooks(on)

  on('classic.PreToolUse', async ($, e, next) => {
    forward($, e, toolCallFields)
    return next(e)
  })

  permissionHooks(on)

  // /clear and /resume start a new session without a new session.start.
  on('classic.SessionStart', async ($, e, next) => {
    if (e.session_id && e.session_id !== state.sessionId) {
      state.remembered = {}
      // Another conversation has not read the facts: they go again.
      state.factsSent = null
    }
    const fresh = e.session_id && e.session_id !== state.sessionId
    if (e.session_id) state.sessionId = e.session_id
    if (e.cwd) state.cwd = e.cwd
    if (fresh && toolArgs.size > 0) {
      // Another session: its own capability, and the old one speaks for nobody.
      state.capability = null
      await greet($, hookFields(e))
    } else {
      forward($, e)
    }
    return next(e)
  })

  on('classic.*', async ($, e, next) => {
    // Read by name: a tool call's envelope (PreToolUse) has no hook_event_name.
    const event: HookEvent = e
    if (SETTLES.has(event.hook_event_name)) settledElsewhere($, event)
    if (FORWARDED.has(event.hook_event_name)) forward($, event, event.hook_event_name === 'Stop' ? stopFields : hookFields)
    return next(e)
  })
}
