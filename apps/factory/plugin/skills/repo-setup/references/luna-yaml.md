# luna.yaml: the keys a setup touches

The full reference is `docs/configuration.md` in the Luna repository (https://github.com/HigorAlves/luna/blob/main/docs/configuration.md).
The machine's check is the authority. When this page and the check disagree, the check wins.

Every key is optional. Durations are `30m`, `4h`, `3d` or `off`.

## What the repository decides

```yaml
checks:                        # what a maintainer runs before merging; fast to slow
  - name: unit                 # the label the board shows
    run: pnpm test             # one shell line (sh -c), the non-watch form
    cwd: web                   # omit for the repo root
    paths: ["web/**"]          # run only for a change under these; omit to always run. Also what a fix round may skip: see check-splitting.md
    coverage: coverage/lcov.info   # optional: an lcov report the run writes, relative to cwd
    minutes: 4                 # optional: how long it takes; feeds the checks budget (the sum plus half again)
services:                      # what the checks need beside them; the key is the hostname
  postgres:
    image: postgres:16
    env: { POSTGRES_USER: app, POSTGRES_PASSWORD: app, POSTGRES_DB: app }   # throwaway local values only
    ready: pg_isready -U app
    exports: { DATABASE_URL: "postgres://app:app@postgres:5432/app" }   # env the checks and stages get; a Testcontainers setup reads its URL from here
toolchains: { node: "24", rust: "1.99" }   # compared with the image's versions. An exact pin that differs stops a ticket; a range that differs is a note
verify:
  e2e:
    start:                     # how the browser check starts the app from a ticket's branch (repos with pages, or an API with a Swagger page)
      command: "pnpm --filter web dev --hostname 0.0.0.0 --port 3000"
      port: 3000               # default 3000
      ready: /                 # default /
      ready_timeout_s: 180     # default 120
      secrets: []              # names of secrets the app needs, read from the machine's secrets; a draft proof starts no app that names one
    api:
      docs: /docs              # the path of the Swagger page that the started app serves; with it the browser check also drives an API change on that page (needs start, a preview or a QA target)
                               # a page that loads its script from another host (cdn.jsdelivr.net, unpkg.com) needs that host in sandbox.egress.allow
    heal_rounds: 2             # how many times the machine may repair a browser test that failed because of the test, not the app; 0 to 5, default 2, 0 is never
sandbox:
  egress:
    allow: [fonts.googleapis.com]   # hosts beyond the lockfiles' registries and GitHub; `host`, `host:port` or `*.suffix`
  cpu: 2                       # per container; default 2
  memory_gb: 4                 # default 4
  prepare:                     # at most 10 shell lines, run once after the install in every clone, no secret
    - cp config/example.cfg config/local.cfg   # what CI writes before the tests and a gitignored file holds
  # image: { base: "python:3.11-bookworm" }   # leave it out: the devcontainer names the image (devcontainer.md)
```

The machine keeps two names for itself. Call no service and no check `luna-app`, and call no check `agent smoke`.

## What the person decides

```yaml
policy:
  qa: web                      # web: the browser check runs when a change renders; none: never
  monthly_budget_usd: 40       # this repo's tickets park once the month has cost this much
  auto_approve_plan_minutes: 15   # default 10, or `off`: a low-risk plan whose checks all passed is approved by itself after this long
  max_concurrent: 1            # tickets this repo may run at once
  holdout_cases: false         # true keeps the scenarios away from the implementer
  auto_resolve: safe           # default; off, or wide: what the machine may do by itself at a stop
plan:
  approvers: { low: 1, medium: 1, high: 1, outside_owning_team: true }
ship:
  auto_merge: medium_when_review_required   # off | low | medium | medium_when_review_required (the default)
  preview: off
security:                      # the scan of each change for secrets, vulnerable packages, bad settings and unsafe code; on without this section
  scan: block                  # block (the default): a new serious finding goes back to Build | notes | off
  block_severity: high         # critical | high | medium | low; a secret always counts
  tools: [gitleaks, osv, trivy, semgrep]
  daily_scan: on               # the default branch, once a day: each serious finding becomes a ticket
sla:
  gate: 2d                     # a gate waiting on a person
  cycle: 3d                    # created to closed
engines:                       # a pack's engine in this repo, over its default
  verifying: codex:sol
qa_targets:                    # where the browser check may drive a deployed app; the credential is a reference, never a value
  - { name: staging, url: https://stg.example.com, credential: env:QA_PASSWORD, reentrant: false }
freeze:
  - { from: "2026-12-20", to: "2027-01-03", reason: "holiday freeze" }
```

`jira`, `conversation`, `tickets`, `triage`, `scoring`, `fast_lane`, `size`, `build` and `evidence` keep their defaults.
Write one only when the person asks for it, and read `docs/configuration.md` first.
