import { describe, expect, it } from "vitest";

import type { StageResult } from "@application/shared/ports.ts";
import { contextOf, found, scanDeps, secretAt } from "@application/scan/__tests__/fixtures.ts";
import { withScanJoin } from "../scan-join.ts";

const review = { path: "src/b.js", line: 1, severity: "nit", title: "a name", body: "", confidence: 1 };
const passed: StageResult = { outcome: "pass", detail: { step: "review", verdict: "pass", summary: "good", findings: [review] }, findings: [review] };
const low = found({ severity: "low", key: "3".repeat(32) });

describe("withScanJoin", () => {
  it("fails Verify for a serious finding, beside the review's own", async () => {
    const out = await withScanJoin(async () => passed, scanDeps([found(), low]))(contextOf());
    expect(out).toMatchObject({ outcome: "fail", detail: { verdict: "fail", security: { serious: 1, notes: 1 }, summary: expect.stringContaining("eval runs text (src/a.js)") } });
    expect(out.findings!.map((f) => [f.path, f.severity, f.review_note ?? false])).toEqual([["src/b.js", "nit", false], ["src/a.js", "security", false], ["src/a.js", "suggestion", true]]);
    expect(out.detail!.findings).toEqual(out.findings);
  });

  it("passes with notes only, and says one line for each tool", async () => {
    const out = await withScanJoin(async () => passed, scanDeps([low]))(contextOf());
    expect(out.outcome).toBe("pass");
    expect((out.detail!.security as { lines: string[] }).lines).toEqual(["gitleaks (secrets): passed", "osv-scanner (vulnerable packages): passed", "trivy (settings): passed", "semgrep (code): 1 to note"]);
  });

  it("stops for a person when Build cannot repair it", async () => {
    const out = await withScanJoin(async () => passed, scanDeps([secretAt(false)]))(contextOf());
    expect(out).toMatchObject({ outcome: "escalated", detail: { escalation: "other", step: "security", reason: expect.stringContaining("a secret (src/key.js)") } });
  });

  it("gives Build what it can repair first, before it asks a person", async () => {
    expect((await withScanJoin(async () => passed, scanDeps([secretAt(false), found()]))(contextOf())).outcome).toBe("fail");
  });

  it("adds what it found to a Verify that failed, so one round repairs both", async () => {
    const out = await withScanJoin(async () => ({ outcome: "fail", detail: { step: "checks", error: "red" } }), scanDeps([found()]))(contextOf());
    expect(out).toMatchObject({ outcome: "fail", detail: { step: "checks", error: "red" }, findings: [{ path: "src/a.js" }] });
  });

  it("leaves a stage that stopped alone, and stops nothing in a project that wants notes", async () => {
    const stopped: StageResult = { outcome: "escalated", detail: { reason: "x" } };
    expect(await withScanJoin(async () => stopped, scanDeps([found()]))(contextOf())).toBe(stopped);
    expect((await withScanJoin(async () => passed, scanDeps([found()], { scan: "notes" }))(contextOf())).outcome).toBe("pass");
  });

  it("says that it did not scan when it could not ask", async () => {
    const deps = scanDeps([]);
    const out = await withScanJoin(async () => passed, { ...deps, policy: async () => Promise.reject(new Error("no luna.yaml")) })(contextOf());
    expect(out).toMatchObject({ outcome: "pass", detail: { security: { lines: ["not scanned: no luna.yaml"] } } });
  });
});
