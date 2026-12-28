// The rules of a change set (RFC 0018): what names it, which rows cannot go together, and the order they run in. Pure.
import { createHash } from "node:crypto";

import type { ChangeRef, ChangeRow, ChangeSet, ChangeSetState } from "@hardness/contracts";

import { canonicalJson } from "@domain/shared/canonical-json.ts";

/** What a row was written against; each part is checked again before anything is sent. */
export interface ChangeGuard {
  /** The ticket's `seq`. */
  seq?: number;
  /** The version of the issue's text (`textVersion`). */
  version?: string;
  /** The gate it answers. */
  gate?: string;
  /** The ticket's column: an archive agreed on while the ticket waited is not one of a ticket that is being built. */
  column?: string;
  /** The session that holds the ticket it hands over. */
  session?: string;
}

/** The steps of a row that went through, so that a retry does only the others. */
export type ChangeStep = "jira" | "link" | "board";

/** A row as it is kept. */
export type KeptRow = ChangeRow & { guard: ChangeGuard; done: ChangeStep[] };
export type KeptChangeSet = Omit<ChangeSet, "rows"> & { rows: KeptRow[]; /** Where its new tickets go on the board. */ home: { repo: string | null; repoPath: string | null; project: string | null; untrusted: boolean } };

/** A set as a client reads it. */
export function changeSetView({ home: _home, rows, ...set }: KeptChangeSet): ChangeSet {
  return { ...set, rows: rows.map(({ guard: _guard, done: _done, ...row }) => row as ChangeRow) };
}

/** Names what the card says. What became of a row is no part of it: a retry is of the same card. */
export function changeHash(set: { title: string; why: string; rows: readonly KeptRow[] }): string {
  const said = set.rows.map(({ state: _state, message: _message, made: _made, done: _done, guard: _guard, ...row }) => row);
  return createHash("sha256").update(canonicalJson([set.title, set.why, said])).digest("hex").slice(0, 32);
}

const PHASES: ReadonlyArray<ReadonlyArray<KeptRow["kind"]>> = [["edit"], ["create"], ["pr_open"], ["comment", "pr_comment", "pr_reply"], ["move"], ["archive"], ["answer", "send_back", "approve_plan"], ["hand_off"]];
type Create = Extract<KeptRow, { kind: "create" }>;
type OnGitHub = Extract<KeptRow, { kind: "pr_open" | "pr_comment" | "pr_reply" }>;
/** A row that writes on GitHub, and is about no ticket. */
export const isOnGitHub = <R extends { kind: KeptRow["kind"] }>(row: R): row is Extract<R, { kind: OnGitHub["kind"] }> => row.kind === "pr_open" || row.kind === "pr_comment" || row.kind === "pr_reply";
const isCreate = (row: KeptRow): row is Create => row.kind === "create";

/** The new tickets, each after the ones it waits for; the ones that wait for each other are left out. */
function inOrder(rows: readonly Create[]): Create[] {
  const out: Create[] = [];
  const names = new Set(rows.map((row) => row.ref));
  for (let left = [...rows]; left.length > 0; ) {
    const placed = new Set(out.map((row) => row.ref));
    const ready = left.filter((row) => row.after.every((ref) => placed.has(ref) || !names.has(ref)));
    if (ready.length === 0) break;
    out.push(...ready);
    left = left.filter((row) => !ready.includes(row));
  }
  return out;
}

/** The rows in the order they run, by phase. A phase starts only when the one before it went through whole: the ticket a set ends is ended last. */
export function phasesOf(rows: readonly KeptRow[]): KeptRow[][] {
  return PHASES.map((kinds) => {
    const phase = rows.filter((row) => kinds.includes(row.kind));
    return phase.every(isCreate) ? inOrder(phase) : phase;
  }).filter((phase) => phase.length > 0);
}

/** The ticket's description once its issue's is `after`. A ticket made from an issue holds the issue's own fields after the description (`was`), and an edit
 *  of the description takes none of them away. */
export const boardDescription = (board: string, was: string | null, after: string): string => (was && board.startsWith(was) ? after + board.slice(was.length) : after);

/** What a sentence calls it. */
export const nameOf = ({ ticket, issue }: ChangeRef): string => ticket?.label ?? issue?.key ?? "the ticket";
/** The same for any row: the ticket, the new one, the branch or the pull request. */
export function rowName(row: ChangeRow): string {
  switch (row.kind) {
    case "create":
      return row.ref;
    case "pr_open":
      return `${row.branch} of ${row.repo}`;
    case "pr_comment":
    case "pr_reply":
      return `${row.pr.repo}#${row.pr.number}`;
    default:
      return nameOf(row.on);
  }
}
/** One identity for a ticket and the issue it holds. */
const idOf = ({ ticket, issue }: ChangeRef): string => ticket?.id ?? `${issue?.site}/${issue?.key}`;

const ONCE: Partial<Record<KeptRow["kind"], string>> = { edit: "edit", move: "move", archive: "archive", answer: "answer to its gate", send_back: "answer to its gate", approve_plan: "answer to its gate", hand_off: "hand-off", pr_open: "pull request" };

/** Why the rows cannot go together, in words for whoever wrote them; none when they can. */
export function changeProblems(rows: readonly KeptRow[]): string[] {
  const out: string[] = [];
  const creates = rows.filter(isCreate);
  const names = new Set(creates.map((row) => row.ref));
  const seen = new Set<string>();
  const texts = new Set(rows.flatMap((row) => (row.kind === "edit" && row.fields.some((f) => f.field === "title" || f.field === "description" || f.field === "criteria") ? [idOf(row.on)] : [])));
  const ended = new Set(rows.flatMap((row) => (row.kind === "archive" ? [idOf(row.on)] : [])));
  for (const row of rows) {
    if (isCreate(row)) {
      if (seen.has(`create ${row.ref}`)) out.push(`row ${row.id}: another new ticket is called ${row.ref}`);
      seen.add(`create ${row.ref}`);
      for (const ref of row.after) if (!names.has(ref)) out.push(`row ${row.id}: it waits for ${ref}, which is no new ticket of this set`);
      continue;
    }
    const [name, id, once] = [rowName(row), isOnGitHub(row) ? rowName(row).toLowerCase() : idOf(row.on), ONCE[row.kind]];
    if (once !== undefined) {
      if (seen.has(`${once} ${id}`)) out.push(`row ${row.id}: ${name} has another ${once} in this set`);
      seen.add(`${once} ${id}`);
    }
    const gate = row.kind === "answer" || row.kind === "send_back" || row.kind === "approve_plan";
    if (gate && ended.has(id)) out.push(`row ${row.id}: ${name} is archived in this set, so its gate needs no answer`);
    if (row.kind === "approve_plan" && texts.has(id)) out.push(`row ${row.id}: ${name} gets a new text in this set, so its plan cannot be approved with it. Send the plan back instead.`);
    if (row.kind === "hand_off" && texts.has(id)) out.push(`row ${row.id}: ${name} gets a new text in this set, so it cannot be handed over with it. Propose the hand-off once the edit is applied.`);
    if (row.kind === "archive" && row.reason === "split" && creates.length === 0) out.push(`row ${row.id}: ${name} is archived as split, and the set makes no new ticket`);
  }
  const placed = new Set(inOrder(creates).map((row) => row.id));
  const stuck = creates.filter((row) => !placed.has(row.id));
  if (stuck.length > 0) out.push(`the new tickets wait for each other: ${stuck.map((row) => row.ref).join(", ")}`);
  return out;
}

/** The rows of a run that ticks `ids`: what is ticked waits for its turn (`held`), what is not is not done, and what is over stays as it is. */
export function asTicked(rows: readonly KeptRow[], ids: ReadonlySet<string>): KeptRow[] {
  return rows.map((row) => (row.state === "applied" || row.state === "unknown" || row.state === "skipped" ? row : ids.has(row.id) ? { ...row, state: "held", message: null } : { ...row, state: "skipped" }));
}

/** Why the ticked rows cannot go without the others; none when they can. */
export function tickProblems(rows: readonly KeptRow[]): string[] {
  const made = rows.some((row) => row.kind === "create" && (row.state === "held" || row.state === "applied"));
  return rows.flatMap((row) => (row.kind === "archive" && row.reason === "split" && row.state === "held" && !made ? [`row ${row.id}: ${nameOf(row.on)} is archived as split, and no new ticket is ticked`] : []));
}

/** What a row is when nobody knows whether its write was made. Jira and GitHub have no key for a write, so a comment or a new issue may not go twice; every
 *  other write says the same thing again, and is looked at again before it does. */
export function interrupted(row: KeptRow): "unknown" | "failed" {
  if (row.kind === "pr_comment" || row.kind === "pr_reply") return "unknown";
  if (row.done.includes("jira")) return "failed";
  return (row.kind === "create" && row.issue !== null) || (row.kind === "comment" && row.on.issue !== null) ? "unknown" : "failed";
}

/** Where a set stands once a run of it is over. A row nobody knows the outcome of is not one to run again, so it does not keep the set open. */
export function settledState(rows: ReadonlyArray<Pick<KeptRow, "state">>): Extract<ChangeSetState, "applied" | "partial"> {
  return rows.some((row) => row.state === "failed" || row.state === "held") ? "partial" : "applied";
}
