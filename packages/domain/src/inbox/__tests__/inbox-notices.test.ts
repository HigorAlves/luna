// What is worth a notice, and once, settled over the conditions that are open instead of a screen's memory.
import type { NoticeKind } from "@hardness/contracts";
import { describe, expect, it } from "vitest";

import { facts, pr, ticket } from "@hardness/testing/inbox-facts";
import type { InboxFacts } from "../inbox.ts";
import { type InboxSource, type Open, conditionsOf, settle } from "../inbox-notices.ts";

const now = new Date("2026-10-28T10:30:00Z");
const READY = { tickets: true, prs: true, drafts: true, bases: true, mcp: true, changes: true };

/** The machine over several readings: what each one said. */
function machine(options: { muted?: NoticeKind[] } = {}) {
  let open: Open = new Map();
  let clock = now.getTime();
  return (f: Partial<InboxFacts>, more: { ready?: Partial<typeof READY>; first?: InboxSource[]; moves?: Array<{ taskId: string; eventId: string }>; ended?: Array<{ id: string; state: "closed" | "archived"; at: string }> } = {}) => {
    clock += 1000;
    const at = new Date(clock);
    const settled = settle(open, conditionsOf(facts(f), { now: at, moves: more.moves ?? [], ended: more.ended }), { ready: { ...READY, ...more.ready }, now: at, muted: options.muted ?? [], silent: new Set(more.first ?? []) });
    open = new Map([...open].filter(([id]) => !settled.left.includes(id)).concat(settled.entered.map((e) => [e.id, e.at])));
    return settled.notices.map((n) => `${n.kind} ${n.ref.entity} ${n.ref.id}`);
  };
}

describe("a ticket", () => {
  it("into needs-you, escalated or paused is news, staying there or leaving is not", () => {
    const see = machine();
    expect(see({ tickets: [ticket("a", "implementing", { running: true })] })).toEqual([]);
    const gate = { tickets: [ticket("a", "awaiting_approval", { waiting: true })] };
    expect(see(gate)).toEqual(["needs_you task a"]);
    expect(see(gate), "already there").toEqual([]);
    expect(see({ tickets: [ticket("a", "implementing", { running: true })] }), "leaving a gate is not news").toEqual([]);
    expect(see({ tickets: [ticket("a", "escalated")] })).toEqual(["escalated task a"]);
    expect(see({ tickets: [ticket("a", "paused_rate_limit")] })).toEqual(["paused task a"]);
    expect(machine()(gate), "first sight counts").toEqual(["needs_you task a"]);
  });

  it("another gate is another question, even with nothing seen in between", () => {
    const see = machine();
    see({ tickets: [ticket("a", "awaiting_answers", { waiting: true })] });
    const next = ticket("a", "awaiting_approval", { waiting: true, gate: { id: "g2", state: "awaiting_approval", requested: {} } });
    expect(see({ tickets: [next] })).toEqual(["needs_you task a"]);
  });

  it("a gate or stage going past its SLA is news once", () => {
    const gate = { dueAt: "2026-10-28T09:20:00Z", overdue: true, targetSecs: 3600, since: "2026-10-28T08:20:00Z", state: "awaiting_approval" as const };
    const stage = { dueAt: "2026-10-28T13:00:00Z", overdue: false, targetSecs: 14400, since: "2026-10-28T09:00:00Z", stage: "implementing" as const, warn: true };
    const late = (g: boolean, s: boolean) => ({ tickets: [ticket("a", "draft", { sla: { gate: { ...gate, overdue: g }, stage: { ...stage, overdue: s }, cycle: null, jiraDue: null } })] });
    const see = machine();
    expect(see(late(true, false)), "first sight overdue counts; the warning stage is not over yet").toEqual(["gate_overdue task a"]);
    expect(see(late(true, false)), "not twice").toEqual([]);
    expect(see(late(false, false)), "coming back inside is not news").toEqual([]);
    expect(see(late(false, true))).toEqual(["stage_overdue task a"]);
    expect(see({ tickets: [ticket("a", "draft")] }), "a machine without clocks says nothing").toEqual([]);
  });

  it("a ticket a session holds says nothing while it is held", () => {
    expect(machine()({ tickets: [ticket("a", "in_session")] })).toEqual([]);
  });
});

describe("a PR", () => {
  it("moving into a split that needs you is news and staying there is not", () => {
    const see = machine();
    expect(see({ prs: [pr("review_requested")] }), "first sight counts").toEqual(["pr pr acme/app#12"]);
    expect(see({ prs: [pr("review_requested", { headSha: "other" })] }), "a push while it waits").toEqual([]);
    expect(see({ prs: [pr("ci_running")] }), "leaving is not news").toEqual([]);
    for (const split of ["ready_to_merge", "ci_failed", "changes_requested"] as const) expect(see({ prs: [pr(split)] }), split).toEqual(["pr pr acme/app#12"]);
    expect(see({ prs: [pr("mine")] })).toEqual([]);
    expect(see({ prs: [pr("ci_failed")] }), "red again").toEqual(["pr pr acme/app#12"]);
  });

  it("before the first poll after a restart it has not left anything", () => {
    const see = machine();
    see({ prs: [pr("ci_failed")] });
    expect(see({ prs: [] }, { ready: { prs: false } })).toEqual([]);
    expect(see({ prs: [pr("ci_failed")] }), "the same red check").toEqual([]);
  });
});

it("a muted kind is kept track of and not said", () => {
  const see = machine({ muted: ["escalated"] });
  expect(see({ tickets: [ticket("a", "escalated"), ticket("b", "awaiting_approval", { waiting: true })] })).toEqual(["needs_you task b"]);
});

it("a notice carries its episode, so the same moment is the same notice after a restart that lost everything else", () => {
  const read = (f: Partial<InboxFacts>) => settle(new Map(), conditionsOf(facts(f), { now, moves: [] }), { ready: READY, now, muted: [], silent: new Set() }).notices.map((n) => n.episode);
  expect(read({ tickets: [ticket("a", "awaiting_approval", { waiting: true })] })).toEqual(["gate-a"]);
  expect(read({ tickets: [ticket("a", "paused_rate_limit")] })).toEqual(["2026-10-22T23:24:22.089Z"]);
  expect(read({ prs: [pr("ci_failed")] }), "a PR's is the moment it was seen to enter").toEqual([`ci_failed|${now.toISOString()}`]);
});

it("items with no time of their own are conditions too: kept, never said", () => {
  const settled = settle(new Map(), conditionsOf(facts({ mcp: [{ server: "figma", loggedIn: false }] }), { now, moves: [] }), { ready: READY, now, muted: [], silent: new Set() });
  expect(settled.notices).toEqual([]);
  expect(settled.entered).toEqual([{ id: "seen|mcp:figma|logged out", at: now }]);
});

it("a part read for the first time is entered and not said", () => {
  const see = machine();
  const both = { tickets: [ticket("a", "escalated")], prs: [pr("ci_failed")] };
  expect(see(both, { first: ["tickets"] })).toEqual(["pr pr acme/app#12"]);
  expect(see(both)).toEqual([]);
});

it("two Jira moves in one reading are two notices, each once", () => {
  const see = machine();
  const moves = [{ taskId: "a", eventId: "7" }, { taskId: "a", eventId: "8" }];
  expect(see({}, { moves })).toEqual(["jira_moved task a", "jira_moved task a"]);
  expect(see({}, { moves })).toEqual([]);
});

describe("a ticket that reached Ship or ended", () => {
  const entered = (at: Date) => at.toISOString();
  const recent = entered(new Date(now.getTime() - 60 * 60_000));
  const ship = (state: string, updated = recent) => ({ tickets: [ticket("a", state, { updated })] });

  it("entering Ship within a day is news once while it stays, and again after it left", () => {
    const see = machine();
    expect(see(ship("awaiting_ship"))).toEqual(["shipped task a"]);
    expect(see(ship("shipping")), "shipping to pr_watch says nothing new").toEqual([]);
    expect(see(ship("pr_watch"))).toEqual([]);
    expect(see(ship("implementing"))).toEqual([]);
    expect(see(ship("shipping"))).toEqual(["shipped task a"]);
  });

  it("a ticket that has been in Ship for two days is silent", () => {
    const old = entered(new Date(now.getTime() - 2 * 86_400_000));
    const see = machine();
    expect(see(ship("pr_watch", old))).toEqual([]);
    expect(see({ tickets: [ticket("a", "pr_watch")] }), "an unknown time is silent too").toEqual([]);
    expect(see({ tickets: [{ ...ticket("b", "pr_watch"), stateSince: null }] })).toEqual([]);
  });

  it("an ended ticket is a closed notice for its moment, once", () => {
    const see = machine();
    const ended = [{ id: "a", state: "closed" as const, at: "2026-10-28T09:00:00Z" }];
    expect(see({}, { ended })).toEqual(["closed task a"]);
    expect(see({}, { ended })).toEqual([]);
    expect(see({}, { ended: [{ id: "a", state: "archived", at: "2026-10-28T11:00:00Z" }] })).toEqual(["closed task a"]);
    const read = settle(new Map(), conditionsOf(facts({}), { now, moves: [], ended }), { ready: READY, now, muted: [], silent: new Set() });
    expect(read.notices.map((n) => n.episode)).toEqual(["2026-10-28T09:00:00Z"]);
  });

  it("a muted kind is not said, and both ids are kept as tickets' conditions", () => {
    expect(machine({ muted: ["shipped", "closed"] })(ship("awaiting_ship"), { ended: [{ id: "b", state: "closed", at: recent }] })).toEqual([]);
    const settled = settle(new Map([["shipped|a", now], ["closed|b|x", now]]), [], { ready: { ...READY, prs: false, drafts: false, bases: false, mcp: false, changes: false }, now, muted: [], silent: new Set() });
    expect(settled.left.sort()).toEqual(["closed|b|x", "shipped|a"]);
  });
});
