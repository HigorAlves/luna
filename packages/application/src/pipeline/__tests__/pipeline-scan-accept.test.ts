// A person accepts a finding of the security scan on a ticket (RFC 0021): the project keeps it, and the ticket shows it.
import type { DataSource } from "typeorm";
import { afterAll, beforeAll, beforeEach, describe, expect, it } from "vitest";

import { FindingNotFoundError } from "@hardness/domain/tasks";
import { freshTestDatabase } from "@hardness/testing/database";
import { TestPipeline } from "@hardness/testing/pipeline";
import { PREVIEW_ON } from "@hardness/testing/policies";
import { StubStages } from "../stages/stubs.ts";
import type { Pipeline } from "../pipeline.ts";

let db: DataSource;
beforeAll(async () => {
  db = await freshTestDatabase();
});
afterAll(async () => {
  await db.destroy();
});
beforeEach(async () => {
  await db.query("truncate tasks cascade");
});

const finding = (id: string, scan: object | null) => ({ id, path: "a.js", line: 3, start_line: null, severity: "security", title: `finding ${id}`, body: "b", suggestion_code: null, confidence: 1, ...(scan ? { scan } : {}) });
const scan = { tool: "semgrep", rule: "no-eval", severity: "high", keys: ["1".repeat(32)] };

function setup() {
  const stubs = new StubStages();
  const kept: unknown[] = [];
  const pipeline: Pipeline = new TestPipeline(db, stubs.runnerFor, { inline: true, policies: { for: async () => PREVIEW_ON }, hasConfig: () => true, scanExceptions: { accept: async (repoPath, f, input, taskId) => void kept.push({ repoPath, title: f.title, input, taskId }) } });
  return { stubs, kept, pipeline };
}
async function stopped({ stubs, pipeline }: ReturnType<typeof setup>) {
  stubs.plan("verifying", { outcome: "escalated", detail: { step: "security", escalation: "other", reason: "the security scan found a secret", findings: [finding("F1", scan), finding("F2", null)] } });
  const task = await pipeline.createTask({ title: "Login", criteria: ["x"], repoPath: "/repo" });
  await pipeline.start(task.id);
  await pipeline.decide(task.id, "approved", undefined, undefined, { approver: "ana" });
  expect((await pipeline.get(task.id)).state).toBe("escalated");
  return task.id;
}
const onGate = async (p: Pipeline, id: string) => ((await p.approvals(id)).find((a) => a.decision === null)!.requested.findings as Array<{ id: string; resolution?: unknown }>).map((f) => [f.id, f.resolution ?? null]);

describe("accepting a finding of the security scan", () => {
  it("keeps it for the project, marks it on the open gate, and puts no reason on the stream", async () => {
    const s = setup();
    const id = await stopped(s);
    await s.pipeline.acceptScanFinding(id, "F1", { kind: "accepted", reason: "an internal tool" });
    expect(s.kept).toEqual([{ repoPath: "/repo", title: "finding F1", input: { kind: "accepted", reason: "an internal tool" }, taskId: id }]);
    expect(await onGate(s.pipeline, id)).toEqual([["F1", { status: "waived", by: "person" }], ["F2", null]]);
    expect((await s.pipeline.events(id)).filter((e) => e.kind === "scan.accepted").map((e) => e.payload)).toEqual([{ id: "F1", kind: "accepted" }]);
    expect((await s.pipeline.get(id)).state).toBe("escalated");
  });

  it("does it once", async () => {
    const s = setup();
    const id = await stopped(s);
    for (const reason of ["an internal tool", "again"]) await s.pipeline.acceptScanFinding(id, "F1", { kind: "accepted", reason });
    expect(s.kept).toHaveLength(1);
    expect((await s.pipeline.events(id)).filter((e) => e.kind === "scan.accepted")).toHaveLength(1);
  });

  it("refuses a finding that the scan did not make", async () => {
    const s = setup();
    const id = await stopped(s);
    for (const at of ["F2", "F9"]) await expect(s.pipeline.acceptScanFinding(id, at, { kind: "accepted", reason: "known" })).rejects.toThrow(FindingNotFoundError);
    expect(s.kept).toEqual([]);
  });

  it("takes a note of the last Verify when no gate holds it", async () => {
    const s = setup();
    s.stubs.plan("verifying", { outcome: "pass", detail: { findings: [{ ...finding("F3", scan), severity: "suggestion" }] } });
    const task = await s.pipeline.createTask({ title: "Login", criteria: ["x"], repoPath: "/repo" });
    await s.pipeline.start(task.id);
    await s.pipeline.decide(task.id, "approved", undefined, undefined, { approver: "ana" });
    await s.pipeline.acceptScanFinding(task.id, "F3", { kind: "false_alarm", reason: "not reached" });
    expect(s.kept).toHaveLength(1);
  });
});
