# Luna and Claude Code mods

Mods (Claude Code v2.1.287+): plugins whose JavaScript runs *inside* Claude Code.
- Claude Code calls a mod's handlers on events: tool call, submitted prompt, turn end, settings-hook event. A handler observes, rewrites or answers the event.
- Mods API acts on the session: submit a prompt, put a draft in the prompt box, abort a turn, compact, read live usage.

This doc: hooks vs mods, what the spike against Claude Code 2.1.287 proved, the bridge, the roadmap.

Re-read before changing anything here:
- https://code.claude.com/docs/en/plugins/mods/overview, `…/mods/events`, `…/mods/api`, `…/mods/reference`
- Type declarations: https://github.com/anthropics/claude-code/blob/main/mods/types/claude-code.d.ts

---

## 1. Before: settings hooks and `luna-hook`

```
claude ─ settings "command" hook ─► luna-hook (Python, one process per event)
                                     └─ one JSON line ─► luna.sock ─► HookServer
                                     ◄─ decision line (PermissionRequest only)
```

Luna was a **listener with one reply channel**: every event fire-and-forget, 0.3 s timeout. Only thing back into a session: the answer to a held `PermissionRequest` — allow, always, deny, or an `AskUserQuestion` answer via `updatedInput`.

Gaps:
- **Chat from the notch** → Anthropic API (`ClaudeService`), not the session the user watches.
- **Dropped files** → Luna's inbox; never reach a session.
- **Tokens, context, rate limits** → scan of `~/.claude/projects/**/*.jsonl` every 120 s; rate limit = text "rate limit" matched in a `Notification`.
- **Liveness**: session killed without `SessionEnd` lingers until the 30-minute stale sweep.
- **Cost per event**: a Python interpreter per event.

## 2. Hooks vs mods, capability by capability

| Capability | Settings hooks + `luna-hook` (retired) | With the `luna` mod |
|---|---|---|
| Transport | One Python process per event, 0.3 s fire-and-forget | In-process `$.http.fetch` over `luna.sock` (`socketPath`), not awaited |
| Send a prompt from the notch | ✗ | `$.prompt.submit({ text, asUser: true })`, queued until the session is idle |
| Draft into the prompt box | ✗ | `$.prompt.fill` |
| Stop / compact from the notch | ✗ | `$.turn.abort`, `$.session.compact` |
| Approve / deny | Held `PermissionRequest` fd | `classic.PermissionRequest` handler returns `{ decision }`, same shape `luna-hook` printed |
| AskUserQuestion | First question only, via the held fd | Same reply path; full `tool_input` available |
| Dropped file → session | ✗ | *Send to Claude Code*: file rides with the next message |
| Tokens, context %, rate limits, cost | 120 s JSONL scan, text matching | `session.measure` pushes `context`, `rateLimits`, `cost` after each turn |
| Final answer, duration, usage | Parsed from the transcript | `turn.complete` carries `answer`, `durationMs`, `usage` |
| Liveness | 30-minute sweep | Command long-poll = heartbeat |
| Claude can reach the notch | ✗ | `$.tool.register` → `mcp__luna__notify` |
| User commands inside Claude Code | ✗ | `$.command.register` → `/luna …`; `immediate: true` runs mid-turn. `/luna status`, `/luna doctor`, and bare `/luna` opens a pane (`$.ui.open`) |
| A record of what the notch did | ✗ | `$.ui.log`: one dim line in the terminal for each act |
| Facts with the user's prompt | ✗ | `prompt.submit`'s `context`: the set Luna sent, once |
| The buddy in the terminal | ✗ | `ui.tip`: its name in the spinner's tip, now and then |
| A shell command | ✗ | `bin/luna`, on the Bash tool's `PATH`: `curl --unix-socket` to the same socket |
| The Luna machine | ✗ | The plugin's MCP server `machine` (setup tools only); `/luna doctor` reads `repo_health` with `$.http.fetch` |
| Older Claude Code (< 2.1.352) | ✓ | ✗ — the mod requires 2.1.352 (§4) |

A mod **cannot** restyle or answer Claude Code's own permission dialog. It answers the `PermissionRequest` hook before the dialog would appear, as `luna-hook` did.

## 3. Spike results (Claude Code 2.1.287, 2026-10-02)

Throwaway mod, loaded with `--plugin-dir`, against a Python HTTP-over-Unix-socket listener. All observed, not assumed:

1. **`$.http.fetch(url, { socketPath })` = plain HTTP/1.1 over a Unix socket.** Sends `Host: luna` for `http://luna/...`, `Content-Length`, `Connection: keep-alive`. Server answering `Connection: close` and closing: fine. User agent `Bun/1.4.3`. Round trip 1–5 ms.
2. **`classic.*` fires for settings-hook events with no settings hook configured**, same stdin JSON as a command hook, `hook_event_name` included. Two exceptions:
   - `classic.PreToolUse` carries the tool-call envelope (`tool`, `tool_use_id`, arguments as top-level fields), **no `session_id`, no `hook_event_name`**. Mod rebuilds the `PreToolUse` shape itself.
   - `classic.SessionStart` fires before hooks modules load; mod never sees it. Mod announces the session from its own `session.start`.
3. **`MessageDisplay` fires per streamed chunk**, plus `PostToolBatch`. Noise for Luna → mod forwards only events `HookServer` handles.
4. **`{ decision: { behavior: 'allow' } }` and `{ decision: { behavior: 'deny', message } }` from `classic.PermissionRequest` both work.** Claude Code shows "Allowed by PermissionRequest hook" / "Denied by PermissionRequest hook"; Claude reads the deny message. #19298 concern does not apply.
5. **A mod answering without `next()` skips every settings hook beneath it** (debug log: "nothing beneath it ran for this dispatch"). Mod has a decision → `luna-hook`'s `PermissionRequest` never runs, no duplicate prompt. Mod returns `next(e)` → `luna-hook` and the terminal dialog proceed as before.
6. **`$.prompt.submit({ text, asUser: true })` from a background timer starts a turn** when idle; transcript marks it "Prompt from the luna plugin". **`$.prompt.fill` puts a draft in the prompt box.**
7. **28 s long-poll through `$.http.fetch` completes normally.** No fetch timeout in the way.
8. **`session.measure`** delivers `{ context: { tokens, window, percent }, rateLimits: [{ kind, percentUsed, resetsAt }], cost: { usd }, changed }` after each turn. **`turn.complete`** delivers `durationMs`, `usage` (with `model`), `answer`.
9. **Ctrl-C twice → `SessionEnd` with `reason: prompt_input_exit`.**

### What the declarations settle (Claude Code 2.1.289, 2026-10-04)
Source: the types Claude Code writes beside a loaded mod (`.claude-plugin/types/claude-code/index.d.ts`), plus a throwaway mod whose `session.start` ran in a config folder with no sign-in.

1. **Approval answer is typed.** `classic.PermissionRequest` returns `decision`: `{ behavior: 'allow', updatedInput?, updatedPermissions? }` or `{ behavior: 'deny', message?, interrupt? }` — the shapes `ModBridge` sends. `tool.check` returns only `{ decision, reason }`: cannot carry *Always* or an answer → hold stays on `classic.PermissionRequest`. `interrupt: true` ends the turn with the denial.
2. **Per-session permission mode changes only with an approval.** `updatedPermissions` takes `{ type: 'setMode', mode, destination: 'session' }`. `$.config.set({ key: 'permissionMode' })` writes `permissions.defaultMode` to `settings.json` (every session's default) and refuses `bypassPermissions`.
3. **`/model` via `$.command.run` changes the model "for this session only".** `$.config.set({ key: 'model' })` saves a default instead.
4. **`$.http.fetch` takes no timeout, no signal** (`HttpInit` = `method`, `headers`, `body`, `auth`, `socketPath`). Every wait on Luna needs its own clock: `within()` in the mod.
5. **Subagent runs raise no `turn.start`** → the turn id the mod keeps for *Stop* is always the main loop's.
6. **`$.session.repo()` gives root and remote, not branch.**
7. **`claude plugin test` and `validate` need no sign-in**; `session.start` runs before the sign-in check. Mod tests run in CI.

### What a TypeScript mod settles (Claude Code 2.1.352 and 2.1.358, 2026-12-28)
Observed while the mod became TypeScript modules, with no change to what it does.

1. **A mod's modules load as TypeScript, with no build step.** A module imports another file of the plugin with a static `import` and no suffix (`from './state'`). `claude plugin test` starts every module over for each test.
2. **`claude plugin validate` is the type check.** For a TypeScript mod it checks the modules and the `*.test.ts` files against its own build's declarations, with no compiler installed and no file laid. A type error is a warning, so `--strict` fails on it. A JavaScript mod is not checked: `tests/luna.test.ts` was never typed, and it opts out (`// @ts-nocheck`) until its inputs are.
3. **No `claude plugin` command lays the declarations.** An interactive session that loads the folder (`--plugin-dir`) writes them to `.claude-plugin/types/`, with a `tsconfig.json` and a `.gitignore`. `validate` and `test` write nothing, and a session in a config folder with no sign-in stops before it loads a mod. Anthropic publishes the API's declarations by tag (`mods/types/claude-code.d.ts` at `v2.1.352`), without the built-in tools; the modules type-check against that file too.
4. **`validate` reads `.claude-plugin/types/` when it is there**, with the MCP tools it lists (`claude-code-mcp/`, which the file says Claude Code writes at a save of the mod). Once that list has an entry, a matcher on a tool it does not have is a type error: the ticket tools in a session with no ticket (checked with a list written by hand). Deleting the folder clears it.
5. **The manifest's `engines` is `{ "claude-code": ">=2.1.352" }`.** `validate --strict` fails on another form.
6. **`HttpInit` has `timeoutMs` now, and a fetch without it ends at 30 s** (ten minutes at most). This is from the declarations, not observed in a session. The mod still waits through `within()`: the same clock, the same texts. A call that waits 30 s or more also passes `timeoutMs`, its wait and 5 s, so that Claude Code does not end the request first: the held permission (123 s), a proposal (315 s), a session tool's read (35 s). The poll has no clock of its own: Luna answers it within 1 s.

### What the terminal items settle (Claude Code 2.1.352, 2026-12-28)
Observed with `claude plugin validate`, `claude plugin test` and `claude mcp list`, with no session.

1. **Claude Code reads a module's source before it loads it.** `$` goes only to a function that the file declares at its top, or imports from the plugin: a function handed in as an argument fails the load. A `$.state` value is read and written (`read`, `update`) through an atom that is a `const` of the same file: an imported atom fails the load. So `view.ts` holds every read and write of the pane's values.
2. **A pane is a `.tsx` module**, imported with no suffix like the others. The manifest's `types` names the `.d.ts` that declares the `$.state` values, and `validate` lists them.
3. **A plugin's options reach its MCP server's `url` and `headers`.** `claude --plugin-dir <folder> --settings '{"pluginConfigs":…}' mcp list` sent `Authorization: Bearer <value>` for an option marked `sensitive`, and the `default` of an unset option in the `url`. The value came from the settings of that one run. The credential store, where `claude plugin configure` saves a sensitive option, was not tried.
4. **An unset token goes as `Authorization: Bearer`.** `claude mcp list` then says `✘ Failed to connect`: "Server rejected the configured Authorization header (HTTP 401)" when a machine answers, `ECONNREFUSED` when none does. What a session shows as it starts was not observed.
5. **`test(name, { options }, body)` gives the module its options**, a sensitive one too. The declarations say that a session does the same (`PluginOptions`: the sensitive ones come from secure storage). That was not observed in a session.

### Found on the way: the App Store socket path was too long
- macOS caps `sun_path` at 104 bytes.
- Old App Store socket: `~/Library/Containers/dev.higoralves.LunaAppStore/Data/Library/Application Support/Luna/luna.sock` — 112 bytes for `/Users/higoralves`. Python's `connect` refused it → `luna-hook` failed open silently; `HookServer` bound a truncated path.
- Now: container root, `~/Library/Containers/dev.higoralves.LunaAppStore/Data/luna.sock` (under 104 bytes for any account name). `HookServer` refuses a path that does not fit. App Store users connect through the mod, which knows the new path.

## 4. The bridge

**`luna-hook` retired** (decided 2026-10-02): the mod is Luna's only way into Claude Code → Claude Code 2.1.287 required then, 2.1.352 from mod 1.0.0 (`engines` in its `plugin.json`). An old relay that still connects gets an immediate answer with no decision (terminal takes over); Settings → Mod offers to remove it from `settings.json`.

### Wire protocol: HTTP/1.1 on the existing `luna.sock`
`HookServer.handleClient` sniffs the first byte: `{` = retired `luna-hook` JSON line, answered `{}` at once; anything else = HTTP request (`HTTPMessage`, routed by `ModBridge`).

| Endpoint | Request | Reply |
|---|---|---|
| `POST /v1/event` | Hook event in the settings hooks' stdin shape, cut to the fields Luna reads (below), or one of the mod's own | `200 {}` at once; a `SessionStart` and a `LunaHello` get the hello answer (below) |
| `POST /v1/permission` | `PermissionRequest` JSON, whole, plus the mod's `luna_request` id. Held until the user clicks, up to 115 s | `{ "decision": {...} }`, or `{}` = no decision, terminal takes over |
| `POST /v1/permission/cancel` | `{ "luna_request": id }`: the terminal answered that request first | `{}` at once; the card goes, its held connection gets no decision |
| `GET /v1/sessions/{id}/commands` | Long-poll, answered within 1 s (Claude Code holds the next queued prompt behind an in-flight poll, so the hold stays short) | `[{ "id", "kind": "submit" \| "fill" \| "abort" \| "compact" \| "facts", "text"?, "facts"? }]`; `[]` on timeout |
| `GET /v1/tasks/{id}` | `x-luna-token` header | The board ticket a run was started for (`docs/notch/HARNESS.md`); 403 for a token Luna didn't give, 404 for another ticket |
| `POST /v1/tasks/{id}/comment` · `/status` · `/check` | `{body}` · `{state, reason?, phase?}` · `{index, done?}` with `x-luna-token` | A harness's report on its own ticket: `200 {}`. Never an approval, an answer, a start or a move |
| `POST /v1/tools/{name}` | The tool's arguments, with `x-luna-session` and `x-luna-capability` (Labs: Session tools; 404 while off) | `{ "text", "isError" }`; a proposal is held for your click, five minutes at most; 403 for another session's capability, 404 for a tool a session outside Luna doesn't have |
| `GET /v1/status` | Nothing; `?format=text` for lines | `{ "app", "bundledMod", "sessions", "waiting", "focus" }`: Luna's version, the mod it carries (`null` for none), how many sessions, how many approvals and questions wait for you, whether a focus session runs. As text: `Luna: 0.9.0`, `Bundled mod: 1.0.0`, `Sessions: 3`, `Waiting for you: 1`, `Focus: on`, one a line |
| `GET /v1/sessions` | Nothing; `?format=text` for lines | `{ "sessions": [{ "id", "name", "state", "folder", "model", "contextPercent", "costUsd" }] }`: the Sessions tab's rows, `null` for what Luna does not know. As text: one line a session, the same fields between tabs, `-` for none, `42%`, `$1.42` |

The two `GET` routes are for the `luna` shell command (`ShellStatus`). They read. No route approves, answers, sends or stops.

The socket is the user's alone: its file is 0600 before it listens, and a connection from another user's process is closed unanswered (`getpeereid`). 

Mod-only events on `/v1/event`:

| `hook_event_name` | From | Carries | Luna does |
|---|---|---|---|
| `LunaMeasure` | `session.measure` | `context` (`tokens`, `window`, `percent`), `rateLimits[]` (`kind`, `percentUsed`, `resetsAt`), `cost.usd` | Context meter, session cost; account rate-limit windows; `.ratelimit` at 100 % |
| `LunaTurn` | `turn.complete` (main agent) | `durationMs`, `usage.model` | Model chip, last turn's duration |
| `LunaNotify` | `mcp__luna__notify` tool; `luna notify` in a shell | `message` | "Claude Code says" alert with Claude's message. With no `session_id` (the shell): the buddy says the message as a line of its own, and no session's row is made |
| `LunaAction` | `/luna focus \| stop \| show`; `luna focus \| show` in a shell | `action` | Starts/stops a Pomodoro, or opens the session. With no `session_id`: `show` opens the island on Home |
| `LunaHello` | the poll, looking for Luna | `transcript_path`, `permission_mode`, as last seen | Restores the session in the notch with what a restarted Luna forgot, nothing else: no sound, no opening; a question on screen stays |

Ticket tools (0.4.0): in a session Luna started for a board ticket (`LUNA_TASK` and `LUNA_TASK_TOKEN` set) the mod registers `task_read`, `task_comment`, `task_status` and `task_check`, each a request to the routes above through `within()`, failing open with "the ticket was not updated".

Session tools (0.6.0): while both flags are on, Luna answers `SessionStart` and `LunaHello` with `{ "tools": { "capability", "list" } }` (`OutsideTools`), and the mod registers the listed tools it knows by name: the reads of docs/notch/HARNESS.md §2a but `plan_read`, `ticket_propose`, `jira_propose`, `github_propose`, `proposal_status`. A session outside Luna holds no ticket and keeps no plan here. The capability is 32 random bytes, in memory on both sides, sent on `/v1/tools` alone; Luna gives one only to Claude Code's own process, as Anthropic signs it (its audit token; another install has none), takes a call only from the process it gave it to, never from a session Luna runs or from Codex, and it ends with that process, its own `SessionEnd`, or the flags. Four cards from outside are open at once in all, each said to be unverified, its folder read from the process. `/clear` starts another session with its own. The start waits a second at most for the answer; a read gives up after 30 s and a proposal after 310 s, and Luna gone is said and the session carries on. Its cards are in its row's thread in Luna's window. Codex in a terminal has none of these yet: its hooks are one process an event, and the shim that would carry them isn't built.

The hello answer (1.0.0): Luna answers `SessionStart` and `LunaHello` with `{ "luna": { "buddy": "Luna", "bundledMod": "1.0.0" } }`, with or without the flags, beside `tools` when that is there. `buddy` is the name of the buddy you picked. `bundledMod` is the version of the mod this Luna carries, left out by a build that carries none. Codex's bridge gets `{}`, as before.

Facts (1.0.0): the poll's `facts` command is `{ "id", "kind": "facts", "facts": [{ "id": "pr_checks" | "other_session" | "focus", "text" }] }`. The list is the session's whole set now, and an empty list clears it. Luna sends it once after a session's hello, and again when that session's set changes (`ModFacts`, `ModFactsFeed`). Each `text` is one sentence that says what is so: the checks of the pull request of the session's branch, another session open in the same repository, a focus session that runs. None is an instruction. Luna reads nothing new for them, and sends them only to a session whose mod said hello.

#### What a hook event carries
A `PostToolUse` holds the tool's whole input and response (file contents, command output, megabytes at times); Luna reads none of it. So the mod sends, per event on `/v1/event`, only the fields `HookServer.processEvent` reads; the rest never leaves Claude Code.

Every event: `hook_event_name`, `session_id`, `cwd`, `transcript_path`, `permission_mode` (when Claude Code sent them), the terminal (`term_program`, `bundle_id`), and from 0.3.0 the mod's version (`mod_version`, from its manifest), kept on the session. Plus:

| Event | Also carries | Luna shows |
|---|---|---|
| `UserPromptSubmit` | `prompt`, first 2,000 characters | 60 characters, as a step and in the long-turn scene |
| `PreToolUse` | `tool_name`; of `tool_input`: `command`, `query` (first 2,000 characters), `path`, `file_path` (last 2,000) | The step: "Run · npm test", "Read · App.swift" |
| `PreToolUse` of `AskUserQuestion` | `tool_name`; of `tool_input.questions[]`: `question`, `header`, `multiSelect`, `options[].label` | The question, until the held request makes it answerable |
| `Notification` | `message`, whole | A rate limit; a message ending in `?`, as a step |
| `Stop` | `last_assistant_message` (or `message`), first 2,000 characters | First line, 80 characters |
| `PreCompact` | `trigger` | "Compacting context (manual)" |
| `SessionStart`, `PostToolUse`, `PostToolUseFailure`, `StopFailure`, `SessionEnd`, `SubagentStart`, `SubagentStop` | nothing more | The session's state |

- The list = `READS` and `toolInput` in `tools/plugins/luna/hooks/events.ts`. **A field Luna starts reading must be added there, with a mod version bump, or it never arrives** — the notch shows a blank.
- Strings only: Luna reads each as one. A cut never lands inside a surrogate pair — half of one is JSON `JSONSerialization` refuses, losing the whole event.
- `/v1/permission` is not cut: approval shows the request's content, *Always* returns its `permission_suggestions`, a question's answer returns as its whole `tool_input`.
- Session that polled then went quiet 60 s → removed (poll = heartbeat). Session whose poll never got through → 30-minute sweep.
- Held requests queue by arrival, across sessions: head on screen, rest wait (not bounced to their terminals). Released only by `Stop`, `StopFailure`, `UserPromptSubmit` or `SessionEnd` from the same session — a held hook blocks the session's main loop, so its other tool events are subagents'.

### The mod
Lives in `tools/plugins/luna/`. From 1.0.0 it is TypeScript, loaded as it is (no build step): `hooks/register.ts` and the modules it imports. Beside them: `types/index.d.ts` (the `$.state` values, named in the manifest as `types`) and `bin/luna` (the shell command).

| Module | Owns |
|---|---|
| `register.ts` | The session's life (`session.start`, the turn, `session.measure`, `classic.SessionStart`, `classic.*`) and the order of every hook |
| `state.ts` | What the modules share, in memory: the socket, the session, the capability, the ticket, the held requests, what Luna said of itself, the machine's address and token, the last measure, the facts |
| `socket.ts` | Luna's socket: where it is, `post`, `report`, `deliver`, the clock on every wait (`within`, `answers`), and how long a held fetch may take (`fetchLimit`) |
| `events.ts` | What Luna hears of a hook event: `FORWARDED`, `READS`, `hookFields`, `toolInput`, `forward` |
| `tools.ts` | `notify`, the ticket tools, the session tools, and Luna's answer to a start or a hello (`greet`, `takeAnswer`: the tools, and `luna.buddy` and `luna.bundledMod`) |
| `permission.ts` | The held `PermissionRequest`, and how the mod hears that the terminal answered first |
| `poll.ts` | The command poll (`submit`, `fill`, `abort`, `compact`, `facts`) and finding Luna again (`findLuna`) |
| `commands.ts` | `/luna`: the actions, `/luna status`, `/luna doctor` and its rows, and the opening of the pane |
| `machine.ts` | The Luna machine: one `repo_health` call on its MCP endpoint, on its own clock, only to an address the token may go to, with the token and the control characters out of every text |
| `record.ts` | The record in the terminal: `record`, one `$.ui.log` line |
| `facts.ts` | Facts with the prompt: the set Luna sent (`takeFacts`), the switches, the `prompt.submit` hook |
| `buddy.ts` | The spinner's tip that names the buddy (`ui.tip`) |
| `view.ts` | The mod's values in `$.state` (`luna.view`, `luna.checks`, `luna.sent`): every read and write of them, and the read-back after a reload (`recall`) |
| `pane.tsx` | The pane's drawing (`ui.render` on `Pane`, id `luna`) and its three buttons |

A hook that belongs to one module is registered in it; `register.ts` calls the modules in order, because the order of the hooks is the order of the chain.

Three ways in:
- **Settings → Claude Code → Mod → Install Mod.** Luna.app carries the plugin as a marketplace (`scripts/notch/bundle-claude-plugin.sh`); the pane copies it to `~/Library/Application Support/Luna/ClaudePlugin`, runs `claude plugin marketplace add` + `claude plugin install luna@luna` (`ClaudePluginInstaller`). Update and uninstall: same way.
- **App Store build**: cannot start another program → pane shows those two commands to paste, pointing at the app bundle.
- **From GitHub**: `claude plugin marketplace add HigorAlves/luna`, then `claude plugin install luna@luna`. The repo's marketplace and the app's bundled one are both named `luna`: remove the other first (`claude plugin marketplace remove luna`).

What it does:
- Forwards only events `HookServer` handles, and only the fields Luna reads (above). Rebuilds `PreToolUse`; announces `SessionStart` itself.
- `classic.PermissionRequest` awaits `/v1/permission`. Decision → returned as is. `{}`, error or missing socket → `next(e)`. **Never** allows anything Luna did not send from a click.
- The terminal shows the same request at the same time (verified 2.1.308, 2026-10-30), and its answer does not end the hook: a Yes is heard as the same thread's `PostToolUse` for the same tool and input; a No interrupts and aborts `next.signal`; a refusal with feedback is `PostToolUseFailure` or `PermissionDenied`. Each sends `/v1/permission/cancel` and returns `next(e)`.
- `Stop` carries `background_tasks` as a count when background work (agents, shells) still runs: a pause, which Luna does not show as finished.
- Pushes `LunaMeasure`, `LunaTurn`; registers `mcp__luna__notify` and `/luna` (immediate → runs mid-turn). Both wait for Luna's answer, at most 3 s: a wedged Luna must not hold Claude's turn.
- Finds the direct or App Store socket, and a Luna started after the session.
  - A quitting Luna leaves its socket file → a file is not a Luna. After a failed poll, the next retry sends `LunaHello` to each existing socket and polls the first that answers: finds either build, and gives a restarted Luna its open sessions back without a new-session sound.
  - Until then, events keep going to the socket that failed, in case Luna is there after all.
  - Long-poll runs on `$.clock.after` → a reload cancels it. Backs off to 10 s while Luna is not running or refuses the poll.
- `/luna doctor`: a table with no model call. Claude Code against 2.1.352 (`$.session.version()`), a hello to each socket file, the mod's version against `luna.bundledMod` (no `luna` object: an older Luna; no `bundledMod`: a build that carries no mod), the machine, the repository. Luna and the machine are asked at the same time, 3 s and 5 s at most. A Luna that the hello found is linked at once. Each failed row names its fix. The machine answers every state as a report, and says beside the text how it stands (`structuredContent` of the result: `machine` is `ok` or `problems`, `repository` is `ok`, `attention` or `unseen`). `problems` fails the Machine row. `unseen` and `attention` fail the Repository row, whose text is the report's first line. A result with no such field (an older machine), or with a word the mod does not know, is an `ok` row as before.
- `/luna status`: the link, the model, the context and the cost as last measured (an estimate), and the repository's row when the plugin has a token.
- Bare `/luna` opens a pane (`$.ui.open`, id `luna`) drawn from `$.state`: the same rows, the facts in force, the machine and the repository, and Focus, Show in the notch and Doctor. The machine's two lines come after the pane opens. A widget is one line. A surface that places no pane gets the usage.
- The record in the terminal: one `$.ui.log` line when the notch sends a prompt, fills the box, stops the turn, starts a compaction, approves, denies or answers. A request the terminal answered leaves none.
- Facts with the prompt: the poll's `facts` command replaces the session's set (`pr_checks`, `other_session`, `focus`; 500 characters a fact, eight facts). A `prompt.submit` hook adds the facts whose option is on (`fact_pr_checks`, `fact_other_sessions`, `fact_focus`, the last off by default) as one `context` block under a line that says they are facts and not instructions, and writes one line that says how many. Never on a slash command (`e.command`) or a prompt the person did not type (`e.isMeta`). The facts in force go once: again only when they differ from the ones that the last prompt carried, after `/clear`, or when the prompt did not enter. A change of a fact whose option is off sends nothing again. The mod marks the facts as carried before the prompt goes on, so of two prompts that overlap one carries them, and a set that comes while a prompt waits goes with the next one. The hook's `.catch` passes the prompt on.
- A reload of the mod (a change of an option) starts its modules over, and `$.state` stays. At `session.start` the mod reads back from there what Claude Code measured (`luna.view`) and which facts a prompt carried (`luna.sent`, written by the poll's pass within about a second), before it writes anything. So the pane and `/luna status` keep their figures, and the facts that Luna sends again after the start's hello do not go twice. Not read back: the turn's id (the notch's Stop works again from the next turn), what a restarted Luna forgot of the session, and the count in a held request's id.
- The buddy: Luna's answer to a start or a hello names it (`luna.buddy`). A `ui.tip` hook answers a tip of its own one time in six, or in more when Claude Code has more candidates, and `next(e)` otherwise.
- The Luna machine: the options `machine_url` and `machine_token` (sensitive, saved by Luna's installer). The manifest declares the HTTP MCP server `machine` at `<machine_url>/agent/mcp` with the token as its bearer. The mod itself sends one request there, `tools/call` of `repo_health` with `{ repo }`: `owner/name` in lower case when `$.session.repo()` gives a remote on github.com (the https, ssh, git and `git@github.com:` forms), else the session's folder. It reads one text block, whose first line is the repository's row, and `structuredContent`. No token: no request. An address that is not `http://` on this Mac (`127.0.0.1`, `localhost`, `[::1]`) and not `https://`: no request, and a failed Machine row that says so. Only the address's origin and path are asked, and no redirect is followed. From every text of the machine the mod removes the control characters (C0 but the newline and the tab, DEL, C1) and then the token, before it prints the text or keeps it in `$.state`. An unknown tool, or a 404: the machine is older than the plugin. The manifest's MCP server is Claude Code's own connection: it goes to the address as the option has it.
- `bin/luna` (POSIX `sh`, `curl --unix-socket`): `notify`, `focus`, `stop` and `show` post `LunaNotify` and `LunaAction` with no `session_id`; `status` and `sessions` print `GET /v1/status?format=text` and `GET /v1/sessions?format=text`. It tries the two socket paths in order and takes the first that answers. It names no other route.
- Talks to `luna.sock` and to the Luna machine on this Mac, and to nothing else. No telemetry.

### In the notch
- **Session view:** model, permission mode, context meter (*Compact* past 70 %), session cost; composer that submits as the user once Claude is idle; stop button mid-turn.
- **Claude tab:** link glyph on connected sessions, each one's context %, the plan's rate-limit windows.
- **Dropped file:** *Send to Claude Code* opens the session with the file attached to the composer; Claude reads it from Luna's inbox.

## 5. Still ahead
Decided 2026-10-04, in this order. A step that changes the island waits for its study.

1. **Older-mod notice + command acks.** Mod reports its version since 0.3.0; nothing shows it yet. Luna cannot yet tell whether a queued prompt was taken.
2. **Richer picture, from fields not sent yet:** notification type (instead of text matching), why a turn or session ended, task list, subagents, a question's option descriptions, the branch. Per-turn usage too, so the 120 s transcript scan can stop for bridged sessions (it still feeds the 30-day chart).
3. ~~**Terminal record** of what the notch did (`$.ui.log`), with `/luna status` and `/luna doctor`.~~ Built in 1.0.0 (RFC 0019).
4. ~~**Facts for Claude with the user's prompt** (`prompt.submit`'s `context`): checks on the branch's PR, another session in the same repo, a focus session only when switched on. Facts, never instructions; a terminal line each time.~~ Built in 1.0.0.
5. ~~**A `luna` shell command** (`notify`, `focus`, `show`, `status`, `sessions`). Never approves, answers, sends or stops — and no socket route may.~~ Built in 1.0.0, with `stop` for the focus session.
6. **In the notch**, after the study: full questions, progress, subagents, why it stopped, per-session model, redirect, draft to the terminal, run a command, *Always* named by what it would do.
7. ~~**Buddy in the terminal:** its name in the spinner, a hint, a pane on `/luna`.~~ Built in 1.0.0: the name in the spinner's tip, and the pane.

Not possible today:
- Switching a session's mode outside an approval, or into bypass (§3).
- Racing the terminal (Luna's approval and the terminal's shown at once, first answer wins): needs a way to withdraw a `$.ui.ask`; the API has none.
