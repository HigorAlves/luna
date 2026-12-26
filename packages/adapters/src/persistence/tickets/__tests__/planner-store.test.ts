// The planner store's change log: one row per entity, noted in the same transaction as the write.
import { randomUUID } from "node:crypto";

import type { DataSource } from "typeorm";
import { afterAll, beforeAll, describe, expect, it } from "vitest";

import { freshTestDatabase } from "@hardness/testing/database";
import { streamChangeLog } from "../../tasks/stream-changes.ts";
import { PgPlannerStore } from "../planner-store.ts";

let db: DataSource;
beforeAll(async () => {
  db = await freshTestDatabase();
});
afterAll(async () => {
  await db.destroy();
});

describe("the stream's log", () => {
  it("keeps one row per entity, its last change or its deletion, and reads its value in the replay's snapshot", async () => {
    const store = new PgPlannerStore(db, streamChangeLog());
    const once = () => ({ route: "r", key: randomUUID(), hash: "h", answer: (row: { id: string }) => ({ id: row.id }) });
    const id = randomUUID();
    const made = await store.create("label", id, { name: "bug", hue: 0, excludedFromCapacity: false }, once());
    const edited = await store.patch("label", id, { hue: 3 }, made.row!.seq);
    const rows = () => db.query("select seq, entity, id, op from changes where id = $1", [id]);
    expect(await rows()).toEqual([{ seq: String(edited.seq), entity: "label", id, op: "update" }]);
    expect([...(await store.values(db.manager, "label", [id, randomUUID()])).entries()]).toEqual([[id, { id, seq: edited.seq, name: "bug", hue: 3, excludedFromCapacity: false }]]);
    const gone = await store.remove("label", id);
    expect(await rows()).toEqual([{ seq: String(gone.seq), entity: "label", id, op: "delete" }]);
    expect((await store.values(db.manager, "label", [id])).size).toBe(0);
    // Rolled back, nothing is noted.
    await expect(store.create("label", id, { name: "again" }, once())).rejects.toMatchObject({ code: "id_taken" });
    expect(await rows()).toHaveLength(1);
  });
});

describe("roll", () => {
  it("writes one roll log row for each ticket it moves, in the same transaction, and none for one it skips", async () => {
    const store = new PgPlannerStore(db);
    const make = async (day: string) => {
      const [row] = (await db.query("insert into tasks (title, state, retries) values ('t', 'draft', '{}') returning id")) as Array<{ id: string }>;
      await db.query("update task_plan set day = $2 where task_id = $1", [row!.id, day]);
      return row!.id;
    };
    const moved = await make("2026-12-20");
    const skipped = await make("2026-12-22");
    const move = (id: string, from: string) => ({ id, day: "2026-12-23", dayOrder: 1, startMinute: null, rolledCount: 1, lastRoll: { from, onto: "2026-12-23" } }) as const;
    expect(await store.roll([move(moved, "2026-12-20"), move(skipped, "2026-12-21")])).toEqual([moved]);
    expect(await db.query("select task_id, from_day, onto_day from planner_rolls where task_id in ($1, $2)", [moved, skipped])).toEqual([{ task_id: moved, from_day: "2026-12-20", onto_day: "2026-12-23" }]);
  });
});
