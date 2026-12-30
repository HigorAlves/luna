// A project's exceptions to the security scan over Postgres: each project has its own.
import type { DataSource } from "typeorm";
import { afterAll, beforeAll, beforeEach, describe, expect, it } from "vitest";

import type { KeptScanException } from "@hardness/application/scan";
import { freshTestDatabase } from "@hardness/testing/database";
import { AddScanExceptions1797100000000 } from "../../migrations/1797100000000-AddScanExceptions.ts";
import { PgScanExceptionStore } from "../scan-exception-store.ts";

let db: DataSource;
let store: PgScanExceptionStore;
beforeAll(async () => {
  db = await freshTestDatabase();
});
afterAll(async () => {
  await db.destroy();
});
beforeEach(async () => {
  await db.query("truncate scan_exceptions");
  store = new PgScanExceptionStore(db);
});

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const exception = (n: number, over: Partial<KeptScanException> = {}): KeptScanException => ({ id: id(n), keys: [String(n).repeat(32)], kind: "accepted", reason: "known", tool: "osv", rule: "GHSA-1", path: "pnpm-lock.yaml", title: "old package", taskId: null, at: `2026-12-29T12:00:0${n}.000Z`, ...over });

describe("PgScanExceptionStore", () => {
  it("lists what one project accepted, newest first", async () => {
    await store.add("github.com/o/a", exception(1, { keys: ["a".repeat(32), "b".repeat(32)], kind: "false_alarm", taskId: id(9) }));
    await store.add("github.com/o/a", exception(2));
    await store.add("github.com/o/b", exception(3));
    expect(await store.list("github.com/o/a")).toEqual([exception(2), exception(1, { keys: ["a".repeat(32), "b".repeat(32)], kind: "false_alarm", taskId: id(9) })]);
  });

  it("removes one, and only from its own project", async () => {
    await store.add("github.com/o/a", exception(1));
    expect(await store.remove("github.com/o/b", id(1))).toBe(false);
    expect(await store.remove("github.com/o/a", id(1))).toBe(true);
    expect(await store.list("github.com/o/a")).toEqual([]);
  });

  it("goes with its migration", async () => {
    const runner = db.createQueryRunner();
    const migration = new AddScanExceptions1797100000000();
    await migration.down(runner);
    expect(await runner.hasTable("scan_exceptions")).toBe(false);
    await migration.up(runner);
    expect(await runner.hasTable("scan_exceptions")).toBe(true);
    await runner.release();
  });
});
