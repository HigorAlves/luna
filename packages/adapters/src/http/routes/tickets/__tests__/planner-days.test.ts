// A planner day and the focus log by day: over HTTP and Postgres.
import { randomUUID } from "node:crypto";

import type { DataSource } from "typeorm";
import { afterAll, beforeAll, beforeEach, describe, expect, it } from "vitest";

import { freshTestDatabase } from "@hardness/testing/database";
import { emptyPlanner, ticketsWorld } from "@hardness/testing/tickets-world";

let db: DataSource;
let w: ReturnType<typeof ticketsWorld>;

beforeAll(async () => {
  db = await freshTestDatabase();
});
afterAll(async () => {
  await db.destroy();
});
beforeEach(async () => {
  await emptyPlanner(db);
  w = ticketsWorld(db, { settings: { timeZone: "UTC" }, now: () => new Date("2026-03-09T12:00:00Z") });
});

const focus = (taskId: string | null, day: string, seconds: number, extra: object = {}) =>
  w.call("POST", "/planner/focus", { taskId, day, seconds, at: `${day}T10:00:00Z`, ...extra }, w.key());

describe("GET /planner/days/{day}", () => {
  it("sums what happened to a ticket on the day: its end, its focus, its runs and its roll", async () => {
    const t = await w.ticket({ title: "Ship it", day: "2026-03-08" });
    await db.query("update tasks set state = 'closed', state_since = $2 where id = $1", [t.id, "2026-03-08T15:00:00Z"]);
    expect((await focus(t.id, "2026-03-08", 600, { startedAt: "2026-03-08T09:50:00Z" })).status).toBe(201);
    await w.spend(t.id, 0.5, new Date("2026-03-08T11:00:00Z"));
    const rolled = await w.ticket({ title: "Slips", day: "2026-03-08" });
    await w.area.clock.pass();

    const { status, body } = await w.call("GET", "/planner/days/2026-03-08");
    expect(status).toBe(200);
    expect(body).toMatchObject({ day: "2026-03-08", timeZone: "UTC", from: "2026-03-08T00:00:00.000Z", to: "2026-03-09T00:00:00.000Z", totals: { closed: 1, archived: 0, focusSeconds: 600, agentUsd: 0.5 } });
    expect(body.tickets).toHaveLength(2);
    expect(body.tickets[0]).toMatchObject({ taskId: t.id, title: "Ship it", focusSeconds: 600, agentUsd: 0.5, ended: { state: "closed", archiveReason: null } });
    expect(body.tickets[1]).toMatchObject({ taskId: rolled.id, ended: null, rolledOut: { onto: "2026-03-09" } });
  });

  it("answers an empty day with no tickets", async () => {
    expect(await w.call("GET", "/planner/days/2026-03-08")).toMatchObject({ status: 200, body: { day: "2026-03-08", tickets: [], totals: { closed: 0, focusSeconds: 0 } } });
  });

  it("refuses a day that is not one", async () => {
    expect(await w.call("GET", "/planner/days/2026-02-30")).toMatchObject({ status: 400 });
    expect(await w.call("GET", "/planner/days/today")).toMatchObject({ status: 400 });
  });
});

describe("GET /planner/focus", () => {
  it("keeps to a day, to a range, and to a ticket", async () => {
    const [a, b] = [await w.ticket(), await w.ticket()];
    await focus(a.id, "2026-03-01", 60);
    await focus(a.id, "2026-03-02", 120);
    await focus(b.id, "2026-03-03", 180);
    const seconds = async (query: string) => ((await w.call("GET", `/planner/focus${query}`)).body.items as Array<{ seconds: number }>).map((i) => i.seconds).sort((x, y) => x - y);
    expect(await seconds("?day=2026-03-02")).toEqual([120]);
    expect(await seconds("?from=2026-03-02&to=2026-03-03")).toEqual([120, 180]);
    expect(await seconds("?from=2026-03-02")).toEqual([120, 180]);
    expect(await seconds(`?taskId=${a.id}`)).toEqual([60, 120]);
    expect(await seconds("")).toEqual([60, 120, 180]);
    expect((await w.call("GET", "/planner/focus?day=2026-03-02")).body.seq).toEqual(expect.any(Number));
  });

  it("refuses a bad query with a 400", async () => {
    expect(await w.call("GET", "/planner/focus?day=2026-03-02&from=2026-03-01")).toMatchObject({ status: 400 });
    expect(await w.call("GET", "/planner/focus?day=2026-02-30")).toMatchObject({ status: 400 });
    expect(await w.call("GET", "/planner/focus?from=2026-13-01")).toMatchObject({ status: 400 });
    expect(await w.call("GET", "/planner/focus?from=2026-03-05&to=2026-03-01")).toMatchObject({ status: 400 });
    expect(await w.call("GET", `/planner/focus?taskId=nope`)).toMatchObject({ status: 400 });
  });

  it("still takes a focus without startedAt, and refuses a bad one", async () => {
    const t = await w.ticket();
    expect(await focus(t.id, "2026-03-02", 60)).toMatchObject({ status: 201, body: { startedAt: null } });
    expect(await focus(t.id, "2026-03-02", 60, { startedAt: "2026-03-02T09:00:00Z" })).toMatchObject({ status: 201, body: { startedAt: "2026-03-02T09:00:00Z" } });
    expect(await focus(t.id, "2026-03-02", 60, { startedAt: "nine o'clock" })).toMatchObject({ status: 400 });
    expect(await focus(randomUUID(), "2026-03-02", 1)).toMatchObject({ status: 404 });
  });

  it("is still the list of the other entities when the entity is not focus", async () => {
    await w.project();
    expect((await w.call("GET", "/planner/project")).body.items).toHaveLength(1);
  });
});
