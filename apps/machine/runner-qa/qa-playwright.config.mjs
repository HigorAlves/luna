// The Playwright Test config of the QA image (RFC 0020): `npx playwright test --config /usr/local/lib/qa-playwright.config.mjs`. The e2e agent
// writes the specs under /out/files/qa/pw/ and nothing else: the browser, the proxy, the recording and the names of the files are decided here,
// the same on each run. One worker and no retry: a scenario runs once, in the order of its number, and a failure is what the run saw.
import { createRequire } from "node:module";

const { defineConfig } = createRequire(import.meta.url)("/opt/luna/lib/node_modules/playwright/test");
const dir = process.env.QA_DIR ?? "/out/files/qa";
const proxy = process.env.HTTPS_PROXY;
const bypass = (process.env.NO_PROXY ?? "").split(",").map((name) => name.trim()).filter(Boolean).join(",");

export default defineConfig({
  testDir: `${dir}/pw`,
  testMatch: /\d+-[a-z0-9-]+\.spec\.[cm]?[jt]s$/,
  outputDir: `${dir}/pw/results`,
  workers: 1,
  fullyParallel: false,
  retries: 0,
  forbidOnly: true,
  reporter: [["line"], ["/usr/local/lib/qa-reporter.mjs"]],
  use: {
    video: "on",
    trace: "on",
    screenshot: "on",
    // chromium-qa turns the encrypted ClientHello off: the egress proxy closes a connection that sends one.
    launchOptions: { executablePath: "/usr/local/bin/chromium-qa" },
    ...(proxy ? { proxy: { server: proxy, ...(bypass ? { bypass } : {}) } } : {}),
  },
});
