import { describe, expect, it } from "vitest";

import { DaySummary, FocusQuery } from "../index.ts";

const id = "11111111-1111-4111-8111-111111111111";

describe("a day's summary", () => {
  it("parses a full example", () => {
    const summary = {
      day: "2026-12-01",
      timeZone: "UTC",
      from: "2026-12-01T00:00:00.000Z",
      to: "2026-12-02T00:00:00.000Z",
      plannedAt: "2026-12-01T08:00:00.000Z",
      shutDownAt: null,
      tickets: [
        {
          taskId: id, title: "Fix it",
          ended: { state: "archived", at: "2026-12-01T10:05:00.000Z", archiveReason: "duplicate" },
          created: true, focusSeconds: 1500, agentMs: 60_000, agentUsd: 0.5,
          rolledIn: { from: "2026-11-30", at: "2026-12-01T00:00:01.000Z" },
          rolledOut: null,
        },
      ],
      totals: { closed: 0, archived: 1, focusSeconds: 1500, agentMs: 60_000, agentUsd: 0.5 },
    };
    expect(DaySummary.parse(summary)).toEqual(summary);
  });
  it("refuses a day that does not exist", () => {
    expect(DaySummary.safeParse({ day: "2026-02-30" }).success).toBe(false);
  });
});

describe("the focus log's query", () => {
  it("takes a day alone, and a range alone", () => {
    expect(FocusQuery.safeParse({ day: "2026-12-01" }).success).toBe(true);
    expect(FocusQuery.safeParse({ from: "2026-12-01", to: "2026-12-07" }).success).toBe(true);
    expect(FocusQuery.safeParse({ taskId: id }).success).toBe(true);
  });
});
