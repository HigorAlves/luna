# luna — the Claude Code mod for Luna

Connects every Claude Code session to [Luna](https://github.com/HigorAlves/luna), the notch companion for macOS:

- session activity drives the buddy and its notch pill: model, context fill, cost, the plan's rate limits;
- permission requests and Claude's questions answered with a click in the notch;
- a prompt typed in the notch goes to the session as if typed in the terminal, optionally with a file dropped on the notch;
- Claude gets an `mcp__luna__notify` tool to tell you something in the notch;
- while Luna's session tools and the Luna machine's tickets are both on (Labs), Claude can read tickets, pull requests, Jira and the backlog through Luna, and propose tickets, comments and replies: each proposal is a card in Luna, and nothing is sent until you press it;
- `/luna focus`, `/luna stop`, `/luna show`: start or stop a Pomodoro, or open the session in the notch — even mid-turn;
- `/luna` opens a pane: the link to Luna, the buddy, the model, the context, the cost (an estimate), the facts in force, the machine and the repository, with three buttons (Focus, Show in the notch, Doctor). A surface with no pane gets the usage;
- `/luna status` prints the link, the model, the context and the cost as last measured, and the repository's row when the machine is connected;
- `/luna doctor` checks the setup with no model call: Claude Code against 2.1.352, Luna's socket and its answer, the mod's version against the one Luna carries, the Luna machine, and the repository's health. A machine that reports problems fails its row. A repository that the machine does not see, or that waits for you, fails its row. Each row that fails names its fix;
- each time the notch acts on the session, the terminal gets one dim line: a prompt sent, a draft, a stop, a compaction, an approval, a denial, an answer;
- facts go beside the prompt you type, once for each set of the facts that are switched on: the checks of the branch's pull request, another session in the repository, your focus session. They are facts, never instructions, and one line in the terminal says how many were added;
- now and then the spinner's tip names your buddy;
- a `luna` shell command (below).

A [Claude Code mod](https://code.claude.com/docs/en/plugins/mods/overview): TypeScript inside Claude Code. It talks to Luna over `~/Library/Application Support/Luna/luna.sock`, and to the Luna machine on this Mac (the address in its options, `http://127.0.0.1:4318` by default), and to nothing else: no telemetry. Luna not running, or no machine → Claude Code behaves exactly as without that part.

## The Luna machine
The plugin declares one MCP server, `machine`: the machine's own (`<machine_url>/agent/mcp`). Its token opens only the machine's setup tools (`repo_health`, `config_check`, `config_prove`): they read and prove, and apply nothing. The `setup` skill uses them, and `/luna doctor` and `/luna status` read `repo_health`.

Luna's **Settings → Claude Code → Mod** saves the address and the token when a machine is set up. The token is kept in Claude Code's credential store, never in a settings file, and the mod prints it nowhere. With no token the mod asks the machine nothing: `/luna doctor` says "not connected".

The mod sends the token only to an `http://` address on this Mac (`127.0.0.1`, `localhost`, `[::1]`) or to an `https://` address, and it follows no redirect. For another address `/luna doctor` says that the machine is not asked. This rule is the mod's: Claude Code connects the MCP server to the address as the option has it.

The mod asks for the repository by its name on GitHub (`owner/name`) when the session's folder has a GitHub remote, and by the folder's path when it has none. It removes control characters from what the machine answers before it prints or keeps the text.

## Options
`/plugin` → luna → Configure, or `claude plugin configure luna@luna`.

| Option | Default | What it does |
|---|---|---|
| `machine_url` | `http://127.0.0.1:4318` | Where the Luna machine listens: `http://` on this Mac, or an `https://` address |
| `machine_token` | none | The setup token. Luna saves it. Sensitive: kept in the credential store |
| `fact_pr_checks` | on | Add the checks of the branch's pull request to your prompt |
| `fact_other_sessions` | on | Add that another session works in the repository |
| `fact_focus` | off | Add your running focus session |

## The `luna` shell command
`bin/luna` is a POSIX shell script that talks to the same socket with `curl`. Claude Code puts a plugin's `bin/` on the path of its Bash tool. For your own shell, link it once:

```
ln -s "$HOME/Library/Application Support/Luna/ClaudePlugin/plugin/luna/bin/luna" /usr/local/bin/luna
```

```
luna notify <message>   # show a message in the notch
luna focus | stop       # start or stop a focus session
luna show               # open the notch
luna status             # how Luna stands, in a few lines
luna sessions           # the sessions that Luna follows
```

It never approves, answers, sends a prompt or stops a turn. Luna not running → one line on stderr, exit 1.

## Install
Requires Claude Code 2.1.352+.

Easiest: Luna's **Settings → Claude Code → Mod → Install Mod** (installs the copy built into the app). The App Store build shows the two commands to paste instead. From a terminal:

```
claude plugin marketplace add HigorAlves/luna
claude plugin install luna@luna
```

Both marketplaces are named `luna`: remove the other one first (`claude plugin marketplace remove luna`).

With the mod installed, Luna's settings hooks (`luna-hook`) are no longer needed: Luna ignores their duplicates meanwhile, and the Mod pane offers to remove them.

## Develop
```
claude --plugin-dir tools/plugins/luna     # load this copy for one session, reloaded on save
claude plugin test tools/plugins/luna      # tests/*.test.ts
claude plugin validate --strict tools/plugins/luna   # the manifest, the hooks and the type check
pnpm test:luna-cli                         # bin/luna against a Unix socket (Node)
```

The mod is `hooks/register.ts` and the modules it imports. Claude Code loads them as they are: there is no build step. `types/index.d.ts` declares the values the pane is drawn from (`$.state`).

- `validate --strict` type-checks the modules and the tests against the declarations of the Claude Code that runs it. It needs no compiler and no other file.
- Claude Code reads a module's source before it loads it. `$` goes only to a function that the file declares or imports from the plugin, and a `$.state` value is read and written in the file that names it (`hooks/view.ts`).
- A session started with `--plugin-dir` writes those declarations to `.claude-plugin/types/` for your editor; `tsconfig.json` extends them, and git ignores them.
- That folder also lists the MCP tools the session had when you last saved the mod, and `validate` then reads it. If `validate` refuses a `mcp__luna__…` tool name, delete `.claude-plugin/types/`.
- Luna.app carries the mod file by file. After you add or remove a file in `hooks/`, `skills/`, `bin/` or `types/`, change both lists of the bundling phase in `apple/project.yml`; `pnpm test:release` fails until they agree.

Protocol and design: `docs/notch/MODS.md` in the repository.

## License

PolyForm Shield 1.0.0 — https://polyformproject.org/licenses/shield/1.0.0 (full text: `LICENSE` in the repository).

Required Notice: Copyright 2026 Higor Alves (https://github.com/HigorAlves/luna)
