import { z } from "zod";

import { ArchiveReason } from "../stage/stage.ts";
import { Day } from "./planner.ts";

const Instant = z.iso.datetime({ offset: true });

/** One ticket on a planner day: what happened to it inside the day's window. */
export const DayTicket = z.object({
  taskId: z.uuid(),
  title: z.string(),
  /** It turned closed (shipped) or archived (with its reason) inside the window. Null: it did not end that day. */
  ended: z.object({ state: z.enum(["closed", "archived"]), at: Instant, archiveReason: ArchiveReason.nullable() }).nullable(),
  /** It was made inside the window. */
  created: z.boolean(),
  /** The focus log's seconds whose `day` is this day. */
  focusSeconds: z.number().int().min(0),
  /** Its stage runs' wall time inside the window, and the cost of the stage runs that started inside it. */
  agentMs: z.number().int().min(0),
  agentUsd: z.number().min(0),
  /** Rollover put it on this day, from that day. */
  rolledIn: z.object({ from: Day, at: Instant }).nullable(),
  /** Rollover took it off this day, onto that day. */
  rolledOut: z.object({ onto: Day, at: Instant }).nullable(),
});
export type DayTicket = z.infer<typeof DayTicket>;

/** GET /planner/days/{day}: what happened on a planner day, in the planner's time zone. */
export const DaySummary = z.object({
  day: Day,
  timeZone: z.string(),
  /** The day's window: its first instant, and the next day's first instant. */
  from: Instant,
  to: Instant,
  /** The `day` entity's stamps. */
  plannedAt: Instant.nullable(),
  shutDownAt: Instant.nullable(),
  /** Ended ones first, by `ended.at`; then the rest by title. */
  tickets: z.array(DayTicket),
  /** Sums over `tickets`. */
  totals: z.object({
    closed: z.number().int(), archived: z.number().int(),
    focusSeconds: z.number().int(), agentMs: z.number().int(), agentUsd: z.number(),
  }),
});
export type DaySummary = z.infer<typeof DaySummary>;

/** GET /planner/focus: the focus log, for one ticket, one day or a range of days. `day` or `from`/`to`, not both; `to` is inclusive. */
export const FocusQuery = z.object({ taskId: z.uuid().optional(), day: Day.optional(), from: Day.optional(), to: Day.optional() });
export type FocusQuery = z.infer<typeof FocusQuery>;
