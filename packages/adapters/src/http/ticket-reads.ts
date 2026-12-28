// A ticket as the API answers it, put together from the rows of the pipeline. The routes read it here, and so do the tools of the machine's MCP server (RFC 0018).
import type { DataSource } from "typeorm";

import type { LivePr } from "@hardness/application/github";
import { localPr } from "@hardness/application/github";
import type { Pipeline } from "@hardness/application/pipeline";
import { toComment } from "@hardness/application/tickets";
import type { Comment, ShipView, Task, TaskDetail, TaskDiff, TaskPrView, TaskSla, TaskTimeline } from "@hardness/contracts";
import { type TaskRow, criteriaStatusOf, decodeCursor, encodeCursor, enginesViewOf, journeyOf, pageOf, planViewOf, questionsViewOf, testsViewOf } from "@hardness/domain/tasks";
import { NoWorktreeError } from "@adapters/git/diff.ts";
import { PgPlannerStore } from "@adapters/persistence/tickets/planner-store.ts";
import { toApproval, toArtifact, toEvent, toStageRun, toTask } from "./serialize.ts";
import type { AppDeps } from "./app.ts";

/** Activity entries returned with one task. */
const RECENT_EVENTS = 50;

export interface TicketReadDeps extends Pick<AppDeps, "sla" | "slaAll" | "shipView" | "taskDiff" | "policies"> {
  db: DataSource;
  pipeline: Pick<Pipeline, "list" | "usageByTask" | "glances" | "glance" | "budgetOf" | "get" | "stageRuns" | "approvals" | "events" | "artifacts" | "taskUsage" | "reports" | "buildProgress" | "queuePosition">;
  serialize(row: TaskRow, usage?: { spentUsd: number; workedMs: number } | null): Promise<Task>;
  livePr: LivePr;
  clock(): Date;
}

export interface TimelinePage {
  view: "stages" | "everything";
  /** A cursor that `decodeCursor` read. */
  before: ReturnType<typeof decodeCursor>;
  limit: number;
}

export function ticketReads(deps: TicketReadDeps) {
  const { pipeline, db, sla, slaAll, shipView, serialize } = deps;
  const comments = async (id: string): Promise<Comment[]> => (await new PgPlannerStore(db).list("comment", id)).rows.map(toComment);
  const shipOf = async (id: string): Promise<ShipView | null> => (await shipView?.(id).catch(() => null)) ?? null;
  return {
    comments,

    /** Every ticket, with when it entered its state. */
    async list(): Promise<Array<{ task: Task; since: Date | null }>> {
      const [rows, usage] = await Promise.all([pipeline.list(), pipeline.usageByTask()]);
      const glances = await pipeline.glances(rows.map((row) => row.id));
      const clocks: Map<string, TaskSla | null> = slaAll ? await slaAll(rows) : new Map(await Promise.all(rows.map(async (row) => [row.id, sla ? await sla(row) : null] as const)));
      return rows.map((row) => ({ task: toTask(row, usage.get(row.id) ?? null, clocks.get(row.id) ?? null, glances.get(row.id) ?? null, pipeline.budgetOf(row)), since: row.stateSince }));
    },

    async detail(id: string): Promise<TaskDetail> {
      const [task, stageRuns, approvals, events, artifacts, usage, reports, buildProgress] = await Promise.all([
        pipeline.get(id),
        pipeline.stageRuns(id),
        pipeline.approvals(id),
        pipeline.events(id),
        pipeline.artifacts(id),
        pipeline.taskUsage(id),
        pipeline.reports(id),
        pipeline.buildProgress(id),
      ]);
      const ship = await shipOf(id);
      const tests = testsViewOf(approvals, stageRuns, reports);
      const defaults = (await deps.policies?.for(task.repoPath).catch(() => null))?.engines ?? {};
      return {
        task: await serialize(task, usage),
        stageRuns: stageRuns.map(toStageRun),
        approvals: approvals.map(toApproval),
        events: events.slice(-RECENT_EVENTS).map(toEvent),
        artifacts: artifacts.map(toArtifact),
        reports,
        buildProgress,
        ship,
        pr: localPr({ task, events, ship }),
        plan: planViewOf(approvals, await comments(id)),
        tests,
        criteriaStatus: criteriaStatusOf(task, approvals, tests),
        questions: questionsViewOf(approvals, task.record ?? null),
        engines: enginesViewOf(stageRuns, task.stages ?? {}, defaults),
      };
    },

    /** The live facts of the task's pull request: a light read, kept, within a few seconds. */
    async pr(id: string): Promise<TaskPrView> {
      const [task, events] = await Promise.all([pipeline.get(id), pipeline.events(id)]);
      return deps.livePr.read({ task, events, ship: await shipOf(id) });
    },

    /** Every event, gate, run and comment of the task, as the journey the task page draws. */
    async timeline(id: string, { view, before, limit }: TimelinePage): Promise<TaskTimeline> {
      const [task, events, approvals, runs, said, glance, queuePosition] = await Promise.all([pipeline.get(id), pipeline.events(id), pipeline.approvals(id), pipeline.stageRuns(id), comments(id), pipeline.glance(id), pipeline.queuePosition(id)]);
      const stageClock = (await sla?.(task))?.stage;
      const journey = journeyOf({ task, events, approvals, runs, comments: said, now: deps.clock(), plan: { estimateMinutes: glance.plan.estimateMinutes, labels: glance.refs.labelRefs.map((l) => l.name) }, limitMs: stageClock ? stageClock.targetSecs * 1000 : null, queuePosition });
      const { stages, nextCursor } = pageOf(journey, { view, before, limit });
      return { since: journey.since, totals: journey.totals, stages, next: journey.next, movesBack: journey.movesBack, nextCursor: nextCursor ? encodeCursor(nextCursor) : null };
    },

    /** What its branch changes; with `file`, that file's patch too. */
    async diff(id: string, file?: string): Promise<TaskDiff> {
      const task = await pipeline.get(id);
      if (!task.worktreePath || !deps.taskDiff) throw new NoWorktreeError(null);
      return deps.taskDiff(task.worktreePath, task.repoPath, file);
    },
  };
}
