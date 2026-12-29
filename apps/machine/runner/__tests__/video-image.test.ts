import { readFileSync, readdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";

const machineDir = join(dirname(fileURLToPath(import.meta.url)), "..", "..");

describe("where the video tools load Playwright from", () => {
  it("is the folder that the QA image installs it in: from another one the cards job fails, and each film falls back to captures", () => {
    expect(readFileSync(join(machineDir, "runner-qa", "Dockerfile"), "utf8")).toContain("/opt/luna");
    const tools = join(machineDir, "runner-video", "tools");
    const roots = readdirSync(tools).filter((name) => name.endsWith(".ts")).flatMap((name) => [...readFileSync(join(tools, name), "utf8").matchAll(/createRequire\("([^"]+)"\)/g)].map((m) => m[1]));
    expect(roots).toEqual(["/opt/luna/lib/node_modules/"]);
  });
});
