// What happened on the PRs, and the seen mark, over Postgres.
import type { NewGitHubFact } from "@hardness/domain/github";
import type { DataSource } from "typeorm";
import { afterAll, beforeAll, beforeEach, describe, expect, it } from "vitest";

import { freshTestDatabase } from "@hardness/testing/database";
import { AddGitHubActivity1796700000000 } from "../../migrations/1796700000000-AddGitHubActivity.ts";
import { PgGitHubActivityStore } from "../github-activity-store.ts";

let db: DataSource;
let store: PgGitHubActivityStore;
beforeAll(async () => {
  db = await freshTestDatabase();
});
afterAll(async () => {
  await db.destroy();
});
beforeEach(async () => {
  await db.query("truncate github_activity, github_seen restart identity");
  store = new PgGitHubActivityStore(db);
});

const AT = new Date("2026-10-28T10:00:00Z");
const later = (s: number) => new Date(AT.getTime() + s * 1000);
const fact = (over: Partial<NewGitHubFact> = {}): NewGitHubFact => ({
  at: AT,
  kind: "reviewed",
  repo: "acme/shop",
  number: 7,
  title: "Fix the cart",
  url: "https://github.com/acme/shop/pull/7",
  actor: "ana",
  payload: { reviewed: true },
  ...over,
});
const query = { since: null, pr: null, limit: 10, before: null };

describe("PgGitHubActivityStore", () => {
  it("adds facts and returns their ids", async () => {
    const [a, b] = await store.add([fact(), fact({ actor: null, payload: {} })]);
    expect(a).toMatchObject({ ...fact(), at: AT });
    expect(a!.id).toBe(`g${a!.seq}`);
    expect(a!.seq).toMatch(/^\d+$/);
    expect(BigInt(b!.seq)).toBeGreaterThan(BigInt(a!.seq));
    expect(b!.actor).toBeNull();
    expect(await store.add([])).toEqual([]);
  });

  it("lists newest first, then by row id, and pages by the keyset", async () => {
    const [a, b, c] = await store.add([fact(), fact(), fact({ at: later(5) })]);
    expect((await store.facts(query)).map((f) => f.id)).toEqual([c!.id, b!.id, a!.id]);
    expect((await store.facts({ ...query, limit: 1 })).map((f) => f.id)).toEqual([c!.id]);
    const next = await store.facts({ ...query, limit: 1, before: { at: later(5), seq: c!.seq } });
    expect(next.map((f) => f.id)).toEqual([b!.id]);
    const top = await store.facts({ ...query, before: { at: AT, seq: "9223372036854775807" } });
    expect(top.map((f) => f.id), "the top id keeps every item of its time").toEqual([b!.id, a!.id]);
  });

  it("keeps only what is later than since", async () => {
    const [, b] = await store.add([fact(), fact({ at: later(5) })]);
    expect((await store.facts({ ...query, since: AT })).map((f) => f.id)).toEqual([b!.id]);
  });

  it("matches one PR without case in the repository", async () => {
    const [a] = await store.add([fact(), fact({ number: 8 }), fact({ repo: "acme/other" })]);
    const got = await store.facts({ ...query, pr: { repo: "ACME/Shop", number: 7 } });
    expect(got.map((f) => f.id)).toEqual([a!.id]);
  });

  it("removes the rows older than 90 days when it adds", async () => {
    const old = new Date(Date.now() - 91 * 86_400_000);
    await db.query("insert into github_activity (at, kind, repo, number, title, url) values ($1, 'reviewed', 'acme/shop', 1, 't', 'u')", [old]);
    const [a] = await store.add([fact({ at: new Date() })]);
    expect((await store.facts(query)).map((f) => f.id)).toEqual([a!.id]);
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
    const migration = new AddGitHubActivity1796700000000();
    const runner = db.createQueryRunner();
    await migration.down(runner);
    expect(await db.query("select to_regclass('github_activity') as a, to_regclass('github_seen') as s, to_regclass('\"IDX_github_activity_pr\"') as i")).toEqual([{ a: null, s: null, i: null }]);
    await migration.up(runner);
    await runner.release();
    expect(await store.facts(query)).toEqual([]);
  });
});
