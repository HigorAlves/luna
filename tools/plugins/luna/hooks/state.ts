// What the mod keeps in memory of its session, in one place: every module
// reads it here, and each value names the module that writes it. A reload of
// the mod starts it over with the modules. What a reload must not lose is in
// the session too (view.ts): `measured`, and `factsSent`.

// The board ticket a session was started for, and the run's token.
export type Ticket = { id: string; token: string }

// One fact Luna sends for the prompt: which one, and its words.
export type Fact = { id: string; text: string }

// A permission request the notch holds: the call it is for, as `same` spells
// its input, and `settle`, which gives it back to Claude Code.
export type Held = { tool: string; input: string; agent: string | null; settle: () => void }

export const state = {
  // The link to Luna. Written as the session starts (register.ts) and by the
  // poll (poll.ts).
  socketPath: null as string | null,
  polling: false,
  // A poll failed: Luna may be gone, or back as the other build.
  lost: false,

  // The session. Written as it starts, and again by /clear and /resume
  // (register.ts).
  sessionId: null as string | null,
  cwd: '',
  // What every post says of its sender: the terminal the session runs in, and
  // which mod this is.
  sender: {} as { term_program?: string; bundle_id?: string; mod_version?: string },
  // The main loop's turn, for the notch's Stop (register.ts).
  turnId: null as string | null,
  // What a Luna that restarted has forgotten of this session; the hello says
  // it. Written by each forwarded event (events.ts), emptied for another
  // session (register.ts).
  remembered: {} as Record<string, unknown>,

  // The session tools' capability, as Luna gave it (tools.ts); another session
  // has its own (register.ts).
  capability: null as string | null,
  // Written as the session starts (tools.ts).
  ticket: null as Ticket | null,

  // How many permission requests this mod has held: each one's id ends in its
  // number (permission.ts).
  requests: 0,

  // What Luna said of itself as it answered a start or a hello (tools.ts): its
  // buddy's name, and the version of the mod it carries. Null: no Luna has
  // answered, or an older one that says neither.
  luna: null as { buddy: string | null; bundledMod: string | null } | null,

  // The Luna machine on this Mac, from the plugin's options (register.ts).
  // No token: the plugin is not connected to one.
  machine: { url: '', token: '' },

  // What Claude Code measured last of the session, for /luna status and the
  // pane (register.ts).
  measured: { model: null as string | null, percent: null as number | null, usd: null as number | null },

  // The facts Luna sent last, which of them the plugin's options switch on
  // (register.ts), and the facts that a prompt carried last, as one text
  // (facts.ts). Null: no prompt carried any, or another conversation began.
  facts: [] as Fact[],
  factsOn: {} as Record<string, boolean>,
  factsSent: null as string | null,

  // How many tips the spinner has asked for (buddy.ts).
  tips: 0,
}

// Each registered tool's argument names: nothing else of the call goes to Luna.
export const toolArgs = new Map<string, string[]>()

// Permission requests held for the notch, by the id Luna knows each by. The
// terminal shows the same request at the same time, and its answer does not
// end the hook: a Yes is heard as the call running (its PostToolUse), a No as
// the call failing or the dispatch aborting. Each tells Luna to let go.
export const held = new Map<string, Held>()
