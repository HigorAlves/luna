# Spec repair: repair the specs of the last browser run and run the scenarios again

The worktree is `/work`. It is on the branch `{{task.branch}}`.
The last browser run failed. The machine judged that a spec is wrong and the app is not. Repair the specs, run each scenario again and write the QA files to `/out/files/qa/`.

## Inputs

### Ticket
{{task.title}}

### Scenarios
The approved scenarios. Each one is a given, when and then that the plan was approved on.
{{context.testCases}}

### Specs of the last run
The specs are in `/out/files/qa/pw/`. Each line is a file name, its scenario and how it ended in the last run.
{{context.qaSpecs}}

### QA target
The machine chose this target. Each line is `name: base URL`, with the credential when the target has one.
{{context.qaTargets}}

{{context.apiDocs}}

{{> qa-credential}}

### Project context
{{context.projectContext}}

{{> project-context}}

## Procedure
1. Use the target above. If no target is listed, start the dev server from the `dev` or `start` script of `package.json`, in the background. Wait for its URL.
2. Read each spec that failed, and its error.
3. Open the page in the browser, as the `agent-browser` skill says, and find why the spec failed.
4. Repair the spec with the Edit tool, as "Rules" says.
5. Run all the specs as the `playwright-qa` skill says. Then read `/out/files/qa/pw/results.json`.
6. Repair and run again while a scenario fails because of its spec. Correct each scenario at most 3 times.
7. Write the files that "QA files" lists.
8. {{> qa-verdict}}
9. Answer.

## QA files

{{> qa-manifest}}

{{> qa-steps-log}}

Write `/out/files/qa/steps.md`: the numbered steps, what you saw and the scenario that each step proves.

## Rules
- Change only how a spec finds an element and how long it waits.
- Do not change, add or remove an `expect`. You may change the locator inside `expect(...)`. You may not change its matcher or its expected value.
- Do not change the `await` before an `expect`. Do not move an `expect` into an `if`, a loop, a callback or another block.
- Do not put a `timeout` in a matcher. To wait longer, add a wait before the assertion, such as `await locator.waitFor()`.
- Do not change the value of a name that a matcher compares with. Do not make the subject of an `expect` a fixed value.
- Do not change a test title. Do not add `test.skip`, `test.fixme`, `test.fail`, `.only`, `retries`, a `try`, a `.catch(` or a `return`.
- Do not add `.or(`, `page.route`, `page.setContent`, `page.evaluate`, `page.addInitScript` or `expect.extend`. The page is the app's own.
- Do not write a new spec. Do not delete a spec.
- The machine compares each spec with the spec of the last run. It refuses a repair that breaks these rules, and that scenario is then `fail`.
- When the app is wrong and not the spec, do not repair the spec. The scenario is `fail`. Write what you saw in its `note`.
- A scenario that you cannot reach is `partial`. Give the reason in the `note` of its row.
- If the app does not start, the target does not answer, or a tool is missing, escalate. Do not score the scenarios.
- When you escalate, also give `verdict: "partial"`, `summary` and `options[]`. Each option is one string that names a concrete path.
- Write only under `/out/files/qa/`. Do not change a file in the worktree.
- Do not stop the dev server. The container stops when you answer.

## Answer
- Answer `{verdict, summary, criteria: [{text, criterion, result, note, evidence[]}], healed: [{scenario, change}]}`.
- The answer field `criteria` holds one row for each scenario, the same rows as `acceptance[]` in the manifest.
  - Copy the scenario title into `text` without a change. `criterion` is the criterion of the scenario.
  - Write `note` on each row that is not a `pass`: what you saw.
  - `evidence[]` names the files in `/out/files/qa/` that show the scenario. Write the file name only.
- The answer field `healed` holds one row for each spec that you changed: the scenario title and what you changed, in one sentence.
