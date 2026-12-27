// A notice in words: each kind's title, key, line, tone and actor, from what it is about as it stands now.
import type { NoticeKind, PrSplit, TaskState } from "@hardness/contracts";
import { describe, expect, it } from "vitest";

import { type NoticeSubject, noticeWords } from "../notice-words.ts";

type TaskPart = NonNullable<NoticeSubject["task"]>;
type PrPart = NonNullable<NoticeSubject["pr"]>;

const task = (state: TaskState, over: Partial<TaskPart> = {}): TaskPart => ({
  id: "a", title: "Export the report", identifier: "ZED-41", state, resumeTo: null, reason: null, lastRun: null, jira: null, failedCheck: null, archiveReason: null, ...over,
});
const pr = (split: PrSplit, over: Partial<PrPart> = {}): PrPart => ({
  repo: "acme/widgets", number: 212, title: "Add the export", split, author: "kim", reviewRequestedBy: null, checks: { state: "none", passed: 0, total: 0, failed: [], all: [] }, ...over,
});
const of = (kind: NoticeKind, t: TaskPart | null, p: PrPart | null = null) => noticeWords(kind, { task: t, pr: p });

describe("needs_you", () => {
  it.each([
    ["awaiting_approval", "The plan for ZED-41 is ready"],
    ["awaiting_test_check", "The test check for ZED-41 is ready"],
    ["awaiting_design", "The design for ZED-41 is ready"],
    ["awaiting_setup", "The setup of ZED-41 waits for you"],
    ["awaiting_answers", "ZED-41 has questions before the plan"],
    ["awaiting_ship", "ZED-41 is ready to ship"],
    ["reviewing_memory", "The rules ZED-41 learned are ready"],
    ["escalated", "ZED-41 needs you"],
  ] as const)("%s", (state, title) => {
    expect(of("needs_you", task(state))).toEqual({ title, key: "ZED-41", line: null, tone: "plain", actor: null });
  });

  it("its line is the reason, and the key falls back to the title", () => {
    expect(of("needs_you", task("awaiting_approval", { reason: "Two plans fit.\nPick one.", identifier: null }))).toMatchObject({ key: "Export the report", line: "Two plans fit." });
  });
});

describe("escalated", () => {
  it("lowers the first letter of the reason", () => {
    expect(of("escalated", task("escalated", { reason: "Tests kept failing" }))?.title).toBe("ZED-41 stopped: tests kept failing");
    expect(of("escalated", task("escalated"))).toMatchObject({ title: "ZED-41 stopped", line: null, tone: "bad" });
  });

  it("its line is the failed check, else the summary's first line, then the stage of the last run", () => {
    const lastRun = { stage: "implementing" as const, engine: null, outcome: "fail", summary: "hooks.test.ts failed\nmore", at: "2026-10-28T10:00:00Z" };
    expect(of("escalated", task("escalated", { lastRun, failedCheck: "lint" }))?.line).toBe("lint · in Build");
    expect(of("escalated", task("escalated", { lastRun }))?.line).toBe("hooks.test.ts failed · in Build");
    expect(of("escalated", task("escalated", { lastRun: { ...lastRun, summary: null } }))?.line).toBe("in Build");
  });
});

describe("the overdue and paused kinds", () => {
  it.each([
    ["awaiting_approval", "The plan"], ["awaiting_test_check", "The test check"], ["awaiting_design", "The design"], ["awaiting_setup", "The setup"],
    ["awaiting_answers", "The questions"], ["awaiting_ship", "The ship"], ["reviewing_memory", "The rules to keep"],
  ] as const)("gate_overdue at %s", (state, word) => {
    expect(of("gate_overdue", task(state))?.title).toBe(`ZED-41's ${word.replace(/^The /, "")} is late`);
  });

  it("gate_overdue at another state says gate", () => {
    expect(of("gate_overdue", task("implementing"))).toEqual({ title: "ZED-41's gate is late", key: "ZED-41", line: null, tone: "warn", actor: null });
  });

  it("stage_overdue names the stage", () => {
    expect(of("stage_overdue", task("implementing"))).toMatchObject({ title: "ZED-41 is late in Build", tone: "warn" });
    expect(of("stage_overdue", task("escalated", { resumeTo: "verifying" }))?.title).toBe("ZED-41 is late in Verify");
  });

  it("paused", () => {
    expect(of("paused", task("paused_rate_limit"))).toEqual({ title: "ZED-41 paused at the usage limit", key: "ZED-41", line: null, tone: "plain", actor: null });
  });
});

describe("pr", () => {
  it("review_requested", () => {
    expect(of("pr", null, pr("review_requested", { reviewRequestedBy: "robin" }))).toEqual({ title: "robin asked you to review widgets #212", key: "widgets #212", line: "Add the export", tone: "plain", actor: "robin" });
    expect(of("pr", null, pr("review_requested"))).toMatchObject({ title: "Your review is asked on widgets #212", actor: null });
  });

  it("ci_failed lists the failed checks", () => {
    const failed = [{ name: "unit", state: "failure", url: null }, { name: "lint", state: "failure", url: null }];
    expect(of("pr", null, pr("ci_failed", { checks: { state: "failure", passed: 1, total: 3, failed, all: failed } }))).toEqual({ title: "CI failed on widgets #212", key: "widgets #212", line: "unit, lint", tone: "bad", actor: null });
  });

  it("the rest", () => {
    expect(of("pr", null, pr("changes_requested"))).toMatchObject({ title: "Changes were asked on widgets #212", line: "Add the export", tone: "warn" });
    expect(of("pr", null, pr("ready_to_merge"))).toMatchObject({ title: "widgets #212 is ready to merge", tone: "good" });
    expect(of("pr", null, pr("mine"))).toMatchObject({ title: "widgets #212 needs you", tone: "plain" });
  });

  it("an owner-less repo name stays whole", () => {
    expect(of("pr", null, pr("ready_to_merge", { repo: "github.com/acme/widgets" }))?.key).toBe("widgets #212");
  });
});

describe("jira_moved, shipped and closed", () => {
  it("jira_moved", () => {
    const jira = { key: "ZED-41", url: "u", issueType: null, status: "In Review", priority: null, dueAt: null, syncedAt: null, blocked: null, linkedAt: null } as unknown as TaskPart["jira"];
    expect(of("jira_moved", task("implementing", { jira }))).toEqual({ title: "ZED-41 moved to In Review in Jira", key: "ZED-41", line: "Export the report", tone: "plain", actor: null });
    expect(of("jira_moved", task("implementing"))?.title).toBe("ZED-41 moved in Jira");
  });

  it("shipped", () => {
    expect(of("shipped", task("shipping"))).toEqual({ title: "ZED-41 reached Ship", key: "ZED-41", line: "Export the report", tone: "good", actor: null });
  });

  it("closed and archived", () => {
    expect(of("closed", task("closed"))).toEqual({ title: "ZED-41 closed", key: "ZED-41", line: "Export the report", tone: "plain", actor: null });
    expect(of("closed", task("archived"))?.title).toBe("ZED-41 was archived");
    expect(of("closed", task("archived", { archiveReason: "split", splitInto: ["a", "b", "c"] }))?.title).toBe("ZED-41 was split into 3 tickets");
    expect(of("closed", task("archived", { archiveReason: "split" }))?.title).toBe("ZED-41 was split into smaller tickets");
  });
});

describe("what is gone", () => {
  it("a gone task or a gone PR gives null", () => {
    for (const kind of ["needs_you", "escalated", "paused", "gate_overdue", "stage_overdue", "jira_moved", "shipped", "closed"] as const) expect(of(kind, null, pr("mine")), kind).toBeNull();
    expect(of("pr", task("implementing"), null)).toBeNull();
  });
});

describe("a line", () => {
  it("keeps its first line and 200 characters", () => {
    const long = "x".repeat(300);
    expect(of("needs_you", task("awaiting_approval", { reason: long }))?.line).toHaveLength(200);
    expect(of("shipped", task("shipping", { title: `${long}\nsecond` }))?.line).toBe(long.slice(0, 200));
  });
});
