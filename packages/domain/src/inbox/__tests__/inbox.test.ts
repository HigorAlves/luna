// The inbox's rules.
import { describe, expect, it } from "vitest";

import { facts, pr, ticket } from "@hardness/testing/inbox-facts";
import { STALE_MS, digestOf, hiddenBy, inboxCounts, inboxItems, lookOf, markedBy, shortRepo, ticketSplit } from "../inbox.ts";

const AT = Date.parse("2026-10-22T23:24:22.089Z");
const at = (ms: number) => new Date(ms);
const now = at(AT + 60_000);

describe("look_at (model.rs)", () => {
  it("a running task nobody has touched for twenty minutes looks stale", () => {
    const running = ticket("a", "implementing", { running: true });
    expect(lookOf(running, at(AT + 60_000))).toBe("working");
    expect(lookOf(running, at(AT + STALE_MS))).toBe("working");
    expect(lookOf(running, at(AT + STALE_MS + 1000))).toBe("stale");
    const queued = ticket("a", "implementing", { queued: true });
    expect(lookOf(queued, at(AT + STALE_MS + 1000)), "a queued task is waiting, not stale").toBe("queued");
  });

  it("a card watching its PR reads as idle in Ship, never working or stale", () => {
    for (const state of ["pr_watch", "awaiting_ship"]) {
      const watching = ticket("a", state, { running: state === "awaiting_ship" });
      expect(lookOf(watching, at(AT + 60_000)), state).toBe("watching");
      expect(lookOf(watching, at(AT + STALE_MS * 100)), `${state}: days of waiting for a merge are not stale`).toBe("watching");
    }
  });

  it("the escalated, paused, draft and ended looks come first, whatever else the ticket says", () => {
    expect(lookOf(ticket("a", "escalated", { waiting: true }), now)).toBe("escalated");
    expect(lookOf(ticket("a", "paused_rate_limit"), now)).toBe("paused");
    expect(lookOf(ticket("a", "draft", { queued: true }), now)).toBe("draft");
    expect(lookOf(ticket("a", "closed"), now)).toBe("done");
    expect(lookOf(ticket("a", "archived"), now)).toBe("archived");
    expect(lookOf(ticket("a", "awaiting_approval", { waiting: true }), now)).toBe("needs_you");
  });

  it("stale counts from the last event, not from the row: an edit of the plan, the title or a label moves nothing", () => {
    const edited = ticket("a", "implementing", { running: true, updated: at(AT + STALE_MS).toISOString(), facts: { lastEventAt: at(AT).toISOString(), stateSince: at(AT).toISOString() } });
    expect(lookOf(edited, at(AT + STALE_MS + 1000))).toBe("stale");
    const heard = ticket("a", "implementing", { running: true, facts: { lastEventAt: at(AT + STALE_MS).toISOString() } });
    expect(lookOf(heard, at(AT + STALE_MS + 1000))).toBe("working");
  });

  it("with no event yet it counts from when the ticket entered its state, then from its making", () => {
    const entered = ticket("a", "triage", { running: true, facts: { lastEventAt: null, stateSince: at(AT).toISOString() } });
    expect(lookOf(entered, at(AT + STALE_MS + 1000))).toBe("stale");
    const old = ticket("a", "triage", { running: true, createdAt: at(AT).toISOString(), facts: { lastEventAt: null, stateSince: null } });
    expect(lookOf(old, at(AT + 60_000))).toBe("working");
    expect(lookOf(old, at(AT + STALE_MS + 1000))).toBe("stale");
  });
});

describe("splits (inbox.rs)", () => {
  it("the design sign-off waits in approve", () => {
    expect(ticketSplit(ticket("a", "awaiting_design", { waiting: true }), at(0))).toBe("approve");
  });

  it("each ticket lands in the split that says what you do about it", () => {
    const later = at(AT + 3_600_000);
    const of = (state: string, waiting: boolean, running: boolean, when = later) => ticketSplit(ticket("a", state, { waiting, running }), when);
    expect(of("awaiting_approval", true, false)).toBe("approve");
    expect(of("awaiting_ship", true, false)).toBe("approve");
    expect(of("awaiting_setup", true, false)).toBe("approve");
    expect(of("awaiting_test_check", true, false)).toBe("approve");
    expect(of("awaiting_answers", true, false)).toBe("review");
    expect(of("reviewing_memory", true, false)).toBe("review");
    expect(of("escalated", false, false)).toBe("failed");
    expect(of("paused_rate_limit", false, false)).toBe("stale");
    expect(of("implementing", false, true), "an hour of silence").toBe("stale");
    expect(of("implementing", false, true, now), "still working").toBeNull();
    expect(of("draft", false, false)).toBeNull();
    expect(of("archived", false, false), "an archived ticket needs nothing").toBeNull();
  });

  it("a state that holds a stage or a gate is in approve or review only while its gate is open", () => {
    expect(ticketSplit(ticket("a", "awaiting_ship", { running: true }), now), "it watches its PR").toBeNull();
    expect(ticketSplit(ticket("a", "reviewing_memory", { running: true }), now), "the retro runs").toBeNull();
    expect(ticketSplit(ticket("a", "reviewing_memory", { running: true }), at(AT + 3_600_000)), "and went silent").toBe("stale");
  });

  it("a ticket a session holds is in no split, however long it has been silent", () => {
    expect(ticketSplit(ticket("a", "in_session"), at(AT + STALE_MS * 100))).toBeNull();
  });

  it("items are the split's tickets oldest first, and all is everything", () => {
    const all = inboxItems(
      facts({
        tickets: [
          ticket("new", "awaiting_approval", { waiting: true }),
          ticket("old", "awaiting_approval", { waiting: true, updated: "2026-10-22T20:00:00.000Z" }),
          ticket("esc", "escalated", { updated: "2026-10-22T21:00:00.000Z" }),
          ticket("run", "implementing", { running: true }),
        ],
      }),
      now,
    );
    const names = (split?: string) => all.filter((i) => split === undefined || i.split === split).map((i) => i.taskId);
    expect(names("approve")).toEqual(["old", "new"]);
    expect(names("failed")).toEqual(["esc"]);
    expect(names("review"), "caught up").toEqual([]);
    expect(names()).toEqual(["old", "esc", "new"]);
    expect(inboxCounts(all)).toEqual({ all: 3, approve: 2, review: 0, failed: 1, stale: 0, pr: 0, machine: 0 });
  });
});

describe("a ticket's item", () => {
  const one = (t: ReturnType<typeof ticket>) => inboxItems(facts({ tickets: [t] }), now)[0]!;

  it("says what it waits for, since when, and carries the gate a decision names", () => {
    const item = one(ticket("a", "awaiting_approval", { waiting: true, title: "Login page", record: { urgencyDetail: { priority: "P1" } } as never, facts: { actions: [{ id: "approve", allowed: true, reason: null, confirm: null }] } }));
    expect(item).toMatchObject({ key: "task:a", kind: "ticket", taskId: "a", split: "approve", title: "Login page", why: "approve plan", since: "2026-10-22T23:24:22.089Z", overdue: false, priority: "P1", gate: { id: "gate-a", auto: null, autoOff: null, together: true } });
    expect(item.actions).toEqual([{ id: "approve", allowed: true, reason: null, confirm: null }]);
  });

  it("an escalation says its reason, and when the machine answers it by itself (#258) or why it does not", () => {
    const auto = { at: "2026-10-22T23:30:00.000Z", action: "retry", attempt: 1, of: 2 };
    const clock = one(ticket("a", "escalated", { reason: "deliver failed", gate: { id: "g1", state: "escalated", requested: { auto } } }));
    expect(clock).toMatchObject({ why: "deliver failed", gate: { id: "g1", auto, autoOff: null, together: false } });
    const held = one(ticket("a", "escalated", { gate: { id: "g1", state: "escalated", requested: { auto: { ...auto, held: true } } } }));
    expect(held.gate!.auto).toEqual({ ...auto, held: true });
    const person = one(ticket("a", "escalated", { gate: { id: "g1", state: "escalated", requested: { auto: null, autoOff: "a spent budget: only a person raises a ceiling" } } }));
    expect(person.gate).toMatchObject({ auto: null, autoOff: "a spent budget: only a person raises a ceiling" });
    expect(one(ticket("a", "escalated", { gate: { id: "g1", state: "escalated", requested: { auto: { at: 7 } } } })).gate!.auto, "a payload that is not one").toBeNull();
  });

  it("a stale one waits since it was last heard from", () => {
    const item = inboxItems(facts({ tickets: [ticket("a", "implementing", { running: true, facts: { lastEventAt: at(AT + 5000).toISOString() } })] }), at(AT + 3_600_000))[0]!;
    expect(item).toMatchObject({ split: "stale", since: at(AT + 5000).toISOString(), gate: null });
  });

  it("is overdue when any of its clocks is", () => {
    const clock = { dueAt: "x", overdue: true, targetSecs: 1, since: "x" };
    expect(one(ticket("a", "escalated", { sla: { gate: null, stage: null, cycle: clock, jiraDue: null } })).overdue).toBe(true);
    expect(one(ticket("a", "escalated", { sla: { gate: null, stage: null, cycle: { ...clock, overdue: false }, jiraDue: null } })).overdue).toBe(false);
  });

  it("only a plain yes may be given with others (app.rs committing_kind)", () => {
    const together = (state: string, requested: Record<string, unknown> = {}, over = {}) => one(ticket("a", state, { waiting: true, gate: { id: "g", state: state as never, requested }, ...over })).gate!.together;
    expect(together("awaiting_approval")).toBe(true);
    expect(together("awaiting_approval", { outcome: "split" })).toBe(true);
    for (const outcome of ["split_failed", "conversation", "archive"]) expect(together("awaiting_approval", { outcome }), outcome).toBe(false);
    expect(together("awaiting_ship")).toBe(true);
    expect(together("awaiting_ship", { gate: "ship_approval" })).toBe(true);
    expect(together("awaiting_design")).toBe(true);
    for (const state of ["awaiting_setup", "awaiting_test_check", "awaiting_answers", "reviewing_memory"]) expect(together(state), state).toBe(false);
  });
});

describe("what waits beside the tickets", () => {
  it("a PR whose split needs you, with the machine's own menu", () => {
    const actions = [{ action: "merge" as const, allowed: false, reason: "a check is red", needsClone: false }];
    const items = inboxItems(facts({ prs: [pr("review_requested"), pr("ci_failed", { number: 13, actions, mine: true, reviewRequested: false, reviewRequestedAt: null }), pr("mine", { number: 14 }), pr("ci_running", { number: 15 })] }), now);
    expect(items.map((i) => [i.key, i.why, i.since])).toEqual([
      ["pr:acme/app#12", "Review requested", "2026-10-27T08:00:00Z"],
      ["pr:acme/app#13", "CI failed", "2026-10-27T09:00:00Z"],
    ]);
    expect(items[1]).toMatchObject({ kind: "pr", split: "pr", taskId: null, title: "acme/app#13 Export CSV", actions: [{ id: "merge", allowed: false, reason: "a check is red", confirm: null }] });
  });

  it("the drafts a person approves, edits or ignores, and nothing that was", () => {
    const items = inboxItems(
      facts({
        ticketDrafts: [{ ticket: "PLAT-1", id: "PLAT-1:needs_info", kind: "needs_info", status: "waiting", title: "Export", since: "2026-10-20T00:00:00Z", hash: "h1" }, { ticket: "PLAT-2", id: "PLAT-2:decline", kind: "decline", status: "ignored", title: "x", since: null, hash: "h2" }],
        complianceDrafts: [{ id: "change_evidence:acme/app:2026-10", kind: "change_evidence", status: "edited", title: "October", summary: "12 PRs", since: "2026-11-01T00:00:00Z", hash: "h3" }, { id: "x", kind: "postmortem", status: "posted", title: "x", summary: "", since: "2026-11-01T00:00:00Z", hash: "h4" }],
      }),
      now,
    );
    expect(items.map((i) => [i.key, i.kind, i.split, i.title, i.why])).toEqual([
      ["ticket_draft:PLAT-1:needs_info", "ticket_draft", "review", "PLAT-1 Export", "needs info draft"],
      ["compliance_draft:change_evidence:acme/app:2026-10", "compliance_draft", "review", "October", "12 PRs"],
    ]);
    expect(items[0]!.actions.map((a) => a.id)).toEqual(["approve", "edit", "ignore"]);
  });

  it("what the machine itself waits for: a base, a budget, a Jira transition, an MCP login", () => {
    const blocked = { wanted: "In Review", current: "Blocked", why: "transition not allowed", at: "2026-10-28T08:00:00Z" };
    const link = { key: "PLAT-123", url: "https://acme.atlassian.net/browse/PLAT-123", issueType: "Story", status: "In Progress", priority: "High", dueAt: null, syncedAt: null, blocked };
    const items = inboxItems(
      facts({
        tickets: [ticket("a", "implementing", { running: true, jira: link }), ticket("b", "triage", { queued: true, facts: { hold: { why: "budget: $5.00 spent today of $5.00", at: "2026-10-28T09:00:00Z" } } })],
        bases: [{ repo: "acme/app", kind: "base", ref: "node:24" }, { repo: "acme/app", kind: "dockerfile", ref: "dockerfile=sha256:ab", path: "Dockerfile", changed: true }],
        mcp: [{ server: "figma", loggedIn: false }, { server: "linear", loggedIn: true }],
      }),
      now,
      new Map([["base:acme/app:base", "2026-10-28T10:00:00Z"], ["base:acme/app:dockerfile", "2026-10-28T10:30:00Z"], ["mcp:figma", "2026-10-28T11:00:00Z"]]),
    );
    expect(items.map((i) => [i.key, i.split, i.kind, i.taskId, i.why, i.since])).toEqual([
      ["jira:a", "machine", "jira", "a", "no transition to \"In Review\" from \"Blocked\": transition not allowed", "2026-10-28T08:00:00Z"],
      ["budget:b", "machine", "budget", "b", "budget: $5.00 spent today of $5.00", "2026-10-28T09:00:00Z"],
      ["base:acme/app:base", "machine", "base", null, "node:24 waits for approval", "2026-10-28T10:00:00Z"],
      ["base:acme/app:dockerfile", "machine", "base", null, "Dockerfile changed since approval", "2026-10-28T10:30:00Z"],
      ["mcp:figma", "machine", "mcp", null, "not logged in", "2026-10-28T11:00:00Z"],
    ]);
  });

  it("a terminal's proposal waits until it is answered; a session's waits on its own card", () => {
    const set = (id: string, over: Record<string, unknown> = {}) => ({ id, title: "Split the export", from: { kind: "terminal" as const, id: "t1", label: "Codex" }, state: "open" as const, hash: "h1", createdAt: "2026-10-28T08:00:00Z", rows: [{ state: "open" as const }, { state: "open" as const }], ...over });
    const items = inboxItems(facts({ changes: [
      set("a"),
      set("b", { from: { kind: "session", id: "s1", label: "Export" } }),
      set("c", { state: "applied" }),
      set("d", { state: "applying" }),
      set("e", { state: "partial", createdAt: "2026-10-28T09:00:00Z", rows: [{ state: "applied" }, { state: "failed" }, { state: "held" }] }),
    ] }), now);
    expect(items.map((i) => [i.key, i.split, i.kind, i.taskId, i.ref?.label, i.title, i.why, i.since, i.episode])).toEqual([
      ["changes:a", "review", "changes", null, "Codex", "Split the export", "2 changes to look at", "2026-10-28T08:00:00Z", "h1|open"],
      ["changes:e", "review", "changes", null, "Codex", "Split the export", "2 of 3 changes did not go through", "2026-10-28T09:00:00Z", "h1|partial"],
    ]);
    expect(items[0]!.actions, "it is answered on its card").toEqual([]);
  });

  it("a ticket at a gate with a refused Jira transition is two items: one is answered here, the other in Jira", () => {
    const jira = { key: "P-1", url: "u", issueType: null, status: null, priority: null, dueAt: null, syncedAt: null, blocked: { wanted: "Done", current: null, why: "Jira refused", at: "2026-10-28T08:00:00Z" } };
    expect(inboxItems(facts({ tickets: [ticket("a", "awaiting_approval", { waiting: true, jira })] }), now).map((i) => [i.key, i.why])).toEqual([["task:a", "approve plan"], ["jira:a", "no transition to \"Done\" from \"unknown\": Jira refused"]]);
    expect(inboxItems(facts({ tickets: [ticket("a", "closed", { jira })] }), now), "an ended ticket asks nothing").toEqual([]);
  });

  it("an item with no time of its own waits since it was first seen, else since now", () => {
    expect(inboxItems(facts({ mcp: [{ server: "figma", loggedIn: false }] }), now)[0]!.since).toBe(now.toISOString());
  });

  it("a held reason never carries the checkout's path", () => {
    const held = ticket("b", "triage", { queued: true, repoPath: "/Users/me/shop", facts: { hold: { why: "budget: /Users/me/shop spent $9.00 of $9.00 this month", at: "2026-10-28T09:00:00Z" } } });
    expect(inboxItems(facts({ tickets: [held] }), now)[0]!.why).toBe("budget: shop spent $9.00 of $9.00 this month");
  });
});

describe("snoozed, done, seen", () => {
  const mark = { episode: "e1", snoozedUntil: null, doneAt: null, seenAt: null, rev: 1 };
  it("hide an item while it is the same thing, and bring it back when it is another", () => {
    expect(hiddenBy(undefined, "e1", now)).toBe(false);
    expect(hiddenBy({ ...mark, doneAt: now }, "e1", now)).toBe(true);
    expect(hiddenBy({ ...mark, doneAt: now }, "e2", now), "a new gate").toBe(false);
    expect(hiddenBy({ ...mark, snoozedUntil: at(now.getTime() + 1) }, "e1", now)).toBe(true);
    expect(hiddenBy({ ...mark, snoozedUntil: at(now.getTime()) }, "e1", now), "the time has come").toBe(false);
    expect(hiddenBy({ ...mark, seenAt: now }, "e1", now), "seen stays").toBe(false);
  });

  it("the episode of a ticket is its gate, of a PR its split and what it stands on", () => {
    const episode = (f: Parameters<typeof facts>[0]) => inboxItems(facts(f), now)[0]!.episode;
    expect(episode({ tickets: [ticket("a", "awaiting_approval", { waiting: true })] })).not.toBe(episode({ tickets: [ticket("a", "awaiting_approval", { waiting: true, gate: { id: "other", state: "awaiting_approval", requested: {} } })] }));
    expect(episode({ prs: [pr("ci_failed", { headSha: "a" })] })).not.toBe(episode({ prs: [pr("ci_failed", { headSha: "b" })] }));
    expect(episode({ prs: [pr("review_requested", { headSha: "a" })] }), "a push does not ask again").toBe(episode({ prs: [pr("review_requested", { headSha: "b" })] }));
  });
});

describe("the digest (digest.rs)", () => {
  const groups = (tickets: Parameters<typeof digestOf>[0], since: string | null) => Object.fromEntries(digestOf(tickets, since === null ? null : new Date(since)).map((g) => [g.group, g.taskIds]));
  const t = (id: string, state: string, waiting: boolean, updated: string) => ticket(id, state, { waiting, updated }).task;

  it("a ticket's latest change lands in one of four groups or none", () => {
    const group = (state: string, waiting = false) => digestOf([t("a", state, waiting, "2026-10-22T23:00:00Z")], null)[0]?.group ?? null;
    expect(group("closed")).toBe("closed");
    expect(group("archived")).toBe("closed");
    expect(group("escalated")).toBe("escalated");
    expect(group("awaiting_ship", true), "the ship gate means delivered").toBe("shipped");
    expect(group("awaiting_approval", true)).toBe("needs_you");
    expect(group("implementing"), "still working is not news").toBeNull();
    expect(group("in_session"), "a session's ticket only once it ended").toBeNull();
  });

  it("entries are what changed since last seen, by group then newest first", () => {
    const tickets = [
      t("old-closed", "closed", false, "2026-10-22T20:30:00Z"),
      t("new-closed", "closed", false, "2026-10-22T23:00:00Z"),
      t("newer-gate", "awaiting_approval", true, "2026-10-22T23:30:00Z"),
      t("new-gate", "awaiting_approval", true, "2026-10-22T22:30:00Z"),
      t("shipped", "awaiting_ship", true, "2026-10-22T22:00:00Z"),
      t("working", "implementing", false, "2026-10-22T23:59:00Z"),
    ];
    expect(groups(tickets, "2026-10-22T21:00:00Z")).toEqual({ shipped: ["shipped"], needs_you: ["newer-gate", "new-gate"], closed: ["new-closed"] });
    expect(digestOf(tickets, new Date("2026-10-22T21:00:00Z")).map((g) => g.group)).toEqual(["shipped", "needs_you", "closed"]);
    expect(Object.values(groups(tickets, null)).flat(), "a first run shows everything with a group").toHaveLength(5);
    expect(groups(tickets, "2026-10-22T20:30:00Z").closed, "changed at that moment is not after it").toEqual(["new-closed"]);
  });
});

describe("shortRepo", () => {
  it("keeps the name of a repository, with or without its host", () => {
    expect(shortRepo("acme/pandacode")).toBe("pandacode");
    expect(shortRepo("github.com/acme/pandacode")).toBe("pandacode");
    expect(shortRepo("pandacode")).toBe("pandacode");
  });
});

describe("markedBy", () => {
  const mark = { episode: "e1", snoozedUntil: null, doneAt: null, seenAt: null, rev: 1 };
  it("names the list a mark puts an item in", () => {
    expect(markedBy({ ...mark, doneAt: now }, "e1", now)).toBe("done");
    expect(markedBy({ ...mark, snoozedUntil: at(now.getTime() + 1) }, "e1", now)).toBe("snoozed");
    expect(markedBy({ ...mark, doneAt: now, snoozedUntil: at(now.getTime() + 1) }, "e1", now), "done wins").toBe("done");
    expect(markedBy({ ...mark, snoozedUntil: at(now.getTime()) }, "e1", now), "the snooze ended").toBeNull();
    expect(markedBy({ ...mark, doneAt: now }, "e2", now), "another episode").toBeNull();
    expect(markedBy(undefined, "e1", now)).toBeNull();
    expect(markedBy({ ...mark, seenAt: now }, "e1", now), "seen is not a list").toBeNull();
  });
});

describe("what an item names", () => {
  const one = (f: Parameters<typeof facts>[0]) => inboxItems(facts(f), now)[0]!;
  const run = { stage: "implementing", engine: null, outcome: "fail", summary: "Two tests failed", at: "2026-10-22T23:00:00.000Z" } as never;
  const planned = ticket("a", "awaiting_ship", {
    waiting: true, identifier: "LUNA-41", repo: "github.com/acme/app", branch: "luna-41",
    jira: { key: "LUNA-41", url: "https://jira.example/browse/LUNA-41" } as never,
    projectRef: { id: "p1", name: "Checkout", prefix: "CO", hue: 210 }, lastRun: run, retries: { verify: 1, e2e: 0, ci: 1, total: 2 },
  });

  it("a ticket carries its label, repository, Jira url, state, project, last run and tries", () => {
    const item = one({ tickets: [ticket("a", "escalated", { identifier: "LUNA-41", repo: "github.com/acme/app", jira: planned.task.jira, projectRef: planned.task.projectRef, lastRun: run, retries: planned.task.retries })] });
    expect(item).toMatchObject({
      ref: { label: "LUNA-41", repo: "acme/app", number: null, url: "https://jira.example/browse/LUNA-41", host: null },
      state: "escalated", project: { name: "Checkout", hue: 210 }, who: null, tries: 2, pr: null,
      lastRun: { stage: "implementing", outcome: "fail", summary: "Two tests failed", at: "2026-10-22T23:00:00.000Z" },
    });
  });

  it("a ticket with no identifier is labelled by its title, and with no repository or Jira link names neither", () => {
    expect(one({ tickets: [ticket("a", "escalated", { title: "Fix login" })] })).toMatchObject({ ref: { label: "Fix login", repo: null, url: null }, project: null, lastRun: null, tries: 0 });
  });

  it("a ticket carries the pull request of its branch, and none when no pull request has that branch in its repository", () => {
    const theirs = pr("ci_failed", { repo: "acme/app", number: 7, headRef: "luna-41", url: "https://github.com/acme/app/pull/7", host: "github.com", checks: { state: "failure", passed: 3, total: 5, failed: [{ name: "build" }], all: [] } as never });
    expect(one({ tickets: [planned], prs: [theirs] }).pr).toEqual({ repo: "acme/app", number: 7, url: "https://github.com/acme/app/pull/7", host: "github.com", checks: { state: "failure", passed: 3, total: 5, failed: ["build"] } });
    expect(one({ tickets: [planned], prs: [pr("ci_failed", { headRef: "other" })] }).pr, "another branch").toBeNull();
    expect(one({ tickets: [planned], prs: [pr("ci_failed", { repo: "acme/other", headRef: "luna-41" })] }).pr, "another repository").toBeNull();
    expect(one({ tickets: [planned] }).pr).toBeNull();
  });

  it("a pull request names itself, its host and who asked, else its author", () => {
    const asked = inboxItems(facts({ prs: [pr("review_requested", { host: "ghe.example", reviewRequestedBy: "ana" })] }), now)[0]!;
    expect(asked).toMatchObject({
      ref: { label: "app #12", repo: "acme/app", number: 12, url: "u", host: "ghe.example" }, state: null, project: null, who: { login: "ana", host: "ghe.example" }, lastRun: null, tries: null,
      pr: { repo: "acme/app", number: 12, url: "u", host: "ghe.example", checks: { state: "none", passed: 0, total: 0, failed: [] } },
    });
    expect(one({ prs: [pr("ci_failed")] })).toMatchObject({ ref: { host: null }, who: { login: "them", host: null }, pr: { host: null } });
  });

  it("says of a Dockerfile that waits which draft it is of", () => {
    const items = inboxItems(facts({ bases: [{ repo: "acme/app", kind: "dockerfile", ref: "dockerfile=sha256:ab", path: ".devcontainer/Dockerfile", changed: false, draftRef: "luna/setup" }] }), now);
    expect(items.map((i) => [i.key, i.why, i.actions.map((a) => a.id)])).toEqual([["base:acme/app:dockerfile", ".devcontainer/Dockerfile of the draft luna/setup waits for approval", ["approve"]]]);
    // With the commit that the proof read it at: the click approves that commit's file, wherever the branch is by then.
    const at = inboxItems(facts({ bases: [{ repo: "acme/app", kind: "dockerfile", ref: "dockerfile=sha256:ab", path: ".devcontainer/Dockerfile", changed: true, draftRef: "luna/setup", draftCommit: "1a2b3c4d5e6f".padEnd(40, "0") }] }), now);
    expect(at[0]!.why).toBe(".devcontainer/Dockerfile of the draft luna/setup at 1a2b3c4 changed since approval");
    expect(items[0]!.ref).toEqual({ label: "app", repo: "acme/app", number: null, url: null, host: null, branch: "luna/setup" });
  });

  it("names no branch for the default branch's own Dockerfile, nor for a base", () => {
    const items = inboxItems(facts({ bases: [{ repo: "acme/app", kind: "dockerfile", ref: "dockerfile=sha256:ab", path: ".devcontainer/Dockerfile", changed: true }, { repo: "acme/web", kind: "base", ref: "node:22" }] }), now);
    expect(items.map((i) => i.ref)).toEqual([{ label: "app", repo: "acme/app", number: null, url: null, host: null }, { label: "web", repo: "acme/web", number: null, url: null, host: null }]);
  });

  it("a draft, a base and an MCP login carry their labels", () => {
    const draft = { ticket: "LUNA-9", id: "d1", kind: "split", status: "waiting", title: "Split it", since: null, hash: "h1" };
    const compliance = { id: "c1", kind: "policy", status: "waiting", title: "Rule", summary: "", since: "2026-10-22T00:00:00.000Z", hash: "h2" };
    const items = inboxItems(facts({ ticketDrafts: [draft], complianceDrafts: [compliance], bases: [{ repo: "acme/pandacode", kind: "base", ref: "node:22" }], mcp: [{ server: "files", loggedIn: false }] }), now);
    const label = (key: string) => items.find((i) => i.key === key)!.ref;
    expect(label("ticket_draft:d1")).toEqual({ label: "LUNA-9", repo: null, number: null, url: null, host: null });
    expect(label("compliance_draft:c1")?.label).toBe("Compliance");
    expect(label("base:acme/pandacode:base")).toEqual({ label: "pandacode", repo: "acme/pandacode", number: null, url: null, host: null });
    expect(label("mcp:files")?.label).toBe("files");
    for (const item of items) expect(item).toMatchObject({ state: null, project: null, who: null, lastRun: null, tries: null, pr: null });
  });

  it("every item carries its episode", () => {
    const items = inboxItems(facts({ tickets: [planned], prs: [pr("review_requested")], mcp: [{ server: "files", loggedIn: false }] }), now);
    expect(items.length).toBeGreaterThan(1);
    for (const item of items) expect(item.episode).toEqual(expect.any(String));
  });
});
