// The values the pane is drawn from, kept in the session (`$.state`): they
// outlive a reload of the mod, and a write draws the pane again. The modules
// keep what they work with in state.ts. This module writes the pane's copy,
// and reads back from the session what a reload must not lose.

import { atom, read, update } from 'claude-code'
import type { EngineInterface } from 'claude-code'
import type { LunaCheck, LunaView } from '../types'
import { factsInForce } from './facts'
import { linked } from './socket'
import { state } from './state'

// The pane's id: /luna opens it, and its drawing answers to it.
export const PANE = 'luna'

const NOTHING: LunaView = {
  isLinked: false, buddy: null, model: null, percent: null, usd: null, facts: [], machine: '', repository: '', note: '',
}
const NO_CHECKS: LunaCheck[] = []

// Change a tag when the fields of its value change: a value that an older mod
// stored under another tag reads as none. Claude Code lists the values a
// module reads and writes from the file that names them, so every read and
// write of these is in this file.
const VIEW = atom({ plugin: 'luna', key: 'view' } as const, NOTHING, { shape: 'view-1' })
const CHECKS = atom({ plugin: 'luna', key: 'checks' } as const, NO_CHECKS, { shape: 'checks-1' })
// The facts that a prompt carried last (`state.factsSent`), empty for none.
// No pane draws it. It is here for the mod after a reload: Luna sends that
// mod the same set again, and Claude has read it.
const SENT = atom({ plugin: 'luna', key: 'sent' } as const, '', { shape: 'sent-1' })

// What the pane draws. Read while it draws, each makes the pane follow its value.
export function viewNow($: EngineInterface) {
  return read($, VIEW)
}

export function checksNow($: EngineInterface) {
  return read($, CHECKS)
}

// The rows of the doctor's last run, for the pane.
export function keepChecks($: EngineInterface, checks: LunaCheck[]) {
  return update($, CHECKS, () => checks)
}

// What `publish` wrote last, so that it writes only a change.
let published = ''
// The mark the session keeps, as far as this module knows. Null: a write of
// it failed, so the next `publish` writes it again.
let keptSent: string | null = ''

// A reload starts the modules over, and the session keeps these values. What
// Claude Code measured and which facts a prompt carried come back from there.
// Called as the session starts, before the first `publish`: that one would
// write a mod that knows nothing over them. A new session keeps nothing, and
// this changes nothing.
export async function recall($: EngineInterface) {
  try {
    const { model, percent, usd } = await read($, VIEW)
    // Only what the mod has not measured since: the session's copy is older.
    if (state.measured.model === null && typeof model === 'string') state.measured.model = model
    if (state.measured.percent === null && typeof percent === 'number') state.measured.percent = percent
    if (state.measured.usd === null && typeof usd === 'number') state.measured.usd = usd
    const sent = await read($, SENT)
    if (typeof sent !== 'string') return
    keptSent = sent
    if (state.factsSent === null && sent !== '') state.factsSent = sent
  } catch {
    // Nothing read back: the mod starts as in a new session.
  }
}

// Writes some fields of the view. A write that fails costs a stale pane, and
// the next `publish` writes again.
export function change($: EngineInterface, part: Partial<LunaView>) {
  return update($, VIEW, (view) => ({ ...view, ...part })).then(() => {}, () => { published = '' })
}

// What the mod knows of the session. Called often, it writes only when
// something differs from what the session has.
export function publish($: EngineInterface) {
  try {
    const known = {
      isLinked: linked(),
      buddy: state.luna?.buddy ?? null,
      ...state.measured,
      facts: factsInForce().map((fact) => fact.text),
    }
    const text = JSON.stringify(known)
    if (text !== published) {
      published = text
      void change($, known)
    }
    const sent = state.factsSent ?? ''
    if (sent !== keptSent) {
      keptSent = sent
      void update($, SENT, () => sent).then(() => {}, () => { keptSent = null })
    }
  } catch {
    // The pane is a view: nothing else waits on it.
  }
}
