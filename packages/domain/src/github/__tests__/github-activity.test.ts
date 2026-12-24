import type { GitHubActivityKind } from "@hardness/contracts";
import { describe, expect, it } from "vitest";

import { githubActivityOf, prEventOf, prKeyOf, timelineOf } from "../github-activity.ts";
import type { GitHubFact, GitHubFactPayload, PrEvent, TimelinePr } from "../github-activity.ts";

const AT = new Date("2026-11-27T10:02:00Z");
const fact = (kind: GitHubActivityKind, actor: string | null, payload: GitHubFactPayload = {}, at = AT): GitHubFact => ({
  id: "g1", seq: "1", at, kind, repo: "o/pandacode", number: 212, title: "Fix it", url: "https://github.com/o/pandacode/pull/212", actor, payload,
});
const words = (f: GitHubFact, you?: ReadonlySet<string>) => {
  const i = githubActivityOf(f, you);
  return { text: i.text, short: i.short, strong: i.strong, detail: i.detail, quote: i.quote, tone: i.tone };
};

describe("prKeyOf", () => {
  it("names the repo without its owner", () => expect(prKeyOf("o/pandacode", 212)).toBe("pandacode #212"));
});

describe("githubActivityOf: every kind in words", () => {
  it("review_requested", () => {
    expect(words(fact("review_requested", "mkato", { team: "o/core" }))).toEqual({ text: "mkato asked you to review pandacode #212", short: "mkato asked you to review", strong: "mkato", detail: "Through @o/core", quote: null, tone: "plain" });
    expect(words(fact("review_requested", null))).toMatchObject({ text: "Your review is asked on pandacode #212", short: "Your review is asked", strong: null, detail: null });
  });

  it("checks_failed: one, two, more, none", () => {
    expect(words(fact("checks_failed", null, { checks: ["lint"] }))).toMatchObject({ text: "CI failed on pandacode #212: lint", short: "CI failed: lint", strong: "lint", tone: "bad" });
    expect(words(fact("checks_failed", null, { checks: ["lint", "test"] })).text).toBe("CI failed on pandacode #212: lint, test");
    expect(words(fact("checks_failed", null, { checks: ["lint", "test", "e2e"] })).short).toBe("CI failed: lint and 2 more");
    expect(words(fact("checks_failed", null))).toMatchObject({ text: "CI failed on pandacode #212", strong: null });
  });

  it("checks_passed, ready_to_merge, conflict, behind", () => {
    expect(words(fact("checks_passed", null))).toMatchObject({ text: "Checks passed on pandacode #212", short: "Checks passed", tone: "good" });
    expect(words(fact("ready_to_merge", null))).toMatchObject({ text: "pandacode #212 is ready to merge", short: "It is ready to merge", tone: "good" });
    expect(words(fact("conflict", null, { base: "develop" }))).toMatchObject({ text: "pandacode #212 has conflicts with develop", short: "It has conflicts with develop", tone: "warn" });
    expect(words(fact("conflict", null)).text).toBe("pandacode #212 has conflicts with its base");
    expect(words(fact("behind", null, { base: "main" }))).toMatchObject({ text: "pandacode #212 is behind main", short: "It is behind main", tone: "plain" });
  });

  it("changes_requested with and without an actor", () => {
    expect(words(fact("changes_requested", "bo", { quote: "Please split this" }))).toMatchObject({ text: "bo asked for changes on pandacode #212", short: "bo asked for changes", strong: "bo", quote: "Please split this", tone: "warn" });
    expect(words(fact("changes_requested", null))).toMatchObject({ text: "Changes were asked on pandacode #212", short: "Changes were asked", strong: null });
  });

  it("pushed: count, one, none, no actor, after your review", () => {
    expect(words(fact("pushed", "mkato", { commits: 2 }))).toMatchObject({ text: "mkato pushed 2 commits to pandacode #212", short: "mkato pushed 2 commits", strong: "mkato" });
    expect(words(fact("pushed", "mkato", { commits: 1 })).text).toBe("mkato pushed 1 commit to pandacode #212");
    expect(words(fact("pushed", "mkato")).text).toBe("mkato pushed to pandacode #212");
    expect(words(fact("pushed", null, { commits: 2 })).text).toBe("New commits on pandacode #212");
    expect(words(fact("pushed", "mkato", { reviewed: true })).detail).toBe("After your review");
  });

  it("approved, commented, threads, opened, reviewed", () => {
    expect(words(fact("approved", "ana", { quote: "Ship it" }))).toMatchObject({ text: "ana approved pandacode #212", short: "ana approved", quote: "Ship it", tone: "good" });
    expect(words(fact("commented", "ana", { quote: "Hm" }))).toMatchObject({ text: "ana commented on pandacode #212", short: "ana commented", quote: "Hm" });
    expect(words(fact("commented", null, { comments: 3 }))).toMatchObject({ text: "3 new comments on pandacode #212", short: "3 new comments" });
    expect(words(fact("threads", null, { threads: 2 }))).toMatchObject({ text: "2 threads opened on pandacode #212", short: "2 threads opened", tone: "warn" });
    expect(words(fact("threads", null, { threads: 1 })).text).toBe("1 thread opened on pandacode #212");
    expect(words(fact("opened", "ana"))).toMatchObject({ text: "ana opened pandacode #212", short: "ana opened it", strong: "ana" });
    expect(words(fact("reviewed", "ana", { quote: "Fine" }))).toMatchObject({ text: "ana reviewed pandacode #212", short: "ana reviewed it", quote: "Fine" });
  });

  it("says You and sets mine for one of your logins, in any case", () => {
    const you = new Set(["higor"]);
    const item = githubActivityOf(fact("pushed", "Higor", { commits: 2 }), you);
    expect(item).toMatchObject({ mine: true, actor: "Higor", text: "You pushed 2 commits to pandacode #212", strong: "You" });
    expect(githubActivityOf(fact("pushed", "ana"), you).mine).toBe(false);
  });

  it("keeps detail and quote to one line of 200 characters", () => {
    const item = githubActivityOf(fact("approved", "ana", { quote: `\n  ${"x".repeat(300)}\nsecond` }));
    expect(item.quote).toBe("x".repeat(200));
    expect(githubActivityOf(fact("approved", "ana", { quote: "a\nb" })).quote).toBe("a");
  });

  it("carries the fact's own fields", () => {
    expect(githubActivityOf(fact("checks_passed", null))).toMatchObject({ id: "g1", at: AT.toISOString(), repo: "o/pandacode", number: 212, title: "Fix it", path: null, line: null });
  });
});

const PR: TimelinePr = { repo: "o/pandacode", number: 212, title: "Fix it", url: "https://github.com/o/pandacode/pull/212", author: "ana", createdAt: "2026-11-20T09:00:00Z" };
const event = (over: Partial<PrEvent>): PrEvent => ({ id: "comment:1", kind: "comment", actor: "bo", isBot: false, body: "Hello", state: null, at: "2026-11-25T09:00:00Z", url: "https://github.com/c/1", ...over });

describe("prEventOf", () => {
  it("a comment is commented", () => {
    expect(prEventOf(event({}), PR)).toMatchObject({ id: "comment:1", kind: "commented", text: "bo commented on pandacode #212", quote: "Hello", url: "https://github.com/c/1", path: null, line: null });
  });

  it("a review is approved, changes_requested or reviewed", () => {
    expect(prEventOf(event({ id: "review:2", kind: "review", state: "APPROVED", body: "" }), PR)).toMatchObject({ kind: "approved", tone: "good" });
    expect(prEventOf(event({ id: "review:3", kind: "review", state: "CHANGES_REQUESTED", body: "No" }), PR)).toMatchObject({ kind: "changes_requested", quote: "No" });
    expect(prEventOf(event({ id: "review:4", kind: "review", state: "COMMENTED", body: "Some notes" }), PR)).toMatchObject({ kind: "reviewed", text: "bo reviewed pandacode #212", quote: "Some notes" });
  });

  it("is null for a dismissed or pending review and a review with no body and no verdict", () => {
    expect(prEventOf(event({ kind: "review", state: "DISMISSED", body: "x" }), PR)).toBeNull();
    expect(prEventOf(event({ kind: "review", state: "PENDING", body: "x" }), PR)).toBeNull();
    expect(prEventOf(event({ kind: "review", state: "COMMENTED", body: "  " }), PR)).toBeNull();
  });

  it("a review comment names its place and keeps path and line", () => {
    const item = prEventOf(event({ id: "review_comment:5", kind: "review_comment", path: "src/a/file.ts", line: 41 }), PR);
    expect(item).toMatchObject({ kind: "commented", text: "bo commented on pandacode #212 at file.ts:41", short: "bo commented on file.ts:41", path: "src/a/file.ts", line: 41 });
  });

  it("keeps a bot's login and says You for yours", () => {
    expect(prEventOf(event({ actor: "github-actions[bot]", isBot: true }), PR)?.actor).toBe("github-actions[bot]");
    expect(prEventOf(event({ actor: "Higor" }), PR, new Set(["higor"]))).toMatchObject({ mine: true, text: "You commented on pandacode #212" });
  });

  it("uses the PR's link when the event has none", () => {
    expect(prEventOf(event({ url: null }), PR)?.url).toBe(PR.url);
  });
});

describe("timelineOf", () => {
  it("is newest first, opened last, and leaves the recorded approvals out", () => {
    const events = [event({ id: "comment:1", at: "2026-11-22T09:00:00Z" }), event({ id: "review:2", kind: "review", state: "APPROVED", body: "", at: "2026-11-26T09:00:00Z" })];
    const facts = [
      fact("pushed", "ana", { commits: 1 }, new Date("2026-11-24T09:00:00Z")),
      fact("approved", "bo", {}, new Date("2026-11-26T09:00:01Z")),
      fact("commented", "bo", {}, new Date("2026-11-26T09:00:02Z")),
      fact("changes_requested", "bo", {}, new Date("2026-11-26T09:00:03Z")),
    ];
    const got = timelineOf(PR, events, facts);
    expect(got.map((i) => i.id)).toEqual(["review:2", "g1", "comment:1", "opened"]);
    expect(got.at(-1)).toMatchObject({ kind: "opened", text: "ana opened pandacode #212", at: PR.createdAt });
  });

  it("leaves out the facts of another PR", () => {
    const other = { ...fact("conflict", null), number: 99 };
    expect(timelineOf(PR, [], [other]).map((i) => i.kind)).toEqual(["opened"]);
  });

  it("holds 100 at most, and keeps the newest", () => {
    const events = Array.from({ length: 150 }, (_, i) => event({ id: `comment:${i}`, at: new Date(Date.UTC(2026, 10, 21) + i * 60_000).toISOString() }));
    const got = timelineOf(PR, events, []);
    expect(got).toHaveLength(100);
    expect(got[0]?.id).toBe("comment:149");
  });
});
