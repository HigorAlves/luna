// The change sets over Postgres: what one source may have waiting, and one apply at a time.
import type { DataSource } from "typeorm";
import { afterAll, beforeAll, beforeEach, describe, expect, it } from "vitest";

import type { KeptChangeSet } from "@hardness/domain/changes";
import { freshTestDatabase } from "@hardness/testing/database";
import { AddChangeSets1796800000000 } from "../../migrations/1796800000000-AddChangeSets.ts";
import { PgChangeSetStore } from "../change-set-store.ts";

let db: DataSource;
let store: PgChangeSetStore;
beforeAll(async () => {
  db = await freshTestDatabase();
});
afterAll(async () => {
  await db.destroy();
});
beforeEach(async () => {
  await db.query("truncate change_sets");
  store = new PgChangeSetStore(db);
});

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const set = (n: number, over: Partial<KeptChangeSet> = {}): KeptChangeSet => ({
  id: id(n), title: `Set ${n}`, why: "Agreed", from: { kind: "session", id: "s1", label: "Export" }, state: "open", hash: `h${n}`,
  createdAt: new Date(Date.now() + n * 1000).toISOString(), decidedAt: null, replaces: null, rows: [], home: { repo: null, repoPath: null, project: null, untrusted: false }, ...over,
});

describe("PgChangeSetStore", () => {
  it("keeps a set as it is, and lists by source and state, newest first", async () => {
    expect(await store.add(set(1), 3)).toBe("added");
    expect(await store.add(set(2, { from: { kind: "terminal", id: "t1", label: "Codex" } }), 3)).toBe("added");
    expect((await store.get(id(1)))?.title).toBe("Set 1");
    expect(await store.get(id(9))).toBeNull();
    expect((await store.list({ limit: 10 })).map((s) => s.id)).toEqual([id(2), id(1)]);
    expect((await store.list({ session: "s1", states: ["open"], limit: 10 })).map((s) => s.id)).toEqual([id(1)]);
    expect(await store.list({ states: ["applied"], limit: 10 })).toEqual([]);
    expect(await store.list({ limit: 1 })).toHaveLength(1);
  });

  it("has only so many of a source wait, however many come at once", async () => {
    const added = await Promise.all([1, 2, 3, 4, 5].map((n) => store.add(set(n), 3)));
    expect(added.filter((a) => a === "added")).toHaveLength(3);
    expect(added.filter((a) => a === "too_many")).toHaveLength(2);
    expect(await store.add(set(6, { from: { kind: "session", id: "s2", label: "Other" } }), 3)).toBe("added");
  });

  it("puts a set in the place of one that waits, of the same source alone", async () => {
    for (const n of [1, 2, 3]) await store.add(set(n), 3);
    const next = set(4, { replaces: id(1) });
    expect(await store.add(next, 3)).toBe("added");
    expect(await store.get(id(1))).toMatchObject({ state: "replaced", decidedAt: next.createdAt });
    expect(await store.add(set(5, { replaces: id(1) }), 3), "it does not wait any more").toBe("not_waiting");
    expect(await store.add(set(5, { replaces: id(2), from: { kind: "session", id: "s2", label: "Other" } }), 3), "another session's").toBe("not_waiting");
    expect(await store.add(set(5, { replaces: id(9) }), 3), "none").toBe("not_waiting");
    await store.take(id(2), "open");
    expect(await store.add(set(5, { replaces: id(2) }), 3), "being applied").toBe("not_waiting");
  });

  it("gives a set to one caller", async () => {
    await store.add(set(1), 3);
    const taken = await Promise.all([1, 2, 3].map(() => store.take(id(1), "open")));
    expect(taken.filter((t) => t !== null)).toEqual([expect.objectContaining({ id: id(1), state: "applying" })]);
    expect((await store.get(id(1)))?.state).toBe("applying");
    await store.save({ ...taken.find((t) => t !== null)!, state: "partial", decidedAt: "2026-12-01T10:00:00.000Z" });
    expect((await store.list({ states: ["partial"], limit: 10 })).map((s) => s.decidedAt)).toEqual(["2026-12-01T10:00:00.000Z"]);
  });

  it("removes what was decided more than 90 days ago, and keeps what waits", async () => {
    const old = new Date(Date.now() - 91 * 86_400_000).toISOString();
    await store.add(set(1, { createdAt: old }), 3);
    await store.add(set(2, { createdAt: old }), 3);
    await store.save({ ...(await store.get(id(2)))!, state: "dismissed", decidedAt: old });
    await new PgChangeSetStore(db).add(set(3), 3);
    expect((await store.list({ limit: 10 })).map((s) => s.id)).toEqual([id(3), id(1)]);
  });

  it("goes down and up", async () => {
    const migration = new AddChangeSets1796800000000();
    const runner = db.createQueryRunner();
    await migration.down(runner);
    expect(await db.query("select to_regclass('change_sets') as t")).toEqual([{ t: null }]);
    await migration.up(runner);
    await runner.release();
    expect(await store.list({ limit: 1 })).toEqual([]);
  });
});
