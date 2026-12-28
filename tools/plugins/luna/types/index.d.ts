// The values the luna mod keeps in the session (`$.state`). The pane that
// /luna opens is drawn from them, so it survives a reload of the mod, and the
// mod reads back from them what a reload must not lose.

// Where the session stands with Luna, as the pane says it.
export type LunaView = {
  // Whether a Luna answers on its socket, and the name of its buddy.
  isLinked: boolean
  buddy: string | null
  // As Claude Code measured them last. `usd` is an estimate, not the bill.
  model: string | null
  percent: number | null
  usd: number | null
  // The facts that go with the next prompt: the ones whose switch is on.
  facts: string[]
  // The Luna machine's line, and the repository's. No machine: no repository line.
  machine: string
  repository: string
  // What the last button did.
  note: string
}

// One line of /luna doctor: what was checked, how it stands, and for a row
// that failed, its fix. `off` is a part the user does not have: no fault.
export type LunaCheck = { name: string; mark: 'ok' | 'fail' | 'off'; text: string }

declare module 'claude-code' {
  interface PluginState {
    luna: {
      view: Shaped<LunaView>
      checks: Shaped<LunaCheck[]>
      // The facts that a prompt carried last, as one text; empty for none.
      // After a reload of the mod, the same facts do not go again.
      sent: Shaped<string>
    }
  }
}
