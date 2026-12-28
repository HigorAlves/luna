// The change sets (RFC 0018): what a session and a person agreed on about tickets, kept as one card until the person applies it or puts it away.
// Nothing here runs by itself. An apply first looks at every ticked row again and sends nothing when one is out of date; then it writes row by row,
// and keeps what became of each, so that a retry does only what is left.
import { randomUUID } from "node:crypto";

import { type ApplyChangesInput, type ChangeSet, type ChangeSetInput, type ChangeSetState, type ChangeSource, type ChangesQuery, OPEN_CHANGE_SETS_MAX, columnOf, isTerminal } from "@hardness/contracts";
import { type KeptChangeSet, type KeptRow, asTicked, boardDescription, changeHash, changeSetView, interrupted, isOnGitHub, nameOf, phasesOf, settledState, tickProblems } from "@hardness/domain/changes";
import { GITHUB_HOST } from "@hardness/domain/github";
import { canonicalJson, cardOf } from "@hardness/domain/shared";
import { StaleSeqError, TEXT_FIELDS, type TaskRow, TaskNotFoundError } from "@hardness/domain/tasks";
import { jiraRefused } from "@application/jira/jira-issues.ts";
import { refusedBeforeSending } from "@application/ops/send-once.ts";
import { Refusal, checkFresh, notFound } from "@application/tickets/refusal.ts";
import type { ChangeSetsOptions } from "./change-ports.ts";
import { Proposal, newIssueOf } from "./propose.ts";

type Of<K extends KeptRow["kind"]> = Extract<KeptRow, { kind: K }>;
type Run = { set: KeptChangeSet; approver: string | undefined };

const WAITING: readonly ChangeSetState[] = ["open", "applying", "partial"];
const LISTED = 100;
/** The parts of an edit that the board holds; Jira holds all but the criteria. */
const ON_BOARD: ReadonlySet<string> = new Set(["title", "description", "criteria"]);

export class ChangeSets {
  private readonly now: () => Date;

  constructor(private readonly on: ChangeSetsOptions) {
    this.now = on.now ?? (() => new Date());
  }

  /** Keeps what was agreed on as a card for the person, with what each row would do; writes nothing else. The same words sent again are the card that waits. */
  async propose(input: ChangeSetInput, from: ChangeSource): Promise<ChangeSet> {
    const read = await new Proposal(this.on, input, from).read();
    if ("problems" in read) throw new Refusal(400, "changes_invalid", read.problems.join("\n"), { problems: read.problems });
    const { title, why, replaces = null } = input;
    const set: KeptChangeSet = { id: randomUUID(), title, why, from, state: "open", hash: changeHash({ title, why, rows: read.rows }), createdAt: this.now().toISOString(), decidedAt: null, replaces, rows: read.rows, home: read.home };
    const waiting = await this.on.store.list({ session: from.id, states: ["open"], limit: OPEN_CHANGE_SETS_MAX });
    const same = waiting.find((other) => other.hash === set.hash && other.replaces === replaces && guards(other) === guards(set));
    if (same) return changeSetView(same);
    const added = await this.on.store.add(set, OPEN_CHANGE_SETS_MAX);
    if (added === "too_many") throw new Refusal(409, "changes_full", `${OPEN_CHANGE_SETS_MAX} proposals of this session wait already: replace one of them, or wait for an answer`);
    if (added === "not_waiting") throw new Refusal(409, "changes_closed", "the proposal to replace does not wait any more, or is another session's");
    if (replaces !== null) this.on.changed?.(replaces);
    this.on.changed?.(set.id);
    return changeSetView(set);
  }

  async get(id: string): Promise<ChangeSet | null> {
    const set = await this.on.store.get(id);
    return set && changeSetView(set);
  }

  async list({ session, state = "waiting" }: ChangesQuery = {}): Promise<ChangeSet[]> {
    return (await this.on.store.list({ ...(session !== undefined ? { session } : {}), ...(state === "waiting" ? { states: WAITING } : {}), limit: LISTED })).map(changeSetView);
  }

  /** A person's click: writes the ticked rows. The rest are not done, now or later. */
  async apply(id: string, input: ApplyChangesInput): Promise<ChangeSet> {
    const found = await this.required(id);
    if (found.hash !== input.hash) throw new Refusal(409, "changes_moved", "the card is not the one that was shown: read it again", { current: changeSetView(found) });
    // The click came twice: what it did is the answer.
    if (found.state === "applied") return changeSetView(found);
    if (found.state === "dismissed" || found.state === "replaced") throw closed(found);
    const stranger = input.rows.find((row) => !found.rows.some((r) => r.id === row));
    if (stranger !== undefined) throw new Refusal(400, "unknown_row", `the card has no row ${stranger}`);
    // Steps of their own: a check that ends in a refusal leaves no mark on the kept rows.
    const rows = asTicked(found.rows, new Set(input.rows)).map((row) => ({ ...row, done: [...row.done] }));
    const problems = tickProblems(rows);
    if (problems.length > 0) throw new Refusal(400, "changes_invalid", problems.join("\n"), { problems });
    if (found.state === "applying" || !(await this.on.store.take(id, found.state))) throw busy();

    const stale = await this.check(rows).catch(async (error: unknown) => {
      // Nothing was sent: the card waits as it did.
      await this.keep(found);
      throw error;
    });
    if (stale.size > 0) {
      const back = { ...found, rows: found.rows.map((row) => (stale.has(row.id) ? { ...row, message: stale.get(row.id)! } : row)) };
      await this.keep(back);
      throw new Refusal(409, "changes_stale", [...stale].map(([row, why]) => `row ${row}: ${why}`).join("\n"), { current: changeSetView(back) });
    }
    const set: KeptChangeSet = { ...found, state: "applying", decidedAt: this.now().toISOString(), rows };
    await this.keep(set);
    await this.run({ set, approver: input.approver });
    set.state = settledState(set.rows);
    await this.keep(set);
    return changeSetView(set);
  }

  /** A person puts the card away; what it did already stays done. */
  async dismiss(id: string): Promise<ChangeSet> {
    const found = await this.required(id);
    if (found.state === "dismissed") return changeSetView(found);
    if (found.state === "applied" || found.state === "replaced") throw closed(found);
    if (found.state === "applying" || !(await this.on.store.take(id, found.state))) throw busy();
    const rows = found.rows.map((row): KeptRow => (row.state === "applied" || row.state === "unknown" ? row : { ...row, state: "skipped" }));
    const set: KeptChangeSet = { ...found, rows, decidedAt: this.now().toISOString(), state: rows.some((row) => row.state !== "skipped") ? "applied" : "dismissed" };
    await this.keep(set);
    return changeSetView(set);
  }

  /** At the start: settles the sets that a stop cut off in the middle of an apply. */
  async recover(): Promise<void> {
    for (const set of await this.on.store.list({ states: ["applying"], limit: 1000 })) {
      // Taken, and stopped before its rows were ticked: nothing was sent.
      if (set.rows.some((row) => row.state === "open")) {
        await this.keep({ ...set, state: "open" });
        continue;
      }
      const rows = set.rows.map((row): KeptRow => {
        if (row.state !== "sending") return row;
        const state = interrupted(row);
        return { ...row, state, message: state === "unknown" ? `the machine stopped while it was sent, so it may have been made: look ${whereOf(row)}` : "the machine stopped before it was done" };
      });
      await this.keep({ ...set, rows, state: settledState(rows) });
    }
  }

  private async required(id: string): Promise<KeptChangeSet> {
    const set = await this.on.store.get(id);
    if (!set) throw notFound("proposal");
    return set;
  }

  private async keep(set: KeptChangeSet): Promise<void> {
    await this.on.store.save(set);
    this.on.changed?.(set.id);
  }

  /** Why each ticked row is out of date, by its id. A step that turns out to be made already is marked done. */
  private async check(rows: readonly KeptRow[]): Promise<Map<string, string>> {
    const out = new Map<string, string>();
    for (const row of rows) {
      const why = row.state === "held" ? await this.stale(row) : null;
      if (why !== null) out.set(row.id, why);
    }
    return out;
  }

  private async stale(row: KeptRow): Promise<string | null> {
    if (row.kind === "create") return null;
    if (isOnGitHub(row)) {
      const repo = row.kind === "pr_open" ? row.repo : row.pr.repo;
      const { login } = await this.on.github.viewer(repo);
      return login === row.as ? null : `${repo} is written to as ${login} now, not as ${row.as}`;
    }
    const { ticket, issue } = row.on;
    const name = nameOf(row.on);
    const { pipeline, jira } = this.on;
    let task: TaskRow | null = null;
    if (ticket) {
      try {
        task = await pipeline.get(ticket.id);
      } catch (error) {
        if (error instanceof TaskNotFoundError) return `${name} is not on the board any more`;
        throw error;
      }
    }
    switch (row.kind) {
      case "edit": {
        if (task && !row.done.includes("board")) {
          if (isTerminal(task.state)) return `${name} is over since`;
          const moved = textMoved(row, task, boardFields(row));
          if (moved !== null) return moved;
        }
        if (!issue || row.done.includes("jira") || !row.fields.some((f) => f.field !== "criteria")) return null;
        const text = await jira.text(issue.site, issue.key);
        if (text.version === row.guard.version) return null;
        // An edit whose answer never came, and that went through after all.
        const now: Record<string, unknown> = { title: text.summary, description: text.description, labels: text.labels, priority: text.priority };
        if (!row.fields.every(({ field, after }) => field === "criteria" || JSON.stringify(now[field]) === JSON.stringify(after))) return `the text of ${issue.key} changed in Jira since`;
        row.done.push("jira");
        return null;
      }
      case "move": {
        const { status } = await jira.about(issue!.key, issue!.site);
        if (status?.toLowerCase() === row.to.toLowerCase()) {
          row.done.push("jira");
          return null;
        }
        if (status !== row.from) return `${issue!.key} is at ${status} now, not at ${row.from}`;
        try {
          await jira.canMove(issue!.site, issue!.key, moveOf(row));
          return null;
        } catch (error) {
          if (jiraRefused(error)) return (error as Error).message;
          throw error;
        }
      }
      case "archive":
        return movedOn(row, task!);
      case "comment":
        return null;
      case "hand_off": {
        const { state, session, handoff } = task!;
        if (state === "in_session") return session?.sessionId === row.guard.session ? textMoved(row, task!, TEXT_FIELDS) : `another session holds ${name} now`;
        if (!handoff) return `no session holds ${name} any more`;
        // It went through after all, and its answer never came.
        row.done.push("board");
        return null;
      }
      default: {
        const open = (await pipeline.approvals(task!.id)).find((a) => a.decision === null);
        return open?.id === row.guard.gate ? null : `the gate of ${name} was answered since`;
      }
    }
  }

  private async run(run: Run): Promise<void> {
    const { set } = run;
    const ran = new Set<KeptRow>();
    for (const phase of phasesOf(set.rows)) {
      const mine = phase.filter((row) => row.state === "held");
      for (const row of mine) {
        ran.add(row);
        const waits = row.kind === "create" ? set.rows.find((other) => other.kind === "create" && row.after.includes(other.ref) && ran.has(other) && other.state !== "applied") : undefined;
        if (waits) row.message = `it waits for ${(waits as Of<"create">).title}, which was not made`;
        else await this.runRow(row, run);
      }
      // What comes later stands on this: a ticket is not ended for new ones that were not made.
      if (mine.some((row) => row.state !== "applied")) return;
    }
  }

  private async runRow(row: KeptRow, run: Run): Promise<void> {
    row.state = "sending";
    // Kept before the write: a stop in the middle of it must leave a trace.
    await this.keep(run.set);
    try {
      row.message = (await this.write(row, run)) ?? null;
      row.state = "applied";
    } catch (error) {
      const why = error instanceof Error ? error.message : String(error);
      row.state = jiraRefused(error) || refusedBeforeSending(error) ? "failed" : interrupted(row);
      row.message = row.state === "unknown" ? `${why}: look ${whereOf(row)} before you do it again` : why;
    }
    await this.keep(run.set);
  }

  /** Does the steps of a row that are not done; answers what to know of how it went. */
  private async write(row: KeptRow, run: Run): Promise<string | void> {
    switch (row.kind) {
      case "edit":
        return this.edit(row, run);
      case "create":
        return this.create(row, run);
      case "comment":
        return this.comment(row, run);
      case "move":
        return this.move(row);
      case "archive":
        return this.archive(row, run);
      case "hand_off":
        return this.handOff(row);
      case "pr_open":
        return this.pullOpen(row);
      case "pr_comment":
        await this.on.github.comment(row.pr.repo, row.pr.number, row.body);
        return;
      case "pr_reply":
        await this.on.github.reply(row.pr.repo, row.pr.number, row.thread.id, row.body);
        return;
      default:
        return this.decide(row, run);
    }
  }

  private async edit(row: Of<"edit">, { set }: Run): Promise<void> {
    const { ticket, issue } = row.on;
    const after = Object.fromEntries(row.fields.map((f) => [f.field, f.after])) as { title?: string; description?: string; criteria?: string[]; labels?: string[]; priority?: string };
    const { title, description, criteria, labels, priority } = after;
    if (issue && !row.done.includes("jira") && row.fields.some((f) => f.field !== "criteria")) {
      await this.on.jira.edit(issue.site, issue.key, {
        version: row.guard.version!,
        ...(title !== undefined ? { summary: title } : {}),
        ...(description !== undefined ? { description } : {}),
        ...(labels !== undefined ? { labels } : {}),
        ...(priority !== undefined ? { priority } : {}),
      });
      await this.did(row, "jira", set);
    }
    const fields = boardFields(row);
    if (!ticket || fields.length === 0) return;
    const task = await this.on.pipeline.get(ticket.id);
    const seen = task.editedBySession ?? {};
    const was = issue ? ((row.fields.find((f) => f.field === "description")?.before as string | undefined) ?? null) : null;
    await this.on.pipeline.update(
      ticket.id,
      { ...(title !== undefined ? { title } : {}), ...(description !== undefined ? { description: boardDescription(task.description, was, description) } : {}), ...(criteria !== undefined ? { criteria } : {}) },
      row.guard.seq ?? null,
    );
    // A session wrote the words and a person agreed to them: they are the person's.
    if (fields.some((field) => field in seen)) await this.on.pipeline.notePersonEdit(ticket.id, fields, seen);
  }

  private async create(row: Of<"create">, { set }: Run): Promise<string | void> {
    const { home } = set;
    const notes: string[] = [];
    // The drafts of the tickets it waits for; one that the person did not tick is not waited for.
    const dependsOn = set.rows.flatMap((other) => (other.kind === "create" && row.after.includes(other.ref) && other.made?.ticket ? [other.made.ticket] : []));
    if (!row.issue) {
      const { task } = await this.on.pipeline.createTaskOnce(
        {
          title: row.title,
          description: row.description,
          criteria: row.criteria,
          ...(home.repo ? { repo: home.repo } : {}),
          ...(home.repoPath ? { repoPath: home.repoPath } : {}),
          ...(home.project ? { projectId: home.project } : {}),
          ...(dependsOn.length > 0 ? { stack: { dependsOn } } : {}),
          source: { kind: "luna", by: "person", ...(home.untrusted ? { untrustedOrigin: true } : {}) },
        },
        `changes:${set.id}:${row.id}`,
      );
      row.made = { key: null, url: null, ticket: task.id };
      return;
    }
    const { site } = row.issue;
    if (!row.done.includes("jira")) {
      const { key, url } = await this.on.jira.create(newIssueOf(row, row.issue));
      row.made = { key, url, ticket: null };
      await this.did(row, "jira", set);
    }
    const key = row.made!.key!;
    if (row.linkTo !== null && !row.done.includes("link")) {
      if ((await this.on.jira.linkSplit(site, row.linkTo, key)) === null) notes.push(`${site} has no kind of link that says "split" or "relates", so ${key} is not linked to ${row.linkTo}`);
      await this.did(row, "link", set);
    }
    const [imported] = await this.on.jira.import(
      { issues: [{ site, key }], start: false, ...(home.project ? { projectId: home.project } : {}) },
      { ...(home.repo || home.repoPath ? { home: { repo: home.repo, repoPath: home.repoPath } } : {}), dependsOn, untrustedOrigin: home.untrusted },
    );
    if (imported?.ok) row.made = { ...row.made!, ticket: imported.taskId };
    // The issue is made, and no retry brings a held one to the board: the row is over, and says so.
    else if (imported?.error === "held_safety") notes.push(imported.message);
    else throw new Error(`${key} is in Jira, and not on the board: ${imported?.message ?? "it could not be read"}`);
    return notes.join("; ") || undefined;
  }

  private async comment(row: Of<"comment">, { set }: Run): Promise<void> {
    const made = row.listNew ? set.rows.flatMap((other) => (other.kind === "create" && other.state === "applied" ? [other.made?.key ? `- [${other.made.key}](${other.made.url}) ${other.title}` : `- ${other.title}`] : [])) : [];
    const body = made.length > 0 ? `${row.body}\n\n${made.join("\n")}` : row.body;
    const { ticket, issue } = row.on;
    if (issue) await this.on.jira.comment(issue.site, issue.key, body);
    else await this.on.comment(ticket!.id, body, `changes:${set.id}:${row.id}`);
  }

  private async move(row: Of<"move">): Promise<void> {
    if (!row.done.includes("jira")) await this.on.jira.transition(row.on.issue!.site, row.on.issue!.key, moveOf(row));
  }

  private async archive(row: Of<"archive">, { set }: Run): Promise<void> {
    const task = await this.on.pipeline.get(row.on.ticket!.id);
    const moved = movedOn(row, task);
    if (moved !== null) throw new Refusal(409, "changes_stale", moved);
    const splitInto = row.reason === "split" ? set.rows.flatMap((other) => (other.kind === "create" && other.made?.ticket ? [other.made.ticket] : [])) : [];
    await this.on.pipeline.archive(task.id, row.reason === "split" ? "split" : "cancelled", { onlyFrom: new Set([task.state]), quiet: true, ...(splitInto.length > 0 ? { splitInto } : {}) });
  }

  private async handOff({ on, guard, done, branch, note }: Of<"hand_off">): Promise<string | void> {
    const { id } = on.ticket!;
    const task = done.includes("board")
      ? await this.on.pipeline.get(id)
      : await this.on.sessions.handoff(id, { sessionId: guard.session!, ...(branch === null ? {} : { branch }), ...(note === null ? {} : { note }) }, guard.seq ?? null);
    if (task.state === "draft" && !task.handoff?.pending) return cardOf(task).startWhenReady ? "it is a draft on the board, and starts once the tickets it waits for are done" : "it is a draft on the board, and did not start: start it there";
  }

  private async pullOpen(row: Of<"pr_open">): Promise<string | void> {
    const { github } = this.on;
    const { repo, branch, base, title, body } = row;
    // A first try whose answer was lost may have opened it.
    const open = await github.lookup(repo, branch);
    const { number, url } = open ?? (await github.openBranch({ repo: `${GITHUB_HOST}/${repo}`, branch, base, title, body, draft: false }));
    row.made = { key: `${repo}#${number}`, url, ticket: null };
    if (open) return `${repo}#${number} was open already for ${branch}`;
  }

  private async decide(row: Of<"answer" | "send_back" | "approve_plan">, { approver }: Run): Promise<string | void> {
    const { pipeline } = this.on;
    const { id } = row.on.ticket!;
    const gate = row.guard.gate!;
    if (row.kind === "answer") {
      await pipeline.answer(id, Object.fromEntries(row.answers.map((a) => [a.question, a.answer])), { gate });
      return;
    }
    if (row.kind === "send_back") {
      await pipeline.decide(id, "changes_requested", row.note, undefined, { gate });
      return;
    }
    await pipeline.decide(id, "approved", undefined, undefined, { gate, ...(approver !== undefined ? { approver } : {}) });
    if ((await pipeline.approvals(id)).some((a) => a.id === gate && a.decision === null)) return "your approval is kept: the plan needs another person's too";
  }

  private async did(row: KeptRow, step: KeptRow["done"][number], set: KeptChangeSet): Promise<void> {
    row.done.push(step);
    await this.keep(set);
  }
}

const closed = (set: KeptChangeSet): Refusal => new Refusal(409, "changes_closed", `the proposal was ${set.state} already`, { current: changeSetView(set) });
/** What the rows were written against: the same words about a ticket that moved on are another card. */
const guards = (set: KeptChangeSet): string => canonicalJson(set.rows.map((row) => row.guard));
const busy = (): Refusal => new Refusal(409, "changes_busy", "the proposal is being applied");
const boardFields = (row: Of<"edit">): string[] => (row.on.ticket ? row.fields.flatMap((f) => (ON_BOARD.has(f.field) ? [f.field] : [])) : []);
/** Where a person looks for a write that may have been made. */
const whereOf = (row: KeptRow): string => (isOnGitHub(row) ? "on GitHub" : "in Jira");
const moveOf = ({ to, fields }: Of<"move">) => ({ to, ...(Object.keys(fields).length > 0 ? { fields } : {}) });

/** Which of `fields` of a ticket's text changed since the row was written; null when none did. */
function textMoved(row: Of<"edit" | "hand_off">, task: TaskRow, fields: readonly string[]): string | null {
  try {
    checkFresh(task.fieldSeq, fields, row.guard.seq);
    return null;
  } catch (error) {
    if (error instanceof StaleSeqError) return `the ${error.field} of ${nameOf(row.on)} changed on the board since`;
    throw error;
  }
}

/** Why a ticket is not where it was when its archive was agreed on; null when it is. */
function movedOn(row: Of<"archive">, task: TaskRow): string | null {
  const name = nameOf(row.on);
  if (isTerminal(task.state)) return `${name} is over already`;
  const column = columnOf(task.state, task.resumeTo, task.session);
  return column === row.guard.column ? null : `${name} is at ${column} now, not at ${row.guard.column}`;
}
