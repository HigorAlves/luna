import type { JiraActivityItem } from "@hardness/contracts";
import { describe, expect, it } from "vitest";

import { commentFactsOf, historyOf, jiraActivityOf, rowEventOf, type JiraFact } from "../jira-activity.ts";

const at = new Date("2026-05-01T10:00:00.000Z");
const fact = (kind: string, payload: Record<string, unknown> = {}, over: Partial<JiraFact> = {}): JiraFact => ({
  id: "e1", seq: "1", at, kind, payload, site: "acme.atlassian.net", key: "PLAT-412", taskId: "t1", ticket: "LUNA-41", ...over,
});
const word = (kind: string, payload: Record<string, unknown> = {}, over: Partial<JiraFact> = {}): JiraActivityItem => {
  const item = jiraActivityOf(fact(kind, payload, over));
  if (!item) throw new Error(`no words for ${kind}`);
  return item;
};
const say = (item: JiraActivityItem) => [item.by, item.kind, item.text, item.short, item.strong, item.detail, item.quote, item.tone];

describe("jiraActivityOf: a ticket's jira.* events", () => {
  it("copies the fact's own fields", () => {
    const item = word("jira.moved", { status: "Done" });
    expect(item).toMatchObject({ id: "e1", at: "2026-05-01T10:00:00.000Z", site: "acme.atlassian.net", key: "PLAT-412", taskId: "t1" });
  });

  it("words a machine move, with and without `from`", () => {
    expect(say(word("jira.transitioned", { from: "In progress", to: "In review", by: "machine" }))).toEqual([
      "machine", "moved", "Luna moved PLAT-412 from In progress to In review", "Luna moved it from In progress to In review", "In review", null, null, "plain",
    ]);
    const bare = word("jira.transitioned", { to: "In review" });
    expect([bare.text, bare.short]).toEqual(["Luna moved PLAT-412 to In review", "Luna moved it to In review"]);
  });

  it("words a person's move", () => {
    expect(say(word("jira.transitioned", { from: "To do", to: "Done", by: "person" }))).toEqual([
      "person", "moved", "You moved PLAT-412 from To do to Done", "You moved it from To do to Done", "Done", null, null, "plain",
    ]);
    expect(word("jira.transitioned", { to: "Done", by: "person" }).text).toBe("You moved PLAT-412 to Done");
  });

  it("says 'the issue' when no key is known", () => {
    expect(word("jira.moved", { status: "Done" }, { key: null }).text).toBe("the issue reached Done in Jira");
    expect(word("jira.moved", { status: "Done", key: "PLAT-1" }, { key: null }).text).toBe("PLAT-1 reached Done in Jira");
  });

  it("words a refused move", () => {
    expect(say(word("jira.blocked", { wanted: "Done", current: "To do", why: "Needs a resolution" }))).toEqual([
      "machine", "move_refused", "Luna couldn't move PLAT-412 to Done", "Luna couldn't move it to Done: Needs a resolution", "Done", "Needs a resolution", null, "warn",
    ]);
    expect(word("jira.blocked", { wanted: "Done" }).short).toBe("Luna couldn't move it to Done");
  });

  it("words a person's edit with the fields it wrote", () => {
    expect(say(word("jira.edited", { fields: ["summary", "description", "labels"], by: "person" }))).toEqual([
      "person", "edited", "You changed the title, description, and labels of PLAT-412", "You changed its title, description, and labels", null, null, null, "plain",
    ]);
    expect(word("jira.edited", { fields: ["priority"] }).short).toBe("You changed its priority");
    expect(word("jira.edited", { fields: ["constructor", 4] }).short).toBe("You changed its text");
  });

  it("words a move that Jira made", () => {
    expect(say(word("jira.moved", { status: "Done" }))).toEqual(["jira", "reached", "PLAT-412 reached Done in Jira", "It reached Done in Jira", "Done", null, null, "plain"]);
  });

  describe("comments", () => {
    it("words a person's comment", () => {
      expect(say(word("jira.commented", { kind: "person" }))).toEqual(["person", "commented", "You commented on PLAT-412", "You commented", null, null, null, "plain"]);
    });
    it.each([
      [{ url: "https://gh/pr/1" }, "Luna commented: PR opened", "PR opened: https://gh/pr/1"],
      [{ kind: "shipped", number: 7 }, "Luna commented: it shipped", "Merged: PR #7"],
      [{ kind: "rerouted", to: "api" }, "Luna commented: it moved to api", "Moved to api: out of scope for its first repository."],
      [{ kind: "picked_up" }, "Luna commented: picked up", "Picked up. Progress is posted here."],
      [{ kind: "closed" }, "Luna commented: closed", "Done."],
      [{ kind: "archived" }, "Luna commented: archived", "Archived."],
      [{ kind: "needs_you", ask: "Which repo?" }, "Luna commented: it needs you", "Needs you: Which repo?"],
      [{ kind: "escalated", reason: "Checks keep failing" }, "Luna commented: it stopped", "Escalated: Checks keep failing."],
      [{ kind: "reminder", gate: "awaiting_approval" }, "Luna commented: a reminder", "Reminder: a person still has to approve the plan."],
    ])("words %j", (payload, short, quote) => {
      expect(say(word("jira.commented", payload))).toEqual(["machine", "commented", "Luna commented on PLAT-412", short, null, null, quote, "plain"]);
    });
    it("words a reply and an other comment", () => {
      expect(say(word("jira.commented", { kind: "reply" }))).toEqual(["machine", "commented", "Luna posted your reply on PLAT-412", "Luna posted your reply", null, null, null, "plain"]);
      expect(say(word("jira.commented", { kind: "odd" }))).toEqual(["machine", "commented", "Luna commented on PLAT-412", "Luna commented", null, null, null, "plain"]);
      expect(word("jira.commented", {}).short).toBe("Luna commented");
    });
  });

  it("words a link, a made issue, an unlink and an import", () => {
    expect(say(word("jira.linked", {}))).toEqual(["person", "linked", "You linked PLAT-412 to LUNA-41", "You linked it to LUNA-41", null, null, null, "plain"]);
    expect(say(word("jira.linked", { created: true }))).toEqual(["person", "linked", "You made PLAT-412 in Jira from LUNA-41", "You made it in Jira from LUNA-41", null, null, null, "plain"]);
    expect(say(word("jira.unlinked", {}))).toEqual(["person", "unlinked", "You unlinked PLAT-412 from LUNA-41", "You unlinked it from LUNA-41", null, null, null, "plain"]);
    expect(say(word("jira.imported", {}))).toEqual(["person", "imported", "You imported PLAT-412 as LUNA-41", "You imported it as LUNA-41", null, null, null, "plain"]);
    expect(word("jira.linked", {}, { ticket: null }).text).toBe("You linked PLAT-412 to a ticket");
  });

  it("words an intake that took an issue in", () => {
    expect(say(word("jira.intake", { verdict: "ready" }))).toEqual([
      "intake", "intake_took", "Intake took in PLAT-412 as LUNA-41", "Intake took it in as LUNA-41", null, "It waits in Intake for you to triage it.", null, "plain",
    ]);
  });
});

describe("jiraActivityOf: outcomes", () => {
  const outcome = (kind: string, payload: Record<string, unknown> = {}) => word(kind, payload, { id: "o3", taskId: null, ticket: null });

  it("words a brief, with the first question only", () => {
    expect(say(outcome("intake.brief", { reason: "No steps to repeat it", questions: ["Which build?", "Which OS?"] }))).toEqual([
      "intake", "intake_brief", "Intake asked PLAT-412 for a brief", "Intake asked for a brief: No steps to repeat it", null, null, "Which build?", "plain",
    ]);
    expect(outcome("intake.brief", {}).quote).toBeNull();
  });
  it("words a decline", () => {
    expect(say(outcome("intake.declined", { reason: "A question for a person" }))).toEqual([
      "intake", "intake_declined", "Intake passed on PLAT-412: not for an agent", "Intake passed on it: A question for a person", null, "A question for a person", null, "plain",
    ]);
  });
  it("words a held issue, a compliance send and a draft", () => {
    expect(say(outcome("intake.held"))).toEqual(["intake", "intake_held", "The safety screen held PLAT-412", "The safety screen held it", null, "No ticket and no comment were made.", null, "warn"]);
    expect(say(outcome("intake.compliance"))).toEqual(["intake", "intake_compliance", "Intake sent PLAT-412 to Compliance", "Intake sent it to Compliance", null, null, null, "plain"]);
    expect(say(outcome("intake.drafted"))).toEqual([
      "intake", "intake_drafted", "Intake read PLAT-412: its drafts wait in Harness → Tickets", "Intake read it: its drafts wait in Harness → Tickets", null, null, null, "plain",
    ]);
  });
  it("words each failure of a site", () => {
    const site = (code: string) => outcome("site.failed", { code });
    const own = { key: null };
    const detail = "Its issues show as last read, and Luna sends it nothing.";
    const failed = (code: string) => word("site.failed", { code }, { id: "o4", taskId: null, ticket: null, ...own });
    expect(site("unauthorized").kind).toBe("site_failed");
    expect(say(failed("unauthorized"))).toEqual(["site", "site_failed", "acme.atlassian.net refused the token", "acme.atlassian.net refused the token", null, detail, null, "bad"]);
    expect(failed("expired").text).toBe("The token of acme.atlassian.net has expired");
    expect(failed("rate_limited")).toMatchObject({ text: "acme.atlassian.net limits the rate of calls", tone: "warn", detail });
    expect(failed("unreachable")).toMatchObject({ text: "acme.atlassian.net can't be reached", tone: "bad" });
    expect(failed("missing_scope").text).toBe("The token of acme.atlassian.net may not read its own account");
    expect(failed("expired").short).toBe(failed("expired").text);
    expect(failed("expired").key).toBeNull();
  });
  it("words a site that answers again", () => {
    expect(say(word("site.back", {}, { id: "o5", key: null, taskId: null, ticket: null }))).toEqual([
      "site", "site_back", "acme.atlassian.net answers again", "acme.atlassian.net answers again", null, null, null, "plain",
    ]);
  });
});

describe("jiraActivityOf: edge rules", () => {
  it("gives null for a kind no client reads", () => {
    expect(jiraActivityOf(fact("stage.started"))).toBeNull();
    expect(jiraActivityOf(fact("jira.nothing"))).toBeNull();
  });
  it("keeps only the first line of a detail and a quote, cut at 200", () => {
    const item = word("jira.blocked", { wanted: "Done", why: `${"x".repeat(300)}\nsecond` });
    expect(item.detail).toBe("x".repeat(200));
    expect(word("intake.brief", { questions: ["\n  First line?\nSecond"] }, { taskId: null }).quote).toBe("First line?");
    expect(word("jira.commented", { kind: "needs_you", ask: `${"y".repeat(300)}` }).quote).toHaveLength(200);
  });
});

describe("rowEventOf", () => {
  it("takes the item's short", () => {
    const item = word("jira.moved", { status: "Done" });
    expect(rowEventOf(item)).toEqual({ kind: "reached", by: "jira", text: "It reached Done in Jira", strong: "Done", at: item.at, tone: "plain" });
  });
});

describe("commentFactsOf", () => {
  const comment = (over: Record<string, unknown> = {}) => ({ author: "Marta", authorId: "a1", text: "Hello", created: "2026-05-01T09:00:00.000Z", ...over });
  it("gives zero for no comments", () => {
    expect(commentFactsOf({ comments: [] }, "me")).toEqual({ commentCount: 0, lastComment: null });
  });
  it("prefers commentCount over the list's length", () => {
    expect(commentFactsOf({ comments: [comment()], commentCount: 12 }, null).commentCount).toBe(12);
    expect(commentFactsOf({ comments: [comment(), comment()] }, null).commentCount).toBe(2);
  });
  it("takes the newest comment and marks it mine by account id", () => {
    const facts = commentFactsOf({ comments: [comment({ created: "2026-05-02T09:00:00.000Z", authorId: "me", author: "Luna" }), comment()] }, "me");
    expect(facts.lastComment).toEqual({ author: "Luna", authorId: "me", at: "2026-05-02T09:00:00.000Z", mine: true, excerpt: "Hello" });
  });
  it("marks it mine by the mine mark, and not otherwise", () => {
    expect(commentFactsOf({ comments: [comment({ mine: true })] }, null).lastComment?.mine).toBe(true);
    expect(commentFactsOf({ comments: [comment()] }, "me").lastComment?.mine).toBe(false);
    expect(commentFactsOf({ comments: [comment({ authorId: null })] }, null).lastComment?.mine).toBe(false);
  });
  it("cuts the excerpt to the first line with words, without a marker, at 140", () => {
    expect(commentFactsOf({ comments: [comment({ text: "\n> ## - * Quoted words\nmore" })] }, null).lastComment?.excerpt).toBe("Quoted words");
    expect(commentFactsOf({ comments: [comment({ text: "z".repeat(200) })] }, null).lastComment?.excerpt).toHaveLength(140);
  });
});

describe("historyOf", () => {
  const change = (items: Array<{ field: string; from?: string | null; to?: string | null }>, over: Record<string, unknown> = {}) => ({
    at: "2026-05-01T09:00:00.000Z", author: "Marta Kato", authorId: "a1", items: items.map((i) => ({ from: null, to: null, ...i })), ...over,
  });
  const text = (field: string, from: string | null, to: string | null, author = "Marta Kato") => historyOf([change([{ field, from, to }], { author })])[0]?.text;

  it("words each field", () => {
    expect(text("status", "To do", "Done")).toBe("Marta Kato moved it from To do to Done");
    expect(text("priority", null, "High")).toBe("Marta Kato set the priority to High");
    expect(text("assignee", null, "Ana")).toBe("Marta Kato assigned it to Ana");
    expect(text("assignee", "Ana", null)).toBe("Marta Kato unassigned it");
    expect(text("duedate", null, "2026-06-01")).toBe("Marta Kato set the due date to 2026-06-01");
    expect(text("duedate", "2026-06-01", null)).toBe("Marta Kato removed the due date");
    expect(text("summary", "a", "b")).toBe("Marta Kato changed the title");
    expect(text("description", "a", "b")).toBe("Marta Kato changed the description");
    expect(text("labels", null, "a b")).toBe("Marta Kato set the labels to a b");
    expect(text("labels", "a", null)).toBe("Marta Kato removed the labels");
    expect(text("resolution", null, "Done")).toBe("Marta Kato set the resolution to Done");
    expect(text("Story Points", null, "5")).toBe("Marta Kato set Story Points to 5");
    expect(text("Story Points", "5", null)).toBe("Marta Kato cleared Story Points");
  });
  it("says 'someone' without an author, and cuts T at 80", () => {
    expect(text("priority", null, "High", "")).toBe("someone set the priority to High");
    expect(text("Notes", null, "n".repeat(100))).toBe(`Marta Kato set Notes to ${"n".repeat(80)}`);
  });
  it("fills the entry's fields", () => {
    expect(historyOf([change([{ field: "priority", from: "Low", to: "High" }])])).toEqual([
      { at: "2026-05-01T09:00:00.000Z", author: "Marta Kato", authorId: "a1", field: "priority", from: "Low", to: "High", text: "Marta Kato set the priority to High", strong: "Marta Kato" },
    ]);
    expect(historyOf([change([{ field: "priority", to: "High" }], { author: "" })])[0]?.strong).toBeNull();
  });
  it("gives one entry per item, newest change first, items in order", () => {
    const out = historyOf([
      change([{ field: "priority", to: "Low" }], { at: "2026-05-01T09:00:00.000Z" }),
      change([{ field: "status", from: "A", to: "B" }, { field: "assignee", to: "Ana" }], { at: "2026-05-03T09:00:00.000Z" }),
    ]);
    expect(out.map((e) => e.field)).toEqual(["status", "assignee", "priority"]);
  });
  it("gives 100 entries at most", () => {
    const many = Array.from({ length: 150 }, (_, i) => change([{ field: "priority", to: String(i) }], { at: new Date(Date.UTC(2026, 4, 1, 0, i)).toISOString() }));
    const out = historyOf(many);
    expect(out).toHaveLength(100);
    expect(out[0]?.to).toBe("149");
  });
});
