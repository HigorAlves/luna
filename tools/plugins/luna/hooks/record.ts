// The record in the terminal: one dim line each time the notch acts on the
// session. The person who comes back to the terminal reads there what was
// done from the notch. The model does not read these lines.

import type { EngineInterface } from 'claude-code'

export function record($: EngineInterface, text: string) {
  try {
    $.ui.log(text)
  } catch {
    // A line the terminal did not take undoes nothing the notch asked.
  }
}
