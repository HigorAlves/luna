import { PlannerSettings } from "@hardness/contracts";
import { dayWindow } from "@hardness/domain/tickets";
import { FakePlannerDayStore, FakePlannerStore } from "@hardness/testing/planner-fakes";
import { describe, expect, it } from "vitest";

import { PlannerDays } from "../planner-days.ts";

const A = "11111111-1111-4111-8111-111111111111";
const B = "22222222-2222-4222-8222-222222222222";
const ZONE = "America/Sao_Paulo";
const NOW = new Date("2026-12-03T15:00:00Z");

function world(timeZone = ZONE) {
  const store = new FakePlannerDayStore();
  const planner = new FakePlannerStore();
  const days = new PlannerDays(store, planner, async () => PlannerSettings.parse({ timeZone }), () => NOW);
  return { store, planner, days };
}

describe("a planner day's summary", () => {
  it("takes the planner's time zone and window", async () => {
    const w = world();
    const summary = await w.days.day("2026-12-02");
    const { from, to } = dayWindow(ZONE, "2026-12-02");
    expect(summary).toMatchObject({ day: "2026-12-02", timeZone: ZONE, from: from.toISOString(), to: to.toISOString() });
    expect(w.store.asked).toContainEqual({ ended: [from, to] });
  });

  it("reads the day's stamps, and has null ones for a day with no row", async () => {
    const w = world();
    w.planner.put("day", "2026-12-02", { plannedAt: "2026-12-02T12:00:00Z", shutDownAt: null });
    expect(await w.days.day("2026-12-02")).toMatchObject({ plannedAt: "2026-12-02T12:00:00Z", shutDownAt: null });
    expect(await w.days.day("2026-12-01")).toMatchObject({ plannedAt: null, shutDownAt: null, tickets: [] });
  });

  it("sums what the stores say, with the titles of live tickets", async () => {
    const w = world();
    const { from } = dayWindow(ZONE, "2026-12-02");
    const inside = new Date(from.getTime() + 3_600_000);
    w.store.live.set(A, "Ship it");
    w.store.live.set(B, "Write docs");
    w.store.endedTickets = [{ id: A, state: "closed", archiveReason: null, at: inside }];
    w.store.focusEntry("f1", { taskId: B, day: "2026-12-02", seconds: 600 });
    w.store.focusEntry("f2", { taskId: B, day: "2026-12-03", seconds: 900 });
    const summary = await w.days.day("2026-12-02");
    expect(summary.tickets.map((t) => t.taskId)).toEqual([A, B]);
    expect(summary.totals).toMatchObject({ closed: 1, focusSeconds: 600 });
  });

  it("is a 400 for a bad day", async () => {
    const w = world();
    for (const day of ["2026-13-01", "2026-02-30", "tomorrow", ""]) await expect(w.days.day(day)).rejects.toMatchObject({ status: 400 });
  });
});

describe("the focus log by day", () => {
  it("maps a day to both ends of the range, and answers items with the stream's seq", async () => {
    const w = world();
    w.store.focusEntry("f1", { taskId: A, day: "2026-12-02", seconds: 60 });
    w.store.focusEntry("f2", { taskId: A, day: "2026-12-03", seconds: 120 });
    const { items, seq } = await w.days.focus({ day: "2026-12-03" });
    expect(items).toMatchObject([{ id: "f2", day: "2026-12-03", seconds: 120 }]);
    expect(seq).toBe(2);
  });

  it("keeps a range inclusive at both ends", async () => {
    const w = world();
    for (const [i, day] of ["2026-12-01", "2026-12-02", "2026-12-03", "2026-12-04"].entries()) w.store.focusEntry(`f${i}`, { taskId: A, day, seconds: 60 });
    const { items } = await w.days.focus({ from: "2026-12-02", to: "2026-12-03" });
    expect(items.map((i) => i.id)).toEqual(["f1", "f2"]);
  });

  it("matches taskId on the entry's own taskId", async () => {
    const w = world();
    w.store.focusEntry("f1", { taskId: A, day: "2026-12-02", seconds: 60 });
    w.store.focusEntry("f2", { taskId: B, day: "2026-12-02", seconds: 60 });
    expect((await w.days.focus({ taskId: B })).items.map((i) => i.id)).toEqual(["f2"]);
  });

  it("is a 400 for day with from, to before from, and a range of 400 days", async () => {
    const w = world();
    await expect(w.days.focus({ day: "2026-12-02", from: "2026-12-01" })).rejects.toMatchObject({ status: 400 });
    await expect(w.days.focus({ from: "2026-12-03", to: "2026-12-02" })).rejects.toMatchObject({ status: 400 });
    await expect(w.days.focus({ from: "2026-01-01", to: "2027-02-05" })).rejects.toMatchObject({ status: 400 });
    await expect(w.days.focus({ from: "2026-01-01", to: "2026-12-31" })).resolves.toBeDefined();
  });
});
