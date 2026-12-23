// What a planner day reads from Postgres: each read keeps to its window; the migration goes up and down.
import { randomUUID } from "node:crypto";

import type { DataSource } from "typeorm";
import { afterAll, beforeAll, beforeEach, describe, expect, it } from "vitest";

import { emptyPlanner } from "@hardness/testing/tickets-world";
import { freshTestDatabase } from "@hardness/testing/database";
import { AddPlannerRolls1796500000000 } from "../../migrations/1796500000000-AddPlannerRolls.ts";
import { PgPlannerDayStore } from "../planner-day-store.ts";

let db: DataSource;
let store: PgPlannerDayStore;
beforeAll(async () => {
  db = await freshTestDatabase();
  store = new PgPlannerDayStore(db);
});
afterAll(async () => {
  await db.destroy();
});
beforeEach(() => emptyPlanner(db));

const at = (s: string) => new Date(s);
const ticket = async (over: { title?: string; state?: string; since?: string; created?: string; reason?: string } = {}): Promise<string> => {
  const [row] = (await db.query(
    `insert into tasks (title, state, retries, state_since, created_at, "archiveReason") values ($1, $2, '{}', $3, coalesce($4::timestamptz, now()), $5) returning id`,
    [over.title ?? "t", over.state ?? "draft", over.since ?? null, over.created ?? null, over.reason ?? null],
  )) as Array<{ id: string }>;
  return row!.id;
};
const run = async (taskId: string, startedAt: string, endedAt: string | null, cost: number | null) => {
  await db.query("insert into stage_runs (task_id, stage, attempt, status, cost_usd, started_at, ended_at) values ($1, 'triage', 1, 'passed', $2, $3, $4)", [taskId, cost, startedAt, endedAt]);
};
const focusRow = (day: string, taskId: string | null) =>
  db.query("insert into planner_items (entity, id, value, task_id, seq) values ('focus', $1, $2, null, 0)", [randomUUID(), JSON.stringify({ day, taskId, seconds: 60 })]);

describe("PgPlannerDayStore", () => {
  it("ended keeps to [from, to) by state_since, and reads the reason", async () => {
    const last = await ticket({ state: "closed", since: "2026-12-22T23:59:00Z" });
    const next = await ticket({ state: "archived", since: "2026-12-23T00:00:00Z", reason: "duplicate" });
    await ticket({ state: "draft", since: "2026-12-22T12:00:00Z" });
    const window = [at("2026-12-22T00:00:00Z"), at("2026-12-23T00:00:00Z")] as const;
    expect(await store.ended(...window)).toEqual([{ id: last, state: "closed", archiveReason: null, at: at("2026-12-22T23:59:00Z") }]);
    expect(await store.ended(at("2026-12-23T00:00:00Z"), at("2026-12-24T00:00:00Z"))).toEqual([{ id: next, state: "archived", archiveReason: "duplicate", at: at("2026-12-23T00:00:00Z") }]);
  });

  it("created keeps to [from, to)", async () => {
    const inside = await ticket({ created: "2026-12-22T00:00:00Z" });
    await ticket({ created: "2026-12-23T00:00:00Z" });
    expect(await store.created(at("2026-12-22T00:00:00Z"), at("2026-12-23T00:00:00Z"))).toEqual([{ id: inside, at: at("2026-12-22T00:00:00Z") }]);
  });

  it("runs keeps a run that began before the window and ended inside it, and parses the cost", async () => {
    const id = await ticket();
    await run(id, "2026-12-21T23:00:00Z", "2026-12-22T01:00:00Z", 1.25);
    await run(id, "2026-12-21T10:00:00Z", "2026-12-21T11:00:00Z", 9);
    await run(id, "2026-12-23T00:00:00Z", null, null);
    await run(id, "2026-12-22T05:00:00Z", null, 0.5);
    const got = await store.runs(at("2026-12-22T00:00:00Z"), at("2026-12-23T00:00:00Z"));
    expect(got).toEqual([
      { taskId: id, startedAt: at("2026-12-21T23:00:00Z"), endedAt: at("2026-12-22T01:00:00Z"), costUsd: 1.25 },
      { taskId: id, startedAt: at("2026-12-22T05:00:00Z"), endedAt: null, costUsd: 0.5 },
    ]);
  });

  it("focus keeps to its days and its ticket, with the stream's seq", async () => {
    const id = await ticket();
    await focusRow("2026-12-21", id);
    await focusRow("2026-12-22", id);
    await focusRow("2026-12-22", null);
    await focusRow("2026-12-24", id);
    const days = await store.focus({ fromDay: "2026-12-22", toDay: "2026-12-23" });
    expect(days.rows.map((r) => r.value.day)).toEqual(["2026-12-22", "2026-12-22"]);
    expect(days.seq).toBeGreaterThanOrEqual(Math.max(...days.rows.map((r) => r.seq)));
    expect((await store.focus({ taskId: id })).rows.map((r) => r.value.day)).toEqual(["2026-12-21", "2026-12-22", "2026-12-24"]);
    expect((await store.focus({ fromDay: "2026-12-22", toDay: "2026-12-22", taskId: id })).rows).toHaveLength(1);
  });

  it("rolls keeps a row whose from or onto is in the days", async () => {
    const id = await ticket();
    await db.query("insert into planner_rolls (task_id, from_day, onto_day) values ($1, '2026-12-20', '2026-12-21'), ($1, '2026-12-21', '2026-12-22'), ($1, '2026-12-22', '2026-12-23'), ($1, '2026-12-10', '2026-12-11')", [id]);
    const got = await store.rolls("2026-12-22", "2026-12-22");
    expect(got.map((r) => [r.from, r.onto])).toEqual([["2026-12-21", "2026-12-22"], ["2026-12-22", "2026-12-23"]]);
    expect(got[0]!.taskId).toBe(id);
    expect(got[0]!.at).toBeInstanceOf(Date);
  });

  it("titles leaves a deleted ticket out", async () => {
    const kept = await ticket({ title: "kept" });
    const gone = await ticket({ title: "gone" });
    await db.query("delete from tasks where id = $1", [gone]);
    expect([...(await store.titles([kept, gone, randomUUID()])).entries()]).toEqual([[kept, "kept"]]);
    expect((await store.titles([])).size).toBe(0);
  });
});

describe("the migration", () => {
  it("goes down and up again", async () => {
    const runner = db.createQueryRunner();
    try {
      const migration = new AddPlannerRolls1796500000000();
      const has = async () => ((await runner.query("select to_regclass('planner_rolls') as t")) as Array<{ t: string | null }>)[0]!.t !== null;
      expect(await has()).toBe(true);
      await migration.down(runner);
      expect(await has()).toBe(false);
      await migration.up(runner);
      expect(await has()).toBe(true);
    } finally {
      await runner.release();
    }
  });
});
