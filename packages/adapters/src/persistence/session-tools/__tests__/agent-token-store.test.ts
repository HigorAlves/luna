// The tokens of agents over Postgres: found by their digest, and only while they live.
import type { DataSource } from "typeorm";
import { afterAll, beforeAll, beforeEach, describe, expect, it } from "vitest";

import type { KeptAgentToken } from "@hardness/application/session-tools";
import { freshTestDatabase } from "@hardness/testing/database";
import { AddAgentTokens1796900000000 } from "../../migrations/1796900000000-AddAgentTokens.ts";
import { PgAgentTokenStore } from "../agent-token-store.ts";

let db: DataSource;
let store: PgAgentTokenStore;
beforeAll(async () => {
  db = await freshTestDatabase();
});
afterAll(async () => {
  await db.destroy();
});
beforeEach(async () => {
  await db.query("truncate agent_tokens");
  store = new PgAgentTokenStore(db);
});

const NOW = new Date("2026-12-27T12:00:00.000Z");
const at = (hours: number) => new Date(NOW.getTime() + hours * 3_600_000);
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const token = (n: number, over: Partial<KeptAgentToken> = {}): KeptAgentToken => ({ id: id(n), hash: `h${n}`, label: `Token ${n}`, session: null, createdAt: at(n / 100).toISOString(), expiresAt: at(24).toISOString(), lastUsedAt: null, ...over });

describe("PgAgentTokenStore", () => {
  it("finds a token by its digest while it lives, and never answers the digest", async () => {
    await store.add(token(1, { session: "s1" }));
    const { hash: _hash, ...view } = token(1, { session: "s1" });
    expect(await store.live("h1", NOW)).toEqual(view);
    expect(await store.live("h2", NOW)).toBeNull();
    expect(await store.live("h1", at(24))).toBeNull();
  });

  it("lists the ones that live, newest first, with their last use", async () => {
    for (const t of [token(1), token(2), token(3, { expiresAt: at(1).toISOString() })]) await store.add(t);
    await store.used(id(1), at(2));
    expect((await store.list(at(2))).map((t) => [t.label, t.lastUsedAt])).toEqual([["Token 2", null], ["Token 1", at(2).toISOString()]]);
  });

  it("forgets one that is revoked, and those that are over", async () => {
    for (const t of [token(1), token(2), token(3, { expiresAt: at(1).toISOString() })]) await store.add(t);
    expect(await store.remove(id(1))).toBe(true);
    expect(await store.remove(id(1))).toBe(false);
    await store.prune(at(2));
    expect(await db.query("select label from agent_tokens")).toEqual([{ label: "Token 2" }]);
  });

  it("goes back as it came", async () => {
    const runner = db.createQueryRunner();
    const migration = new AddAgentTokens1796900000000();
    try {
      await migration.down(runner);
      expect(await runner.hasTable("agent_tokens")).toBe(false);
      await migration.up(runner);
      expect(await runner.hasTable("agent_tokens")).toBe(true);
    } finally {
      await runner.release();
    }
  });
});
