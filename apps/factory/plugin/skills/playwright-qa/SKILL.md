---
name: playwright-qa
description: The Playwright driver of browser-qa, a spec for each scenario, and the files of the run
when_to_use: Use when browser-qa chooses Playwright.
---

# Playwright QA

Each command here is one simple command on the allow-list of the stage: no `cd`, no `export`, no `$(...)` and no subshell. Write files only in the folders that your prompt allows. For the e2e stage, that is `/out/files/qa/`.

## 0. Preconditions

- `command -v node` and `command -v npx` must succeed. Else write `Playwright unavailable (node missing)` in `steps.md` and return `fallback`. Do not install Node.
- Do not install Playwright or a browser: the image has them. Do not write in the worktree.
- Do not write a Playwright config. The image has one: `/usr/local/lib/qa-playwright.config.mjs`. It sets the browser, the proxy, the video, the trace and the screenshot.

## 1. Write the specs

Write one spec for each approved scenario with the Write tool: `/out/files/qa/pw/<n>-<slug>.spec.ts`.

When the folder has a spec already, the machine put it there from the last run of this ticket. Read it first. Keep it when it still proves its scenario, and write no second spec for that scenario.

- `<n>` is the number of the scenario in the order of the prompt. The first one is 1.
- `<slug>` is the scenario title in lowercase letters, digits and `-`. Use 60 characters at most.

```ts
import { test, expect } from "/opt/luna/lib/node_modules/playwright/test";

test.use({ baseURL: "<base URL>" });

test("<scenario title>", async ({ page }) => {
  await page.goto("/cart");
  await page.getByLabel("Coupon").fill("SAVE10");
  await page.getByRole("button", { name: "Apply" }).click();
  await expect(page.getByTestId("total")).toHaveText("$90.00");
});
```

- Write one `test()` in each file. Its title is the scenario title, copied without a change.
- Prove the `then` of the scenario with `expect`. A spec with no `expect` proves nothing.
- Find an element by its role, its label or its test id. Use a CSS selector only when the page gives nothing else.
- End the test at the moment that shows the result. The config takes the screenshot of the scenario there.
- For a design capture, import `capture` from `/usr/local/lib/qa-capture.mjs`. Call it in the test at the moment that shows the state, as the prompt says.
- For a login, read the credential from `process.env.<VARIABLE>`, as the prompt says.
- Do not use `test.skip`, `test.fixme`, `test.fail` or `.only`. Do not put an assertion in a `try` or in a helper function.

## 2. Run the specs

Run `npx playwright test --config /usr/local/lib/qa-playwright.config.mjs`. It runs each spec once, in the order of the file names: `10-…` runs before `2-…`.

- A spec starts from its own first step. It never needs what another spec did.
- A file with another name does not run. "No tests found" means that a name is wrong.

Then read `/out/files/qa/pw/results.json`. For each scenario it has `status`, `error`, `screenshot`, `trace` and `start`.

- The paths under `pw/results/` that Playwright prints are gone when the run ends. Use the files that `results.json` names.
- `passed` is the result `pass` in the manifest.
- `failed` and `timedOut` are the result `fail`.
- Another status, or no row for a scenario, is the result `partial`. Give the reason in `note`.

When a scenario fails because of the spec (a locator, a wait), correct the spec and run the command again.

- Change only how the spec finds an element and how long it waits. Do not change, add or remove an `expect`.
- Correct each scenario at most 3 times. A scenario that still fails is `fail`.
- The last run must be a run of all the specs, so the files hold each scenario.

When the app is wrong and not the spec, the scenario is `fail`. Write what happens in its `note`.

## 3. The recording

The run joins the videos of the scenarios into `/out/files/qa/qa-recording.webm`. Do not run `ffmpeg` for it.

- `recording` in `results.json` is the file name of the joined recording.
- `start` of a scenario is the second where it starts. Copy it into the `start` of its chapter.
- When `recording` is `null`, write no `video` in the manifest. Say in `steps.md` that the run left no recording.

## 4. Files of this driver

The run writes these files:

- `qa-recording.webm`, the joined recording.
- For each scenario: `scenario-<n>-<slug>.png` and `trace-<n>.zip`. The trace holds the console and the network of the scenario.
- `pw/results.json`.

You write these files:

- The specs under `pw/`.
- `steps.md` with one `### Scenario <n> — <title>` section for each scenario, `steps.jsonl` and `qa-manifest.json`, as the prompt says. Write the rows of `steps.jsonl` from the actions of each spec.

In a manifest row, `evidence[]` holds the file names `qa-recording.webm`, `trace-<n>.zip` and `scenario-<n>-<slug>.png`. The chapter's `start` gives the time.

## 5. A scenario of an API, on its Swagger page

Use this section when your prompt names a Swagger page. Drive each scenario of the API on that page, as a person who calls the API by hand does.

```ts
test("<scenario title>", async ({ page }) => {
  await page.goto("<the path of the Swagger page>");
  await page.addStyleTag({ content: ".auth-container input { -webkit-text-security: disc !important; } .curl-command, .request-url { display: none !important; }" });
  const operation = page
    .locator(".opblock", { has: page.locator(".opblock-summary-path", { hasText: /^\/orders$/ }) })
    .filter({ has: page.locator(".opblock-summary-method", { hasText: "GET" }) });
  await operation.locator(".opblock-summary-control").click();
  await operation.getByRole("button", { name: "Try it out" }).click();
  await operation.getByRole("button", { name: "Execute" }).click();
  const answer = operation.locator(".live-responses-table tr.response");
  await expect(answer.locator(".response-col_status")).toHaveText(/^200/);
  await expect(answer.locator(".response-col_description")).toContainText('"total": 90');
  await answer.scrollIntoViewIfNeeded();
});
```

- Find the operation by its path and its method.
- Open the page first and look at it. A page can differ from this example: correct the locators to what you see.
- Fill a parameter or a request body in its field on the page, after "Try it out".
- Assert the status and the body in the row of the answer: `tr.response` in `.live-responses-table`.
- Scroll the answer into view last. The screenshot and the end of the video then show it.
- Do not call the API with `request` or `fetch` in the spec. The recording must show the call on the page.
- Keep the `addStyleTag` line after each `goto`. The page prints a token in three places: the field of the dialog, the "Curl" block and the "Request URL" block. The line hides them from the video and the screenshot.
- A page that loads its script from another host stays empty when the sandbox blocks that host. Then escalate and name that host: a person adds it to `sandbox.egress.allow`.

For a token, use the dialog of the "Authorize" button, before the operation:

```ts
await page.locator(".auth-wrapper .btn.authorize").click();
const scheme = page.locator(".modal-ux .auth-container", { hasText: "<the name of the scheme>" });
await scheme.locator("input").fill(process.env.<VARIABLE>);
await scheme.locator("button.authorize").click();
await expect(scheme.getByText("Authorized")).toBeVisible();
await scheme.locator("button.btn-done").click();
```

- The dialog has one block for each scheme. Find yours by the name that the block shows.
- Find the two buttons by their class. The accessible name of the first is "Apply credentials", not "Authorize".
- Read the token from `process.env.<VARIABLE>`, as the prompt says. Do not write it in the spec and do not print it.

## 6. Fallback

When the run cannot start (the config is missing, Playwright cannot be loaded, the browser does not start), return `fallback` with the reason. The run goes on with `agent-browser`.
