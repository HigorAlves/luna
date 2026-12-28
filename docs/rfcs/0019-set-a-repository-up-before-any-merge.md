# RFC 0019 — set a repository up before any merge: draft proofs, a devcontainer for every repo, and the plugin's setup tools

- **Author:** Higor Alves
- **Status:** Proposed (2026-12-28); set to Accepted when the PR is merged
- **Created:** 2026-12-28
- **Discussion:** the PR that adds this file and carries the change
- **Related:** [RFC 0009](./0009-sandbox-state-of-the-art.md) (the sandbox and its images), [RFC 0015](./0015-headless-backend-for-luna-notch.md) (settings live in the machine), [RFC 0018](./0018-discuss-tickets-in-a-session.md) (the machine's MCP server and its limited tokens)

## Summary

A person sets a repository up with the `luna` plugin's `setup` skill, or with the machine's `setup` pack. Both now write a devcontainer, and both prove the setup before anything merges.

The machine proves a **draft**: a commit that the caller names, with the config text of the request and the devcontainer at that commit. A draft proof holds no secret. Its image builds only after a person approves the exact hash of its Dockerfile.

The plugin talks to the machine through three tools on the machine's MCP server, with a token that opens only those tools. The mod becomes TypeScript and gets the terminal items of its roadmap.

## Context

- The machine reads `luna.yaml`, the devcontainer and the code of a proof from the default branch only. The skill ran its check, import, image approval and proof before it opened the PR. Those steps could not see the new files, so each fix needed a merge.
- `GET /repos` never builds an image. The skill polled it for a build that only a proof or a card starts.
- Each proof installed from scratch, because its clone had a new path each time. Each check started its own network, proxy and services.
- A proof ran the stored policy for install, prepare, size and image. The values of the text under proof had no effect on its checks.
- The skill told the model to read the machine's full API token, and to run `curl` and `jq` lines.
- Nothing tested the skill.
- The `setup` pack proposed a `luna.yaml` only. Its approval saved settings and wrote no file.

## Goals

- One proof loop that needs no merge.
- One definition of a repository's environment, kept in that repository: its devcontainer.
- A model that sets a repository up holds a token that reads and proves, and applies nothing.
- The skill and the pack give the same result.
- The skill has evals. The mod has types.

## Non-goals

- The machine does not apply `features`, lifecycle commands, `mounts`, `runArgs`, `remoteUser` or `dockerComposeFile`. The skill and the pack translate what they can.
- A card does not read a branch's devcontainer. Cards keep the default branch.
- No tool links a project, imports settings or approves an image. A person does, in Luna.
- The notch's own roadmap items (MODS.md §5.1, §5.2, §5.6) are not in this change.
- No skill for Codex. Codex reaches the setup tools through the `luna-terminal` server of RFC 0018.

## Decisions

### A devcontainer for every repository

A setup always ends with a `.devcontainer/`. It pins the toolchain, adds the system tools the tests call, and puts CI's test env in the image.

- A repository with no devcontainer gets `.devcontainer/devcontainer.json` and a `Dockerfile`.
- A devcontainer that the machine can apply whole (`image`, or `build.dockerfile` with `context` and `args`, and `containerEnv`) is adopted as it is.
- A devcontainer with a field the machine does not apply stays untouched. The setup writes `.devcontainer/luna/devcontainer.json` beside it. `features` become Dockerfile lines, and lifecycle commands become `sandbox.prepare` lines.

The machine reads `.devcontainer/luna/devcontainer.json` first, then `.devcontainer/devcontainer.json`, then `.devcontainer.json`.

### Draft proofs

`POST /repos/config/prove` takes:

```json
{ "repoPath": "/abs/checkout", "ref": "luna/setup", "text": "<luna.yaml>", "checks": ["unit (web)"], "smoke": "npx vitest run a.test.ts" }
```

- With no `ref`, no `text` and no `smoke`, the machine proves the stored settings on the default branch, as before.
- `ref` is a branch or a commit of that checkout. The clone borrows the checkout's objects, so the commit needs no push.
- `text` is the config under proof. Without it, a draft reads `luna.yaml` at the commit, and then the stored settings. A `text` with no `ref` is proven on the default branch's commit.
- `checks` selects checks by name. An unknown name is a 400. With `checks`, the app start runs only when the list names `luna-app`.
- `smoke` adds one check named `agent smoke`: the command an agent types for one test, from the root, with no env in front.

A proof with a `ref`, a `text` or a `smoke` is a **draft**: it runs what the caller wrote.

- The text's own policy decides the install, the prepare lines, the size, the services and the egress list of every step, each held within the machine's policy.
- The image and `containerEnv` come from the devcontainer at the commit, or from the text's `sandbox.image.base`.
- It holds no project secret. It uses the untrusted runtime, and a cache volume that only drafts of that repository mount. An app start that names a secret is not started: `app` is `{ ok: false, needsSecrets: [...] }`.
- Its Dockerfile needs an approval (below). A draft that brings a new or changed `image` fails with a clear error: a base reference is approved once the default branch names it. So a setup writes a new image as a Dockerfile.

The job gains three things:

```json
{ "id": "…", "state": "running", "draft": true, "ref": "luna/setup", "commit": "<sha>", "image": { "kind": "dockerfile", "from": "built from .devcontainer/Dockerfile", "notes": [], "warnings": [] }, "reports": [{ "name": "unit", "cmd": "…", "ok": true, "tail": "…" }] }
{ "id": "…", "state": "blocked", "dockerfile": { "path": ".devcontainer/Dockerfile", "key": "dockerfile=sha256:…" } }
```

- A running job carries the reports of the checks that ended.
- `blocked` means the draft's Dockerfile has no approval. Nothing was built and no check ran. The caller starts the proof again after the approval.
- `image` says what a draft's checks ran in: a Dockerfile, a base, or the machine's own image when no devcontainer applies. It carries what the machine does not apply of the devcontainer, and the toolchains that the image lacks.
- Jobs are told apart by repository, commit, text, `checks` and `smoke`. One proof runs for a repository at a time: the same request gets the running job, and another request gets a 409 `proof_running` with that job's id.

A proof is faster:

- Its checks share one set of services.
- A repository has two proof clones, each reset to the commit of its proof: one for drafts, and one for the stored settings, whose app start loads the project's secrets. The install is skipped when the image and the lockfiles did not change. A clone that moves to another commit, or whose prepare lines changed, loses its ignored files but the install's, so no proof passes on what another one left.

### The approval is the hash

A person approves a Dockerfile by its key, as before. The key covers the file, the sorted `build.args`, the context path and the ignore file. It names no commit.

- `POST /repos/base/approve` accepts the key of a draft that waits, as well as the default branch's key. It refuses when the draft's branch moved since the proof: the person reads the branch as it is now.
- A draft that waits shows on the repository's row (`GET /repos`: `image.pendingDockerfile` with its `ref`) and in the inbox, so the person approves it where they approve any image.
- After the merge, the same file has the same key. Cards need no second click.
- A draft's image has a tag of its own, which also names the tree of its build context. A card's image is built from the default branch, so a card never runs what a draft built from files nobody merged.

### Setup tools on the machine's MCP server

A token has a `scope`: `full` (as before, and the default) or `setup`. `POST /agent/tokens` takes `scope`, and its answer says it. A `setup` token lists and runs only the setup tools, and it holds no session. Every token lists them.

| Tool | Input | Answer |
|---|---|---|
| `repo_health` | `repo` (`owner/name` or a path) | The machine's health, the project and its settings, `luna.yaml` on the default branch against the settings, the image, the notes, what waits, and the last environment stop with its step |
| `config_check` | `text` | Problems, warnings and unknown keys |
| `config_prove` | `repo`, `ref?`, `text?`, `checks?`, `smoke?`, or `job` with `seen?` | Starts a proof and answers its job. With `job`, waits for the next check that ends, four minutes at most; `seen` is how many reports the caller has |

- `repo_health` and `config_check` read. `config_prove` changes nothing a person sees, but it runs the caller's commands in the sandbox, so it is not announced as read-only.
- The tools act only on a repository that the machine resolves to one of its own checkouts. They run no git in any other folder.
- At most two proofs that the tools started run at one time.
- `repo_health` also answers its state as data (`machine`, `repository`), which `/luna doctor` marks its rows from.
- The first line of `repo_health` is the repository's one-line row. The mod prints that line alone.
- What a repository wrote (a check's output, a note) is marked as untrusted text.
- `GET /capabilities` says `setupTools` on the `agentMcp` area.

### The plugin

- **Floor.** Claude Code 2.1.352, declared in `engines`.
- **Server.** The manifest declares the HTTP server `machine` at `<machine_url>/agent/mcp`. `machine_url` and `machine_token` are `userConfig` options, the token `sensitive`.
- **Token.** Luna's installer mints a `setup` token and saves both options with `claude plugin configure luna@luna --values-stdin`. Claude Code keeps a sensitive option in its credential store. This refines RFC 0018 §5: no config file holds a token, and the stored token opens only the setup tools.
- **Skill.** `/luna:setup` reads the repository, writes the files, commits on a local `luna/setup` branch, proves the draft, repairs every failure of a round and proves the failed checks again. It pushes and opens one PR only after the person agrees. It takes an argument to enter one step: `prove`, `image` or `checks`.
- **Evals.** `tools/plugins/luna/evals/` holds one case for each fixture repository, with fixed answers for the three tools. A person runs them before a version bump. CI does not.

### The mod

- **TypeScript.** `hooks/register.ts` and its modules, typed with Claude Code's declarations.
- **`/luna doctor`.** A table with no model call: Claude Code against the floor, the socket and Luna's answer, the mod's version against the app's, the machine's server, and the repository's `repo_health`. Each failed row names its fix. The mod now talks to `luna.sock` and to the Luna machine on this Mac, and to nothing else.
- **A record in the terminal (§5.3).** One dim line each time the notch approves, answers, sends a prompt, fills the box, stops or compacts. `/luna status` prints the link, the context, the cost and the repository's row.
- **Facts with the prompt (§5.4).** Luna sends the mod a `facts` command through the poll: `{ "kind": "facts", "facts": [{ "id": "pr_checks", "text": "…" }] }`. The ids are `pr_checks`, `other_session` and `focus`. The mod adds the facts of the switched-on ids as context of the next prompt, and writes one line that says so. `focus` is off by default.
- **A `luna` shell command (§5.5).** `bin/luna notify | focus | show | status | sessions`. The socket gets `GET /v1/status` and `GET /v1/sessions`, as JSON, or as text with `?format=text`. No route approves, answers, sends or stops.
- **The buddy in the terminal (§5.7).** Luna answers a session's start and hello with `{ "luna": { "buddy": "<name>", "bundledMod": "<version>" } }` beside `tools`. The mod names the buddy in a spinner tip. Bare `/luna` opens a pane with the link, the context, the cost, the machine and the repository.

### The setup pack

- Its answer gains `devcontainer`: `{ dir, json, dockerfile, dockerignore? }`, with `dir` one of `.devcontainer` and `.devcontainer/luna`.
- The stage writes the proposal on a branch in a clone of the machine's, and proves it as a draft. A proposal with no devcontainer commits `luna.yaml` alone and is a draft too: a model's text never runs trusted and never loads a secret.
- The Dockerfile that the machine would build must be the one that the gate shows. The machine compares the whole approval key: the text, the build args, the context and the ignore file. A proposal with another key fails. An ignore file that the repository already has beside that Dockerfile is shown at the gate.
- The gate's payload gains `devcontainer` (the files and the key). It gains no top-level `kind`, and `config` stays a string.
- Nothing builds before a person approves the Dockerfile. So a proposal with a new Dockerfile reaches the gate unproven, with `blocked: { path, key }`. The gate shows the file. Approval in that state approves the key and runs the proof, with no new run of the pack. The ticket returns to the gate with the proof.
- Approval of a proven gate saves the settings, pushes the branch and opens a draft PR with `luna.yaml` and the devcontainer (`pr: { url, number }`). A setup task closes when the PR opened. When the push or GitHub fails, it stays at the gate with the reason, and a second approval tries again. A repository that can have no PR (no GitHub remote, or no account for it) closes without one, and the ticket says why.
- A feature card goes on after its gate. When the machine's image cannot run the repository, the toolchain stop names the setup PR.
- The pack and the skill read one guidance: a factory skill `repo-setup` whose references equal the plugin's. A test fails when they differ.

## Rollout

One PR, in these parts:

| # | Part | Contents |
|---|---|---|
| 1 | The record | This RFC, and the docs that said the setup's approval writes a file |
| 2 | Draft proofs | The `luna` config, a clone at a commit, a draft image, the proof's own scope, the job, the approval |
| 3 | Setup tools | The token scope, the three tools, the capability |
| 4 | The plugin | The manifest, the installer, the skill, the evals |
| 5 | The mod | TypeScript, `/luna doctor`, the roadmap items, the app's side of each |
| 6 | The setup pack | The answer, the shared guidance, the stage, the approval, the gate in the app |

## Risks

- **A draft runs a model's text.** It gets no secret, a cache of its own and the machine's egress bounds. Its image still needs a person's approval of the exact file.
- **An approved hash is good on every branch.** The key does not cover the files of the build context. A person who approves a Dockerfile that runs a script of the repository trusts that script on each branch that they prove.
- **A token in the credential store** is readable by a process of the user. Its scope is the mitigation: it reads and it proves.
- **The address of the machine is an option.** The mod sends the token only to this Mac over `http`, or to an `https` address. Claude Code itself connects the plugin's server from the manifest, to whatever address the option holds, and the mod cannot hold that.
- **A draft's text names its own egress hosts**, within the machine's policy, which allows them by default. A session that follows a hostile text could send a repository's files to such a host. So `config_prove` is not announced as read-only, and the skill does not pre-allow it: Claude Code asks the person. In a session that Luna runs, a proof that starts shows a permission card too. A call that only waits on a job shows none.
- **The proof clones** keep two more copies of a repository on disk, as the machine's other clones of a repository stay. Nothing removes them yet.

## Notes on what was built

### 1. Draft proofs

- **Two proof clones for each repository**, `luna-proof` and `luna-proof-draft`. A proof of the stored settings loads the project's secrets for its app, so it never runs in a folder that a draft's commands wrote.
- **`blocked` is for a Dockerfile only.** A draft that brings a new or changed `image` fails with the reason. The skill and the pack write a changed base as a Dockerfile.
- **An unknown repository cannot be approved.** A person approves an image only for a repository that the machine knows. A draft of an unknown one fails with "link the repository in Luna first", in place of a `blocked` with no way out. A lookup of a repository by its `owner/name` makes it known.
- **A proof's budget starts when it has the clone.** The wait for another proof of the same repository takes nothing from it.
- **A subset proof starts no app** unless `checks` names `luna-app`.
- **A waiting draft is kept in memory**, one for each repository. A restart forgets it, and the next proof records it again.
- **The default branch's own Dockerfile shows first** on a repository's row. A draft's shows when the default branch has none that waits.
- **A draft's lockfile hosts** come from the person's working tree, as a ticket's do, not from the commit.
- **A card's image tag did not change.** The devcontainer's context is often the repository's root, so a tag with the context's tree would build a card's image again after each merge.
- **A `.git` that is a link is never mounted.** A check could replace its folder's `.git` with a link to a file of the host, and the next check would read it. This was open before this change.
- **Not run:** the Docker path of a draft proof, the draft's cache volume and the `.git` mount. Their tests use fakes and real git. A real run needs a second machine beside the person's own.

### 2. Setup tools

- **`config_prove` takes `seen`**: how many reports the caller has. It goes with `job` only.
- **`repo` takes a subfolder or a worktree** of a repository. The machine compares the path with its known checkouts and runs no git in it. The mod sends `owner/name` when the session's folder has a GitHub remote.
- **A repository that the machine does not see** is a plain answer, not an error.
- **What is marked as untrusted:** what a command printed, a build's failure, the notes and bounds, a stop's reason, a failed job's error. Check names, commands, paths, keys and host names are outside the marks, each cut to one line.
- **"The last environment stop"** reads the tickets that wait at an open gate now.
- **A scope that the machine does not know** is read as `setup`.

### 3. The plugin

- **A sensitive option is substituted in the server's header.** Claude Code's docs do not say so: a listener on this Mac received the header, with the option in a run's settings. The credential store was not tried. The `LUNA_HARNESS_TOKEN` fallback is not built.
- **A server with no token, or with no machine, reads `Failed to connect`** in `claude mcp list`. What a session shows at its start was not observed.
- **`claude plugin validate --strict` is the mod's type check.** It checks the modules and the tests against its own build's declarations. CI needs no compiler.
- **The evals:** seven cases in `tools/plugins/luna/evals/`. `mock-answers.mjs` writes each tool's example answer with the machine's own formatter, and `--check` fails when a file differs. `make plugin-eval` runs the suite. A fixed answer cannot follow a run, so no case covers a `running` job or a second proof.
- **The first proof of a new Dockerfile always stops as `blocked`.** The skill says so before it starts, and it waits for the person's word before the next proof.

### 4. The mod

- **Modules:** `register.ts` (the session's life and the order of the hooks), `state.ts`, `socket.ts`, `events.ts`, `tools.ts`, `permission.ts`, `poll.ts`, `commands.ts`, `machine.ts`, `record.ts`, `facts.ts`, `buddy.ts`, `view.ts`, `pane.tsx`.
- **`/luna doctor` asks the machine's endpoint directly.** It does not read the MCP server's state in Claude Code.
- **Facts go as one context block**: a lead line that says they are facts and not instructions, then one line for each fact. A set goes once, and again after `/clear`.
- **`bin/luna` also has `stop`**, for the focus session. It prints text only.
- **The tip names the buddy one time in six at most.**
- **In the app:** a `LunaNotify` or a `LunaAction` with no session makes no session row. The Mod pane has a "Harness tools" row with a Set Up button, because the first save of a token needs a click. Luna looks at the token at launch and once a day, and replaces one with less than 14 days left.

### 5. The setup pack

- **Two approvals for a new Dockerfile, not one.** Nothing builds before the approval of the file, so the first approval approves the key and runs the proof. The second saves the settings and opens the pull request. A proposal whose image is approved, or that has no Dockerfile, takes one.
- **A visible local branch.** The stage puts `luna/setup-<id>` in the person's repository as a ref, because a draft reads its commit from that repository's objects. It changes no working folder and pushes nothing.
- **A setup ticket's pull request opens before the gate is decided**, so a failure or a stop of the machine leaves a ticket that a person can approve again. A feature ticket goes on to triage first, and a failure is a comment with the way by hand.
- **No git identity** stops the stage as an environment problem, because every proposal is a commit.
- **The commit stays the same between the two approvals** when nothing changed, so a person can have the branch checked out to read it.
- **A repository's own Dockerfile with no approval** and a proposal with no devcontainer: the gate is unproven with no `blocked`. Its note sends the person to the repository's row, and then to send the setup back.
- **The guidance is one text.** `apps/factory/plugin/skills/repo-setup/references/` equals the plugin's `skills/setup/references/`, and `setup-guidance.test.ts` fails when they differ.
- **Leftovers:** an archived or failed setup leaves its work folder and its local branch.
