import { readFileSync, readdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";

const machineDir = join(dirname(fileURLToPath(import.meta.url)), "..", "..");

describe("where the video tools load Playwright from", () => {
  it("is the folder that the QA image installs it in: from another one the cards job fails, and each film falls back to captures", () => {
    const dockerfile = readFileSync(join(machineDir, "runner-qa", "Dockerfile"), "utf8");
    // One `npm install -g` installs both packages, so Playwright is in the folder that the image names for axe-core.
    expect(dockerfile).toMatch(/npm install -g[^\n]*"playwright@[^\n]*"axe-core@/);
    const installed = /^ENV QA_AXE_SCRIPT=(.+)axe-core\//m.exec(dockerfile)![1];
    const tools = join(machineDir, "runner-video", "tools");
    const roots = readdirSync(tools).filter((name) => name.endsWith(".ts")).flatMap((name) => [...readFileSync(join(tools, name), "utf8").matchAll(/createRequire\("([^"]+)"\)/g)].map((m) => m[1]));
    expect(roots).toEqual([installed]);
  });
});
