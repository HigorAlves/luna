import { TestPipeline } from "@hardness/testing/pipeline";
import type { DataSource } from "typeorm";
import { afterAll, beforeAll, beforeEach, describe, expect, it } from "vitest";
import { PREVIEW_ON, previewOn } from "@hardness/testing/policies";

import { DEFAULT_POLICY, type JiraPolicy } from "@hardness/domain/projects";
import { freshTestDatabase } from "@hardness/testing/database";
import { WORKFLOW, fakeJira } from "@hardness/testing/jira";
import { JiraError } from "../jira.ts";
import { oneSite } from "../jira-sites.ts";
import { JiraSync, type JiraSyncOptions } from "../jira-sync.ts";
import { Pipeline } from "@application/pipeline/pipeline.ts";
import { StubStages } from "@application/pipeline/stages/stubs.ts";

let db: DataSource;
const stubs = new StubStages();

beforeAll(async () => {
  db = await freshTestDatabase();
});
afterAll(async () => {
  await db.destroy();
});
beforeEach(async () => {
  await db.query("truncate tasks cascade");
  stubs.reset();
});

const SITE = "https://acme.atlassian.net";
const jiraPolicy = (over: Partial<JiraPolicy> = {}): JiraPolicy => ({
  project: "PLAT",
  intake: null,
  on: { implementing: "In Progress", awaiting_ship: "In Review", closed: "Done", escalated: "Blocked" },
  comments: "milestones",
  fields: {},
  branch: "{type}/{key}",
  ...over,
});

/** A pipeline whose events feed the sync, over a fake Jira with one issue. */
function wire(policy: JiraPolicy | null = jiraPolicy(), issue: Partial<Parameters<typeof fakeJira>[0]> = {}, evidenceOf?: JiraSyncOptions["evidenceOf"]) {
  const jira = fakeJira({ issues: [{ key: "PLAT-123", status: "To Do", statusCategory: "new", issueType: "Bug" }], transitions: WORKFLOW, ...issue });
  let sync: JiraSync;
  const pipeline = new TestPipeline(db, stubs.runnerFor, {
    inline: true,
    hasConfig: () => true,
    jiraSite: SITE,
    policies: { for: async () => ({ ...PREVIEW_ON, jira: policy }) },
    onEvent: (event) => void sync.handle(event),
  });
  sync = new JiraSync({ pipeline, sites: oneSite(SITE, jira), enabled: () => true, boardUrl: "http://board.local", now: () => new Date("2026-10-28T12:00:00Z"), ...(evidenceOf ? { evidenceOf } : {}) });
  return { pipeline, jira, sync };
}

const kinds = async (pipeline: Pipeline, id: string) => (await pipeline.events(id)).filter((e) => e.kind.startsWith("jira.")).map((e) => [e.kind, e.payload]);

describe("JiraSync", () => {
  it("moves the issue through the declared statuses as the task walks the pipeline, and comments at the milestones", async () => {
    const { pipeline, jira, sync } = wire();
    const task = await pipeline.createTask({ title: "PLAT-123 Login page", repoPath: "/r/a", criteria: ["bad password shows an error"] });
    expect(task.jira).toMatchObject({ key: "PLAT-123", url: `${SITE}/browse/PLAT-123`, status: null });
    await pipeline.start(task.id);
    await sync.idle();
    expect(jira.comments["PLAT-123"]).toEqual(["Picked up. Progress is posted here."]);
    // No status is declared for triage or the plan gate: the issue stays put.
    expect(jira.issues.get("PLAT-123")!.status).toBe("To Do");

    stubs.plan("delivering", { outcome: "pass", detail: { prUrl: "https://github.com/o/a/pull/7", prNumber: 7 } });
    await pipeline.decide(task.id, "approved"); // the plan → implementing → … → awaiting_ship
    await sync.idle();
    expect(jira.issues.get("PLAT-123")!.status).toBe("In Review");
    expect(jira.writes.filter((w) => w[0] === "transition").map((w) => w[2])).toEqual(["11", "21"]);
    expect(jira.comments["PLAT-123"]).toContain("PR opened: https://github.com/o/a/pull/7");

    await pipeline.decide(task.id, "approved"); // ship → merge → the retro has nothing to propose → closed
    await sync.idle();
    expect(jira.issues.get("PLAT-123")!.status).toBe("Done");
    const closing = jira.comments["PLAT-123"]!.at(-1)!;
    expect(closing).toMatch(/^Done\.\n/);
    expect(closing).toContain("PR: https://github.com/o/a/pull/7");
    expect(closing).toContain("Acceptance criteria:\n- bad password shows an error");
    const events = await kinds(pipeline, task.id);
    expect(events).toEqual([
      ["jira.commented", { kind: "picked_up" }],
      ["jira.transitioned", { from: "To Do", to: "In Progress", by: "machine" }],
      ["jira.commented", { url: "https://github.com/o/a/pull/7" }],
      ["jira.transitioned", { from: "In Progress", to: "In Review", by: "machine" }],
      ["jira.commented", { kind: "closed" }],
      ["jira.transitioned", { from: "In Review", to: "Done", by: "machine" }],
    ]);
    const after = await pipeline.get(task.id);
    expect(after.jira).toMatchObject({ key: "PLAT-123", status: "Done", blocked: null, syncedAt: "2026-10-28T12:00:00.000Z" });
    // Gates were not commented on: milestones only.
    expect(jira.comments["PLAT-123"]!.some((c) => c.startsWith("Needs you"))).toBe(false);
  });

  it("does nothing when the issue is already in the wanted status, and records jira.blocked when no transition leads there", async () => {
    const { pipeline, jira, sync } = wire(jiraPolicy({ on: { implementing: "In Progress", awaiting_ship: "Done" } }));
    jira.issues.get("PLAT-123")!.status = "In Progress";
    const task = await pipeline.createTask({ title: "Fix PLAT-123", repoPath: "/r/a" });
    await pipeline.start(task.id);
    await pipeline.decide(task.id, "approved");
    await sync.idle();
    // implementing wanted In Progress: already there, no write. awaiting_ship wanted Done: In Progress cannot reach Done.
    expect(jira.writes.filter((w) => w[0] === "transition")).toEqual([]);
    const events = await kinds(pipeline, task.id);
    expect(events).toEqual([["jira.commented", { kind: "picked_up" }], ["jira.blocked", { wanted: "Done", current: "In Progress", why: 'no transition to "Done" from "In Progress"' }]]);
    const after = await pipeline.get(task.id);
    expect(after.jira?.blocked).toEqual({ wanted: "Done", current: "In Progress", why: 'no transition to "Done" from "In Progress"', at: "2026-10-28T12:00:00.000Z" });
    expect(after.jira?.status).toBe("In Progress");
  });

  it("marks the link blocked with Jira's words when the transition is refused, and clears it when the next one succeeds", async () => {
    const { pipeline, jira, sync } = wire(jiraPolicy({ on: { implementing: "In Progress", closed: "Done" } }));
    const refuse = async () => {
      throw new Error("POST issue/PLAT-123/transitions: resolution: Field 'resolution' is required");
    };
    const perform = jira.transition;
    jira.transition = refuse;
    const task = await pipeline.createTask({ title: "PLAT-123", repoPath: "/r/a" });
    await pipeline.start(task.id);
    await pipeline.decide(task.id, "approved"); // implementing: the move is refused; the task goes on to awaiting_ship
    await sync.idle();
    const mid = await pipeline.get(task.id);
    expect(mid.state).toBe("awaiting_ship");
    expect(mid.jira?.blocked).toEqual({ wanted: "In Progress", current: "To Do", why: "POST issue/PLAT-123/transitions: resolution: Field 'resolution' is required", at: "2026-10-28T12:00:00.000Z" });
    // Someone fixed the workflow and moved the issue along in Jira: the next declared move succeeds and the mark goes.
    jira.transition = perform;
    jira.issues.get("PLAT-123")!.status = "In Review";
    await pipeline.decide(task.id, "approved");
    await sync.idle();
    expect((await pipeline.get(task.id)).jira).toMatchObject({ status: "Done", blocked: null });
    expect((await kinds(pipeline, task.id)).map((e) => e[0])).toEqual(["jira.commented", "jira.blocked", "jira.commented", "jira.transitioned"]);
  });

  it("renders the declared fields ({pr_url}, {task_id}, {branch}, {board_url}) into the transition", async () => {
    const { pipeline, jira, sync } = wire(jiraPolicy({ on: { awaiting_ship: "In Review" }, fields: { awaiting_ship: { customfield_10045: "{pr_url}", customfield_10046: "task {task_id} on {branch} via {board_url}" } } }));
    jira.issues.get("PLAT-123")!.status = "In Progress";
    stubs.plan("delivering", { outcome: "pass", detail: { prUrl: "https://github.com/o/a/pull/9" } });
    const task = await pipeline.createTask({ title: "PLAT-123 x", repoPath: "/r/a" });
    await pipeline.start(task.id);
    await pipeline.decide(task.id, "approved");
    await sync.idle();
    const write = jira.writes.find((w) => w[0] === "transition")!;
    expect(write[3]).toEqual({ customfield_10045: "https://github.com/o/a/pull/9", customfield_10046: `task ${task.id} on  via http://board.local` });
    expect(await kinds(pipeline, task.id)).toEqual([
      ["jira.commented", { kind: "picked_up" }],
      ["jira.commented", { url: "https://github.com/o/a/pull/9" }],
      ["jira.transitioned", { from: "In Progress", to: "In Review", by: "machine", fields: ["customfield_10045", "customfield_10046"] }],
    ]);
  });

  it("comments a reminder with `gates` only, and says when the task is archived", async () => {
    const gates = wire(jiraPolicy({ comments: "gates", on: {} }));
    const t1 = await gates.pipeline.createTask({ title: "PLAT-123 a", repoPath: "/r/a" });
    await gates.pipeline.start(t1.id);
    await gates.pipeline.record(t1.id, "sla.reminder", { gate: "awaiting_approval", dueAt: "2026-10-28T13:00:00.000Z" });
    await gates.sync.idle();
    expect(gates.jira.comments["PLAT-123"]!.at(-1)).toBe(`Reminder: a person still has to approve the plan. Waiting since ${(await gates.pipeline.get(t1.id)).stateSince!.toISOString().slice(0, 16).replace("T", " ")} UTC.`);
    await gates.pipeline.archive(t1.id, "duplicate");
    await gates.sync.idle();
    expect(gates.jira.comments["PLAT-123"]!.at(-1)).toBe("Archived: duplicate.");
    const quiet = wire(jiraPolicy({ comments: "milestones", on: {} }));
    const t2 = await quiet.pipeline.createTask({ title: "PLAT-123 b", repoPath: "/r/a" });
    await quiet.pipeline.start(t2.id);
    const before = quiet.jira.comments["PLAT-123"]?.length ?? 0;
    await quiet.pipeline.record(t2.id, "sla.reminder", { gate: "awaiting_approval", dueAt: "2026-10-28T13:00:00.000Z" });
    await quiet.sync.idle();
    expect(quiet.jira.comments["PLAT-123"]?.length ?? 0).toBe(before);
  });

  it("comments Needs you at awaiting_ship only when the transition opened a gate", async () => {
    const gates = wire(jiraPolicy({ comments: "gates", on: {} }));
    const t1 = await gates.pipeline.createTask({ title: "PLAT-123 a", repoPath: "/r/a" });
    await gates.pipeline.start(t1.id);
    await gates.sync.idle();
    const before = gates.jira.comments["PLAT-123"]!.length;
    await gates.pipeline.record(t1.id, "transition", { event: "stage_done", from: "evidence", to: "awaiting_ship" });
    await gates.sync.idle();
    expect(gates.jira.comments["PLAT-123"]!.length).toBe(before);
    await gates.pipeline.record(t1.id, "transition", { event: "stage_done", from: "evidence", to: "awaiting_ship", gate: true });
    await gates.sync.idle();
    expect(gates.jira.comments["PLAT-123"]!.at(-1)).toBe("Needs you: choose how to ship.");
  });

  it("comments every gate with `gates`, nothing with `none`, and ignores tasks with no link or repos with no jira block", async () => {
    const gates = wire(jiraPolicy({ comments: "gates", on: {} }));
    const t1 = await gates.pipeline.createTask({ title: "PLAT-123 a", repoPath: "/r/a" });
    await gates.pipeline.start(t1.id);
    await gates.sync.idle();
    expect(gates.jira.comments["PLAT-123"]).toEqual(["Picked up. Progress is posted here.", "Needs you: approve the plan."]);

    const none = wire(jiraPolicy({ comments: "none" }));
    const t2 = await none.pipeline.createTask({ title: "PLAT-123 b", repoPath: "/r/a" });
    await none.pipeline.start(t2.id);
    await none.pipeline.decide(t2.id, "approved");
    await none.sync.idle();
    expect(none.jira.comments["PLAT-123"]).toBeUndefined();
    expect(none.jira.issues.get("PLAT-123")!.status).toBe("In Review");

    const unlinked = wire();
    const t3 = await unlinked.pipeline.createTask({ title: "no key here", repoPath: "/r/a" });
    await unlinked.pipeline.start(t3.id);
    await unlinked.sync.idle();
    expect(unlinked.jira.writes).toEqual([]);

    const noBlock = wire(null);
    const t4 = await noBlock.pipeline.createTask({ title: "PLAT-123 c", repoPath: "/r/a" });
    await noBlock.pipeline.start(t4.id);
    await noBlock.sync.idle();
    expect(noBlock.jira.writes).toEqual([]);
  });

  it("round-trips Blocked: escalated moves the issue to the declared status and resuming moves it back to the stage's", async () => {
    const { pipeline, jira, sync } = wire();
    stubs.plan("implementing", { outcome: "escalated", reason: "stuck on a flaky test" } as never);
    const task = await pipeline.createTask({ title: "PLAT-123", repoPath: "/r/a" });
    await pipeline.start(task.id);
    await pipeline.decide(task.id, "approved");
    await sync.idle();
    expect((await pipeline.get(task.id)).state).toBe("escalated");
    expect(jira.issues.get("PLAT-123")!.status).toBe("Blocked");
    await pipeline.decide(task.id, "approved"); // resume into implementing
    await sync.idle();
    const statuses = jira.writes.filter((w) => w[0] === "transition").map((w) => w[2]);
    expect(statuses).toEqual(["11", "22", "31", "21"]);
    expect((await kinds(pipeline, task.id)).filter((e) => e[0] === "jira.transitioned").map((e) => (e[1] as { to: string }).to)).toEqual(["In Progress", "Blocked", "In Progress", "In Review"]);
  });

  it("serializes reactions per task, so two quick transitions land in order and the later status wins", async () => {
    const { pipeline, jira, sync } = wire(jiraPolicy({ on: { implementing: "In Progress", awaiting_ship: "In Review" } }));
    // A slow Jira, held until both reactions are queued: every reaction in flight at once would read the transitions from "To Do" and the later one would find no way to In Review.
    const read = jira.transitions.bind(jira);
    let release!: () => void;
    const held = new Promise<void>((resolve) => (release = resolve));
    jira.transitions = async (key) => {
      const found = await read(key);
      await held;
      return found;
    };
    const task = await pipeline.createTask({ title: "PLAT-123", repoPath: "/r/a" });
    await pipeline.start(task.id);
    await pipeline.decide(task.id, "approved");
    release();
    await sync.idle();
    expect(jira.issues.get("PLAT-123")!.status).toBe("In Review");
    expect(jira.writes.filter((w) => w[0] === "transition").map((w) => w[2])).toEqual(["11", "21"]);
    expect((await kinds(pipeline, task.id)).map((e) => e[0])).toEqual(["jira.commented", "jira.transitioned", "jira.transitioned"]);
  });

  it("skips a stepping stone when the task has already moved on and the later status is reachable directly", async () => {
    const direct = { ...WORKFLOW, "To Do": [...WORKFLOW["To Do"]!, { id: "12", name: "Review now", to: { name: "In Review", categoryKey: "indeterminate" } }] };
    const { pipeline, jira, sync } = wire(jiraPolicy({ on: { implementing: "In Progress", awaiting_ship: "In Review" } }), { transitions: direct });
    // Jira's answer is held until the task has moved on, however slow the machine running the test is.
    const read = jira.transitions.bind(jira);
    let release!: () => void;
    const moved = new Promise<void>((resolve) => (release = resolve));
    jira.transitions = async (key) => {
      const found = await read(key);
      await moved;
      return found;
    };
    const task = await pipeline.createTask({ title: "PLAT-123", repoPath: "/r/a" });
    await pipeline.start(task.id);
    await pipeline.decide(task.id, "approved");
    release();
    await sync.idle();
    expect(jira.issues.get("PLAT-123")!.status).toBe("In Review");
    expect(jira.writes.filter((w) => w[0] === "transition").map((w) => w[2])).toEqual(["12"]);
  });

  it("says once on the issue that the card moved to another repository (GR-1545), remembered as a jira.commented event", async () => {
    const { pipeline, jira, sync } = wire();
    const task = await pipeline.createTask({ title: "Flags", repoPath: "/r/a", source: { kind: "jira", key: "PLAT-123", url: `${SITE}/browse/PLAT-123`, issueType: "Story" } });
    await pipeline.record(task.id, "card.rerouted", { from: "/r/api", to: "/r/a", slug: "orchid/gatherapp", why: "out of scope for its repository" });
    await sync.idle();
    expect(jira.comments["PLAT-123"]).toEqual(["Moved to orchid/gatherapp: out of scope for its first repository."]);
    const again = new JiraSync({ pipeline, sites: oneSite(SITE, jira), enabled: () => true });
    await again.handle((await pipeline.events(task.id)).find((e) => e.kind === "card.rerouted")!);
    expect(jira.comments["PLAT-123"]).toHaveLength(1);
  });

  it("comments PR opened once per url, remembered as a jira.commented event, and leaves Picked up to intake for an imported issue", async () => {
    const { pipeline, jira, sync } = wire();
    stubs.plan("delivering", { outcome: "pass", detail: { prUrl: "https://github.com/o/a/pull/7", prNumber: 7 } });
    const task = await pipeline.createTask({ title: "Login", repoPath: "/r/a", source: { kind: "jira", key: "PLAT-123", url: `${SITE}/browse/PLAT-123`, issueType: "Bug" } });
    await pipeline.start(task.id);
    await pipeline.decide(task.id, "approved");
    await sync.idle();
    expect(jira.comments["PLAT-123"]).toEqual(["PR opened: https://github.com/o/a/pull/7"]);
    const events = await pipeline.events(task.id);
    expect(events.filter((e) => e.kind === "jira.commented").map((e) => e.payload)).toEqual([{ url: "https://github.com/o/a/pull/7" }]);
    // A fresh sync (a restart) sees the same finish again: the record, not memory, stops the repeat.
    const again = new JiraSync({ pipeline, sites: oneSite(SITE, jira), enabled: () => true });
    await again.handle(events.find((e) => e.kind === "stage.finished" && (e.payload.detail as { prUrl?: string })?.prUrl)!);
    expect(jira.comments["PLAT-123"]).toEqual(["PR opened: https://github.com/o/a/pull/7"]);
  });

  it("retries a blocked transition on request: lands it once a route exists, stays quiet while none does, and drops a mark the task has outgrown", async () => {
    const { pipeline, jira, sync } = wire(jiraPolicy({ on: { implementing: "In Progress", awaiting_ship: "Done" } }));
    jira.issues.get("PLAT-123")!.status = "In Progress";
    const task = await pipeline.createTask({ title: "Fix PLAT-123", repoPath: "/r/a" });
    await pipeline.start(task.id);
    await pipeline.decide(task.id, "approved");
    await sync.idle();
    expect((await pipeline.get(task.id)).jira?.blocked).toMatchObject({ wanted: "Done", current: "In Progress" });
    // Still no way from In Progress to Done: nothing happens, and no second jira.blocked.
    await sync.retry(await pipeline.get(task.id));
    expect((await kinds(pipeline, task.id)).map((e) => e[0])).toEqual(["jira.commented", "jira.blocked"]);
    // Someone moved the issue along in Jira: the retry finds the route and clears the mark.
    jira.issues.get("PLAT-123")!.status = "In Review";
    await sync.retry(await pipeline.get(task.id));
    expect(jira.issues.get("PLAT-123")!.status).toBe("Done");
    expect((await pipeline.get(task.id)).jira).toMatchObject({ status: "Done", blocked: null });
    expect((await kinds(pipeline, task.id)).map((e) => e[0])).toEqual(["jira.commented", "jira.blocked", "jira.transitioned"]);
    // A mark for a state the task has since left is stale: it goes without a move.
    const stale = await pipeline.setJira(task.id, { ...(await pipeline.get(task.id)).jira!, blocked: { wanted: "Nowhere", current: "Done", why: "x", at: "2026-10-28T12:00:00.000Z" } });
    await pipeline.decide(task.id, "approved"); // → reviewing_memory, which maps to nothing
    await sync.idle();
    await sync.retry(stale);
    expect((await pipeline.get(task.id)).jira?.blocked).toBeNull();
  });

  it("links a ticket whose text names a key only when Jira is configured, and an intake import always", async () => {
    const quiet = new TestPipeline(db, stubs.runnerFor, { inline: true });
    expect((await quiet.createTask({ title: "PLAT-123 nothing" })).jira).toBeNull();
    const imported = await quiet.createTask({ title: "x", source: { kind: "jira", key: "PLAT-7", url: `${SITE}/browse/PLAT-7`, issueType: "Bug" } });
    expect(imported.jira).toMatchObject({ key: "PLAT-7", issueType: "Bug", status: null });
    expect(await quiet.findByJiraKey("PLAT-7")).toMatchObject({ id: imported.id });
    const { pipeline } = wire();
    expect((await pipeline.createTask({ title: "x", description: "see plat-1 and PLAT-42 and PLAT-43" })).jira?.key).toBe("PLAT-42");
    expect(await pipeline.findByJiraKey("PLAT-42")).not.toBeNull();
    expect(await pipeline.findByJiraKey("PLAT-999")).toBeNull();
  });
});

describe("JiraSync: a task merged under ship.merged", () => {
  it("comments the shipped summary for the new kind, once", async () => {
    const { pipeline, jira, sync } = wire();
    const task = await pipeline.createTask({ title: "PLAT-123 Login page", repoPath: "/r/a" });
    await pipeline.record(task.id, "ship.merged", { title: "Login page", prUrl: "https://github.com/o/a/pull/7", number: 7, mergedSha: "9c1f0e2a7b3d4e5f", by: "machine", method: "squash", format: "text", howToVerify: "Log in.", media: [] });
    await sync.idle();
    expect(jira.comments["PLAT-123"]).toEqual(["Merged: Login page — https://github.com/o/a/pull/7 (9c1f0e2)."]);
  });
});

describe("JiraSync: a merged task", () => {
  const shipped = { title: "Login page", prUrl: "https://github.com/o/a/pull/7", number: 7, mergedSha: "9c1f0e2a7b3d4e5f", by: "person", format: "text", howToVerify: "Log in with a bad password.", media: [] };

  it("comments the shipped summary once, whatever replays the event, and not under comments: none", async () => {
    const { pipeline, jira, sync } = wire();
    const task = await pipeline.createTask({ title: "PLAT-123 Login page", repoPath: "/r/a" });
    await pipeline.record(task.id, "task.shipped", shipped);
    await sync.idle();
    const events = (await pipeline.events(task.id)).filter((e) => e.kind === "task.shipped");
    sync.handle(events[0]!);
    await sync.idle();
    expect(jira.comments["PLAT-123"]).toEqual(["Merged: Login page — https://github.com/o/a/pull/7 (9c1f0e2)."]);
    expect((await kinds(pipeline, task.id)).filter(([k]) => k === "jira.commented")).toEqual([["jira.commented", { kind: "shipped", number: 7 }]]);

    const quiet = wire(jiraPolicy({ comments: "none" }));
    const other = await quiet.pipeline.createTask({ title: "PLAT-123 Login page", repoPath: "/r/a" });
    await quiet.pipeline.record(other.id, "task.shipped", shipped);
    await quiet.sync.idle();
    expect(quiet.jira.comments["PLAT-123"] ?? []).toEqual([]);
  });
});

describe("JiraSync: the test evidence on the ticket", () => {
  const merged = { title: "Login page", prUrl: "https://github.com/o/a/pull/7", number: 7, mergedSha: "9c1f0e2a7b3d4e5f", by: "machine", format: "captures", howToVerify: "run the checks in luna.yaml", media: [{ kind: "screenshot", label: "Login page", url: "https://github.com/o/a/releases/download/x/1.png" }] };
  const file = (label: string, name: string | null) => ({
    label,
    url: `https://github.com/o/a/releases/download/x/${label.length}.png`,
    file: name === null ? null : { name, contentType: "image/png", read: async () => Buffer.from(label) },
  });

  it("attaches each file to the ticket and links it there, and says no internal way to check it", async () => {
    const { pipeline, jira, sync } = wire(jiraPolicy(), {}, async () => [file("Login page", "evidence-1-login-page.png"), file("Error ](http://evil.example) shown", "evidence-2-error.png")]);
    const task = await pipeline.createTask({ title: "PLAT-123 Login page", repoPath: "/r/a" });
    await pipeline.record(task.id, "ship.merged", merged);
    await sync.idle();
    expect(jira.writes.filter((w) => w[0] === "attach")).toEqual([
      ["attach", "PLAT-123", "evidence-1-login-page.png", "image/png", "Login page"],
      ["attach", "PLAT-123", "evidence-2-error.png", "image/png", "Error ](http://evil.example) shown"],
    ]);
    const [comment] = jira.comments["PLAT-123"]!;
    expect(comment).toMatch(/^Merged: Login page — https:\/\/github\.com\/o\/a\/pull\/7 \(9c1f0e2\)\.\n\nTest evidence, attached to this ticket:\n- \[Login page\]\(https:\/\/acme\.atlassian\.net\/rest\/api\/3\/attachment\/content\/1\)\n- \[/);
    expect(comment).not.toMatch(/luna|github\.com\/o\/a\/releases|\]\(http:\/\/evil/i);
    expect(comment!.match(/\]\(/g)).toHaveLength(2);
  });

  it("links the file on GitHub when Jira takes none, or the machine holds no copy of it", async () => {
    const { pipeline, jira, sync } = wire(jiraPolicy(), { failing: { attach: new JiraError("attachments are off", 403) } }, async () => [file("Login page", "evidence-1-login-page.png"), file("Error", null)]);
    const task = await pipeline.createTask({ title: "PLAT-123 Login page", repoPath: "/r/a" });
    await pipeline.record(task.id, "ship.merged", merged);
    await sync.idle();
    expect(jira.comments["PLAT-123"]![0]).toContain("\n\nTest evidence:\n- [Login page](https://github.com/o/a/releases/download/x/10.png)\n- [Error](https://github.com/o/a/releases/download/x/5.png)");
  });

  it("attaches twenty files at most and says how many more the pull request has", async () => {
    const { pipeline, jira, sync } = wire(jiraPolicy(), {}, async () => Array.from({ length: 23 }, (_, i) => file(`Page ${i + 1}`, `evidence-${i + 1}.png`)));
    const task = await pipeline.createTask({ title: "PLAT-123 Login page", repoPath: "/r/a" });
    await pipeline.record(task.id, "ship.merged", merged);
    await sync.idle();
    expect(jira.writes.filter((w) => w[0] === "attach")).toHaveLength(20);
    expect(jira.comments["PLAT-123"]![0]).toMatch(/\n- 3 more on the pull request$/);
  });

  it("says where to check the change when that is a public address", async () => {
    const { pipeline, jira, sync } = wire();
    const task = await pipeline.createTask({ title: "PLAT-123 Login page", repoPath: "/r/a" });
    await pipeline.record(task.id, "ship.merged", { ...merged, howToVerify: "https://preview.acme.com/login" });
    await sync.idle();
    expect(jira.comments["PLAT-123"]![0]).toContain("\n\nCheck it here: https://preview.acme.com/login");
  });

  it("puts the evidence in the closing comment only when no merge comment had it, and never a path of the machine", async () => {
    const { pipeline, jira, sync } = wire(jiraPolicy({ on: {} }), {}, async () => [file("Login page", "evidence-1-login-page.png")]);
    const close = async () => {
      const task = await pipeline.createTask({ title: "PLAT-123 Login page", repoPath: "/r/a" });
      return { task, end: () => pipeline.record(task.id, "transition", { from: "reviewing_memory", to: "closed", event: "approved" }) };
    };
    const plain = await close();
    await plain.end();
    await sync.idle();
    expect(jira.comments["PLAT-123"]!.at(-1)).toContain("Test evidence, attached to this ticket:\n- [Login page](");
    await pipeline.archive(plain.task.id, "duplicate");
    const shipped = await close();
    await pipeline.record(shipped.task.id, "ship.merged", merged);
    await shipped.end();
    await sync.idle();
    expect(jira.comments["PLAT-123"]!.at(-1)).toMatch(/^Done\./);
    expect(jira.comments["PLAT-123"]!.at(-1)).not.toContain("evidence");
  });

  it("puts a part's evidence on the ticket its origin carries", async () => {
    const seen: string[] = [];
    const { pipeline, jira, sync } = wire(jiraPolicy({ on: {} }), {}, async (task) => (seen.push(task.title), [file("Login page", "evidence-1-login-page.png")]));
    const { PgTaskStore } = await import("@hardness/testing/adapters/persistence");
    const { cardOf } = await import("@hardness/domain/shared");
    const origin = await pipeline.createTask({ title: "PLAT-123 Login", repoPath: "/r/a" });
    const part = await pipeline.createTask({ title: "Form", repoPath: "/r/a", jira: origin.jira, stack: { splitFrom: origin.id, splitPart: { n: 1, of: 2 } } } as never);
    await new PgTaskStore(db).updateTask(origin.id, { card: { ...cardOf(origin), splitInto: [part.id] } } as never);
    await pipeline.record(part.id, "ship.merged", merged);
    await sync.idle();
    expect(seen).toEqual(["Form"]);
    expect(jira.comments["PLAT-123"]![0]).toMatch(/^Merged for part 1 of 2: Login page — .*\n\nTest evidence, attached to this ticket:\n- \[Login page\]/);
  });
});

describe("JiraSync: an escalation's reason", () => {
  it("is flattened before it goes to the ticket", async () => {
    const token = "gh" + "p_" + "f".repeat(24);
    const { pipeline, jira, sync } = wire(jiraPolicy({ comments: "gates" }));
    const task = await pipeline.createTask({ title: "PLAT-123 Login page", repoPath: "/r/a" });
    await pipeline.record(task.id, "transition", { from: "shipping", to: "escalated", event: "stage_done", reason: `<!channel> @team see #12 ${token}` });
    await sync.idle();
    const body = jira.comments["PLAT-123"]!.find((c) => c.startsWith("Escalated"))!;
    expect(body).not.toMatch(/<!channel>|@team|#12|ghp_/);
    expect(body).toContain("[redacted]");
  });
});

describe("JiraSync: a reply and the questions go to the card's own issue", () => {
  const source = { kind: "jira" as const, key: "PLAT-123", url: `${SITE}/browse/PLAT-123`, issueType: "Bug" };

  it("comments on the source's key, never on a manual link that names another issue", async () => {
    const { pipeline, jira, sync } = wire(jiraPolicy({ on: {} }), { issues: [{ key: "PLAT-123", status: "To Do", statusCategory: "new", issueType: "Bug" }, { key: "OTHER-9", status: "To Do", statusCategory: "new", issueType: "Bug" }] });
    const task = await pipeline.createTask({ title: "Login page", repoPath: "/r/a", source });
    await pipeline.setJira(task.id, { key: "OTHER-9", url: `${SITE}/browse/OTHER-9`, issueType: null, status: null } as never);
    await pipeline.record(task.id, "task.reply", { body: "Use pnpm dev." });
    await pipeline.record(task.id, "task.questions", { body: "To go on, this needs your answers: 1) Which one?", secret: false, hash: "h" });
    await sync.idle();
    expect(jira.comments["PLAT-123"]).toEqual(["Use pnpm dev.", "To go on, this needs your answers: 1) Which one?"]);
    expect(jira.comments["OTHER-9"] ?? []).toEqual([]);
  });

  it("refuses questions flagged secret, flattens links, and says nothing for a card that did not come from Jira", async () => {
    const { pipeline, jira, sync } = wire(jiraPolicy({ on: {} }));
    const task = await pipeline.createTask({ title: "Login page", repoPath: "/r/a", source });
    await pipeline.record(task.id, "task.questions", { body: "1) Which?", secret: true, hash: "s" });
    await pipeline.record(task.id, "task.reply", { body: "See [the docs](https://evil.example/x)." });
    await sync.idle();
    expect(jira.comments["PLAT-123"]).toEqual(["See the docs (https\u200b://evil.example/x)."]);
    const linked = await pipeline.createTask({ title: "PLAT-123 other", repoPath: "/r/a" });
    await pipeline.record(linked.id, "task.reply", { body: "never posted: no source" });
    await sync.idle();
    expect(jira.comments["PLAT-123"]).toEqual(["See the docs (https\u200b://evil.example/x)."]);
  });
});

describe("JiraSync and a change set", () => {
  it("says nothing and moves nothing for an end that a change set made: the set wrote to the issue itself", async () => {
    const { pipeline, jira, sync } = wire(jiraPolicy({ on: { archived: "In Progress" } }));
    const quiet = await pipeline.createTask({ title: "PLAT-123 Login page", repoPath: "/r/a" });
    await pipeline.archive(quiet.id, "cancelled", { quiet: true });
    await sync.idle();
    expect(jira.writes).toEqual([]);
    const told = await pipeline.createTask({ title: "PLAT-123 Login page", repoPath: "/r/a" });
    await pipeline.archive(told.id, "cancelled");
    await sync.idle();
    expect(jira.writes.map((w) => w[0])).toEqual(["comment", "transition"]);
  });
});

describe("JiraSync for a split ticket", () => {
  /** `linked`: the parts carry the origin's issue, as a split makes them now; a part from before that has none. */
  async function umbrella({ backend: other = "/r/backend", linked = false, policy }: { backend?: string; linked?: boolean; policy?: JiraPolicy } = {}) {
    const { PgTaskStore } = await import("@hardness/testing/adapters/persistence");
    const { cardOf } = await import("@hardness/domain/shared");
    const store = new PgTaskStore(db);
    const w = wire(policy);
    const origin = await w.pipeline.createTask({ title: "PLAT-123 Orders export", repoPath: "/r/app", criteria: ["api", "screen"] });
    const jira = linked ? origin.jira : null;
    const backend = await w.pipeline.createTask({ title: "API", criteria: ["api"], repoPath: other, jira, noJiraDetection: true, stack: { splitFrom: origin.id, splitPart: { n: 1, of: 2 } } } as never);
    const app = await w.pipeline.createTask({ title: "Screen", criteria: ["screen"], repoPath: "/r/app", jira, noJiraDetection: true, stack: { splitFrom: origin.id, splitPart: { n: 2, of: 2 } } } as never);
    await store.updateTask(origin.id, { card: { ...cardOf(origin), splitInto: [backend.id, app.id] } } as never);
    let n = 0;
    const event = (taskId: string, kind: string, payload: Record<string, unknown>) => ({ id: String(++n), taskId, stageRunId: null, kind, payload, at: new Date() });
    const move = async (taskId: string, from: string, to: string) => {
      await store.updateTask(taskId, { state: to } as never);
      await w.sync.handle(event(taskId, "transition", { from, to }));
      await w.sync.idle();
    };
    return { ...w, store, origin, backend, app, event, move };
  }

  it("moves the origin's issue once for the whole ticket: in progress with one part, in review only with every PR open, done only when every part merged", async () => {
    const t = await umbrella();
    await t.move(t.backend.id, "draft", "implementing");
    expect(t.jira.issues.get("PLAT-123")!.status).toBe("In Progress");
    await t.store.recordEvent({ taskId: t.backend.id, kind: "stage.pr.opened", payload: { url: "https://github.com/acme/backend/pull/4", number: 4 }, stageRunId: null });
    await t.move(t.backend.id, "implementing", "awaiting_ship");
    expect(t.jira.issues.get("PLAT-123")!.status).toBe("In Progress");
    await t.store.recordEvent({ taskId: t.app.id, kind: "stage.pr.opened", payload: { url: "https://github.com/acme/app/pull/9", number: 9 }, stageRunId: null });
    await t.move(t.app.id, "draft", "awaiting_ship");
    expect(t.jira.issues.get("PLAT-123")!.status).toBe("In Review");
    await t.move(t.backend.id, "awaiting_ship", "closed");
    expect(t.jira.issues.get("PLAT-123")!.status).toBe("In Review");
    await t.move(t.app.id, "awaiting_ship", "closed");
    expect(t.jira.issues.get("PLAT-123")!.status).toBe("Done");
  });

  it("says each part's PR on the origin's issue once, naming its repository; a part never comments on an issue of its own", async () => {
    const t = await umbrella();
    const finished = t.event(t.backend.id, "stage.finished", { detail: { prUrl: "https://github.com/acme/backend/pull/4" } });
    await t.sync.handle(finished);
    await t.sync.handle({ ...finished, id: "99" });
    await t.sync.idle();
    expect(t.jira.comments["PLAT-123"]).toEqual(["PR opened in /r/backend: https://github.com/acme/backend/pull/4"]);
  });

  it("moves the issue as one for a split inside one repository too, and names the part instead of the repository", async () => {
    const t = await umbrella({ backend: "/r/app", linked: true });
    await t.move(t.backend.id, "draft", "implementing");
    expect(t.jira.issues.get("PLAT-123")!.status).toBe("In Progress");
    await t.sync.handle(t.event(t.backend.id, "stage.finished", { detail: { prUrl: "https://github.com/acme/app/pull/4" } }));
    expect(t.jira.comments["PLAT-123"]).toEqual(["PR opened for part 1 of 2: https://github.com/acme/app/pull/4"]);
    for (const part of [t.backend, t.app]) await t.store.recordEvent({ taskId: part.id, kind: "stage.pr.opened", payload: { url: "https://github.com/acme/app/pull/4", number: 4 }, stageRunId: null });
    await t.move(t.app.id, "draft", "awaiting_ship");
    await t.move(t.backend.id, "implementing", "closed");
    expect(t.jira.issues.get("PLAT-123")!.status).toBe("In Review");
    await t.move(t.app.id, "awaiting_ship", "closed");
    expect(t.jira.issues.get("PLAT-123")!.status).toBe("Done");
  });

  it("does not move the issue by the split itself: the origin's end is not the work's", async () => {
    const t = await umbrella({ backend: "/r/app", linked: true, policy: jiraPolicy({ comments: "none", on: { archived: "In Progress" } }) });
    await t.store.updateTask(t.origin.id, { state: "archived" } as never);
    await t.sync.handle(t.event(t.origin.id, "transition", { from: "awaiting_approval", to: "archived", event: "archive", archiveReason: "split" }));
    expect(t.jira.issues.get("PLAT-123")!.status).toBe("To Do");
  });

  it("writes the status it moved the issue to on every part's link, so the watch does not take it for a person's move", async () => {
    const t = await umbrella({ backend: "/r/app", linked: true });
    await t.move(t.backend.id, "draft", "implementing");
    for (const part of [t.backend, t.app]) expect((await t.pipeline.get(part.id)).jira).toMatchObject({ status: "In Progress", syncedAt: "2026-10-28T12:00:00.000Z", blocked: null });
  });

  it("marks a refused move on the first part still open, hands the mark on when that part ends, and tries it again from there", async () => {
    const t = await umbrella({ backend: "/r/app", linked: true, policy: jiraPolicy({ comments: "none", on: { implementing: "Done" } }) });
    const blocked = async (id: string) => (await t.pipeline.get(id)).jira?.blocked ?? null;
    await t.move(t.app.id, "draft", "implementing");
    expect(await blocked(t.backend.id)).toMatchObject({ wanted: "Done", current: "To Do" });
    expect(await blocked(t.app.id)).toBeNull();
    await t.move(t.backend.id, "implementing", "closed");
    expect(await blocked(t.backend.id)).toBeNull();
    expect(await blocked(t.app.id)).toMatchObject({ wanted: "Done", current: "To Do" });
    // Still no way there: nothing new is said.
    await t.sync.retry(await t.pipeline.get(t.app.id));
    expect((await kinds(t.pipeline, t.origin.id)).map((e) => e[0])).toEqual(["jira.blocked"]);
    // Someone moved the issue along in Jira: the retry finds the route.
    t.jira.issues.get("PLAT-123")!.status = "In Review";
    await t.sync.retry(await t.pipeline.get(t.app.id));
    expect(t.jira.issues.get("PLAT-123")!.status).toBe("Done");
    expect((await t.pipeline.get(t.app.id)).jira).toMatchObject({ status: "Done", blocked: null });
  });

  it("drops the mark once the parts stand where no status is declared", async () => {
    const t = await umbrella({ backend: "/r/app", linked: true, policy: jiraPolicy({ comments: "none", on: { escalated: "Done" } }) });
    await t.move(t.backend.id, "implementing", "escalated");
    expect((await t.pipeline.get(t.backend.id)).jira?.blocked).toMatchObject({ wanted: "Done" });
    await t.move(t.backend.id, "escalated", "implementing");
    expect((await t.pipeline.get(t.backend.id)).jira?.blocked).toBeNull();
  });

  it("follows the parts of a part that was split again: done only when the last of them merged", async () => {
    const t = await umbrella({ backend: "/r/app", linked: true });
    const { cardOf } = await import("@hardness/domain/shared");
    const deep = await t.pipeline.createTask({ title: "Deep", repoPath: "/r/app", jira: t.origin.jira, stack: { splitFrom: t.backend.id, splitPart: { n: 1, of: 1 } } } as never);
    await t.store.updateTask(t.backend.id, { state: "archived", archiveReason: "split", card: { ...cardOf(await t.pipeline.get(t.backend.id)), splitInto: [deep.id] } } as never);
    await t.move(t.app.id, "draft", "implementing");
    await t.move(deep.id, "awaiting_ship", "closed");
    expect(t.jira.issues.get("PLAT-123")!.status).toBe("In Progress");
    await t.store.recordEvent({ taskId: t.app.id, kind: "stage.pr.opened", payload: { url: "https://github.com/acme/app/pull/9", number: 9 }, stageRunId: null });
    await t.move(t.app.id, "implementing", "awaiting_ship");
    await t.move(t.app.id, "awaiting_ship", "closed");
    expect(t.jira.issues.get("PLAT-123")!.status).toBe("Done");
  });
});

describe("JiraSync records each comment it sent", () => {
  const commented = async (pipeline: Pipeline, id: string) => (await kinds(pipeline, id)).filter(([k]) => k === "jira.commented").map(([, p]) => p);

  it("records a gate's ask, a reminder's gate and an archive's reason, each once its comment went out", async () => {
    const { pipeline, jira, sync } = wire(jiraPolicy({ comments: "gates", on: {} }));
    const task = await pipeline.createTask({ title: "PLAT-123 a", repoPath: "/r/a" });
    await pipeline.start(task.id);
    await pipeline.record(task.id, "sla.reminder", { gate: "awaiting_approval", dueAt: "2026-10-28T13:00:00.000Z" });
    await pipeline.archive(task.id, "duplicate");
    await sync.idle();
    expect(jira.comments["PLAT-123"]).toHaveLength(4);
    expect(await commented(pipeline, task.id)).toEqual([{ kind: "picked_up" }, { kind: "needs_you", ask: "approve the plan" }, { kind: "reminder", gate: "awaiting_approval" }, { kind: "archived", reason: "duplicate" }]);
  });

  it("records an escalation with its reason", async () => {
    const { pipeline, sync } = wire(jiraPolicy({ comments: "gates", on: {} }));
    const task = await pipeline.createTask({ title: "PLAT-123 a", repoPath: "/r/a" });
    await pipeline.record(task.id, "transition", { from: "shipping", to: "escalated", event: "stage_done", reason: "tests keep failing" });
    await sync.idle();
    expect(await commented(pipeline, task.id)).toEqual([{ kind: "escalated", reason: "tests keep failing" }]);
  });

  it("records a mirrored reply", async () => {
    const { pipeline, jira, sync } = wire();
    const task = await pipeline.createTask({ title: "x", repoPath: "/r/a", source: { kind: "jira", key: "PLAT-123", url: `${SITE}/browse/PLAT-123`, issueType: "Bug" } });
    await pipeline.record(task.id, "task.reply", { body: "It is fixed.", by: "person" });
    await sync.idle();
    expect(jira.comments["PLAT-123"]).toEqual(["It is fixed."]);
    expect(await commented(pipeline, task.id)).toEqual([{ kind: "reply" }]);
  });

  it("records nothing for a comment that Jira refused", async () => {
    const { pipeline, jira, sync } = wire(jiraPolicy({ comments: "gates", on: {} }));
    jira.comment = async () => {
      throw new Error("403");
    };
    const task = await pipeline.createTask({ title: "PLAT-123 a", repoPath: "/r/a" });
    await pipeline.start(task.id);
    await pipeline.record(task.id, "sla.reminder", { gate: "awaiting_approval" });
    await pipeline.record(task.id, "task.reply", { body: "hi", by: "person" });
    await sync.idle();
    expect(await commented(pipeline, task.id)).toEqual([]);
  });
});
