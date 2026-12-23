import { NO_PLAN, PlannerSettings } from "@hardness/contracts";
import { describe, expect, it } from "vitest";

import { addDays, dayWindow, daysBetween, dueOccurrences, fallsOn, monthStartIn, msToNextDay, occurrenceId, rollover, summarizeDay, todayIn, weekdayOf, type DayFacts } from "../planner-days.ts";

const settings = (over: Partial<PlannerSettings> = {}): PlannerSettings => ({ ...PlannerSettings.parse({}), ...over });
const rec = (rule: Parameters<typeof fallsOn>[0]["rule"], over: object = {}) => ({ id: "11111111-1111-4111-8111-111111111111", rule, startDay: "2026-01-01", atMinute: null, stoppedAfter: null, ...over });

describe("days", () => {
  it("is the client's day, not the machine's", () => {
    const at = new Date("2026-12-01T02:30:00Z");
    expect(todayIn("UTC", at)).toBe("2026-12-01");
    expect(todayIn("America/Sao_Paulo", at)).toBe("2026-11-30");
    expect(todayIn("Asia/Tokyo", at)).toBe("2026-12-01");
  });

  it("adds and counts civil days across a change of the clocks", () => {
    // New York springs forward on 2026-03-08 (23 hours) and falls back on 2026-11-01 (25 hours).
    expect(addDays("2026-03-07", 1)).toBe("2026-03-08");
    expect(addDays("2026-03-08", 1)).toBe("2026-03-09");
    expect(daysBetween("2026-03-07", "2026-03-09")).toBe(2);
    expect(daysBetween("2026-10-31", "2026-11-02")).toBe(2);
    expect(addDays("2026-02-28", 1)).toBe("2026-03-01");
    expect(weekdayOf("2026-11-01")).toBe(1);
  });

  it("turns the day at the client's midnight, on a short day and on a long one", () => {
    const zone = "America/New_York";
    const until = (at: string, of = zone) => new Date(Date.parse(at) + msToNextDay(of, new Date(at))).toISOString();
    // 2026-03-07 12:00 EST: the next midnight is EST (05:00Z). 2026-03-08 12:00 EDT: the next is EDT (04:00Z).
    expect(until("2026-03-07T17:00:00Z")).toBe("2026-03-08T05:00:00.000Z");
    expect(until("2026-03-08T16:00:00Z")).toBe("2026-03-09T04:00:00.000Z");
    // 2026-11-01 starts in EDT and ends in EST: 25 hours from 04:00Z.
    expect(until("2026-11-01T04:00:00Z")).toBe("2026-11-02T05:00:00.000Z");
    expect(todayIn(zone, new Date("2026-11-02T04:59:59Z"))).toBe("2026-11-01");
    // A zone whose midnight does not exist on the day the clocks change (Cairo, 2026-04-24 00:00 is 01:00).
    expect(until("2026-04-23T12:00:00Z", "Africa/Cairo")).toBe("2026-04-23T22:00:00.000Z");
    expect(todayIn("Africa/Cairo", new Date(until("2026-04-23T12:00:00Z", "Africa/Cairo")))).toBe("2026-04-24");
  });

  it("starts the month in the client's zone", () => {
    expect(monthStartIn("UTC", new Date("2026-12-01T02:30:00Z")).toISOString()).toBe("2026-12-01T00:00:00.000Z");
    expect(monthStartIn("America/Sao_Paulo", new Date("2026-12-01T02:30:00Z")).toISOString()).toBe("2026-11-01T03:00:00.000Z");
    expect(monthStartIn("America/New_York", new Date("2026-11-20T12:00:00Z")).toISOString()).toBe("2026-11-01T04:00:00.000Z");
  });
});

describe("a recurrence's days", () => {
  it("falls by its rule, from its first day to the day it was stopped after", () => {
    expect(fallsOn(rec({ kind: "daily" }), "2025-12-31")).toBe(false);
    expect(fallsOn(rec({ kind: "daily" }), "2026-01-01")).toBe(true);
    expect(fallsOn(rec({ kind: "daily" }, { stoppedAfter: "2026-01-02" }), "2026-01-03")).toBe(false);
    // 2026-03-07 is a Saturday.
    expect(["2026-03-06", "2026-03-07", "2026-03-08", "2026-03-09"].map((d) => fallsOn(rec({ kind: "weekdays" }), d))).toEqual([true, false, false, true]);
    expect(fallsOn(rec({ kind: "weekly", days: [1, 7] }), "2026-03-08")).toBe(true);
    expect(fallsOn(rec({ kind: "weekly", days: [2] }), "2026-03-08")).toBe(false);
  });

  it("every N days and on a weekday, through the change of the clocks", () => {
    const every3 = rec({ kind: "everyNDays", n: 3 }, { startDay: "2026-03-06" });
    expect(["2026-03-06", "2026-03-07", "2026-03-08", "2026-03-09", "2026-03-12"].map((d) => fallsOn(every3, d))).toEqual([true, false, false, true, true]);
    const autumn = rec({ kind: "everyNDays", n: 2 }, { startDay: "2026-10-31" });
    expect(["2026-11-01", "2026-11-02", "2026-11-03", "2026-11-04"].map((d) => fallsOn(autumn, d))).toEqual([false, true, false, true]);
  });

  it("monthly on a day past the month's end is the last day", () => {
    const last = rec({ kind: "monthly", day: 31 });
    expect(["2026-02-27", "2026-02-28", "2026-04-30", "2026-05-30", "2026-05-31", "2028-02-29"].map((d) => fallsOn(last, d))).toEqual([false, true, true, false, true, true]);
  });

  it("makes each day's copy once, under one id for a recurrence and a day", () => {
    const r = rec({ kind: "daily" }, { startDay: "2026-03-07" });
    const first = dueOccurrences([r], "2026-03-08", new Set());
    expect(first.map((o) => o.day)).toEqual(["2026-03-08", "2026-03-09"]);
    expect(first[0]!.id).toBe(occurrenceId(r.id, "2026-03-08"));
    expect(dueOccurrences([r], "2026-03-08", new Set([first[0]!.id])).map((o) => o.day)).toEqual(["2026-03-09"]);
    // The notch's own: SHA-256 of "UUID|day", version nibble 5.
    expect(occurrenceId(r.id, "2026-03-08")).toMatch(/^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
    expect(occurrenceId(r.id.toUpperCase(), "2026-03-08")).toBe(occurrenceId(r.id, "2026-03-08"));
    expect(occurrenceId("11111111-1111-4111-8111-111111111111", "2026-03-08")).not.toBe(occurrenceId(r.id, "2026-03-09"));
  });
});

describe("rollover", () => {
  const ticket = (id: string, day: string | null, over: object = {}) => ({ id, ended: false, ...NO_PLAN, day, ...over });

  it("moves what is late onto today, counts it, keeps where it was and drops its timebox", () => {
    const moved = rollover([ticket("a", "2026-03-07", { startMinute: 540, rolledCount: 1 }), ticket("b", "2026-03-08"), ticket("c", "2026-03-06", { ended: true }), ticket("d", null)], "2026-03-08", settings());
    expect(moved).toEqual([{ id: "a", day: "2026-03-08", startMinute: null, rolledCount: 2, lastRoll: { from: "2026-03-07", onto: "2026-03-08" }, dayOrder: expect.any(Number) }]);
  });

  it("leaves what is too late, what recurs unless asked, and everything when it is off", () => {
    const late = [ticket("a", "2026-02-01"), ticket("r", "2026-03-07", { recurrenceId: "x" }), ticket("b", "2026-03-07")];
    expect(rollover(late, "2026-03-08", settings()).map((m) => m.id)).toEqual(["b"]);
    expect(rollover(late, "2026-03-08", settings({ rollRecurring: true })).map((m) => m.id).sort()).toEqual(["b", "r"]);
    expect(rollover(late, "2026-03-08", settings({ rollover: false }))).toEqual([]);
    expect(rollover(late, "2026-03-08", settings({ rollLimitDays: 60 })).map((m) => m.id)).toEqual(["a", "b"]);
  });

  it("puts them after the day's own, or before, and counts days over the change of the clocks", () => {
    const board = [ticket("t", "2026-03-09", { dayOrder: 5 }), ticket("y", "2026-03-08", { order: 2 }), ticket("x", "2026-03-07", { order: 9 })];
    expect(rollover(board, "2026-03-09", settings()).map((m) => [m.id, m.dayOrder])).toEqual([["x", 6], ["y", 7]]);
    expect(rollover(board, "2026-03-09", settings({ rollToTop: true })).map((m) => [m.id, m.dayOrder])).toEqual([["x", 4], ["y", 3]]);
    expect(rollover(board, "2026-03-09", settings({ rollLimitDays: 1 })).map((m) => m.id)).toEqual(["y"]);
  });
});

describe("a day's window", () => {
  const hours = (zone: string, day: string) => {
    const { from, to } = dayWindow(zone, day);
    return (to.getTime() - from.getTime()) / 3_600_000;
  };
  it("is 23 hours on the day the clocks spring forward, and 24 in UTC", () => {
    expect(hours("Europe/Lisbon", "2026-03-29")).toBe(23);
    expect(hours("UTC", "2026-03-29")).toBe(24);
  });
  it("begins at the zone's midnight", () => {
    expect(dayWindow("America/Sao_Paulo", "2026-12-01").from.toISOString()).toBe("2026-12-01T03:00:00.000Z");
  });
});

describe("summarizing a day", () => {
  const a = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  const b = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
  const c = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
  const day = "2026-12-01";
  const facts = (over: Partial<DayFacts> = {}): DayFacts => ({
    day, timeZone: "UTC", window: dayWindow("UTC", day), now: new Date("2026-12-05T00:00:00Z"), stamps: null,
    ended: [], created: [], runs: [], focus: [], rolls: [],
    titles: new Map([[a, "Alpha"], [b, "Beta"], [c, "Gamma"]]),
    ...over,
  });
  const ticket = (summary: ReturnType<typeof summarizeDay>, id: string) => summary.tickets.find((t) => t.taskId === id);

  it("is empty when nothing happened", () => {
    const s = summarizeDay(facts());
    expect(s.tickets).toEqual([]);
    expect(s.totals).toEqual({ closed: 0, archived: 0, focusSeconds: 0, agentMs: 0, agentUsd: 0 });
    expect(s).toMatchObject({ from: "2026-12-01T00:00:00.000Z", to: "2026-12-02T00:00:00.000Z", plannedAt: null, shutDownAt: null });
  });
  it("carries the day's stamps", () => {
    expect(summarizeDay(facts({ stamps: { plannedAt: "2026-12-01T08:00:00.000Z", shutDownAt: null } })).plannedAt).toBe("2026-12-01T08:00:00.000Z");
  });
  it("splits a run across midnight, and counts its cost on the day it started", () => {
    const run = { taskId: a, startedAt: new Date("2026-11-30T23:00:00Z"), endedAt: new Date("2026-12-01T01:00:00Z"), costUsd: 2 };
    const first = summarizeDay(facts({ day: "2026-11-30", window: dayWindow("UTC", "2026-11-30"), runs: [run] }));
    const second = summarizeDay(facts({ runs: [run] }));
    expect(ticket(first, a)).toMatchObject({ agentMs: 3_600_000, agentUsd: 2 });
    expect(ticket(second, a)).toMatchObject({ agentMs: 3_600_000, agentUsd: 0 });
    expect(second.tickets).toHaveLength(1);
  });
  it("counts a run with no end up to now, and up to the day's end on an earlier day", () => {
    const run = { taskId: a, startedAt: new Date("2026-12-05T10:00:00Z"), endedAt: null, costUsd: null };
    const now = new Date("2026-12-05T10:30:00Z");
    const today = summarizeDay(facts({ day: "2026-12-05", window: dayWindow("UTC", "2026-12-05"), now, runs: [run] }));
    expect(ticket(today, a)?.agentMs).toBe(1_800_000);
    const earlier = summarizeDay(facts({ runs: [{ ...run, startedAt: new Date("2026-12-01T23:00:00Z") }], now }));
    expect(ticket(earlier, a)?.agentMs).toBe(3_600_000);
  });
  it("leaves out focus with no ticket, and a ticket with no title", () => {
    const s = summarizeDay(facts({ focus: [{ taskId: null, seconds: 600 }, { taskId: "dddddddd-dddd-4ddd-8ddd-dddddddddddd", seconds: 600 }, { taskId: a, seconds: 300 }, { taskId: a, seconds: 200 }] }));
    expect(s.tickets.map((t) => t.taskId)).toEqual([a]);
    expect(s.tickets[0]?.focusSeconds).toBe(500);
    expect(s.totals.focusSeconds).toBe(500);
  });
  it("takes the latest roll in and the latest roll out", () => {
    const s = summarizeDay(facts({
      rolls: [
        { taskId: a, from: "2026-11-29", onto: day, at: new Date("2026-12-01T00:00:01Z") },
        { taskId: a, from: "2026-11-30", onto: day, at: new Date("2026-12-01T05:00:00Z") },
        { taskId: a, from: day, onto: "2026-12-02", at: new Date("2026-12-02T00:00:01Z") },
        { taskId: a, from: day, onto: "2026-12-03", at: new Date("2026-12-03T00:00:01Z") },
      ],
    }));
    expect(ticket(s, a)).toMatchObject({ rolledIn: { from: "2026-11-30", at: "2026-12-01T05:00:00.000Z" }, rolledOut: { onto: "2026-12-03", at: "2026-12-03T00:00:01.000Z" } });
  });
  it("lists the ended first by time, then the rest by title, and sums the totals", () => {
    const s = summarizeDay(facts({
      ended: [
        { id: c, state: "archived", archiveReason: "duplicate", at: new Date("2026-12-01T09:00:00Z") },
        { id: b, state: "closed", archiveReason: null, at: new Date("2026-12-01T08:00:00Z") },
      ],
      created: [{ id: a, at: new Date("2026-12-01T07:00:00Z") }],
      focus: [{ taskId: a, seconds: 60 }, { taskId: b, seconds: 40 }],
      runs: [{ taskId: b, startedAt: new Date("2026-12-01T06:00:00Z"), endedAt: new Date("2026-12-01T06:01:00Z"), costUsd: 1.5 }],
    }));
    expect(s.tickets.map((t) => t.taskId)).toEqual([b, c, a]);
    expect(ticket(s, c)?.ended).toEqual({ state: "archived", at: "2026-12-01T09:00:00.000Z", archiveReason: "duplicate" });
    expect(ticket(s, a)?.created).toBe(true);
    expect(s.totals).toEqual({ closed: 1, archived: 1, focusSeconds: 100, agentMs: 60_000, agentUsd: 1.5 });
  });
});
