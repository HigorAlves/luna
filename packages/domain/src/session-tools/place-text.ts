// The pull requests, the Jira issues, the backlog and the cards as a session reads them (RFC 0018): what others wrote is between marks. Pure.
import type { BacklogEntry, ChangeRow, ChangeRowState, ChangeSet, ChangeSetState, JiraFieldView, JiraIssueDetail, JiraIssueHit, JiraTransitionView, PrDetail, PrFilePatch, PullRequest } from "@hardness/contracts";

import { type PlaceType, isEpic, nameOf } from "@domain/changes/index.ts";
import { checksWords, line } from "./ticket-text.ts";
import { cleanLine, cutText, listText, untrusted } from "./tool-text.ts";

const TITLE = 160;
const parts = (items: ReadonlyArray<string | null | undefined | false>): string => items.filter(Boolean).join(" · ");
const bullets = (items: readonly string[]): string => items.map((item) => `- ${item}`).join("\n");

const verdict = (pr: Pick<PullRequest, "checks" | "reviewDecision">): Array<string | null> => [
  checksWords({ state: pr.checks.state, failed: pr.checks.failed.map((c) => c.name) }),
  pr.reviewDecision && pr.reviewDecision.replaceAll("_", " ").toLowerCase(),
];

/** Which one it is, and what stops it. */
export const pullWords = (pr: PullRequest): string => parts([`${pr.repo}#${pr.number}`, pr.isDraft && "draft", ...verdict(pr)]);

export const pullRow = (pr: PullRequest): string =>
  parts([`${pr.repo}#${pr.number}`, cleanLine(pr.title, TITLE), line(pr.author), `${line(pr.headRef)} into ${line(pr.baseRef)}`, pr.isDraft && "draft", ...verdict(pr)]);

/** A pull request whole: its checks, the threads still open, its files, and one file's change. */
export function pullAnswer({ repo, number, state, facts, threads, files, comments = [] }: PrDetail, patch: PrFilePatch | null, mark: string): string {
  const open = threads.filter((t) => !t.resolved);
  const text = [
    `# ${cleanLine(facts.title)}`,
    parts([line(facts.author), `${line(facts.headRef)} into ${line(facts.baseRef)}`, facts.isDraft && "draft", facts.reviewDecision && `review: ${facts.reviewDecision.replaceAll("_", " ").toLowerCase()}`]),
    facts.body && cutText(facts.body, 4_000),
    `Checks: ${facts.checks.all.map((c) => `${line(c.name)} ${c.state}`).join(", ") || "none"}`,
    open.length > 0 && `Open threads:\n${cutText(open.map((t) => `${parts([`thread ${line(t.id)}`, t.path && `${line(t.path)}${t.line ? `:${t.line}` : ""}`, t.outdated && "outdated"])}\n${t.comments.map((c) => `  ${line(c.author)}: ${c.body}`).join("\n")}`).join("\n"), 8_000)}`,
    comments.length > 0 && `Comments:\n${cutText(comments.slice(-20).map((c) => `${line(c.author ?? "")}: ${c.body}`).join("\n"), 4_000)}`,
    `Files:\n${listText(files.map((f) => `${line(f.path)} +${f.additions} −${f.deletions}`), "It changes no file.")}`,
    patch && `${line(patch.path)}:\n${cutText(patch.patch ?? "GitHub gives no patch of it.", 12_000)}${patch.truncated ? "\n(cut by GitHub)" : ""}`,
  ];
  return `${repo}#${number} · ${state}\n\n${untrusted("GitHub", text.filter(Boolean).join("\n\n"), mark)}`;
}

export const issueRow = (issue: Pick<JiraIssueHit, "key" | "site" | "summary" | "status" | "issueType">): string =>
  parts([issue.site ? `${issue.site}/${issue.key}` : issue.key, cleanLine(issue.summary, TITLE), issue.status && line(issue.status), issue.issueType && line(issue.issueType)]);

/** A Jira issue whole, with its comments. */
export function issueAnswer(issue: JiraIssueDetail, mark: string): string {
  const text = [
    `# ${cleanLine(issue.summary)}`,
    parts([
      issue.issueType && line(issue.issueType), issue.status && line(issue.status), issue.priority && `priority ${line(issue.priority)}`, issue.assignee ? `assigned to ${line(issue.assignee.name ?? issue.assignee.id)}` : "assigned to nobody",
      issue.labels.length > 0 && `labels: ${issue.labels.map(line).join(", ")}`, issue.dueAt && `due ${line(issue.dueAt)}`,
    ]),
    cutText(issue.description, 12_000) || "It has no description.",
    issue.comments.length > 0 && `Comments:\n${issue.comments.slice(-20).map((c) => `${line(c.author)}, ${line(c.created)}:\n${cutText(c.body, 2_000)}`).join("\n\n")}`,
  ];
  return `${issue.site}/${issue.key}${issue.taskId ? ` · on the board: ticket ${issue.taskId}` : ""}\n\n${untrusted("Jira", text.filter(Boolean).join("\n\n"), mark)}`;
}

export function backlogRow({ id, title, repo, demand, size, stale, blockedBy = [] }: BacklogEntry): string {
  return parts([id, cleanLine(title, TITLE), repo && line(repo), `asked for ${demand === 1 ? "once" : `${demand} times`}`, `size ${size}`, stale && "not looked at for long", blockedBy.length > 0 && `waits for ${blockedBy.length} other${blockedBy.length === 1 ? "" : "s"}`]);
}

/** What a Jira project takes, for whoever writes a proposal. */
export interface JiraOptions {
  site: string;
  project: string;
  types: readonly PlaceType[];
  epics: ReadonlyArray<{ key: string; summary: string; status: string | null }>;
  /** The create form of one type. */
  form?: { type: string; fields: readonly JiraFieldView[] } | undefined;
  /** Where one issue can go now. */
  moves?: { key: string; to: readonly JiraTransitionView[] } | undefined;
}

/** The fields that somebody must fill in, as a row's `fields` names them. */
const needed = (fields: readonly JiraFieldView[]): string => fields.filter((f) => f.required && !f.hasDefault).map((f) => `${line(f.id)}, ${line(f.name)}${f.allowed?.length ? `: ${f.allowed.slice(0, 30).map((a) => `${line(a.name)} (id ${line(a.id)})`).join(", ")}` : ""}`).join("; ");

export function jiraOptionsAnswer({ site, project, types, epics, form, moves }: JiraOptions, mark: string): string {
  const kindOf = (t: PlaceType): string => (t.subtask ? " (a sub-task)" : isEpic({ type: t.name, level: t.level ?? null }) ? " (an epic)" : "");
  const text = [
    `Issue types:\n${bullets(types.map((t) => `${line(t.name)}${kindOf(t)}`))}`,
    epics.length > 0 ? `Open epics:\n${bullets(epics.map((e) => parts([e.key, cleanLine(e.summary, TITLE), e.status && line(e.status)])))}` : "It has no open epic.",
    form && `A new ${line(form.type)} needs: ${needed(form.fields) || "no field besides its title"}`,
    moves && (moves.to.length > 0 ? `${moves.key} can move to:\n${bullets(moves.to.map((t) => `${line(t.to.name)}${t.to.category ? ` (${line(t.to.category)})` : ""}${needed(t.fields) ? `, and it needs: ${needed(t.fields)}` : ""}`))}` : `${moves.key} can move nowhere now.`),
  ];
  return `${site}/${project}\n\n${untrusted("Jira", text.filter(Boolean).join("\n\n"), mark)}`;
}

const SET_WORDS: Readonly<Record<ChangeSetState, string>> = {
  open: "it waits on the user",
  applying: "it is being applied now",
  partial: "the user applied it, and a part of it did not go through. They can apply the rest from the card",
  applied: "the user applied it",
  dismissed: "the user put it away. Ask why before you propose it again",
  replaced: "a later proposal took its place",
};
const ROW_WORDS: Readonly<Record<ChangeRowState, string>> = { open: "waits", sending: "is being done", applied: "applied", failed: "failed", held: "not done, because an earlier row failed", unknown: "it was sent, and nobody knows whether it was made", skipped: "the user left it out" };

function changeRow(row: ChangeRow): string {
  const made = row.made && parts([row.made.key, row.made.ticket && `the ticket ${row.made.ticket}`]).replace(" · ", " and ");
  return `${row.id}. ${row.kind.replaceAll("_", " ")} ${line(row.kind === "create" ? row.ref : nameOf(row.on))}: ${ROW_WORDS[row.state]}${made ? `. It made ${made}` : ""}${row.message ? `. ${line(row.message)}` : ""}`;
}

/** What became of a proposal. */
export function changesAnswer({ id, title, state, rows }: ChangeSet, mark: string): string {
  const noted = state === "open" && rows.some((row) => row.message !== null);
  const head = `Proposal ${id}: ${SET_WORDS[state]}.${noted ? ` Read what its rows say. When one is out of date, read the ticket again and propose it again with \`replaces: "${id}"\`.` : ""}`;
  return `${head}\n\n${untrusted("the card", [cleanLine(title), ...rows.map(changeRow)].join("\n"), mark)}`;
}
