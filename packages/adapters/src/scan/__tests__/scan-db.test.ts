import { mkdtempSync, readFileSync, readdirSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import { describe, expect, it } from "vitest";

import { SCAN_FILES, scanDb } from "../scan-db.ts";

const FILES = [
  { path: "osv-scalibr/npm/all.zip", url: "https://osv.test/npm", starts: /^PK/ },
  { path: "semgrep-rules/default.yaml", url: "https://rules.test/default", starts: /^rules:/ },
];
const HOUR = 3_600_000;

function setup() {
  const stateDir = mkdtempSync(join(tmpdir(), "scan-db-"));
  const world: Record<string, { body: string; etag?: string } | null> = { "https://osv.test/npm": { body: "PK one", etag: '"1"' }, "https://rules.test/default": { body: "rules: []" } };
  const asked: string[] = [];
  let at = Date.UTC(2026, 11, 29);
  const db = scanDb({
    stateDir,
    files: FILES,
    now: () => at,
    log: () => {},
    fetch: (async (url: string, init: RequestInit) => {
      asked.push(url);
      const file = world[url];
      if (!file) return new Response("no", { status: 503 });
      if (file.etag && (init.headers as Record<string, string>)["if-none-match"] === file.etag) return new Response(null, { status: 304 });
      return new Response(file.body, { headers: file.etag ? { etag: file.etag } : {} });
    }) as typeof fetch,
  });
  const read = (dir: string, path: string): string => readFileSync(join(dir, path), "utf8");
  /** A refresh that runs behind a scan has ended. */
  const settled = async (): Promise<void> => void (await new Promise((r) => setTimeout(r, 60)));
  return { db, world, asked, read, settled, stateDir, later: (hours: number) => (at += hours * HOUR) };
}

describe("scanDb", () => {
  it("downloads the databases for the first scan, and once for two at the same time", async () => {
    const { db, asked, read } = setup();
    const [one, two] = await Promise.all([db.current(), db.current()]);
    expect(two).toEqual(one);
    expect(read(one!.dir, "osv-scalibr/npm/all.zip")).toBe("PK one");
    expect(asked).toHaveLength(2);
  });

  it("asks nothing for a day, then serves the old version while it looks for a new one", async () => {
    const { db, world, asked, read, settled, later } = setup();
    const first = (await db.current())!;
    later(23);
    expect(await db.current()).toEqual(first);
    expect(asked).toHaveLength(2);
    later(2);
    world["https://osv.test/npm"] = { body: "PK two", etag: '"2"' };
    expect(await db.current()).toEqual(first);
    await settled();
    const second = (await db.current())!;
    expect(second.stamp).not.toBe(first.stamp);
    expect(read(second.dir, "osv-scalibr/npm/all.zip")).toBe("PK two");
    // A scan that started before still reads its own version.
    expect(read(first.dir, "osv-scalibr/npm/all.zip")).toBe("PK one");
    expect(read(second.dir, "semgrep-rules/default.yaml")).toBe("rules: []");
  });

  it("stays on the same version when nothing changed", async () => {
    const { db, asked, settled, later } = setup();
    const first = await db.current();
    later(25);
    await db.current();
    await settled();
    expect(await db.current()).toEqual(first);
    expect(asked).toHaveLength(4);
  });

  it("keeps the file it has when a download fails or gives something else, and tries again after an hour", async () => {
    const { db, world, asked, read, settled, later } = setup();
    await db.current();
    later(25);
    world["https://osv.test/npm"] = { body: "PK two", etag: '"2"' };
    world["https://rules.test/default"] = { body: "<html>sign in</html>" };
    await db.current();
    await settled();
    const now = (await db.current())!;
    expect(read(now.dir, "osv-scalibr/npm/all.zip")).toBe("PK two");
    expect(read(now.dir, "semgrep-rules/default.yaml")).toBe("rules: []");
    later(2);
    await db.current();
    await settled();
    expect(asked).toHaveLength(6);
  });

  it("has none when nothing downloads, and does not ask again at once", async () => {
    const { db, world, asked } = setup();
    world["https://osv.test/npm"] = world["https://rules.test/default"] = null;
    expect(await db.current()).toBeNull();
    expect(await db.current()).toBeNull();
    expect(asked).toHaveLength(2);
  });

  it("keeps two versions", async () => {
    const { db, world, settled, stateDir, later } = setup();
    for (let i = 0; i < 4; i++) {
      world["https://osv.test/npm"] = { body: `PK ${i}`, etag: `"${i}"` };
      await db.current();
      await settled();
      later(25);
    }
    expect(readdirSync(join(stateDir, "scan-db"))).toHaveLength(2);
  });

  it("does not hold a caller that stopped", async () => {
    const stateDir = mkdtempSync(join(tmpdir(), "scan-db-"));
    const db = scanDb({ stateDir, files: FILES, log: () => {}, fetch: (() => new Promise(() => {})) as unknown as typeof fetch });
    expect(await db.current(AbortSignal.timeout(20))).toBeNull();
  });

  it("takes the Semgrep rules as YAML and as JSON: the address answers either, by the client", () => {
    const { starts } = SCAN_FILES.find((f) => f.path.endsWith("default.yaml"))!;
    expect(["rules:\n- id: a", "# a note\nrules:\n", '{"rules":[{"id":"a"}]}'].map((text) => starts.test(text))).toEqual([true, true, true]);
    expect(["<html>rules:</html>", '{"error":"rules:"}'].map((text) => starts.test(text))).toEqual([false, false]);
  });

  it("names no project in a request", () => {
    expect([...new Set(SCAN_FILES.map((f) => new URL(f.url).host))]).toEqual(["osv-vulnerabilities.storage.googleapis.com", "semgrep.dev"]);
  });
});
