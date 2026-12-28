# Features/Approvals

How Claude Code and Codex reach Luna and how approvals are held and decided: HookServer and its parts, ModBridge, the mod and Codex-hook installers, Autopilot.

## Files

### Live/
- `ApprovalQueue.swift`
- `ClaudePluginInstaller.swift`
- `CodexHookInstaller.swift` — Settings → Mod's Codex in a terminal: the bridge copied, hooks.json as shown
- `EventRouter.swift`
- `HookServer.swift`
- `HookSocket.swift`
- `ModBridge.swift` — the mod's socket
- `ModFactsFeed.swift` — sends each terminal session its facts on the mod's poll: once after its hello, then when its set changes

### Logic/
- `ApprovalPreview.swift` — an approval's change in its card: the diff cut to eight lines, a command whole with its folder
- `Autopilot.swift` — a session's own answers within its scope: the verdict, the recommended pick, the log, the markers
- `CodexHooks.swift` — Luna's handlers in Codex's hooks.json, pure
- `ConfigEdit.swift` — another CLI's file changed only as shown: unchanged since, a dated backup
- `ModFacts.swift` — what Luna knows that a session may want with its next prompt, pure: the pull request's checks, another session in the repository, a focus session; statements, never instructions
- `ShellStatus.swift` — what `GET /v1/status` and `GET /v1/sessions` answer a `luna` shell command, pure: JSON, or lines with `?format=text`

### Settings/
- `ConfigEditSheet.swift` — another CLI's file, line by line, before the yes
- `ModSettingsPane.swift`

### Window/
- `AutopilotSheet.swift` — the composer's Autopilot chip: the switch, its three rules, the log

## Rules that belong here

Moved from the root CLAUDE.md, which keeps a pointer.

### The mod and hooks
- `luna` mod (`tools/plugins/luna`) = how Luna reaches Claude Code: HTTP over `~/Library/Application Support/Luna/luna.sock` (`ModBridge`). Fails open: Luna gone → `next(e)`. Returns `allow` only for a decision Luna sent from a click. One more place it talks to: the Luna machine on this Mac, with the plugin's setup token (RFC 0019), to read `repo_health` for `/luna doctor`, `/luna status` and the pane (`hooks/machine.ts`). Nothing else.
- Mod code = TypeScript modules in `tools/plugins/luna/hooks/`, no build step, Claude Code 2.1.352+ (`engines` in `plugin.json`): `register.ts` (the session's life, the order of the hooks), `state.ts` (what the modules share), `socket.ts`, `events.ts`, `tools.ts`, `permission.ts`, `poll.ts`, `commands.ts`, `machine.ts`, `record.ts`, `facts.ts`, `buddy.ts`, `view.ts` (every `$.state` read and write), `pane.tsx` (docs/notch/MODS.md §4 has the table). Beside them: `bin/luna` (the shell command) and `types/index.d.ts` (the `$.state` contract). Hook order = chain order, first registered outermost: keep `classic.*` last. `claude plugin validate --strict` is the type check.
- `luna.sock` is the user's alone: 0600 before it listens, another user's process closed unanswered (`UnixSocket.isUsers`). The session
  tools outside Luna (`OutsideTools`, `POST /v1/tools/{name}`; both flags, else 404) need the session's own capability, given as it starts
  to Claude Code's signed process alone and taken from it alone, in memory on both sides; they read and propose (four cards in all, said to be
  unverified), hold no ticket and keep no plan.
- Codex in a terminal (Labs `sessionTools`): Codex's own hooks run `tools/plugins/luna/codex/luna-codex-hook.js` (macOS's `osascript -l
  JavaScript`, nothing installed), which speaks the same HTTP on `luna.sock` as `agent: "codex-terminal"`: `/v1/event` with only what
  `processEvent` reads (`fields`: the mod's `EVERY_EVENT` and `READS`, a tool's input cut as the mod's `toolInput`), never PostToolUse
  (a tool's output never leaves Codex); `/v1/permission` whole, held at most 118 s, then Codex asks in its terminal. It fails open (Luna
  gone, slow or silent: no output, exit 0) and prints a decision only for allow or deny sent from a click (never `updatedPermissions`,
  on which Codex fails closed: Always is allow once there). With the flag off `HookServer` drops its events and answers its requests
  with no decision (`CodexHooks.heard`). Shipped like the mod's files: `bundle-claude-plugin.sh` and `project.yml`'s lists.
- Never block Claude Code. App doesn't answer → `next(e)`. Mod gives up on a held permission request at 118 s even if Luna is wedged; on the notify tool or `/luna` at 3 s. `$.http.fetch` ends at 30 s unless it is given `timeoutMs` (ten minutes at most): everything the mod awaits from Luna goes through `within()`, and a call held longer than 30 s (a permission, a proposal) also passes a `timeoutMs` past that wait.
- Shipping file added to or removed from `tools/plugins/luna` (hooks/, skills/, later bin/, types/) → change the build phase's `inputFiles`/`outputFiles` in `apple/project.yml`, else Settings installs a mod without it; `scripts/notch/bundle-claude-plugin.sh` copies those folders whole, and needs a line only for a file outside them (codex/). `scripts/release/plugin-bundle.test.mjs` (`make release-test`) fails when the lists, the files on disk and the script's copy differ. Bump `plugin.json`'s `version` on any change, else Settings won't offer the update.
- Mod forwards to `/v1/event` only fields `HookServer.processEvent` reads (`READS` and `toolInput` in `tools/plugins/luna/hooks/events.ts`). A tool's response and rest of its input never leave Claude Code. New field Luna reads → add it there + version bump, else it arrives empty. `PermissionRequest` still goes whole to `/v1/permission`.
- Held PermissionRequests (approvals, questions) queue across sessions in `HookServer`; never answer one to make room for another. Released by `Stop`, `StopFailure`, `UserPromptSubmit` or `SessionEnd` from the same session, or by the mod's `/v1/permission/cancel`: the terminal shows the same request while the notch does, and its answer does not end the hook, so the mod hears it (the same thread's `PostToolUse`/`PostToolUseFailure`/`PermissionDenied` for the same tool and input, or `next.signal` aborting) and says so with the request's `luna_request` id. Another tool event alone is no sign: parallel calls and subagents run while one waits. A card released without a click is put away, never left up empty.
- Quiet focus (`FocusRules.quiet`, Settings → Focus, off by default; `FocusSession`, `FocusGate`) changes only what the notch shows, never the queue: an approval or question that comes while it runs joins `HookServer`'s queue as always (`pendingApproval` / `pendingQuestion` set, the session's pill in its state), but the notch does not open, sound or change view for it (`showNextApproval` / `showNextQuestion` ask `FocusSession.holdsRequests`); it is counted ("3 held": the bubble's note, the header's "quiet · 3 held", the tab's HELD UNTIL YOUR BREAK) and the closed rung skips what needs you (`CompactRung.Inputs.quietFocus`). A request already waiting as a quiet focus begins is held the same way. What it held is shown (`HookServer.surfaceHeld`) once, and only what it held: when the focus is stopped, when quiet is switched off (the tab's toggle or Settings → Focus, `FocusSession.rulesChanged`), or once it has waited `blockedMinutes` (an agent blocked, a one-shot timer only while one is held); a focus that held nothing shows nothing as it ends. A focus run to its end, or Done early, opens its recap instead (`FocusGate.recapOpens`: not over a request already up from before), and the recap's "See the N held" (what still waits) opens the Inbox, whose Inbox zero comes back to the recap while its break waits; a focus begun over a quiet one (the stopwatch, Focus on another task) keeps what it held, its minutes still running. Nothing held is answered, dropped or reordered by it, and everything above still holds: a terminal's request is still released by its session's events and still left to its terminal when the mod stops waiting (`heldReplyTimeout`), so quiet focus never blocks Claude Code; a stream request waits, as it always may, and its run's agent gets through at ten minutes. A meeting `meetingMinutes` away opens the notch on Today.
- A `Stop` with `background_tasks` (a count the mod forwards) is a pause: background work wakes the session again, so no Finished card and no "finished". A turn's Finished or Error card is put away when its session works again; Finished rests to idle only if nothing started since (`HookServer.restsAfterFinished`).
- Settings-hook relay `luna-hook` is retired. Connection opening with `{` = old one still in someone's settings.json: answer at once with no decision, never hold it. Luna only ever removes those hooks (Settings → Mod, after showing the lines that change and the user's yes, with a dated backup), cut out as text (`HookServer.legacyHookRemoval`, `JSONSpans`) so the file keeps its key order and slashes, and never written if it changed since it was shown; `HookServer.isOwnHookCommand` decides which entries are ours. Tests must pass `scripts:` explicitly to `removeLegacyHooks` — default deletes the real script.
- App Store socket lives at the container root: `sun_path` holds 104 bytes, container's Application Support path doesn't fit. `HookServer.fitsSocketPath` refuses a path that would be truncated.
- Buddy's proactive GitHub messages go through `GitHubActivity.say`: never during a Pomodoro focus session, over a pending approval or question, or while the island shows another view — held and said later. Each line a focus holds is counted by `FocusSession.heldMessage` (an id, its source and priority, never its words).
