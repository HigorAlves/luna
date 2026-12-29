// The last scene of a film: the scenarios of the ticket, each with a box. The machine writes it from the results that it recorded, over whatever end
// the script writer made: a model could name a scenario that nobody ran, or say that all passed. Pure.
import type { ChecklistItem, Timeline } from "./timeline.ts";

export type { ChecklistItem };

/** How many rows a page of the card holds, and how many the scene shows in all: the Evidence Pack has the full list. */
export const ROWS_PER_PAGE = 8;
export const CHECKLIST_ROWS = 3 * ROWS_PER_PAGE;

const SCENE_ID = "scenarios";
const ROW_S = 0.7;
const PAGE_MIN_S = 4;

/** How long the scene lasts for a list of `rows`: each page stays long enough to read. */
export function checklistSeconds(rows: number): number {
  let seconds = 0;
  for (let left = Math.min(rows, CHECKLIST_ROWS); left > 0; left -= ROWS_PER_PAGE) seconds += Math.max(PAGE_MIN_S, 1.5 + ROW_S * Math.min(left, ROWS_PER_PAGE));
  return Math.round(seconds * 10) / 10;
}

/** How many rows a film of `budgetS` seconds has the time for: the list takes a quarter of it at most, and never less than one page. */
export function checklistRows(budgetS: number): number {
  let rows = CHECKLIST_ROWS;
  while (rows > ROWS_PER_PAGE && checklistSeconds(rows) > budgetS / 4) rows -= ROWS_PER_PAGE;
  return rows;
}

function said(items: readonly ChecklistItem[]): string {
  const all = items.length;
  if (all === 0) return "That is the change.";
  const passed = items.filter((item) => item.state === "pass").length;
  if (all === 1) return `That is the change. The scenario of this ticket ${passed === 1 ? "passed" : "did not pass"}.`;
  if (passed === all) return `That is the change. ${all === 2 ? "Both" : `All ${all}`} scenarios of this ticket passed.`;
  return `That is the change. ${passed} of the ${all} scenarios of this ticket passed.`;
}

/** The film without its end: what a model is given to correct, and what the checklist is put after. */
export function withoutChecklist(tl: Timeline): Timeline {
  let scenes = tl.scenes;
  while (scenes.length > 1 && scenes.at(-1)!.card?.role === "end") scenes = scenes.slice(0, -1);
  return { ...tl, meta: { ...tl.meta, dur: scenes.at(-1)!.end }, scenes };
}

/** The film with the checklist as its end, `rows` of it at most; with no scenario on record the end only closes the film, since no writer makes one. */
export function withChecklist(tl: Timeline, items: readonly ChecklistItem[], rows: number = CHECKLIST_ROWS): Timeline {
  const film = withoutChecklist(tl);
  const taken = new Set(film.scenes.map((scene) => scene.id));
  let id = SCENE_ID;
  for (let n = 2; taken.has(id); n++) id = `${SCENE_ID}-${n}`;
  const start = film.meta.dur;
  const end = Math.round((start + Math.max(PAGE_MIN_S, checklistSeconds(Math.min(items.length, rows)))) * 1000) / 1000;
  const passed = items.filter((item) => item.state === "pass").length;
  const more = items.length - rows;
  const heading = items.length > 0 ? "What was tested" : "That is the change";
  const card = { heading, role: "end" as const, ...(items.length > 0 ? { sub: `${passed} of ${items.length} passed`, items: items.slice(0, rows) } : {}), ...(more > 0 ? { more } : {}) };
  return { ...film, meta: { ...film.meta, dur: end }, scenes: [...film.scenes, { id, title: heading, kind: "card", start, end, text: said(items), card }] };
}
