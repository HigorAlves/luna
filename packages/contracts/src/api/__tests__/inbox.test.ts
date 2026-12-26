import { describe, expect, it } from "vitest";

import { InboxActed, InboxActInput, InboxItem, InboxPatch, InboxQuery, InboxView, Notice, NoticeKind } from "../inbox.ts";

const item = {
  key: "task:x",
  kind: "ticket",
  taskId: "x",
  split: "approve",
  title: "Add a login",
  why: "The plan waits",
  since: "2027-01-31T10:00:00Z",
  overdue: false,
  priority: "P1",
  gate: null,
  actions: [],
  rev: 0,
  seenAt: null,
  snoozedUntil: null,
  doneAt: null,
};
const counts = { all: 0, approve: 0, review: 0, failed: 0, stale: 0, pr: 0, machine: 0 };

describe("InboxPatch", () => {
  it("refuses an empty patch, and says which fields it wants", () => {
    const got = InboxPatch.safeParse({});
    expect(got.success).toBe(false);
    expect(got.error?.issues[0]?.message).toBe("name snoozedUntil, done or seen");
  });

  it("accepts a patch of any one field", () => {
    for (const patch of [{ done: true }, { seen: false }, { snoozedUntil: "2027-01-31T10:00:00Z" }]) expect(InboxPatch.safeParse(patch).success, JSON.stringify(patch)).toBe(true);
  });

  it("accepts a null `snoozedUntil`, which ends a snooze, as a change", () => {
    expect(InboxPatch.safeParse({ snoozedUntil: null }).success).toBe(true);
  });

  it("accepts `done: false` as a change, not as an empty one", () => {
    expect(InboxPatch.safeParse({ done: false }).success).toBe(true);
  });

  it("refuses a field it does not know", () => {
    expect(InboxPatch.safeParse({ done: true, pinned: true }).success).toBe(false);
  });
});

describe("InboxItem", () => {
  it("reads an item with every new field", () => {
    const full = {
      ...item,
      ref: { label: "LUNA-41", repo: "acme/app", number: null, url: "https://example.atlassian.net/browse/LUNA-41", host: "example.atlassian.net" },
      state: "awaiting_approval",
      project: { name: "App", hue: 210 },
      who: { login: "ana", host: "github.com" },
      lastRun: { stage: "build", outcome: "failed", summary: null, at: "2027-01-31T09:00:00Z" },
      tries: 2,
      pr: { repo: "acme/app", number: 212, url: "https://github.com/acme/app/pull/212", host: "github.com", checks: { state: "failure", passed: 3, total: 4, failed: ["hooks.test.ts"] } },
      episode: "h1",
    };
    expect(InboxItem.parse(full)).toEqual(full);
  });

  it("reads an older item with none of them", () => {
    expect(InboxItem.safeParse(item).success).toBe(true);
  });
});

describe("InboxQuery", () => {
  it("takes split and state", () => {
    expect(InboxQuery.safeParse({ split: "all", state: "snoozed" }).success).toBe(true);
    expect(InboxQuery.safeParse({}).success).toBe(true);
  });

  it("refuses a state of another word", () => {
    expect(InboxQuery.safeParse({ state: "later" }).success).toBe(false);
  });
});

describe("InboxView", () => {
  it("reads a list with a state and one without", () => {
    expect(InboxView.parse({ items: [], counts, seq: 1, state: "done" }).state).toBe("done");
    expect(InboxView.parse({ items: [], counts, seq: 1 }).state).toBeUndefined();
  });
});

describe("Notice", () => {
  const base = { id: "n1", kind: "pr", ref: { entity: "pr", id: "acme/app#212" }, at: "2027-01-31T10:00:00Z", seenAt: null };

  it("reads a notice with its words and one with none", () => {
    const words = { ...base, title: "Ana merged pandacode #212", key: "pandacode #212", line: "in Build", tone: "good", actor: "ana" };
    expect(Notice.parse(words)).toEqual(words);
    expect(Notice.safeParse(base).success).toBe(true);
  });

  it("knows the kinds shipped and closed", () => {
    expect(NoticeKind.options).toEqual(expect.arrayContaining(["shipped", "closed"]));
  });
});

describe("InboxActInput", () => {
  it("takes an action and an episode", () => {
    expect(InboxActInput.safeParse({ action: "approve", episode: "h1" }).success).toBe(true);
  });

  it("refuses another key, an empty episode and the action edit", () => {
    expect(InboxActInput.safeParse({ action: "approve", episode: "h1", extra: 1 }).success).toBe(false);
    expect(InboxActInput.safeParse({ action: "approve", episode: "" }).success).toBe(false);
    expect(InboxActInput.safeParse({ action: "edit", episode: "h1" }).success).toBe(false);
  });
});

describe("InboxActed", () => {
  it("reads a null item with a url", () => {
    expect(InboxActed.parse({ item: null, url: "https://example.com/login" })).toEqual({ item: null, url: "https://example.com/login" });
  });
});
