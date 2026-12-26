// An in-memory planner store for the tests of what stands on it. Postgres is tested on its own (planner-store.test.ts).
import { NO_PLAN, type StreamEntity } from "@hardness/contracts";

import type { PlannerDayStore, PlannerRow, PlannerStore, PlannerTicket } from "@hardness/application/tickets";
import { checkFresh, idTaken, notFound } from "@hardness/application/tickets";

export class FakePlannerStore implements PlannerStore {
  readonly rows = new Map<string, PlannerRow>();
  readonly gone = new Set<string>();
  tickets: PlannerTicket[] = [];
  readonly taken = new Set<string>();
  readonly answers = new Map<string, Record<string, unknown>>();
  seq = 0;

  put(entity: StreamEntity, id: string, value: Record<string, unknown>, taskId: string | null = null): PlannerRow {
    const row: PlannerRow = { entity, id, value, taskId, seq: ++this.seq, fieldSeq: {}, createdAt: new Date() };
    this.rows.set(`${entity}/${id}`, row);
    return row;
  }
  ticket(over: Partial<PlannerTicket> & { id: string }): PlannerTicket {
    const ticket: PlannerTicket = { ...NO_PLAN, state: "draft", ended: false, ...over };
    this.tickets.push(ticket);
    return ticket;
  }
  list: PlannerStore["list"] = async (entity, taskId) => ({ rows: [...this.rows.values()].filter((r) => r.entity === entity && (taskId === undefined || r.taskId === taskId)), seq: this.seq });
  get: PlannerStore["get"] = async (entity, id) => this.rows.get(`${entity}/${id}`) ?? null;
  private async once(entity: StreamEntity, id: string, value: Record<string, unknown>, taskId: string | null, once: Parameters<PlannerStore["create"]>[3]) {
    const kept = this.answers.get(`${once.route} ${once.key}`);
    if (kept) return { row: null, replay: kept };
    if (this.rows.has(`${entity}/${id}`) || this.gone.has(`${entity}/${id}`)) throw idTaken(id);
    const row = this.put(entity, id, value, taskId);
    this.answers.set(`${once.route} ${once.key}`, once.answer(row));
    return { row, replay: null };
  }
  create: PlannerStore["create"] = (entity, id, value, once) => this.once(entity, id, value, null, once);
  patch: PlannerStore["patch"] = async (entity, id, change, ifMatch) => {
    const row = this.rows.get(`${entity}/${id}`);
    if (!row) throw notFound(id);
    checkFresh(row.fieldSeq, Object.keys(change), ifMatch);
    row.seq = ++this.seq;
    Object.assign(row.value, change);
    for (const field of Object.keys(change)) row.fieldSeq[field] = row.seq;
    return row;
  };
  remove: PlannerStore["remove"] = async (entity, id) => {
    const row = this.rows.get(`${entity}/${id}`);
    if (!row) throw notFound(id);
    this.rows.delete(`${entity}/${id}`);
    this.gone.add(`${entity}/${id}`);
    return { row, seq: ++this.seq, tasks: [], rows: [] };
  };
  addComment: PlannerStore["addComment"] = (taskId, id, input, once) => this.once("comment", id, { ...input }, taskId, once);
  addSubtask: PlannerStore["addSubtask"] = (taskId, id, input, once) => this.once("subtask", id, { text: input.text, done: false, order: input.order ?? 1 }, taskId, once);
  addSubtasks: PlannerStore["addSubtasks"] = async (taskId, inputs) => inputs.map(({ id, text }, i) => this.put("subtask", id, { text, done: false, order: i + 1 }, taskId));
  addFocus: PlannerStore["addFocus"] = (id, value, once) => this.once("focus", id, { ...value }, null, once);
  setPlan: PlannerStore["setPlan"] = async () => {};
  planned: PlannerStore["planned"] = async () => this.tickets.filter((t) => t.day !== null);
  roll: PlannerStore["roll"] = async (moves) => {
    for (const { id, ...move } of moves) Object.assign(this.tickets.find((t) => t.id === id)!, move);
    return moves.map((m) => m.id);
  };
  takenIds: PlannerStore["takenIds"] = async (ids) => new Set(ids.filter((id) => this.taken.has(id)));
  prune: PlannerStore["prune"] = async () => 0;
}

/** An in-memory `PlannerDayStore`: the tests fill its lists, and its reads keep to the window as the SQL does. */
export class FakePlannerDayStore implements PlannerDayStore {
  endedTickets: Awaited<ReturnType<PlannerDayStore["ended"]>> = [];
  createdTickets: Awaited<ReturnType<PlannerDayStore["created"]>> = [];
  stageRuns: Awaited<ReturnType<PlannerDayStore["runs"]>> = [];
  focusRows: PlannerRow[] = [];
  rollLog: Awaited<ReturnType<PlannerDayStore["rolls"]>> = [];
  live = new Map<string, string>();
  seq = 0;
  /** Each window and query a read was given, in order. */
  readonly asked: unknown[] = [];

  ended: PlannerDayStore["ended"] = async (from, to) => {
    this.asked.push({ ended: [from, to] });
    return this.endedTickets.filter((t) => t.at >= from && t.at < to);
  };
  created: PlannerDayStore["created"] = async (from, to) => this.createdTickets.filter((t) => t.at >= from && t.at < to);
  runs: PlannerDayStore["runs"] = async (from, to) => this.stageRuns.filter((r) => r.startedAt < to && (r.endedAt === null || r.endedAt >= from));
  focus: PlannerDayStore["focus"] = async ({ fromDay, toDay, taskId }) => {
    this.asked.push({ focus: { fromDay, toDay, taskId } });
    const rows = this.focusRows.filter((r) => {
      const day = r.value.day as string;
      return (fromDay === undefined || day >= fromDay) && (toDay === undefined || day <= toDay) && (taskId === undefined || r.value.taskId === taskId);
    });
    return { rows, seq: this.seq };
  };
  rolls: PlannerDayStore["rolls"] = async (fromDay, toDay) => this.rollLog.filter((r) => (r.from >= fromDay && r.from <= toDay) || (r.onto >= fromDay && r.onto <= toDay));
  titles: PlannerDayStore["titles"] = async (ids) => new Map(ids.filter((id) => this.live.has(id)).map((id) => [id, this.live.get(id)!]));

  focusEntry(id: string, value: { taskId: string | null; day: string; seconds: number; at?: string; startedAt?: string | null }): PlannerRow {
    const row: PlannerRow = { entity: "focus", id, value: { at: "2026-12-02T12:00:00Z", startedAt: null, ...value }, taskId: null, seq: ++this.seq, fieldSeq: {}, createdAt: new Date() };
    this.focusRows.push(row);
    return row;
  }
}
