// Jira in the workflow: a task carries at most one issue; the repo's luna.yaml says which Jira
// status each task state moves it to. The machine syncs; the board shows the link and the SLA.
import { z } from "zod";

import type { Column } from "../card/columns.ts";
import type { TaskState } from "../index.ts";

/** The linked issue as the machine last saw it (JiraWatch refreshes it every few minutes). */
export interface JiraLink {
  key: string;
  url: string;
  issueType: string | null;
  status: string | null;
  priority: string | null;
  dueAt: string | null;
  syncedAt: string | null;
  /** The last declared transition that Jira refused, until the next one succeeds. */
  blocked: { wanted: string; current: string | null; why: string; at: string } | null;
  /** When the ticket was linked by hand or from the board (`J`, create); null for a link made with the ticket. The Jira due clock counts from here when later than creation. */
  linkedAt?: string | null;
  /** The Jira site's timezone (`/rest/api/3/myself` `timeZone`), read once by JiraWatch: the issue's due date ends at 23:59:59 there. Null until read (UTC is assumed). */
  timeZone?: string | null;
  /** The Jira site the issue is on (`acme.atlassian.net`). Absent on a link from before sites: the host of `url` says it. */
  site?: string | null;
}

/** One SLA clock: when it is due and whether it has passed. */
export interface SlaClock {
  dueAt: string;
  overdue: boolean;
  /** Seconds the clock allows, as configured. */
  targetSecs: number;
  /** When it started counting: the wait's start (gate), the run's start or the state's (stage), the creation (cycle), the creation or the link (Jira due). */
  since: string;
}

/** The ticket's clocks. Each is null while its condition does not hold (no gate open, no stage running). */
export interface TaskSla {
  /** Waiting on you at a gate or escalated; `since` is when the wait began. */
  gate: (SlaClock & { state: TaskState }) | null;
  /** A stage running longer than its target; `warn` is true from 80% of the target. */
  stage: (SlaClock & { stage: TaskState; warn: boolean }) | null;
  /** Created to closed. */
  cycle: SlaClock | null;
  /** The Jira issue's own due date, when linked and set: the end of that day in the site's timezone; `targetSecs` counts from the task's creation or its link time, whichever is later. */
  jiraDue: SlaClock | null;
}

/** `POST /tasks/:id/jira`: link an existing issue. */
export const JiraLinkInput = z.object({
  key: z.string().regex(/^[A-Z][A-Z0-9_]+-\d+$/, "a Jira key like PLAT-123"),
  /** The site the issue is on; optional while one site is configured, else 409 `site_required`. */
  site: z.string().min(1).max(255).optional(),
});
export type JiraLinkInput = z.infer<typeof JiraLinkInput>;

/** `POST /tasks/:id/jira/create`: an issue from the ticket, in the repo's project (or `project`). */
export const JiraCreateInput = z.object({
  project: z.string().min(1).optional(),
  issueType: z.string().min(1).optional(),
  /** The site to create it on; the repository's own site (`settings/jira.repos`) or the only one without it. */
  site: z.string().min(1).max(255).optional(),
});
export type JiraCreateInput = z.infer<typeof JiraCreateInput>;

/** `GET /jira/search?q=`: a key or free text; your open issues first. */
export interface JiraIssueHit {
  key: string;
  summary: string;
  status: string | null;
  issueType: string | null;
  url: string;
  /** The site it is on. */
  site?: string;
}

/** Why a site cannot be used, in the codes a credential's `problem` uses. */
export const JiraProblemCode = z.enum(["unauthorized", "expired", "missing_scope", "unreachable", "rate_limited", "identity_taken"]);
export type JiraProblemCode = z.infer<typeof JiraProblemCode>;

/** One configured site, as it answered last. One that fails never blanks the others. */
export interface JiraSiteStatus {
  site: string;
  url: string;
  /** The credential's id. */
  credential: string;
  identity: { accountId: string; displayName: string; timeZone: string | null } | null;
  tokenExpiresAt: string | null;
  polledAt: string | null;
  error: string | null;
  problem: { code: JiraProblemCode; message: string } | null;
  /** When the site is asked again after a rate limit or a refused token. */
  backoffUntil: string | null;
}

/** `GET /jira/status`: whether Jira is configured and reachable. */
export interface JiraStatus {
  configured: boolean;
  site: string | null;
  /** When the token expires: `MACHINE_JIRA_TOKEN_EXPIRES` as set, or the date a 401 named once it has gone; null when neither is known. The machine warns daily inside the last two weeks. */
  tokenExpiresAt: string | null;
  error: string | null;
  /** Every configured site. `site`, `tokenExpiresAt` and `error` above are the first one's. */
  sites?: JiraSiteStatus[];
}

/** What a client may do with an item now; `allowed` is true exactly when `reason` is null, and `confirm` is a sentence to show first. */
export interface JiraItemAction {
  id: "comment" | "transition" | "import";
  allowed: boolean;
  reason: string | null;
  confirm: string | null;
}

/** An issue in a list. `id` is its site and key. */
export interface JiraIssueRow {
  id: string;
  site: string;
  key: string;
  url: string;
  project: string;
  summary: string;
  status: string | null;
  statusCategory: string | null;
  issueType: string | null;
  priority: string | null;
  dueAt: string | null;
  labels: string[];
  updated: string | null;
  assignee: { id: string; name: string | null } | null;
  reporter: { id: string; name: string | null } | null;
  /** The open ticket linked to it. */
  taskId: string | null;
  actions: JiraItemAction[];
  /** The open ticket that carries it, with its state; null when none. */
  ticket?: JiraRowTicket | null;
  /** The newest of its ticket's `jira.*` events and its outcomes; null when none. */
  lastEvent?: JiraRowEvent | null;
  /** How many comments it has. Not `comments`: `JiraIssueDetail.comments` is the list. */
  commentCount?: number | null;
  lastComment?: JiraRowComment | null;
}

export interface JiraCommentView {
  id: string | null;
  author: string;
  authorId: string | null;
  /** Markdown. */
  body: string;
  created: string;
}

export interface JiraIssueDetail extends JiraIssueRow {
  /** Markdown. */
  description: string;
  components: string[];
  /** Oldest first. */
  comments: JiraCommentView[];
  /** Jira's own history of it, newest first, 100 at most. */
  history?: JiraHistoryEntry[];
  /** What the machine recorded of it (its tickets' events and its outcomes), newest first, 50 at most. */
  activity?: JiraActivityItem[];
}

/** The lists `GET /jira/issues` knows: yours open, yours done this week, those you reported or watch, those changed this week, and what the intakes match. */
export const JiraIssueView = z.enum(["mine", "done", "reported", "watching", "recent", "intake"]);
export type JiraIssueView = z.infer<typeof JiraIssueView>;

/** A site's part of a list: what went wrong there, and whether its rows are the ones last read. */
export interface JiraSiteRead {
  site: string;
  error: string | null;
  problem: { code: JiraProblemCode; message: string } | null;
  /** When its rows were read; null when they never were. */
  readAt: string | null;
  stale: boolean;
}

export interface JiraIssuePage {
  issues: JiraIssueRow[];
  sites: JiraSiteRead[];
  /** For the next page, over every site that has one; null at the end. */
  cursor: string | null;
}

export interface JiraFieldView {
  id: string;
  name: string;
  required: boolean;
  hasDefault: boolean;
  type: string;
  items: string | null;
  custom: string | null;
  allowed: { id: string; name: string }[] | null;
}

export interface JiraTransitionView {
  id: string;
  name: string;
  to: { name: string; category: string | null };
  /** It opens a screen: `fields` are what can, and must, be set on the way. */
  hasScreen: boolean;
  fields: JiraFieldView[];
}

/** A comment's or a description's text, at most what Jira takes. */
export const JIRA_TEXT_MAX = 32_767;

/** `POST /jira/issues/{site}/{key}/comments`. */
export const JiraCommentInput = z.object({ body: z.string().trim().min(1).max(JIRA_TEXT_MAX) }).strict();
export type JiraCommentInput = z.infer<typeof JiraCommentInput>;

/** `POST /jira/issues/{site}/{key}/transitions`: by its id, or by the status it leads to. */
export const JiraTransitionInput = z
  .object({ id: z.string().min(1).max(50).optional(), to: z.string().min(1).max(255).optional(), fields: z.record(z.string().min(1).max(100), z.unknown()).optional() })
  .strict()
  .refine((input) => (input.id === undefined) !== (input.to === undefined), "give either id or to");
export type JiraTransitionInput = z.infer<typeof JiraTransitionInput>;

/** `GET /jira/issues/{site}/{key}/text`: the parts of an issue that an edit can write. */
export interface JiraIssueText {
  site: string;
  key: string;
  summary: string;
  /** Markdown, the description field alone. A picture or a file stands in it as "(attachment)". */
  description: string;
  labels: string[];
  priority: string | null;
  /** Names this text: an edit gives it back, and is refused when the text changed since. A comment does not change it. */
  version: string;
  /** How many pictures and files the description holds. An edit keeps them: each where "(attachment)" stands on its own line, any other at the end. */
  media: number;
  /** The kinds of block that an edit of the description turns into plain words (`panel`, `mention`). */
  loses: string[];
}

/** A label as Jira takes it: no spaces. */
const JiraLabel = z.string().regex(/^\S+$/, "a label has no spaces").max(255);

/** `PATCH /jira/issues/{site}/{key}`: only what is given is written. `priority` null clears it. */
export const JiraEditInput = z
  .object({
    version: z.string().min(1).max(100),
    summary: z.string().trim().min(1).max(255).optional(),
    description: z.string().max(JIRA_TEXT_MAX).optional(),
    labels: z.array(JiraLabel).max(50).optional(),
    priority: z.string().min(1).max(100).nullable().optional(),
  })
  .strict()
  .refine(({ version: _version, ...fields }) => Object.values(fields).some((value) => value !== undefined), "give at least one field to change");
export type JiraEditInput = z.infer<typeof JiraEditInput>;

/** `POST /jira/issues`: an issue with no ticket. `parent` is an epic's key, or a story's for a sub-task; `fields` are the project's own, by field id, held to its create form. */
export const JiraNewIssueInput = z
  .object({
    site: z.string().min(1).max(255),
    project: z.string().regex(/^[A-Z][A-Z0-9_]{0,40}$/, "a Jira project key like PLAT"),
    issueType: z.string().min(1).max(100).default("Task"),
    summary: z.string().trim().min(1).max(255),
    description: z.string().max(JIRA_TEXT_MAX).default(""),
    parent: JiraLinkInput.shape.key.optional(),
    labels: z.array(JiraLabel).max(50).optional(),
    priority: z.string().min(1).max(100).optional(),
    fields: z.record(z.string().min(1).max(100), z.unknown()).optional(),
  })
  .strict();
export type JiraNewIssueInput = z.infer<typeof JiraNewIssueInput>;

/** `POST /jira/import`: tickets from issues, each row by itself. `repo` is `github.com/owner/name`; without it, the one repository mapped to the issue's project. */
export const JiraImportInput = z
  .object({
    issues: z.array(z.object({ site: z.string().min(1).max(255), key: JiraLinkInput.shape.key }).strict()).min(1).max(50),
    repo: z.string().regex(/^github\.com\/[\w.-]+\/[\w.-]+$/, "a repository like github.com/acme/app").optional(),
    projectId: z.string().min(1).max(100).optional(),
    start: z.boolean().default(false),
  })
  .strict();
export type JiraImportInput = z.infer<typeof JiraImportInput>;

export type JiraImportRow = { site: string; key: string } & ({ ok: true; taskId: string; created: boolean; start: { ok: true; state: TaskState } | { ok: false; error: string; message: string } | null } | { ok: false; error: string; message: string });

/** One repository's Jira as it is in force: luna.yaml with `settings/jira.repos` over it. */
export interface JiraRepoView {
  repo: string;
  site: string | null;
  /** Why no site is its own. */
  problem: "no_site" | "site_required" | "unknown_site" | null;
  /** Whether the settings map it. */
  mapped: boolean;
  project: string | null;
  intake: { jql: string; everySecs: number; lastPolledAt?: string | null; error?: string | null } | null;
  on: Record<string, string>;
  comments: "none" | "milestones" | "gates";
  fields: Record<string, Record<string, string>>;
  branch: string;
}

/** Who did what an activity item says: Luna (the machine), the person who uses Luna, Jira itself, an intake, a site. */
export const JiraActivityBy = z.enum(["machine", "person", "jira", "intake", "site"]);
export type JiraActivityBy = z.infer<typeof JiraActivityBy>;

/** What happened, one word each. */
export const JiraActivityKind = z.enum([
  "moved", "move_refused", "reached", "commented", "edited", "linked", "unlinked", "imported",
  "intake_took", "intake_brief", "intake_declined", "intake_held", "intake_compliance", "intake_drafted",
  "site_failed", "site_back",
]);
export type JiraActivityKind = z.infer<typeof JiraActivityKind>;

export const JiraActivityTone = z.enum(["plain", "warn", "bad"]);
export type JiraActivityTone = z.infer<typeof JiraActivityTone>;

/** One thing that happened to a Jira issue or to a site, in the machine's words (`jiraActivityOf`). */
export interface JiraActivityItem {
  /** `e<event id>` for a ticket's `jira.*` event, `o<outcome id>` for an intake's or a site's outcome. */
  id: string;
  at: string;
  site: string | null;
  /** Null for a site's own item. */
  key: string | null;
  /** The ticket it happened on; null for an outcome. */
  taskId: string | null;
  kind: JiraActivityKind;
  by: JiraActivityBy;
  /** The sentence, with the key: "Luna moved PLAT-412 from In progress to In review". */
  text: string;
  /** The same sentence about "it", for the issue's own row and inspector: "Luna moved it from In progress to In review". */
  short: string;
  /** A part of `text` and `short` that a client may show in bold: a status, a name. */
  strong: string | null;
  /** A second line: why, or what comes next. One line, 200 characters at most. */
  detail: string | null;
  /** Words quoted from a comment or a brief. One line, 200 characters at most. */
  quote: string | null;
  tone: JiraActivityTone;
}

/** `GET /jira/activity`: newest first. */
export interface JiraActivityPage {
  items: JiraActivityItem[];
  /** For the older items; null at the end. */
  cursor: string | null;
  /** Where the person last looked (`POST /jira/seen`); null before the first time. */
  seenAt: string | null;
}

/** `GET /jira/activity?since=&site=&limit=&cursor=`. */
export const JiraActivityQuery = z.object({
  since: z.iso.datetime({ offset: true }).optional(),
  site: z.string().min(1).max(255).optional(),
  limit: z.coerce.number().int().min(1).max(200).optional(),
  cursor: z.string().min(1).max(2000).optional(),
});
export type JiraActivityQuery = z.infer<typeof JiraActivityQuery>;

/** `POST /jira/seen`: the person looked at the activity up to `at`. */
export const JiraSeenInput = z.object({ at: z.iso.datetime({ offset: true }) }).strict();
export type JiraSeenInput = z.infer<typeof JiraSeenInput>;

/** What an intake or a site did that no ticket can record. */
export const JiraOutcomeKind = z.enum(["intake.brief", "intake.declined", "intake.held", "intake.compliance", "intake.drafted", "site.failed", "site.back"]);
export type JiraOutcomeKind = z.infer<typeof JiraOutcomeKind>;
export interface NewJiraOutcome {
  site: string;
  /** Null for a site's own outcome. */
  key: string | null;
  kind: JiraOutcomeKind;
  payload: Record<string, unknown>;
}

/** The open ticket that carries an issue, on the issue's row. */
export interface JiraRowTicket {
  id: string;
  state: TaskState;
  /** The board column it shows in (`columnOf`). */
  stage: Column;
  /** The last declared move that Jira refused, until the next move goes (`JiraLink.blocked`). */
  blocked: { wanted: string; current: string | null; why: string; at: string } | null;
  syncedAt: string | null;
}

/** The newest thing that happened to an issue, as its row says it (`rowEventOf`). */
export interface JiraRowEvent {
  kind: JiraActivityKind;
  by: JiraActivityBy;
  /** The item's `short`. */
  text: string;
  strong: string | null;
  at: string;
  tone: JiraActivityTone;
}

/** The newest comment on an issue: who, when, whether the site's own account wrote it, and its first line. */
export interface JiraRowComment {
  author: string;
  authorId: string | null;
  at: string;
  mine: boolean;
  /** The first line with words in it, 140 characters at most. */
  excerpt: string;
}

/** One field that changed in Jira's own history of an issue (`expand=changelog`), in the machine's words (`historyOf`). */
export interface JiraHistoryEntry {
  at: string;
  author: string;
  authorId: string | null;
  field: string;
  from: string | null;
  to: string | null;
  /** "Marta Kato set the priority to High". */
  text: string;
  /** The author's name. */
  strong: string | null;
}
