---
name: setup
description: Set Luna up on the current repository, or repair the setup it has. Writes the repo's luna.yaml (checks split by area, services, toolchains, prepare steps, the app start for the browser check, the sandbox's egress hosts) and its .devcontainer (the sandbox image), proves both in the machine's sandbox before any merge, and opens one PR.
when_to_use: Use when the person asks to set up, onboard, configure or connect Luna (or "the machine", "hardness") on a repo, to write or fix a luna.yaml or a devcontainer for Luna, or when Luna's runs on a repo fail for setup reasons (a check that cannot run, a missing tool or env in the sandbox, a host the sandbox refused, an app that never starts, every check running again after each fix).
argument-hint: "[prove | image | checks]"
allowed-tools:
  - mcp__plugin_luna_machine__repo_health
  - mcp__plugin_luna_machine__config_check
  - Bash(git status:*)
  - Bash(git rev-parse:*)
  - Bash(git ls-files:*)
  - Bash(git log:*)
  - Bash(git diff:*)
  - Bash(gh repo view:*)
---

# Set Luna up on this repository

Luna runs a repository from two things. `luna.yaml` says how to check it, what runs beside it, how to start its app, which hosts its
sandbox may reach and how the pipeline behaves. `.devcontainer/` is the image that every check and stage runs in. You write both with
the person, the machine proves them on a branch before anything merges, and they land as one PR.

Read these before you draft, next to this file:
- `references/luna-yaml.md`: the keys.
- `references/check-splitting.md`: how to split the checks by area, and why.
- `references/devcontainer.md`: which devcontainer to write, and what the machine applies of it.

Three rules hold in every step:
- **No secret value in a file.** A file is committed. A credential is a reference (`env:NAME`). A service's env and a Dockerfile's
  `ENV` hold throwaway values only, the ones CI itself commits.
- **You apply nothing on the machine.** You read and you prove. The person links the project, approves an image and imports the
  settings, in Luna.
- **You push nothing before the person agrees.**

Keep the person posted in one line per step.

## The machine's tools

- `repo_health`: the machine, the project, its settings, its image, and the last stop for an environment reason.
- `config_check`: checks a `luna.yaml` text as the machine reads it.
- `config_prove`: proves a branch in the sandbox, and waits for each check. It runs the commands and allows the hosts of the
  text that you send, so Claude Code asks the person before the first call. Say what the proof will run when you ask.

Their full names start with `mcp__plugin_luna_machine__`. A terminal that has the `luna-terminal` server has the same three there. If
they are not loaded, load the three with one ToolSearch call. If no server has them, or they answer that the machine did not
answer or refused the token, go to "Without the machine".

## The argument

Argument: `$ARGUMENTS`

- Empty: do every step.
- `prove`: change no file. Do step 1, then step 6 on the files as they are: `ref` is the current branch
  (`git rev-parse --abbrev-ref HEAD`), and `text` is the `luna.yaml` of that branch.
- `image`: do steps 1 and 2, then only the devcontainer of step 4, then steps 5 to 7.
- `checks`: do steps 1 and 2, then only the `checks` of step 4, then steps 5 to 7.

## 1. Find the machine and the project

Call `repo_health` with `repo` set to the repository's `owner/name` (`gh repo view --json nameWithOwner -q .nameWithOwner`), or to
its path (`git rev-parse --show-toplevel`) when `gh` gives no name (no GitHub remote, or no login).

- **The machine has problems:** read them to the person. A machine with no sandbox cannot prove: say so before step 6.
- **Its `path` is another folder than this one:** the machine works on its own checkout of the repository, and a branch that is only
  here is not there. Tell the person to run this in that folder, or prove after a push and a fetch there.
- **The machine does not see the repository:** it sees only folders under its repositories folder (`~/Developer` by default). Say so.
- **No project:** a proof still works for a repository with a GitHub remote. Tell the person to link it in Luna (Machine →
  Projects) before the first ticket. A repository with no GitHub remote must be linked first: the machine approves an image only
  for a repository that it knows, and the proof says so.
- **Settings that a person edited** (`source: person`): the PR does not change them. Say that the person imports the file after the
  merge, and what the import replaces.
- **A setup exists** (`luna.yaml`, a devcontainer, settings, an image, a last stop): this run repairs it. Keep what works. Ask
  before you remove anything. Start from the stop's step: it names what failed.

## 2. Read the repository

Read, do not build or install:
- Manifests and lockfiles, **at the root and in subfolders** (`git ls-files | grep -E '(package.json|Cargo.lock|go.mod|pyproject.toml|Gemfile.lock)$'`),
  and the files that list the monorepo's packages.
- **The package graph**: each package, its scripts, and the packages of the repository that it depends on (`references/check-splitting.md`).
- CI workflows (`.github/workflows/*`): the commands CI runs are the best list of checks, and its `services:` blocks the best list of
  services. Note too **the env CI sets for the test job**, **the toolchain versions** it installs, **the system tools** it installs
  (`apt-get install postgresql-client`, `jq`), and **the files it writes before the tests** (`cp config/example.cfg config/local.cfg`).
- `compose.yaml`/`docker-compose.yml`, `.env.example`, test setup files: databases, caches, brokers, and the env the code reads.
  **A test setup that starts Testcontainers** (`@testcontainers/*`, `testcontainers` in Python) cannot run in the sandbox: there is no
  Docker inside. Note it for step 4.
- **A devcontainer** (`.devcontainer/`, `.devcontainer.json`): every field it uses (`references/devcontainer.md` says which case it is).
- **Test-order quirks**: a test file that must run first (`tests/test_1_setup_db.py`), a fixture that creates the schema, a seed script.
- The README's development section, `docs/`, and any `AGENTS.md` or `CLAUDE.md`.
- Script bodies, not only names: `"test": "vitest"` is a watcher; the check is `vitest run`.

## 3. Ask the person what only they can decide

Use the AskUserQuestion tool, at most two rounds of up to four questions, each option with what it does. Put your suggestion first.
Ask only what the repository cannot answer:
- **Spend and pace**: `policy.monthly_budget_usd`, `policy.max_concurrent`.
- **How much the machine does alone**: `policy.auto_approve_plan_minutes` (default 10; `off`, or minutes), `ship.auto_merge` (`off`,
  `low`, `medium_when_review_required`, `medium`), `plan.approvers`.
- **The browser check**: confirm the start command and port you found, or `policy.qa: none`. A deployed target (`qa_targets`) only
  if the person names one.
- **Anything you could not settle**: a check you are unsure runs, a service whose image you guessed, the areas to split by.

Leave every other section at its default unless the person asks for it. A repair asks only about what it changes.

## 4. Draft the files

**`luna.yaml`** at the repository root, the sections in the reference's order. Put a comment on every entry that is not obvious: why a
host is allowed, why a check is scoped, why the checks are split.
- **checks**: one per area and kind, along the package graph, each with narrow `paths` and realistic `minutes`
  (`references/check-splitting.md`). Quote every turbo filter that has a glob or a `!`. When turbo is installed in the
  repository, dry-run each one to count what it selects.
- **services**: each one the tests need, with `ready` and the `exports` the code reads. A Testcontainers setup reads the service's URL
  from an env var that the service `exports` (for example `INTEGRATION_POSTGRES_URL`). When the test setup has no such switch, the
  switch is a change to the repo's test code, in its own PR (step 7).
- **prepare**: what CI does inline before the tests and a clone needs too: a gitignored config file, a code generator. At most 10
  lines. They run after the install in every clone, with no secret.
- **toolchains**: from `engines`, `.nvmrc`, `rust-toolchain`, `go.mod`, `.python-version`, CI matrices. Pin what the Dockerfile pins.
- **verify.e2e.start**, for a repo that renders pages: the serving package's `dev` or `start` script, bound to `0.0.0.0` with the
  framework's flag (`--hostname`, `--host`, `-H`), its port and a ready path. The browser runs in another container, so a `localhost`
  binding never works. No pages (a library, a CLI, an API with no UI): leave it out and set `policy.qa: none`.
- **sandbox.egress.allow**: every check and the app run behind a proxy. It lets out only GitHub and the package registries of the
  repo's lockfiles. Add what else the repository shows a need for, with a comment that says why: a custom registry that a subfolder's
  lockfile names, a tool that a script downloads, fonts or assets fetched at build time, an API the tests call.
- **sandbox.cpu / memory_gb**: raise them only for a suite that CI runs on a bigger runner, or that a proof shows killed (exit 137).

**The devcontainer**, always (`references/devcontainer.md`):
- No devcontainer: write `.devcontainer/devcontainer.json` and its `Dockerfile`.
- One that the machine applies whole: keep it. Change it only for what a check lacks.
- One with a field that the machine does not apply: leave it untouched and write `.devcontainer/luna/` beside it. Translate its
  `features` to Dockerfile lines and its lifecycle commands to `sandbox.prepare` lines.
- Put CI's test env in the Dockerfile as `ENV`, not in `containerEnv`. `containerEnv` reaches the checks but not the agents, and an
  agent that runs one test file must see the same env.

**`AGENTS.md`** (or the repo's own agent file): a short section with what an agent that runs one test must know and cannot guess. A
test file to run first, a config file to create, the env a test reads. Keep it to the quirks. Luna's agents read it.

## 5. Write, check and commit on a branch

1. Write `luna.yaml` at once. Show the person the devcontainer and the `AGENTS.md` section in one message, and write them after they
   agree.
2. Call `config_check` with the text of `luna.yaml`. Fix every problem. An unknown key is ignored by the machine, so it is almost
   always a typo: fix it or remove it. Read the warnings to the person. Check again until there is no problem and no unknown key.
3. Tell the person that you commit on a local branch, then do it. Add only the files you wrote: other changes in the working tree
   are not yours.

```bash
git switch -c luna/setup          # or: git switch luna/setup, when a repair continues one
git add luna.yaml .devcontainer AGENTS.md   # only the ones you wrote
git commit -m "chore: set Luna up on this repository"
```

The machine reads the commit from this repository's own objects. Nothing is pushed.

## 6. Prove the branch in the sandbox

A proof clones the branch (never this working tree), builds the devcontainer's image, installs, and runs every check once with the
services beside it and the egress list. Then it starts the app the way the browser check starts it, and waits for its ready path.

The first proof of a new or changed Dockerfile stops as `blocked`, because nothing builds before the person approves the file.
Tell the person so before you start.

**Add one agent test.** An agent that runs a single test gets no `cd`, no inline env and no wrapper script. Choose the command an
agent would type for one fast test file, from the repository root, with no env in front (`pytest tests/test_health.py -x`,
`npx vitest run apps/client/src/app.test.ts`).

1. Call `config_prove` with `repo`, `ref: "luna/setup"`, `text` (the `luna.yaml` text) and `smoke` (the agent command). It answers a job.
2. Call `config_prove` with `job`, and with `seen` as the answer says, to wait for the next check that ends. Tell the person each result in one line. Call it again until
   the job is `done`, `blocked` or `failed`. A first proof builds an image and installs, so it can take many minutes.
3. **`blocked`**: the Dockerfile has no approval yet. Give the person its path, and tell them to approve it in Luna (Machine → Repos,
   or the Inbox). You never approve an image: the approval trusts the image with a stage's credential. Stop there and wait. Start
   the proof again only after the person says that they approved it. If Luna shows them no Dockerfile to approve (the machine
   forgets a waiting one when it restarts), start the proof again: it shows the Dockerfile again.

Read **every** result of the round before you change a file:
- **The `Image:` line**: what the checks ran in. When it does not name your Dockerfile, the proof says nothing about it, also when
  every check passed. The notes under it say what kept the file out. Correct that first.
- **A toolchain line under the image**: a ticket stops for the same reason. Correct the Dockerfile or the pin.
- **A check failed**: read its tail. A wrong command or folder is yours to fix. A missing service or env is yours to add. A refused
  host explains most "fetch failed" and "could not resolve" errors. A missing tool or toolchain version goes in the Dockerfile.
- **`agent smoke` failed and the checks passed**: the checks get something an agent does not. Move that env to the Dockerfile's
  `ENV`, that setup to `prepare`, or that quirk to `AGENTS.md`.
- **Suggested hosts**: the hosts that a check was refused. Do not add them silently. Show each with the check that wanted it, and add
  the ones the person agrees a check needs. A host nobody expected is worth a question, not an entry.
- **A check that cannot pass in a sandbox** (a real cloud account, a GPU, Docker inside) comes out of `checks`, with a comment.
- **The app did not answer**: usually a `localhost` binding, the wrong port or ready path, a `ready_timeout_s` too short for a first
  build, an env var the app reads, or a refused host (fonts, an API).
- **The app needs secrets**: a proof of a branch holds no secret, so the app is not started. Say which names it needs. The person
  sets them in Luna, and the browser check proves the start after the merge.
- **The image did not build**: the answer has the reason. Fix the Dockerfile. An edit changes its hash, so the person approves again.

Then repair the whole round at once:
1. Fix every failure. Check the text again (step 5.2). Commit on `luna/setup`.
2. Prove only what failed: `config_prove` with the same `repo` and `ref`, the new `text`, `checks` set to the failed names, and
   `smoke` if it failed. A call with no `ref` and no `text` proves the stored settings, not your branch. Add `luna-app` to
   `checks` to start the app again.
3. When those pass, run one full proof. The setup is proven when every check and `agent smoke` pass and the app answers, or when the
   person accepts what still fails.

## 7. Open the PR

Ask before you push. **One PR** holds `luna.yaml`, the devcontainer and the `AGENTS.md` section:

```bash
git push -u origin luna/setup
gh pr create --fill
```

A change to the repo's test code (a Testcontainers switch to the service URL) goes in **a separate PR**, so the team reviews code
apart from configuration.

Follow the repository's own PR template when it has one. Otherwise keep the body short: what the files set up, how the checks are
split, which checks and the agent test passed in the sandbox, which hosts it allows and why, and anything still open. Credit no AI in
the commit or the PR.

Say what the merge does:
- **A first setup:** the machine imports `luna.yaml` when it first sees it on the default branch.
- **A repair:** the machine reads the file once. The person imports it again in Luna (the project's settings → Import from luna.yaml).
- **The image:** its approval holds after the merge. Tickets use it with no second click.

End with one line for the person: the PR's link, how many checks passed, what still waits for them, and what to do next (merge it,
then create the first ticket).

## Without the machine

The tools are missing, or they answer that the machine did not answer or refused the token. Steps 2 to 5 and 7 still work. Skip
the check of step 5. Write the files and commit them. Tell the person that the check and the proof are still owed, and
that `/luna:setup prove` runs them once the machine is up. `/luna doctor` says why the machine's tools are missing.
