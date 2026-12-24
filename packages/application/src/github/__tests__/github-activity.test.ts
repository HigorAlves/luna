import type { GitHubActivityItem } from "@hardness/contracts";
import type { NewGitHubFact } from "@hardness/domain/github";
import { memoryGitHubActivityStore } from "@hardness/testing/memory-github-activity-store";
import { beforeEach, describe, expect, it, vi } from "vitest";

import { BadActivityCursorError, GITHUB_ACTIVITY_LIMIT, type GitHubActivityStore, GitHubActivity, readGitHubCursor, writeGitHubCursor } from "../github-activity.ts";

const NOW = new Date("2026-05-02T12:00:00Z");
const at = (m: number) => new Date(NOW.getTime() - m * 60_000);

let store: GitHubActivityStore;
let published: GitHubActivityItem[][];
let activity: GitHubActivity;

const fact = (m: number, over: Partial<NewGitHubFact> = {}): NewGitHubFact => ({
  at: at(m),
  kind: "pushed",
  repo: "Acme/Pandacode",
  number: 212,
  title: "Fix it",
  url: "https://github.com/Acme/Pandacode/pull/212",
  actor: "mkato",
  payload: { commits: 2 },
  ...over,
});
const add = async (m: number, over: Partial<NewGitHubFact> = {}) => (await store.add([fact(m, over)]))[0]!;

beforeEach(() => {
  store = memoryGitHubActivityStore();
  published = [];
  activity = new GitHubActivity({ store, publish: (items) => published.push(items), now: () => NOW });
});

describe("page", () => {
  it("gives items newest first", async () => {
    const a = await add(5);
    const b = await add(1);
    const page = await activity.page({});
    expect(page.items.map((i) => i.id)).toEqual([b.id, a.id]);
    expect(page.items[0]!.text).toBe("mkato pushed 2 commits to Pandacode #212");
    expect(page.cursor).toBeNull();
  });

  it("keeps `limit` items and gives a cursor", async () => {
    for (let m = 1; m <= 5; m++) await add(m);
    const page = await activity.page({ limit: 3 });
    expect(page.items).toHaveLength(3);
    expect(page.cursor).not.toBeNull();
  });

  it("gives no cursor when fewer than `limit` came", async () => {
    for (let m = 1; m <= 2; m++) await add(m);
    expect((await activity.page({ limit: 3 })).cursor).toBeNull();
  });

  it("limits to 50 by default and to 200 at most", async () => {
    await store.add(Array.from({ length: 210 }, (_, i) => fact(i + 1)));
    expect((await activity.page({})).items).toHaveLength(GITHUB_ACTIVITY_LIMIT);
    expect((await activity.page({ limit: 200 })).items).toHaveLength(200);
  });

  it("walks two pages with no gap and no repeat when three facts share one time", async () => {
    const a = await add(5);
    const b = await add(5);
    const c = await add(5);
    const d = await add(9);
    const e = await add(1);
    const seen: string[] = [];
    let cursor: string | undefined;
    do {
      const page = await activity.page({ limit: 2, ...(cursor ? { cursor } : {}) });
      seen.push(...page.items.map((i) => i.id));
      cursor = page.cursor ?? undefined;
    } while (cursor);
    expect(seen).toEqual([e.id, c.id, b.id, a.id, d.id]);
  });

  it("keeps only what is later than `since`", async () => {
    await add(30);
    const b = await add(2);
    const page = await activity.page({ since: at(10).toISOString() });
    expect(page.items.map((i) => i.id)).toEqual([b.id]);
  });

  it("refuses a cursor that it did not write", async () => {
    for (const cursor of ["nope", Buffer.from("{}").toString("base64url"), Buffer.from('["x","1"]').toString("base64url"), Buffer.from('["2026-05-02T12:00:00Z","a"]').toString("base64url")]) {
      await expect(activity.page({ cursor })).rejects.toBeInstanceOf(BadActivityCursorError);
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
    const place = { at: at(1), seq: "4" };
    expect(readGitHubCursor(writeGitHubCursor(place))).toEqual(place);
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

describe("record", () => {
  it("stores the facts and publishes one feed with every fact", async () => {
    await activity.record([fact(2), fact(1, { kind: "checks_passed", actor: null, payload: {} })]);
    expect(published).toHaveLength(1);
    expect(published[0]!.map((i) => i.kind)).toEqual(["pushed", "checks_passed"]);
    expect(published[0]![0]!.id).toBe("g1");
    expect((await activity.page({})).items).toHaveLength(2);
  });

  it("publishes nothing for none", async () => {
    await activity.record([]);
    expect(published).toEqual([]);
  });

  it("warns without the PR's text when the store throws", async () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    store.add = async () => {
      throw new Error("secret Fix it");
    };
    await expect(activity.record([fact(1)])).resolves.toBeUndefined();
    expect(warn).toHaveBeenCalledOnce();
    expect(String(warn.mock.calls[0]![0])).not.toContain("secret");
    expect(published).toEqual([]);
    warn.mockRestore();
  });

  it("warns and does not throw when publish fails", async () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const loud = new GitHubActivity({ store, publish: () => { throw new Error("down"); }, now: () => NOW });
    await expect(loud.record([fact(1)])).resolves.toBeUndefined();
    expect(warn).toHaveBeenCalledOnce();
    warn.mockRestore();
  });
});

describe("you", () => {
  it("words your own facts with You, without case", async () => {
    const you = vi.fn(async () => ["MKato"]);
    activity = new GitHubActivity({ store, you, now: () => NOW });
    await add(1);
    const item = (await activity.page({})).items[0]!;
    expect(item).toMatchObject({ mine: true, text: "You pushed 2 commits to Pandacode #212" });
    expect([...(await activity.yours())]).toEqual(["mkato"]);
  });

  it("asks at most once an hour", async () => {
    let clock = NOW;
    const you = vi.fn(async () => ["mkato"]);
    activity = new GitHubActivity({ store, you, now: () => clock });
    await activity.yours();
    await activity.yours();
    expect(you).toHaveBeenCalledTimes(1);
    clock = new Date(NOW.getTime() + 3_600_001);
    await activity.yours();
    expect(you).toHaveBeenCalledTimes(2);
  });

  it("words with no You and a warning when it fails", async () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    activity = new GitHubActivity({ store, you: async () => { throw new Error("down"); }, now: () => NOW });
    await add(1);
    const page = await activity.page({});
    expect(page.items[0]).toMatchObject({ mine: false, text: "mkato pushed 2 commits to Pandacode #212" });
    expect(warn).toHaveBeenCalled();
    warn.mockRestore();
  });
});

describe("forPr", () => {
  it("keeps one PR, with the repository without case, newest first", async () => {
    const a = await add(5);
    const b = await add(2, { repo: "acme/pandacode" });
    await add(3, { number: 7 });
    await add(4, { repo: "acme/other" });
    expect((await activity.forPr("ACME/PANDACODE", 212)).map((f) => f.id)).toEqual([b.id, a.id]);
  });

  it("gives 50 at most", async () => {
    await store.add(Array.from({ length: 60 }, (_, i) => fact(i + 1)));
    expect(await activity.forPr("acme/pandacode", 212)).toHaveLength(50);
  });
});
