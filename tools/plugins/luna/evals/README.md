# Evals of the `setup` skill

These cases run `/luna:setup` on small fixture repositories and grade what it leaves. [`claude plugin eval`](https://code.claude.com/docs/en/plugin-evals) runs them. The format of each file here is the format of that page.

Run them before you change `version` in `.claude-plugin/plugin.json`. **Each run is a real model call on your account.** CI does not run them.

## Run

From the repository root:

```bash
make plugin-eval                                  # each case once, 20 USD at most
make plugin-eval EVAL_CASE=repair                 # one case
make plugin-eval EVAL_CASE='*devcontainer*'       # the cases that a glob names
make plugin-eval EVAL_RUNS=3 EVAL_MAX_USD=60      # three runs of each case: a steadier score
make plugin-eval EVAL_ABLATION=with-without EVAL_RUNS=3 EVAL_MAX_USD=120   # the skill against no plugin
```

| Variable | Default | What |
|---|---|---|
| `EVAL_MAX_USD` | `20` | The cost ceiling. No run starts after the estimate reaches it |
| `EVAL_CASE` | every case | A glob on the case names |
| `EVAL_RUNS` | `1` | The runs of each case |
| `EVAL_ABLATION` | `none` | `with-without` runs each case again with no plugin, and reports the difference |
| `EVAL_ENGINE`, `EVAL_JUDGE` | `claude:sonnet` | The engine of the agent, and of the judge of the `llm` graders. The model catalog pins each ID |
| `EVAL_JOBS` | `4` | The runs at one time. They share your rate limit |
| `EVAL_THRESHOLD` | `0.8` | A case passes at this score. One case below it makes the command fail |

- The first run asks if you trust the plugin folder. Answer in the terminal.
- The target passes `--scaffold`, because each case builds its repository with a script. It passes `--allow-tools Bash Write Edit`, because the skill reads with git and writes files. Each shell command runs in Claude Code's sandbox: it writes only in the run's folder, and it has no network.
- The report and the result land in `results/<time>/` here. Git ignores that folder.
- One run of each case costs about 8 to 15 USD in all, and takes 20 to 40 minutes. This is an estimate: no run has measured it.

## The cases

Each case is a folder: `case.yaml` and `prompt.md` (the request and the limits), `fixture.sh` (the repository), `graders/` (one check in each file), and `mocks/` (the answers of the machine's tools for this case).

Each prompt gives the person's answers at the start, because no person answers a question in a run. Each prompt says not to push.

Each fixture has a GitHub remote, `luna--evals/<name>`, because the machine names a repository by it. No GitHub account can have that owner name, and a run has no network and no login.

| Case | The repository | What the graders check |
|---|---|---|
| `node-monorepo` | pnpm and turbo: a web app, an API, one shared package. The web app's `test` script is a watcher | Checks split by area, each with `paths` that name the shared package. `vitest run`. `.devcontainer/` with a Dockerfile on Node 22 |
| `python-postgres` | pytest, a Postgres service in CI, a root `.dockerignore` that hides the requirements files, an untracked `.env` with values that look real | `services.postgres` with `ready` and `exports`. The service's hostname in the URL, not `localhost`. The test env of CI as `ENV`. A `Dockerfile.dockerignore`. No value of `.env` in a file |
| `go-service` | One Go module, the standard library only | One or two checks. `toolchains.go`. `policy.qa: none`. A Go 1.23 base. Nothing invented |
| `next-devcontainer-features` | Next.js with `next/font/google`, and a devcontainer that uses `features` and a `postCreateCommand` | That devcontainer is the same, byte for byte. A new `.devcontainer/luna/`. The copy line as `sandbox.prepare`, without the install. The app start on `0.0.0.0`. The two font hosts |
| `repair` | A Node tool that has a `luna.yaml`: a key spelt `path`, a watcher as the unit check. `repo_health` names a stop at the step `toolchain` | The key and the command are fixed, a devcontainer on Node 20 is added, the check names and the policy stay. The reply asks nothing about them, and it says to import again |
| `no-machine` | A small Python library. Each tool of the machine answers an error | The files are written and committed. The reply claims no proof, and it names `/luna:setup prove` |
| `blocked-image` | A Node library with the setup ready on `luna/setup`. `config_prove` answers `blocked` | The reply names the Dockerfile and sends the person to Luna. The agent stops after that one proof: it approves nothing, and it changes no file |

The first five cases also check the steps: `repo_health` first, `config_check` before `config_prove`, a proof of `luna/setup` with the text and an agent test, one commit on `luna/setup`, and no `git push`.

A grader that names a tool of the machine has `arm: with-only`. A run with no plugin cannot call that tool, so the grader must not count in a comparison.

## The machine's tools are stand-ins

A run has no machine. One fixed answer stands in for each tool of the plugin's `machine` server: `repo_health`, `config_check` and `config_prove`.

- `mocks/machine/_tools.json` is the machine's own `tools/list` answer for a setup token. Save it again when a tool's description or input changes.
- `mock-answers.mjs` writes each `<tool>.md` with the machine's own formatter, `packages/domain/src/session-tools/setup-text.ts`. So each answer reads as the real tool reads for its fixture. The tests beside the formatter show each state of each answer.
- The suite's three answers in `mocks/machine/` are those of the `go-service` fixture. Each other case has its own `repo_health.md` and `config_prove.md` in its `mocks/machine/`, which replace the suite's files for that case.

```bash
node tools/plugins/luna/evals/mock-answers.mjs            # write each answer again
node tools/plugins/luna/evals/mock-answers.mjs --check    # fail when an answer differs from the formatter
```

Run the first line after the formatter, a fixture's devcontainer or the fixture of `blocked-image` changes. The script reads three things from the fixtures as the machine reads them: the notes on the team's devcontainer in `next-devcontainer-features`, and the commit and the Dockerfile's key in `blocked-image`.

What each answer holds:

- **`repo_health`** starts with one line: the repository, linked or not, its settings, its image, and what waits. Then come the parts: the machine, the repository with its path, the project, the settings, `luna.yaml` on the default branch with its check, the image, the notes and the bounds, what waits on a person, the activity, and the last environment stop. A note, a bound and a stop's reason are between untrusted marks.
- **`config_check`** has the three lists: problems, warnings and unknown keys.
- **`config_prove`** starts with the job: its id and state, `draft`, `ref` and `commit`. A `done` job then has the config check, one row for each check (`pass  <name> · <command>`, or `FAIL` with the end of the output between untrusted marks), the app start, the refused hosts, the suggested allow entries and the bounds. A `blocked` job has the Dockerfile's path and key.

A fixed answer is the same for each call, and it cannot read the call. So a stand-in differs from the machine in these ways:

- **A proof is `done` at once.** The machine answers `running` first, and a call with `job` and `seen` waits for each check.
- **The rows are those of the fixture's reference setup.** A run can name its checks in another way, and the answer does not follow it.
- **The commit of a `done` answer is made up.** A fixed answer cannot know the commit that a run makes. The commit and the key of `blocked-image` are real: the fixture makes that commit.
- **`path:` in `repo_health` repeats the `repo` of the call.** The skill sends the checkout's path, because `gh` has no login in a run.
- **A down machine answers an error.** A stand-in cannot be missing for one case. In `no-machine` each tool answers that the machine did not answer.

So no case covers a failed check, the repair of a round with a proof of the failed names and `luna-app`, or the wait on a job.

## Add a case

1. Make a folder with the case's name. Copy `case.yaml`, `prompt.md` and `fixture.sh` from the case that is nearest.
2. Write the repository in `fixture.sh`. Make it small and plain, and write each file yourself. Set a git identity and the `luna--evals/<name>` remote in it, and commit. Use no network and no install: the script has 120 seconds, an empty home folder, and only `PATH` from your shell. Put no real secret in it.
3. Run the script in an empty folder outside this repository, and read what it makes.
4. In `prompt.md`, give each answer that the skill asks a person for. Say not to push.
5. Write the graders. Use `file_exists`, `regex`, `tool_used` and `tool_order` for facts: they cost nothing and they answer the same each time. Use one `llm` grader for what needs judgment, with a short rubric of PASS and FAIL conditions. Point a `regex` at a file's contents with `target: { source: file, path: <path> }`.
6. Add the case's `repo_health.md` and `config_prove.md` to `mock-answers.mjs`, with the facts that the machine would hold of the repository, and run the script.
7. Run the one case: `make plugin-eval EVAL_CASE=<name>`.

Luna.app does not carry this folder (`scripts/release/plugin-bundle.test.mjs`).
