import type { JiraActivityItem } from "@hardness/contracts";
import { type MemoryJiraActivityStore, memoryJiraActivityStore } from "@hardness/testing/memory-jira-activity-store";
import { beforeEach, describe, expect, it, vi } from "vitest";

import { ACTIVITY_LIMIT, JiraActivity, readActivityCursor, writeActivityCursor } from "../jira-activity.ts";
import { BadCursorError } from "../jira-issues.ts";

const NOW = new Date("2026-05-02T12:00:00Z");
const at = (m: number) => new Date(NOW.getTime() - m * 60_000);

let store: MemoryJiraActivityStore;
let published: JiraActivityItem[][];
let activity: JiraActivity;

const event = (m: number, over: Partial<Parameters<MemoryJiraActivityStore["addEvent"]>[0]> = {}) =>
  store.addEvent({ at: at(m), kind: "jira.moved", payload: { status: "Done" }, site: "acme", key: "PLAT-1", taskId: "t1", ticket: "LUNA-1", ...over });
const outcome = (m: number, over: { site?: string; key?: string | null } = {}) =>
  store.addOutcome({ site: over.site ?? "acme", key: over.key === undefined ? "PLAT-2" : over.key, kind: "intake.held", payload: {} }, at(m));

beforeEach(() => {
  store = memoryJiraActivityStore();
  published = [];
  activity = new JiraActivity({ store, publish: (items) => published.push(items), now: () => NOW });
});

describe("page", () => {
  it("merges both sources newest first, an event before an outcome of the same time", async () => {
    const o = await outcome(5);
    const e1 = event(5);
    const e2 = event(1);
    const o2 = await outcome(3);
    const page = await activity.page({});
    expect(page.items.map((i) => i.id)).toEqual([e2.id, o2.id, e1.id, o.id]);
    expect(page.cursor).toBeNull();
  });

  it("drops a fact that no client reads", async () => {
    event(2, { kind: "jira.unknown" });
    const e = event(1);
    expect((await activity.page({})).items.map((i) => i.id)).toEqual([e.id]);
  });

  it("keeps `limit` items and gives a cursor", async () => {
    for (let m = 1; m <= 5; m++) event(m);
    const page = await activity.page({ limit: 3 });
    expect(page.items).toHaveLength(3);
    expect(page.cursor).not.toBeNull();
  });

  it("limits to 50 by default and to 200 at most", async () => {
    for (let m = 1; m <= 210; m++) event(m);
    expect((await activity.page({})).items).toHaveLength(ACTIVITY_LIMIT);
    expect((await activity.page({ limit: 200 })).items).toHaveLength(200);
  });

  it("walks two pages with no gap and no repeat when three items share one time", async () => {
    const e1 = event(5);
    const e2 = event(5);
    const o1 = await outcome(5);
    const e3 = event(9);
    const o2 = await outcome(2);
    const seen: string[] = [];
    let cursor: string | undefined;
    do {
      const page = await activity.page({ limit: 2, ...(cursor ? { cursor } : {}) });
      seen.push(...page.items.map((i) => i.id));
      cursor = page.cursor ?? undefined;
    } while (cursor);
    expect(seen).toEqual([o2.id, e2.id, e1.id, o1.id, e3.id]);
  });

  it("walks every item once when one source holds all of a page", async () => {
    const outs = [];
    for (let m = 1; m <= 4; m++) outs.push(await outcome(m));
    const e = event(10);
    const seen: string[] = [];
    let cursor: string | undefined;
    do {
      const page = await activity.page({ limit: 3, ...(cursor ? { cursor } : {}) });
      seen.push(...page.items.map((i) => i.id));
      cursor = page.cursor ?? undefined;
    } while (cursor);
    expect(seen).toEqual([...outs.map((o) => o.id), e.id]);
  });

  it("keeps only what is later than `since`", async () => {
    event(30);
    const e = event(2);
    const o = await outcome(1);
    const page = await activity.page({ since: at(10).toISOString() });
    expect(page.items.map((i) => i.id)).toEqual([o.id, e.id]);
  });

  it("keeps only one site", async () => {
    event(3);
    const b = event(2, { site: "beta" });
    const ob = await outcome(1, { site: "beta", key: null });
    await outcome(4, { site: "acme" });
    const page = await activity.page({ site: "beta" });
    expect(page.items.map((i) => i.id)).toEqual([ob.id, b.id]);
  });

  it("refuses a cursor that it did not write", async () => {
    for (const cursor of ["nope", Buffer.from("[1]").toString("base64url"), Buffer.from('{"e":["x","1"],"o":null}').toString("base64url")]) {
      await expect(activity.page({ cursor })).rejects.toBeInstanceOf(BadCursorError);
    }
  });

  it("carries where the person last looked", async () => {
    expect((await activity.page({})).seenAt).toBeNull();
    await activity.seen(at(5));
    expect((await activity.page({})).seenAt).toBe(at(5).toISOString());
  });
});

describe("cursor", () => {
  it("reads what it wrote", () => {
    const cursor = { events: { at: at(1), seq: "4" }, outcomes: null };
    expect(readActivityCursor(writeActivityCursor(cursor))).toEqual(cursor);
  });
});

describe("seen", () => {
  it("never moves back", async () => {
    await activity.seen(at(5));
    await activity.seen(at(20));
    expect(await store.seenAt()).toEqual(at(5));
  });

  it("never goes past now", async () => {
    await activity.seen(new Date(NOW.getTime() + 3_600_000));
    expect(await store.seenAt()).toEqual(NOW);
  });
});

describe("note and announce", () => {
  it("note records an outcome and publishes one worded item", async () => {
    await activity.note({ site: "acme", key: "PLAT-9", kind: "intake.held", payload: {} });
    expect(published).toHaveLength(1);
    expect(published[0]).toHaveLength(1);
    expect(published[0]![0]).toMatchObject({ kind: "intake_held", key: "PLAT-9", at: NOW.toISOString() });
    expect((await activity.page({})).items).toHaveLength(1);
  });

  it("note warns without issue text when the store fails", async () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    store.addOutcome = async () => {
      throw new Error("secret PLAT-9 text");
    };
    await expect(activity.note({ site: "acme", key: "PLAT-9", kind: "intake.held", payload: {} })).resolves.toBeUndefined();
    expect(warn).toHaveBeenCalledOnce();
    expect(String(warn.mock.calls[0]![0])).not.toContain("PLAT-9");
    expect(String(warn.mock.calls[0]![0])).not.toContain("secret");
    warn.mockRestore();
  });

  it("announce publishes a jira.* event", async () => {
    const e = event(1);
    await activity.announce(e.id);
    expect(published).toHaveLength(1);
    expect(published[0]![0]).toMatchObject({ id: e.id, kind: "reached" });
  });

  it("announce publishes nothing for another kind or a missing event", async () => {
    const e = event(1, { kind: "task.created" });
    await activity.announce(e.id);
    await activity.announce("e999");
    expect(published).toEqual([]);
  });

  it("announce warns and does not throw when publish fails", async () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const loud = new JiraActivity({ store, publish: () => { throw new Error("down"); }, now: () => NOW });
    const e = event(1);
    await expect(loud.announce(e.id)).resolves.toBeUndefined();
    expect(warn).toHaveBeenCalledOnce();
    warn.mockRestore();
  });
});

describe("latest", () => {
  it("takes the newer of an event and an outcome of an issue", async () => {
    event(10);
    await outcome(2, { key: "PLAT-1" });
    event(7, { taskId: "t2", key: "PLAT-3", ticket: "LUNA-3" });
    const latest = await activity.latest({ taskIds: ["t1", "t2"], issues: [{ site: "acme", key: "PLAT-1" }] });
    expect(latest.get("acme/PLAT-1")).toMatchObject({ kind: "intake_held", by: "intake" });
    expect(latest.get("acme/PLAT-3")).toMatchObject({ kind: "reached", text: "It reached Done in Jira" });
    expect(latest.size).toBe(2);
  });

  it("answers nothing for an issue with no fact", async () => {
    expect((await activity.latest({ taskIds: ["t9"], issues: [{ site: "acme", key: "PLAT-1" }] })).size).toBe(0);
  });
});

describe("forIssue", () => {
  it("keeps one issue, newest first", async () => {
    const a = event(5);
    event(4, { key: "PLAT-2", taskId: "t2" });
    const o = await outcome(1, { key: "PLAT-1" });
    await outcome(3, { key: "PLAT-2" });
    const items = await activity.forIssue("acme", "PLAT-1");
    expect(items.map((i) => i.id)).toEqual([o.id, a.id]);
  });

  it("gives 50 at most", async () => {
    for (let m = 1; m <= 60; m++) event(m);
    expect(await activity.forIssue("acme", "PLAT-1")).toHaveLength(50);
  });
});
