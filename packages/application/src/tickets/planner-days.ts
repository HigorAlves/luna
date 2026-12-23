// What happened on a planner day, and the focus log by day (RFC 0015). Reads only; the planner's own writes stay in planner.ts.
import { Day, type ArchiveReason, type PlannerItem, type PlannerSettings } from "@hardness/contracts";
import { type DaySummary, FocusQuery } from "@hardness/contracts/planner";
import { daysBetween, dayWindow, summarizeDay } from "@hardness/domain/tickets";

import { type PlannerRow, type PlannerStore, toItem } from "./planner-store.ts";
import { Refusal } from "./refusal.ts";

/** What a planner day reads, beside the planner's own entities. Implemented by `PgPlannerDayStore`. */
export interface PlannerDayStore {
  /** Tickets that turned closed or archived in [from, to), by their `state_since`. */
  ended(from: Date, to: Date): Promise<Array<{ id: string; state: "closed" | "archived"; archiveReason: ArchiveReason | null; at: Date }>>;
  /** Tickets made in [from, to). */
  created(from: Date, to: Date): Promise<Array<{ id: string; at: Date }>>;
  /** Stage runs that overlap [from, to): started before `to`, and not ended before `from`. */
  runs(from: Date, to: Date): Promise<Array<{ taskId: string; startedAt: Date; endedAt: Date | null; costUsd: number | null }>>;
  /** Live focus entries, oldest first. `fromDay`/`toDay` bound `value.day` (inclusive); `taskId` matches `value.taskId`.
   *  `seq` is the stream's seq, as `PgPlannerStore.list` returns it. */
  focus(query: { fromDay?: string; toDay?: string; taskId?: string }): Promise<{ rows: PlannerRow[]; seq: number }>;
  /** Roll log rows whose `from` or `onto` is in [fromDay, toDay]. */
  rolls(fromDay: string, toDay: string): Promise<Array<{ taskId: string; from: string; onto: string; at: Date }>>;
  /** Live tickets' titles by id. A deleted ticket is left out. */
  titles(ids: readonly string[]): Promise<Map<string, string>>;
}

const bad = (message: string): Refusal => new Refusal(400, "invalid_request", message);
const MAX_RANGE_DAYS = 366;

/** A planner day: its summary, and the focus log by day. */
export class PlannerDays {
  constructor(
    private readonly store: PlannerDayStore,
    private readonly planner: Pick<PlannerStore, "get">,
    private readonly settings: () => Promise<PlannerSettings>,
    private readonly now: () => Date = () => new Date(),
  ) {}

  async day(day: string): Promise<DaySummary> {
    if (!Day.safeParse(day).success) throw bad("a day is yyyy-MM-dd");
    const { timeZone } = await this.settings();
    const window = dayWindow(timeZone, day);
    const [ended, created, runs, focus, rolls, stamps] = await Promise.all([
      this.store.ended(window.from, window.to),
      this.store.created(window.from, window.to),
      this.store.runs(window.from, window.to),
      this.store.focus({ fromDay: day, toDay: day }),
      this.store.rolls(day, day),
      this.planner.get("day", day),
    ]);
    const focused = focus.rows.map((row) => ({ taskId: typeof row.value.taskId === "string" ? row.value.taskId : null, seconds: Number(row.value.seconds) }));
    const ids = new Set<string>([...ended.map((t) => t.id), ...created.map((t) => t.id), ...runs.map((r) => r.taskId), ...rolls.map((r) => r.taskId)]);
    for (const { taskId } of focused) if (taskId !== null) ids.add(taskId);
    return summarizeDay({
      day,
      timeZone,
      window,
      now: this.now(),
      stamps: stamps ? { plannedAt: (stamps.value.plannedAt as string | null | undefined) ?? null, shutDownAt: (stamps.value.shutDownAt as string | null | undefined) ?? null } : null,
      ended,
      created,
      runs,
      focus: focused,
      rolls,
      titles: await this.store.titles([...ids]),
    });
  }

  async focus(query: FocusQuery): Promise<{ items: PlannerItem[]; seq: number }> {
    const { taskId, day, from, to } = FocusQuery.parse(query);
    if (day !== undefined && (from !== undefined || to !== undefined)) throw bad("give a day, or from and to, not both");
    if (from !== undefined && to !== undefined) {
      if (to < from) throw bad("`to` is before `from`");
      if (daysBetween(from, to) + 1 > MAX_RANGE_DAYS) throw bad(`a range is at most ${MAX_RANGE_DAYS} days`);
    }
    const { rows, seq } = await this.store.focus({ fromDay: day ?? from, toDay: day ?? to, taskId });
    return { items: rows.map(toItem), seq };
  }
}
