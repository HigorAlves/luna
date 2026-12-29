# RFC 0020 — QA evidence for APIs and kept specs: a Swagger run, Playwright Test specs, a healer and a working upload

- **Author:** Higor Alves
- **Status:** Accepted (2026-12-29)
- **Created:** 2026-12-28
- **Discussion:** the PR that adds this file
- **Related:** [RFC 0005](./0005-software-factory-v1-5.md) (typed decisions and the video Evidence Pack), [RFC 0009](./0009-sandbox-state-of-the-art.md) (the app's container and its network), [RFC 0013](./0013-designer-agents.md) (the steps after a browser run), [RFC 0015](./0015-headless-backend-for-luna-notch.md) (settings live in the machine)

## Summary

An API change gets a video. When a repository names its Swagger page, the browser run drives that page for each approved scenario, and Evidence makes the same film as for a UI change.

The browser run writes Playwright Test specs, one for each scenario. The machine keeps them for the card. A new healer pack repairs a spec that failed because of the spec, within a rule that the machine checks.

The Evidence video reaches the Artifacts tab of the PR with a person's token.

## Context

- The `e2e` stage skips a repository with no web package ("no web surface detected"). Evidence then shows a terminal capture or text, also for an API that a person could watch on its Swagger page.
- The QA agent writes one throwaway script, `/out/files/qa/pw/run.mjs`, on each run. It corrects a failing scenario itself, at most 3 times. The next attempt starts from nothing.
- The `recording` pack writes a second spec for the film, from `steps.jsonl`.
- The film replay gets a QA target or nothing. With no target it starts the `dev` script itself, with no services and no seed. An app that needs a database cannot be filmed.
- `uploadPrMedia` asks GitHub for an upload permit first. GitHub gives a permit only to a GitHub Actions token. With a person's token it answers 404, and each upload falls back to the draft release.
- Jev is a decision model: typed questions about a state, with no tools. It is one of the engines of the decision packs, such as `evidence_format` (the evidence format) and `e2e_failure_cause` (the cause of a failed browser run). The measured default of each pack is in `decision-defaults.json`. A decision pack cannot drive a browser.
- Playwright Test Agents are three agent definitions for Claude Code, VS Code, Codex and OpenCode: a planner, a generator and a healer. They need Playwright's MCP tools, and Playwright says to make them again on each upgrade.

## Goals

- A video for a frontend change, and for an API change in a repository that serves a Swagger page.
- Text evidence for the rest, as today.
- A browser run that keeps its specs between attempts and repairs a spec without a person.
- A healed spec keeps every assertion, its matcher and its expected value, as the spec that failed.
- The video on the Artifacts tab of the PR.
- Each new key is a project setting: in `luna.yaml`, through the API and in Luna.

## Non-goals

- No decision pack judges a recording. The decision packs decide the format and the cause, as before.
- No Swagger UI in the QA image. A repository with only an OpenAPI file gets text evidence.
- No Testcontainers library, and no Docker socket in a stage container.
- No vendored Playwright agent files, and no Playwright MCP server in a stage.
- No spec is written in the repository. Build does not write browser tests.
- No new scenario layer.
- No change to the terminal capture.
- No probe for a Swagger page at known paths.

## Decisions

### Playwright Test specs

The `playwright-qa` skill changes from one Node script to Playwright Test.

- The agent writes `/out/files/qa/pw/<n>-<slug>.spec.ts`, one file and one `test()` for each approved scenario. The test title is the scenario title, copied without a change.
- The QA image owns the config, `/usr/local/lib/qa-playwright.config.mjs`: video, trace and screenshot on, the proxy from `HTTPS_PROXY`, the browser `/usr/local/bin/chromium-qa`, one worker, no retry and no `.only`.
- The agent runs `qa-playwright`, a command of the image that runs the specs with that config. The command lists of `e2e` and `e2e_heal` have it. A stage may name no path outside its roots, so the agent cannot name the config itself.
- A spec has no helper function. No assertion is in a `try`. No test has `test.skip`, `test.fixme`, `test.fail` or `.only`. The skill states these rules, and the guard of the healer relies on them.
- The config runs only a file with the name `<n>-<slug>.spec.ts`. The specs run in the order of their file names, so a spec never needs what another spec did.
- The QA image owns a reporter, `/usr/local/lib/qa-reporter.mjs`. It copies each scenario's trace and screenshot under the names of the packet, joins the videos into `qa-recording.webm`, and writes `pw/results.json`: each scenario's status, its error and the second where it starts in the recording.
- The reporter removes Playwright's own output folder when the run ends. Its raw pictures would take the places of the scenarios' pictures in Evidence.
- The agent writes `steps.md`, `steps.jsonl` and `qa-manifest.json` from `results.json`. It runs no `ffmpeg` line and measures no video.
- The packet keeps the names that Evidence reads: `qa-recording.webm`, `scenario-<n>-<slug>.png` and `trace-<n>.zip`. This driver writes no HAR and no console log: each test has a browser context of its own, and the trace holds the console and the network.
- `agent-browser` stays the fallback driver. An image with no config makes the skill return `fallback`.

### Kept specs

The specs of a run stay in the run's folder on the machine's disk, under `<state>/runs/<run>/out/files/qa/pw/`.

- The machine reads them through the bounded reader: regular files with the image's names only, never a link. It reads no spec when a part of the folder's path is a link, and it lists at most 1000 names.
- The number in a spec's name is the place of its scenario in the prompt. The machine names the scenario by that number, not by the title that the run wrote.
- For a heal, it clears the run's folder and writes the specs back. The healer starts from the specs alone, and edits them as files.
- The prompt carries only the name of each spec, its scenario and the error of the last run (`context.qaSpecs`). The text of a spec does not ride in the prompt.
- An error is a page's text. The prompt renders it as data, like every declared-foreign variable.
- The next browser run of a card starts from the specs of its last one. The machine reads them from the files that it ingested of that run (`<state>/runs/<run>/files/qa/pw/`), copies them into the new run's folder and lists them in the prompt.
- A spec is carried over only while the plan still has its scenario under its number, with the same title. A plan that was approved again can give a number to another scenario.
- A spec that the guard refused is not carried over, and no spec of a heal that ended with no verdict is.
- A re-run after an environment flake keeps the specs of the attempt that failed.
- The film replay gets the specs of the browser run read-only (see "The film").
- The worktree is not changed. Nothing after Verify may change it.

### The healer

A new agent pack, `e2e_heal`, with the role `spec-healer` and the prompt `e2e_heal.md`. It runs on `claude:sonnet` at effort `medium`, with the access of `e2e`.

- It runs in the `e2e` stage. A heal round is a whole browser run: the cause is judged after the app of the failed run is closed, so each round opens a new app, as the re-run after a flake does.
- It runs only when the cause of the run is `test_bug`. A `product_bug` goes back to Build as today. An `env_flake` gets its re-run as today.
- The cause of a run is one word, from the answer of `e2e_failure_cause` for each failed scenario. It is `product_bug` when any scenario has that cause, and `env_flake` when each scenario has that cause. Else it is `test_bug`.
- A run with a `test_bug` scenario and an `env_flake` scenario is thus healed whole.
- It gets the specs of the failed run and their errors. It may change a locator or a wait, then it runs each scenario again and writes the QA files.
- It answers as the browser run does, with one more field: `healed: [{ scenario, change }]`.
- One browser run gets at most `verify.e2e.heal_rounds` rounds. The default is 2. The range is 0 to 5, and 0 turns the healer off.
- A healed run that fails is judged again. Another round starts only when its cause is `test_bug` again.
- After the last round, the card goes back to Build with the findings and the cause, as a `test_bug` does today.
- A heal run that crashes, stops for a person or cannot be judged repairs nothing. The failure that started it goes back to Build.
- A healed scenario has `healed: true` on its manifest row. The Evidence Pack shows the mark.

The machine checks each heal with a pure rule, `healGuard(before, after)`:

- Each `expect` keeps its matcher and its expected value, and the assertions keep their order.
- The subject of an assertion, a locator, may change. It may not become a fixed value.
- Each assertion stays in the same blocks and calls, and behind the same words: an `await` stays, and no `if` or callback comes around it.
- A name that a matcher compares with keeps its value.
- No assertion is added or removed.
- The test titles are the same.
- The spec has no `skip`, `fixme`, `fail`, `only`, `retries`, `try`, `.catch(`, `return`, `break` or `continue` that it did not have.
- The spec has no new `.or(`, `.extend(`, `route`, `fulfill`, `setContent`, `evaluate` or `addInitScript`. The page is the app's own.
- A `timeout` inside a matcher is a part of the assertion. A longer wait goes before the assertion.

The rule reads the two texts. It does not build a syntax tree. It can refuse an honest repair; the card then goes back to Build, as before the healer.

A heal that breaks the rule is refused, and so is a heal that deletes a spec or writes a new one. The scenario is then `fail`, whatever the healer answered, and the finding names the rule.

### The Swagger run

A new key, `verify.e2e.api.docs`, holds the path of the Swagger page on the started app, for example `/docs`. The setup pack and the `setup` skill propose it when the repository serves one.

The `e2e` stage runs for a repository with no web package when all of these are true:

- The key is set.
- The repository has a way to start the app: `verify.e2e.start`, `verify.e2e.deploy` or a QA target.
- At least one approved scenario has the layer `e2e`.

The test designer learns that the repository has a Swagger page. It gives the layer `e2e` to a scenario that an HTTP caller can see. A plan with no such scenario skips the browser run, with the reason on the record.

The agent drives the page as a person does: it opens the path, expands the operation, uses "Try it out" and "Execute", and asserts the status and the body. A login goes through the Authorize dialog, and the spec reads the value from the environment. One style rule in the spec masks the field of the dialog and hides the "Curl" and "Request URL" blocks, which print the token after "Execute".

The key takes a path of the app only. A browser reads `//host` and `/\host` as another host, so the schema refuses both.

A run that is only for the Swagger page gets no accessibility audit: the markup of that page is not the repository's.

The rule for a repository with a web package does not change: the change must touch a rendered file. When such a repository also names a Swagger page, the prompt sends only the scenarios of the API to that page.

### The evidence format

`evidence_format` stays a typed decision. Its state gets one fact, `apiDocs`: true when the browser run was only for the Swagger page. The browser run records it. The `video` criterion names two cases: a UI or flow change, and an API change that the browser run drove on the Swagger page.

A changed question needs new baselines. `pnpm eval --pack evidence_format --engine <engine> --save-baseline` runs on each engine of `decision-defaults.json`, then `pnpm eval scorecard`. The defaults file changes only from that scorecard.

The eval runs in the stage image, and that image holds the factory code. Build an image from the branch first and pass it with `--image`, or the run measures the old question.

### The film

An API change that gets `video` goes through the same pipeline as a UI change: `video_script`, `recording`, the voice, the cards, `video_qa` and `video_fix`.

- When the repository has `verify.e2e.start`, Evidence opens a new app session for the replay with `openApp`: the install, the services, the seed and the app in its own container. The network of the `recording` sub-run joins the network of the app. Evidence closes the session after the replay.
- The film no longer needs a QA target when a start command exists. A target with `reentrant: false` still gets no film.
- The `recording` pack gets the kept specs read-only at `/evidence/qa-specs`, and their names in its prompt. It takes the actions and the locators of a scene from the spec of its scenario, and adds the narration fixture. The steps of `steps.jsonl` are the fallback for a scenario with no spec.
- The app is started again for each recording, and closed after it. An app that does not start makes the film fall back to captures, with the reason on the pack.

### Posting

`evidence.storage: pr_artifact` stays the default.

`uploadPrMedia` asks for a permit only when `GITHUB_ACTIONS` is `true`. Else it uploads the file directly to `https://uploads.github.com/user-attachments/assets` with `name`, `content_type` and `repository_id`. A refusal still falls back to the release target.

### The settings

The two keys are `verify.e2e.api.docs` and `verify.e2e.heal_rounds`.

- **`luna.yaml`.** Both are in the config schema, with a default and a field number.
- **The API.** `PATCH /projects/{id}/settings` takes each key in `values`, and `POST /projects/{id}/settings/check` reports a bad value. No new route.
- **Luna.** The QA tab of the project sheet gets two typed fields: "Swagger page" and "Spec repair rounds". The rest of `verify` stays in the Advanced tab.

## Alternatives rejected

- **Vendor Playwright's agents.** Luna has the planner's result already: the approved scenarios. Their definitions target an editor loop and need an MCP server that a stage does not have. Each Playwright upgrade would change three prompts that no eval of this repository measures.
- **Specs in the repository, written in Build.** It gives regression tests, but it changes the plan contract and the locked tests. It can follow as its own RFC.
- **HTTP request tests with text evidence.** A person asked for something to watch. The terminal capture already shows the tests of an API.
- **A bundled Swagger UI.** A page that the app does not serve is not what the user of the API sees.
- **A probe for the page.** A guess can film the wrong page. A key is a decision that a person approved.
- **A decision pack as the judge of a recording.** A decision pack reads a state, not a video. The critic pack reads the frames.

## Rollout

One PR for this RFC, then one or more for each part. Each PR passes the checks alone.

| # | Part | Contents |
|---|---|---|
| 0 | The record | This RFC |
| 1 | Posting | `uploadPrMedia` uploads directly with a person's token |
| 2 | Specs and the healer | The config and the reporter of the QA image, the skill, the guard, `context.qaSpecs`, `e2e_heal`, `verify.e2e.heal_rounds` and its API tests |
| 3 | The Swagger run | `verify.e2e.api.docs` and its API tests, the stage's rule, the designer's prompt, the `apiDocs` fact, the new measure |
| 4 | The film | The app session of the replay, the kept spec as the source of the steps |
| 5 | Luna | The two fields of the QA tab |

## Risks

- **The guard reads text.** A helper function that holds an assertion passes the rule when the healer changes the helper. A new name that holds a fixed value can become the subject of an assertion. The skill forbids a helper, and the spec has one `test()` in one file, but the rule itself does not run the code.
- **A healed spec can find the wrong element.** The assertions are the same, so the scenario still proves its `then`. The mark on the row tells a person to look.
- **A Swagger page that loads its script from a CDN.** The page of this repository's own machine does. In the sandbox that host must be in `sandbox.egress.allow`, or the page stays empty.
- **A token on the film.** A Swagger page prints a token in the field of the Authorize dialog. After "Execute" it prints the token again in its "Curl" and "Request URL" blocks. The style rule of the skill hides the three. On the film, the machine also looks for each secret value that it gave the app. One run on this repository's own page confirmed it with a test token (2026-12-29). The frames still go through the pattern check and `frame_privacy`. The trace of a run records what a spec fills, as it did before this RFC.
- **The upload address is not a documented API.** GitHub's own `gh-pr-artifact` extension uses it the same way. A change on GitHub's side makes the upload fall back to the release target, as it does today.
- **A second app session costs time.** Evidence starts the app, the services and the seed again for the film. `MACHINE_MAX_PER_STAGE` can hold Evidence to one card at a time where the video image is built.
- **A changed decision question.** The baseline of `evidence_format` is not valid for the new question until `pnpm eval` measures it again.

## What is built (2026-12-29)

| Part | PR | State |
|---|---|---|
| 0 | #327 | This RFC |
| 1 | #328 | Built. One real upload on #328 confirmed it. |
| 2 | #329 (the guard), #330 (the config, the reporter, the skill), #331 (the healer, `verify.e2e.heal_rounds`), #334 (the mark in Evidence), #337 (the kept specs of the next browser run) | Built |
| 3 | #332 (the Swagger run), #336 (the `apiDocs` fact and the new baselines) | Built |
| 4 | #338, and #339 for three defects that stopped each film | Built |
| 5 | #333 | Built |

What differs from the first text of this RFC, and what is open:

- **The default of `evidence_format`** is now `codex:luna`, with `claude:haiku` as its fallback. The owner decided it on the new baselines.
- **A preview gets no film.** A repository with `verify.e2e.deploy` has a browser run on its preview, which is no QA target of `luna.yaml`. Only a start command, or a QA target, gives a film.
- **The recorder copies from a kept spec; it does not run it.** The demo spec stays a plain Node script with the narration fixture.
- **Luna.** The QA tab is the one editor of the two keys: the Advanced tab does not show them and refuses them in its text.
- **The `e2e` eval passed 4 of 4 with the new driver** (2026-12-29). Its first run passed too, but by the fallback driver: the path guard of the stage had refused the run of the specs. A pass of this eval does not say which driver ran, so read the packet.
- **A real run on a sample repository** (2026-12-29) used the machine's own stages, real models and real containers. The healer repaired a wrong locator, and the guard accepted it. The second browser run of the card used the specs of the first and wrote none.
- **A film no longer needs the critic's pass.** No film of the real run passed its critic, though each measured clean. The owner decided on 2026-12-29 that such a film is published with the critic's points, when no defect is a P0.
- **A big ticket films its first 8 browser scenarios.** The last scene lists every scenario with its result, and says which ones are not filmed.
- **No real ticket has run any of this.**
