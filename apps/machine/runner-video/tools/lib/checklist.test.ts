import { describe, expect, it } from "vitest";

import { CHECKLIST_ROWS, type ChecklistItem, ROWS_PER_PAGE, checklistRows, checklistSeconds, withChecklist, withoutChecklist } from "./checklist.ts";
import { Timeline, checkTimeline } from "./timeline.ts";

const film: Timeline = {
  meta: { w: 1920, h: 1080, fps: 30, dur: 40, clock: "voice", title: "Coupons", commit: "abc1234" },
  scenes: [
    { id: "hook", title: "Coupons", kind: "card", start: 0, end: 4, text: "The cart takes a coupon.", card: { heading: "Coupons", role: "hook" } },
    { id: "save10", title: "SAVE10 lowers the total", kind: "demo", start: 4, end: 36, text: "The total drops." },
    { id: "end", title: "Done", kind: "card", start: 36, end: 40, text: "All 99 scenarios passed.", card: { heading: "99 passed", role: "end" } },
  ],
  texts: [{ role: "hook", text: "Coupons", px: 96, from: 0, to: 4 }],
  terms: ["coupon"],
  facts: [],
};
const pass = (text: string): ChecklistItem => ({ text, state: "pass" });

describe("the checklist that ends a film", () => {
  it("replaces the end that a model wrote: the scenarios and their results are the machine's own", () => {
    const tl = withChecklist(film, [pass("SAVE10 lowers the total"), pass("NOPE changes nothing")]);
    expect(tl.scenes.map((s) => s.id)).toEqual(["hook", "save10", "scenarios"]);
    const last = tl.scenes.at(-1)!;
    expect(last).toMatchObject({ kind: "card", start: 36, text: "That is the change. Both scenarios of this ticket passed.", card: { heading: "What was tested", sub: "2 of 2 passed", role: "end", items: [pass("SAVE10 lowers the total"), pass("NOPE changes nothing")] } });
    expect(JSON.stringify(tl)).not.toContain("99");
    expect(tl.meta.dur).toBe(last.end);
    expect(Timeline.parse(tl)).toEqual(tl);
    expect(checkTimeline(tl, { scenarios: ["SAVE10 lowers the total"] }).errors).toEqual([]);
  });

  it("never says that all passed when one did not, and counts only the passes", () => {
    const tl = withChecklist(film, [pass("a"), { text: "b", state: "fail" }, { text: "c", state: "open", note: "not run" }]);
    expect(tl.scenes.at(-1)).toMatchObject({ text: "That is the change. 1 of the 3 scenarios of this ticket passed.", card: { sub: "1 of 3 passed" } });
    expect(withChecklist(film, [pass("a")]).scenes.at(-1)!.text).toBe("That is the change. The scenario of this ticket passed.");
    expect(withChecklist(film, Array.from({ length: 5 }, (_, i) => pass(`s${i}`))).scenes.at(-1)!.text).toBe("That is the change. All 5 scenarios of this ticket passed.");
    expect(withChecklist(film, [{ text: "a", state: "fail" }]).scenes.at(-1)!.text).toBe("That is the change. The scenario of this ticket did not pass.");
  });

  it("gives a longer list more time, and says how many rows it leaves out of a very long one", () => {
    expect(checklistSeconds(2)).toBeGreaterThanOrEqual(4);
    expect(checklistSeconds(20)).toBeGreaterThan(checklistSeconds(8));
    const many = withChecklist(film, Array.from({ length: CHECKLIST_ROWS + 6 }, (_, i) => pass(`scenario ${i}`)));
    const card = many.scenes.at(-1)!.card!;
    expect(card.items).toHaveLength(CHECKLIST_ROWS);
    expect(card.more).toBe(6);
    expect(card.sub).toBe(`${CHECKLIST_ROWS + 6} of ${CHECKLIST_ROWS + 6} passed`);
    expect(checklistSeconds(CHECKLIST_ROWS + 6)).toBe(checklistSeconds(CHECKLIST_ROWS));
  });

  it("is taken off before a model corrects the film, and put back once", () => {
    const tl = withChecklist(film, [pass("a")]);
    const bare = withoutChecklist(tl);
    expect(bare.scenes.map((s) => s.id)).toEqual(["hook", "save10"]);
    expect(bare.meta.dur).toBe(36);
    expect(withChecklist(tl, [pass("a")])).toEqual(tl);
  });

  it("takes at most a quarter of the film's time, and one page however short the film is", () => {
    expect(checklistRows(240)).toBe(CHECKLIST_ROWS);
    expect(checklistRows(60)).toBe(2 * ROWS_PER_PAGE);
    expect(checklistRows(30)).toBe(ROWS_PER_PAGE);
    expect(checklistRows(5)).toBe(ROWS_PER_PAGE);
    const short = withChecklist(film, Array.from({ length: 20 }, (_, i) => pass(`s${i}`)), checklistRows(30));
    expect(short.scenes.at(-1)!.card).toMatchObject({ sub: "20 of 20 passed", more: 12 });
    expect(short.meta.dur - 36).toBeCloseTo(checklistSeconds(ROWS_PER_PAGE), 5);
  });

  it("still ends a film that has no scenario on record: the writer makes no end", () => {
    expect(withChecklist(film, []).scenes.at(-1)).toMatchObject({ text: "That is the change.", card: { heading: "That is the change", role: "end" } });
    expect(withChecklist(film, []).scenes.at(-1)!.card).not.toHaveProperty("items");
  });

  it("takes another id when a scene has its own", () => {
    const taken = { ...film, scenes: film.scenes.map((s) => (s.id === "save10" ? { ...s, id: "scenarios" } : s)) };
    expect(withChecklist(taken, [pass("a")]).scenes.map((s) => s.id)).toEqual(["hook", "scenarios", "scenarios-2"]);
  });
});
