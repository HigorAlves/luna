# RFC 0021 — Security scanners in Build, Verify and code review

- **Author:** Higor Alves
- **Status:** Accepted (2026-12-29); the last section says what is built
- **Created:** 2026-12-29
- **Discussion:** the PR that adds this file
- **Related:** [RFC 0008](./0008-manager-and-compliance-agents.md) (alerts become tickets), [RFC 0009](./0009-sandbox-state-of-the-art.md) (the sandbox), [RFC 0015](./0015-headless-backend-for-luna-notch.md) (settings live in the machine)

## Summary

The machine runs four scanners on each change: `gitleaks`, `osv-scanner`, `trivy` and `semgrep`. A new serious problem sends a ticket back to Build. Code review gets the same results. A daily scan of each default branch makes tickets for the problems that a project already has.

## Context

- Luna has no scanner. The passes `review_security`, `review_supply` and `review_iac` are models that read a diff. They have no network and no database of known vulnerabilities.
- Build has one text rule for secrets, in `scope_check`. It reads the added lines for a few shapes.
- Build pushes its checkpoints to the remote after each green slice. Nothing else looks for a secret before that push.
- Dependabot and code scanning alerts become tickets every 6 hours. A project with neither gets no ticket.

## Goals

- A secret does not leave the machine in a push of Luna's.
- A change that adds a serious problem does not pass Verify.
- An old problem of the project does not stop a ticket.
- An agent cannot hide a finding from the scan.
- No code and no package name leaves the machine for a scan.
- Each key is a project setting: in `luna.yaml`, through the API and in Luna.

## Non-goals

- No licence check. `osv-scanner` needs the network for it, and `review_supply` reads `review.licenses`.
- No scan of the image of a project. Luna scans its own images in CI.
- No Semgrep rules in this repository or in an image. Their licence forbids it.
- No model decides what a scanner found, or which findings are duplicates.

## Decisions

### The tools

| Tool | Finds | Reads |
|---|---|---|
| `gitleaks` | Secrets | Each commit of the change |
| `osv-scanner` | Known vulnerabilities | The changed lockfiles |
| `trivy` | Bad settings | Dockerfiles, Terraform, Kubernetes, Helm |
| `semgrep` | Unsafe code patterns | The changed files |

`trivy` does not read lockfiles, because `osv-scanner` does. `semgrep` does not use its rules for Dockerfiles, Terraform and Kubernetes, because `trivy` reads those. So one problem is one finding.

### One scan for each change

The use case `packages/application/src/scan/` scans a head commit against a base commit. The machine starts it, not an agent. It keeps the answer by head, base, tools and database date. Verify thus reuses the scan that Build made of the same commit.

The scan runs in an image of its own, `hardness-runner-scan`, which `build.sh --scan` builds. The container has no network and no credential. It gets the repository's git data and the databases read-only. It exports the files that it needs from both commits, runs the tools, and writes one report.

### The databases

The machine downloads the data once a day into `<state>/scan-db/` and mounts it read-only. The addresses are fixed in the code. A request names an ecosystem or a rule pack, never a project.

- **OSV:** one archive for each ecosystem, about 315 MB together on 2026-12-29. A file that did not change is not downloaded again.
- **Semgrep:** the public pack `p/default`.
- **`trivy`:** nothing. Its rules are inside the pinned program.

The licence of the Semgrep rules allows use for "your own internal business purposes" and forbids distribution. So Luna ships no rules, and the docs tell each user where the rules come from. `security.tools` can leave `semgrep` out.

### New problems only

The scan runs on the changed files at the head and at the base, with the same databases. A finding that the base also has is old. It is dropped.

A finding is matched by its tool, its rule, its path and the text of its line. It is not matched by its line number, because a change above it moves the line. A vulnerability is matched by its package and its advisory. So an upgrade that keeps an old advisory adds nothing new.

### What is serious

| Tool | Serious when |
|---|---|
| `gitleaks` | Always |
| `osv-scanner` | The highest CVSS score is at the severity of `security.block_severity` or over |
| `trivy` | Its severity is at `security.block_severity` or over |
| `semgrep` | Its level is `ERROR` and its confidence is not `LOW`. It counts as `high`. |

A serious finding has the severity `security` and stops the ticket. Every other finding is a note.

Two findings go to a person, because Build cannot repair them:

- A vulnerability with no fixed version.
- A secret in an earlier commit of the branch that the last commit removed. The commit still holds it, and Build cannot rewrite commits.

### An agent cannot hide a finding

- The ignore files (`.gitleaks.toml`, `.gitleaksignore`, `.trivyignore`, `osv-scanner.toml`, `.semgrepignore`) come from the base commit. A change to one of them counts after its merge.
- The scan turns off the inline marks `nosemgrep` and `gitleaks:allow`. An old marked line is at the base too, so it is not new.
- `trivy` has no switch for its inline mark. A `trivy:ignore` that the change adds is a finding of its own.

### A secret is never shown

`gitleaks` runs with `--redact=100`. The report holds the rule, the path, the line number and the commit. The text of the line is not kept. The match key is a keyed hash, so nobody can guess a short secret from it.

### A scan that cannot run

A tool that fails, or that has no database, is a visible note: "not scanned", with the reason. It does not stop the ticket. The report has a state for each tool, so "no finding" and "not scanned" are never the same.

- `gitleaks` answers "no leaks found" with exit code 0 for a commit range that does not exist. The scan checks both commits first.
- `osv-scanner` answers 127 with no database and 128 with no lockfile.
- `osv-scanner` offline reads no manifest without a lockfile. That is a note too.

### Build

- `gitleaks` runs before each checkpoint push. With a secret, the machine does not push. The run gets a note.
- The four tools run at the end of Build. A serious finding goes back to the implementer one time. After that round, Verify decides.

### Verify

The findings join the findings of the review before the verdict. The report and the PR text have one line for each tool.

### Code review

- A serious finding joins the review directly. The decisions `finding_confirm` and `finding_classify` do not read it, so no model can drop it or lower it.
- The other findings go to the pass that knows them: code to `review_security`, vulnerabilities to `review_supply`, settings to `review_iac`. They are data in the prompt. The pass says which of them are real.

### Exceptions

A person accepts a finding on a ticket, with a reason: it is a false alarm, or it is real and allowed. The machine keeps the exception for the project, by the match key of the finding. The next scans do not report it. The project's settings list the exceptions, and a person can remove one.

### The daily scan

Once a day the machine scans the whole tree of each default branch. High and critical findings, and secrets, go through the triage that GitHub alerts use: the policy, the deadline, the safety screen and the ticket. An alert that is gone closes as a GitHub alert does. A project gets at most 10 new tickets a day, the most severe first. The scan reads the tree, not the history.

A script removes the duplicates:

1. A vulnerability that shares a CVE or GHSA id with an open Dependabot alert, for the same package and folder, is dropped. Dependabot can name `package.json` where the scan reads the lockfile beside it. When the ticket of the scan is there first, the later alert of GitHub gets no ticket.
2. The vulnerabilities of one package in one manifest are one ticket, because one upgrade repairs them.
3. A code finding with the file and the CWE of an open code scanning alert is dropped.
4. The findings of one rule in one file are one ticket.

The daily scan obeys the inline marks, because a person merged them.

The `gitleaks` rule `generic-api-key` knows no key's shape. It guesses from how random a text looks. On this repository it made 8 of the first 10 tickets, mostly for test data. So its findings are `high`, not `critical`, and they come last in the order of the day. They still block a change.

### The settings

| Key | Values | Default |
|---|---|---|
| `security.scan` | `block`, `notes`, `off` | `block` |
| `security.block_severity` | `critical`, `high`, `medium`, `low` | `high` |
| `security.tools` | a list of the four | all four |
| `security.daily_scan` | `on`, `off` | `on` |

`MACHINE_SECURITY_SCAN=off` turns the scan off for the whole machine.

## Alternatives rejected

- **The tools in the stage image, run by an agent.** An agent can skip a run or read it wrongly. The stage image has 4.9 GB already.
- **A check in each project's `checks`.** Each project must write it, and an agent's change can edit what it reads.
- **`osv.dev` and Semgrep's service online.** They get the names of the packages, and a private package has a private name.
- **A decision pack for duplicates.** An advisory has an id. An exact match needs no model.
- **All findings block.** The first ticket of a project would stop for years of old problems.

## Rollout

One PR for each part. Each PR passes the checks alone.

| # | Part |
|---|---|
| 0 | This RFC |
| 1 | The scan image |
| 2 | The settings and the rules |
| 3 | The databases and the use case |
| 4 | Build and Verify |
| 5 | Code review |
| 6 | Exceptions |
| 7 | The daily scan |
| 8 | Luna: the settings tab and the button |
| 9 | Luna's own CI |

## Risks

- **`semgrep` can be noisy.** On this repository, its rules gave 100 findings on 2026-12-29. Two of them were serious, and `trivy` or no tool covers those two files now. Other projects are not measured yet.
- **The free Semgrep rules read one file at a time.** They miss a problem that crosses files. The security pass still reads for that.
- **The first daily scan of an old project** can find many problems. The limit of 10 tickets a day holds the flood.
- **The download needs 315 MB.** With no network the machine uses the last copy and says how old it is.

## What is built (2026-12-29)

| Part | PR |
|---|---|
| 0 | #343 |
| 1 | #344 |
| 2 | #345 |
| 3 | #346 |
| 4 | #348 |
| 5 | #349 |
| 6 | #351 |
| 7 | #352 |
| 8 | #353, and the button in #351 |
| 9 | #354 |

What differs from the first text of this RFC, and what is open:

- **The secret check guards each push of a ticket's branch,** not only the checkpoints of Build.
- **No automatic answer passes a gate that the security scan stopped.** A person decides there.
- **`gitleaks` does not read merge commits.** A secret that only a merge commit adds is not found in the change. The daily scan reads the tree, so it finds the secret after the merge.
- **`generic-api-key` blocks a change, and it guesses.** In the measurement below, 4 of the 5 changes that would stop were its false alarms. A person accepts such a finding with the button.
- **The review packs `review_security` and `review_iac` have no evals.** The new data in their prompts is not measured.
- **No real ticket has run any of this.**

The measurement used 75 past changes of three repositories:

| Repository | Median | Slowest | Changes that would stop | False alarms |
|---|---|---|---|---|
| This one | 6.7 s | 36.6 s | 3 | 3 |
| Second | 4.1 s | 17.0 s | 1 | 0 |
| Third | 3.7 s | 28.7 s | 1 | 1 |

A daily scan of a whole tree took 20 to 147 seconds on four repositories.

### The CI of this repository

The job `security` in `.github/workflows/validate.yml` runs `actionlint`, builds the scan image, and scans the change with the same use case as the machine. A serious finding fails the job. The job is not a required check, so a person can merge over a false alarm. The job `fresh-clone` also lists the known problems of the runner image. That list never fails, because Debian's packages change without a commit here.
