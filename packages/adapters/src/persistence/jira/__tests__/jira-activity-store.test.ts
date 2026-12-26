// Jira's activity and the seen mark over Postgres.
import type { DataSource } from "typeorm";
import { afterAll, beforeAll, beforeEach, describe, expect, it } from "vitest";

import { freshTestDatabase } from "@hardness/testing/database";
import { AddJiraActivity1796600000000 } from "../../migrations/1796600000000-AddJiraActivity.ts";
import { PgTaskStore } from "../../tasks/task-store.ts";
import { PgJiraActivityStore } from "../jira-activity-store.ts";

let db: DataSource;
let store: PgJiraActivityStore;
beforeAll(async () => {
  db = await freshTestDatabase();
});
afterAll(async () => {
  await db.destroy();
});
beforeEach(async () => {
  await db.query("truncate jira_outcomes, jira_seen, events, planner_items restart identity cascade");
  await db.query("delete from tasks");
  store = new PgJiraActivityStore(db);
});

const AT = new Date("2026-10-28T10:00:00Z");
const later = (s: number) => new Date(AT.getTime() + s * 1000);
const LINK = { key: "LUNA-41", url: "https://acme.atlassian.net/browse/LUNA-41", issueType: null, status: null, priority: null, dueAt: null, syncedAt: null, blocked: null, linkedAt: null, timeZone: null };

const task = async (jira: object | null = null) => {
  const { id } = await new PgTaskStore(db).createTask({ title: "a", description: "", criteria: [], repoPath: "/r/shop", source: null });
  if (jira) await db.query("update tasks set jira = $2 where id = $1", [id, JSON.stringify(jira)]);
  return id;
};
const event = async (taskId: string, kind: string, at: Date, payload: object = {}): Promise<string> => {
  const [row] = (await db.query("insert into events (task_id, kind, payload, at) values ($1, $2, $3, $4) returning id", [taskId, kind, JSON.stringify(payload), at])) as Array<{ id: string }>;
  return row!.id;
};
const query = { since: null, site: null, key: null, limit: 10, before: null };

describe("PgJiraActivityStore", () => {
  it("lists events newest first, then by row id, and pages by the keyset", async () => {
    const id = await task(LINK);
    const a = await event(id, "jira.moved", AT);
    const b = await event(id, "jira.moved", AT);
    const c = await event(id, "jira.moved", later(5));
    const all = await store.facts(query);
    expect(all.events.map((f) => f.id)).toEqual([`e${c}`, `e${b}`, `e${a}`]);
    expect(all.events[0]!.seq).toBe(c);
    const page = await store.facts({ ...query, limit: 1 });
    expect(page.events.map((f) => f.id)).toEqual([`e${c}`]);
    const next = await store.facts({ ...query, limit: 1, before: { events: { at: later(5), seq: c }, outcomes: null } });
    expect(next.events.map((f) => f.id)).toEqual([`e${b}`]);
    const top = await store.facts({ ...query, before: { events: { at: AT, seq: "9223372036854775807" }, outcomes: null } });
    expect(top.events.map((f) => f.id), "the top id keeps every item of its time").toEqual([`e${b}`, `e${a}`]);
  });

  it("keeps only what is later than since", async () => {
    const id = await task(LINK);
    await event(id, "jira.moved", AT);
    const b = await event(id, "jira.moved", later(5));
    await store.addOutcome({ site: "acme.atlassian.net", key: null, kind: "site.failed", payload: {} }, AT);
    const out = await store.facts({ ...query, since: AT });
    expect(out.events.map((f) => f.id)).toEqual([`e${b}`]);
    expect(out.outcomes).toEqual([]);
  });

  it("takes the site and key from the payload, else from the ticket's link", async () => {
    const linked = await task(LINK);
    const bare = await task();
    await event(linked, "jira.moved", AT);
    await event(bare, "jira.moved", later(1), { key: "PLAT-9", site: "beta.atlassian.net" });
    const [named, own] = (await store.facts(query)).events;
    expect([named!.site, named!.key, named!.taskId]).toEqual(["beta.atlassian.net", "PLAT-9", bare]);
    expect([own!.site, own!.key, own!.taskId]).toEqual(["acme.atlassian.net", "LUNA-41", linked]);
    expect((await store.facts({ ...query, key: "LUNA-41" })).events.map((f) => f.taskId)).toEqual([linked]);
    expect((await store.facts({ ...query, site: "beta.atlassian.net" })).events.map((f) => f.taskId)).toEqual([bare]);
    expect((await store.facts({ ...query, site: "beta.atlassian.net", key: "LUNA-41" })).events).toEqual([]);
  });

  it("never lists an event that is not a jira.* event", async () => {
    const id = await task(LINK);
    await event(id, "stage.note", AT);
    await event(id, "jiraish", later(1));
    expect((await store.facts(query)).events).toEqual([]);
  });

  it("names the ticket with the planner project's prefix and the ticket's number", async () => {
    const id = await task(LINK);
    await event(id, "jira.moved", AT);
    expect((await store.facts(query)).events[0]!.ticket, "no project").toBeNull();
    const project = "11111111-1111-4111-8111-111111111111";
    await db.query("insert into planner_items (entity, id, value, seq) values ('project', $1, $2, 1)", [project, JSON.stringify({ prefix: "LUNA", archived: false })]);
    await db.query("update task_plan set project_id = $2 where task_id = $1", [id, project]);
    await db.query("update tasks set number = 41 where id = $1", [id]);
    expect((await store.facts(query)).events[0]!.ticket).toBe("LUNA-41");
    await db.query("update planner_items set deleted_at = now() where id = $1", [project]);
    expect((await store.facts(query)).events[0]!.ticket, "a deleted project").toBeNull();
  });

  it("gives each ticket's last event", async () => {
    const one = await task(LINK);
    const two = await task(LINK);
    const none = await task();
    await event(one, "jira.moved", AT);
    const last = await event(one, "jira.synced", later(2));
    await event(one, "stage.note", later(9));
    const other = await event(two, "jira.moved", later(1));
    const got = await store.lastEvents([one, two, none]);
    expect([...got].map(([k, f]) => [k, f.id])).toEqual(expect.arrayContaining([[one, `e${last}`], [two, `e${other}`]]));
    expect(got.size).toBe(2);
    expect((await store.lastEvents([])).size).toBe(0);
  });

  it("adds an outcome and gives each issue's last one", async () => {
    const first = await store.addOutcome({ site: "acme.atlassian.net", key: "LUNA-41", kind: "intake.brief", payload: { a: 1 } }, AT);
    expect(first).toMatchObject({ kind: "intake.brief", payload: { a: 1 }, site: "acme.atlassian.net", key: "LUNA-41", taskId: null, ticket: null, at: AT });
    expect(first.id).toBe(`o${first.seq}`);
    expect(first.seq).toMatch(/^\d+$/);
    const second = await store.addOutcome({ site: "acme.atlassian.net", key: "LUNA-41", kind: "intake.declined", payload: {} }, later(3));
    await store.addOutcome({ site: "acme.atlassian.net", key: null, kind: "site.failed", payload: {} }, later(4));
    const got = await store.lastOutcomes([{ site: "acme.atlassian.net", key: "LUNA-41" }, { site: "acme.atlassian.net", key: "OTHER-1" }]);
    expect([...got.keys()]).toEqual(["acme.atlassian.net/LUNA-41"]);
    expect(got.get("acme.atlassian.net/LUNA-41")!.id).toBe(second.id);
    expect((await store.lastOutcomes([])).size).toBe(0);
    const all = await store.facts({ ...query, site: "acme.atlassian.net" });
    expect(all.outcomes.map((f) => f.kind)).toEqual(["site.failed", "intake.declined", "intake.brief"]);
    expect((await store.facts({ ...query, key: "LUNA-41", limit: 1 })).outcomes.map((f) => f.id)).toEqual([second.id]);
    const page = await store.facts({ ...query, before: { events: null, outcomes: { at: later(3), seq: second.seq } } });
    expect(page.outcomes.map((f) => f.id)).toEqual([first.id]);
  });

  it("gives one event, and null for another kind or a gone one", async () => {
    const id = await task(LINK);
    const jira = await event(id, "jira.moved", AT, { to: "Done" });
    const other = await event(id, "stage.note", AT);
    expect(await store.event(`e${jira}`)).toMatchObject({ id: `e${jira}`, seq: jira, kind: "jira.moved", payload: { to: "Done" }, site: "acme.atlassian.net", key: "LUNA-41", taskId: id });
    expect(await store.event(`e${other}`)).toBeNull();
    expect(await store.event("e999999")).toBeNull();
    expect(await store.event("o1")).toBeNull();
    expect(await store.event("junk")).toBeNull();
  });

  it("never moves the seen mark back", async () => {
    expect(await store.seenAt()).toBeNull();
    await store.seen(later(10));
    await store.seen(AT);
    expect(await store.seenAt()).toEqual(later(10));
    await store.seen(later(20));
    expect(await store.seenAt()).toEqual(later(20));
  });

  it("goes down and up", async () => {
    const migration = new AddJiraActivity1796600000000();
    const runner = db.createQueryRunner();
    await migration.down(runner);
    expect(await db.query("select to_regclass('jira_outcomes') as o, to_regclass('jira_seen') as s, to_regclass('\"IDX_events_jira_at\"') as i")).toEqual([{ o: null, s: null, i: null }]);
    await migration.up(runner);
    await runner.release();
    expect(await store.facts(query)).toEqual({ events: [], outcomes: [] });
  });
});
