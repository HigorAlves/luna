// The buddy in the terminal: the spinner's tip names it, now and then.

import type { On } from 'claude-code'
import { linked } from './socket'
import { state } from './state'

// The buddy's tip takes one turn in this many, or in more when Claude Code
// has more tips of its own: it is one tip among them, never every tip.
const TIP_EVERY = 6

export function buddyHooks(on: On) {
  on('ui.tip', ($, e, next) => {
    const buddy = state.luna?.buddy
    if (!buddy || !linked()) return next(e)
    state.tips += 1
    if (state.tips % Math.max(TIP_EVERY, e.candidates.length + 1) !== 0) return next(e)
    return { id: 'luna-buddy', label: 'Luna', text: `${buddy} watches this session from the notch. Type /luna to see what it sees.` }
  }).catch(($, e, next) => next(e))
}
