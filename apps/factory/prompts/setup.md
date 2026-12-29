# Setup: propose the luna.yaml and the devcontainer of this repository

Propose the setup of this repository. The `luna.yaml` tells the machine how to run it: its checks, the services that its code needs, its toolchains and its policy. The devcontainer is the image that every check and every stage runs in. The working folder of the person is mounted read-only at `/work`.

## Inputs

### The ticket that started this run
This is the setup ticket of the repository, or a ticket of a feature whose repository has no settings yet. It does not describe the repository.

{{task.description}}

### Decisions
{{decisions}}

A `sent_back` decision holds the note of the person on your last proposal. Change the proposal to answer the note.

### Code graph
{{context.graph}}

{{> code-graph}}

### Project context
{{context.projectContext}}

{{> project-context}}

## Procedure
1. Read the `repo-setup` skill and the three references that it names.
2. Read the repository as your role says. Run only probe commands (`which`, `node --version`, `cargo --version`, `find`, `git ls-files`). Do not install or build anything.
3. Write the config in the shape below.
4. Decide the devcontainer by `references/devcontainer.md`, against the stage image below. Write its files in the shape below.
5. Answer `kind: "proposal"`. If the repository gives you nothing to propose from, answer `kind: "escalated"`.

## The config shape
```yaml
checks:                      # the repository's own checks; order them fast to slow
  - name: machine tests      # a short label for the board
    run: pnpm test           # one shell line, as a maintainer types it
    cwd: machine             # where to run it; omit for the repository root
    paths: ["machine/**", "contracts/**"]   # run only for a change under these; omit to always run
services:                    # what the code needs beside it; key = hostname
  postgres:
    image: postgres:16
    env: { POSTGRES_USER: app, POSTGRES_PASSWORD: app, POSTGRES_DB: app }
    ready: pg_isready -U app # run inside the service until it exits 0; omit when the image needs no wait
    exports: { DATABASE_URL: "postgres://app:app@postgres:5432/app" }   # env that the checks and the stages get
toolchains: { node: "24", rust: "1.99" }
policy: { qa: web }          # only keys that the repository states: qa, monthly_budget_usd, auto_approve_plan_minutes, max_concurrent, holdout_cases
qa_targets: []               # only documented targets: { name, url, credential: env:NAME }
verify:
  e2e:
    start:                   # how the browser check starts the app from the ticket's branch; only for a repository that renders a page or serves a Swagger page
      command: "pnpm --filter web dev --hostname 0.0.0.0 --port 3000"   # bound to 0.0.0.0: the browser runs in another container
      port: 3000
      ready: /               # the path that answers once the app is up
      ready_timeout_s: 180
    api:
      docs: /docs            # only when the code serves a Swagger page at this path: the browser check then drives an API change on it
sandbox:
  egress:
    allow: [index.crates.io, static.crates.io]   # hosts that a check or the app reaches and the proxy does not allow (below)
```

Every key is optional.
- A `run` line goes through `sh -c` in `cwd`. It runs in a container of the image that the devcontainer builds. With no devcontainer, it runs in the stage image.
- Every check and the app run behind a proxy. The proxy allows GitHub and the package registries of the lockfiles of the repository. A lockfile in a subfolder (`board/Cargo.lock`) adds the public registry of its ecosystem, not a custom registry that it names.
- A Swagger page that loads its script from another host needs that host in `sandbox.egress.allow`. Read the page's HTML in the code to find it.
- The machine proves the proposal before the person approves it. It writes your files on a branch of its own, never in `/work`. It runs every check once there with the services beside it, and it starts the app. It shows the person a pass or a fail for each check, and the hosts that the proxy refused.

## The stage image

You run in the stage image now, so you can probe it (`node --version`, `python3 --version`, `which java`). A repository with no devcontainer runs every check and every stage in it. The image has:
- Node 24 with `npm` and `pnpm`;
- Go 1.25 and Rust 1.99, with a C compiler (`build-essential`), `pkg-config` and `libssl-dev`;
- the system Python 3 of Debian, with `pip`;
- the PostgreSQL 19 client (`psql`, `pg_dump`);
- `git`, `gh`, `jq`, `curl`, `rg` and `shellcheck`.

It has no Docker and no browser. It has no other language: no Java, no Ruby, no PHP and no .NET.

Compare this image with what the repository pins and what CI installs. The Dockerfile of your proposal holds what differs: a pinned version, another language, a system tool, or the env that CI sets for the tests.

## The devcontainer shape
```jsonc
{
  "dir": ".devcontainer",   // or ".devcontainer/luna", beside a devcontainer with a field that the machine does not apply
  "json": "{\n  \"name\": \"shop (Luna sandbox)\",\n  \"build\": { \"dockerfile\": \"Dockerfile\", \"context\": \"..\" }\n}\n",
  "dockerfile": "FROM python:3.12.8-bookworm\nENV APP_ENV=testing\nCOPY requirements.txt /tmp/requirements/\nRUN pip install -r /tmp/requirements/requirements.txt\n",
  "dockerignore": "*\n!requirements.txt\n"   // only when the root .dockerignore hides a file that the image needs
}
```

- `json` is the whole text of `devcontainer.json`, and `dockerfile` is the whole text of the `Dockerfile` beside it. The machine names the files, so `build.dockerfile` is always `Dockerfile`.
- `context` is the repository root: `..` from `.devcontainer`, and `../..` from `.devcontainer/luna`.
- Leave `devcontainer` out only when the repository has a devcontainer that the machine applies whole and that lacks nothing.
- Nothing builds before a person approves the exact text of the Dockerfile. Keep it short and plain, because the person reads every line.

## Rules
- {{> read-only-stage}}
- The machine saves the approved config as the settings of this repository. It opens a pull request with `luna.yaml` and the devcontainer files. People read both. Do not put a secret value in the config or in the Dockerfile: use a reference (`env:NAME`) or a throwaway local value.
- Do not set `sandbox.image.base`. The devcontainer names the image.
- You may fetch the public documentation of a tool from the web. Fetch nothing else.

## Answer
- `kind`: `proposal` or `escalated`.
- `summary`: one paragraph on what the repository is and how it is checked.
- `config`: the file as data, in the shape above.
- `devcontainer`: the folder and the texts of its files, in the shape above.
- `notes[]`: each point that you could not settle but could still propose around, one line each, for the person to check. Say here what you translated or left out of a devcontainer of the repository.
- On `escalated`: write `summary`, `reason` and `options[]`. Set `escalation` to `other`.
