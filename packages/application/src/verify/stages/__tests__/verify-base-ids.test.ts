// Verify compares a red check with the base by test id: the base's answer holds the ids of its whole output, so a cut output does not hide them.
import { fsPort } from "@hardness/testing/adapters/fs";
import { gitPort } from "@hardness/testing/adapters/git";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

import { BASE_OUTPUT_CAP } from "@hardness/domain/verify";
import type { ExecResult } from "@application/shared/ports/process.ts";
import type { StageContext } from "@application/shared/ports.ts";
import { verifyRunner } from "../verify.ts";

const BASE = "b".repeat(40);
const failed = (ids: string[]) => ids.map((id) => `FAILED ${id} - AssertionError: x`).join("\n");
const red = (stdout: string): ExecResult => ({ code: 1, stdout, stderr: "" });
const idOf = (i: number) => `tests/test_${i}.py::t`;

function machine(answer: (cwd: string, args: string[]) => ExecResult) {
  const calls: Array<{ cwd: string; line: string }> = [];
  const runner = verifyRunner({ git: gitPort, fs: fsPort,
    exec: async (_command: string, args: string[], options?: { cwd?: string }) => {
      calls.push({ cwd: options?.cwd ?? "", line: args.join(" ") });
      return answer(options?.cwd ?? "", args);
    },
    runPack: null,
    stateDir: mkdtempSync(join(tmpdir(), "verify-ids-")),
    gitIdentity: async () => ({ name: "a", email: "a@b" }),
    changedPaths: async () => null,
    imageOf: async () => "sha256:image",
    policy: async () => ({ checks: [{ name: "pytest", run: "pytest -q" }] as never, services: {} }),
    baseline: { base: async () => BASE, clone: async () => ({ path: "/base" }), remove: async () => {} },
  });
  const context = { task: { id: "t1", branch: "task/x", worktreePath: "/card", repoPath: "/repos/app" }, stage: "verifying", attempt: 1, runId: "run-1", approvals: [], signal: new AbortController().signal } as unknown as StageContext;
  return { run: () => runner(context), calls };
}

describe("Verify's compare with the base, by test id", () => {
  it("calls a failure the base's when its tests are in the ids of the whole base output, though that output was cut", async () => {
    const ids = [0, 1, 2].map(idOf);
    const t = machine((cwd) => red(cwd === "/base" ? `${failed(ids)}\n${"x".repeat(BASE_OUTPUT_CAP)}\n== 3 failed ==` : failed(ids)));
    const result = await t.run();
    expect(result.outcome).toBe("pass");
    expect(result.detail).toMatchObject({ redOnBase: [{ name: "pytest" }] });
  });

  it("keeps a test that fails only on the change as the change's, names it, and puts it before the end of the output", async () => {
    const t = machine((cwd) => red(cwd === "/base" ? failed([idOf(0)]) : failed([idOf(0), idOf(1)])));
    const result = await t.run();
    expect(result.outcome).toBe("fail");
    const [check] = result.detail!.failed as Array<{ only: string[]; tail: string }>;
    expect(check!.only).toEqual([`FAILED ${idOf(1)} - AssertionError: x`]);
    expect(check!.tail).toMatch(/^Only on this change, not on the base:\nFAILED tests\/test_1.py::t[^\n]*\n\nThe end of the output:\n/);
  });
});

describe("Verify's rerun of the tests only the change fails, when too many files fail to name them", () => {
  const many = Array.from({ length: 25 }, (_, i) => idOf(i));
  const base = failed(many.slice(0, 24));
  const onlyOwn = idOf(24);

  it("runs only those test ids on the change, and a failure that passes there is a flake, not the change's", async () => {
    const t = machine((cwd, args) => (cwd === "/base" ? red(base) : args.join(" ").includes(onlyOwn) && !args.join(" ").includes(idOf(0)) ? { code: 0, stdout: "ok", stderr: "" } : red(failed(many))));
    const result = await t.run();
    expect(result.outcome).toBe("pass");
    expect(result.detail).toMatchObject({ flaky: [{ name: "pytest", tests: [onlyOwn] }] });
    expect(t.calls.at(-1)).toEqual({ cwd: "/card", line: expect.stringContaining(onlyOwn) });
  });

  it("keeps the failure when it fails again", async () => {
    const t = machine((cwd) => red(cwd === "/base" ? base : failed(many)));
    const result = await t.run();
    expect(result.outcome).toBe("fail");
  });
});
