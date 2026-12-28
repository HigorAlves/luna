// The inbox, the digest and the notices (RFC 0015, B4): what needs a person, worked out by the machine. The machine now words each notice.
// The client merges in what only it knows (its own local sessions).
import { z } from "zod";

import { GateAuto } from "../card/gates.ts";
import { ChecksState } from "../github/github.ts";

/** What a person does about an item, in the order a client shows it. The first four are a ticket's. */
export const InboxSplit = z.enum(["approve", "review", "failed", "stale", "pr", "machine"]);
export type InboxSplit = z.infer<typeof InboxSplit>;

export const InboxKind = z.enum(["ticket", "pr", "ticket_draft", "compliance_draft", "base", "budget", "jira", "mcp", "changes"]);
export type InboxKind = z.infer<typeof InboxKind>;

/** `allowed` is true exactly when `reason` is null; `confirm` is a sentence to show first. */
/** An item's action. `confirm` is the sentence to show first; `needsReason` (a ticket's send-back) says to ask for a note first. Both are for the client's prompt and enforced by no route. */
export const InboxAction = z.object({ id: z.string(), allowed: z.boolean(), reason: z.string().nullable(), confirm: z.string().nullable(), needsReason: z.boolean().optional() });
export type InboxAction = z.infer<typeof InboxAction>;

export const InboxGate = z.object({
  /** What a decision names. */
  id: z.string(),
  /** When the machine answers it by itself, and how; null when a person has to. */
  auto: GateAuto.nullable(),
  /** Why it does not, when it might have. */
  autoOff: z.string().nullable(),
  /** One yes answers it: it may be approved with others (`POST /inbox/approve-all`). */
  together: z.boolean(),
});
export type InboxGate = z.infer<typeof InboxGate>;

/** What a row names an item by, and where it lives. */
export const InboxRef = z.object({
  /** "LUNA-41", "pandacode #212", "orc", "sentry": the row's id. */
  label: z.string(),
  /** `owner/name`; null when it is about no repository. */
  repo: z.string().nullable(),
  /** A PR's number; null for the rest. */
  number: z.number().int().nullable(),
  /** Where it lives on its host: a PR's page, a ticket's Jira issue; null when it has none. */
  url: z.string().nullable(),
  /** `github.com`, a GitHub Enterprise host, a Jira site; null when it has none. */
  host: z.string().nullable(),
  /** A `base` item whose Dockerfile is of a draft (RFC 0019): the branch or the commit that the draft's proof named. Absent for anything else. */
  branch: z.string().optional(),
});
export type InboxRef = z.infer<typeof InboxRef>;

/** The PR an item is about: a PR item's own, or a ticket's (the PR of its branch in the poller's list). */
export const InboxPr = z.object({
  repo: z.string(),
  number: z.number().int(),
  url: z.string(),
  host: z.string().nullable(),
  checks: z.object({ state: ChecksState, passed: z.number().int(), total: z.number().int(), failed: z.array(z.string()) }),
});
export type InboxPr = z.infer<typeof InboxPr>;

/** A person an item names: on a PR, who asked your review, else its author. */
export const InboxPerson = z.object({ login: z.string(), host: z.string().nullable() });
export type InboxPerson = z.infer<typeof InboxPerson>;

/** A ticket's last stage run that ended (`Task.lastRun`). */
export const InboxLastRun = z.object({ stage: z.string(), outcome: z.string().nullable(), summary: z.string().nullable(), at: z.string() });
export type InboxLastRun = z.infer<typeof InboxLastRun>;

/** A ticket's project (`Task.projectRef`). */
export const InboxProject = z.object({ name: z.string(), hue: z.number() });
export type InboxProject = z.infer<typeof InboxProject>;

export const InboxItem = z.object({
  /** Stable while the item is the same thing (`task:<id>`, `pr:<owner>/<name>#<n>`). Percent-encoded in a path. */
  key: z.string(),
  kind: InboxKind,
  /** The ticket it is about; null when it is about none. */
  taskId: z.string().nullable(),
  split: InboxSplit,
  title: z.string(),
  /** What it waits for, in a few words. */
  why: z.string(),
  /** When the wait began: the order, oldest first. */
  since: z.string(),
  overdue: z.boolean(),
  priority: z.enum(["P0", "P1", "P2", "P3"]).nullable(),
  gate: InboxGate.nullable(),
  actions: z.array(InboxAction),
  /** What `PATCH /inbox/{key}` was made on; 0 before any. */
  rev: z.number().int(),
  seenAt: z.string().nullable(),
  snoozedUntil: z.string().nullable(),
  doneAt: z.string().nullable(),
  /** What a row names it by, and where it lives. Absent from an older machine. */
  ref: InboxRef.nullable().optional(),
  /** A ticket's state (`awaiting_approval`, `escalated`…); null for another kind. */
  state: z.string().nullable().optional(),
  project: InboxProject.nullable().optional(),
  who: InboxPerson.nullable().optional(),
  lastRun: InboxLastRun.nullable().optional(),
  /** The runs the machine took again (`Task.retries.total`); null for another kind. */
  tries: z.number().int().nullable().optional(),
  pr: InboxPr.nullable().optional(),
  /** What the item stands at now: a gate, a PR's head or review request, a draft's hash, an image's reference. A mark holds for it; `POST /inbox/{key}/act` acts only on it. */
  episode: z.string().nullable().optional(),
});
export type InboxItem = z.infer<typeof InboxItem>;

export const InboxCounts = z.object({ all: z.number().int(), approve: z.number().int(), review: z.number().int(), failed: z.number().int(), stale: z.number().int(), pr: z.number().int(), machine: z.number().int() });
export type InboxCounts = z.infer<typeof InboxCounts>;

/** Which list `GET /inbox?state=` answers: what waits (`needs`, the default), or what a person snoozed or marked done that still stands as it was then. */
export const InboxState = z.enum(["needs", "snoozed", "done"]);
export type InboxState = z.infer<typeof InboxState>;

/** `GET /inbox?split=&state=`. */
export const InboxQuery = z.object({ split: z.enum(["all", ...InboxSplit.options]).optional(), state: InboxState.optional() });
export type InboxQuery = z.infer<typeof InboxQuery>;

export const InboxView = z.object({
  items: z.array(InboxItem),
  /** The needs list's counts, whatever list `items` is. */
  counts: InboxCounts,
  seq: z.number().int(),
  /** The list answered. Absent from an older machine, which answers only `needs`. */
  state: InboxState.optional(),
});
export type InboxView = z.infer<typeof InboxView>;

/** `PATCH /inbox/{key}`: at least one. They hold for the item as it stands now: a new gate, or a thread that moved, brings it back. */
export const InboxPatch = z
  .object({ snoozedUntil: z.iso.datetime().nullable().optional(), done: z.boolean().optional(), seen: z.boolean().optional() })
  .strict()
  .refine((p) => p.snoozedUntil !== undefined || p.done !== undefined || p.seen !== undefined, { message: "name snoozedUntil, done or seen" });
export type InboxPatch = z.infer<typeof InboxPatch>;

export const ApproveAllInput = z.object({ split: InboxSplit, gates: z.array(z.object({ taskId: z.uuid(), gate: z.string().min(1) })).min(1).max(100) });
export type ApproveAllInput = z.infer<typeof ApproveAllInput>;

export const ApproveAllResult = z.object({ taskId: z.string(), ok: z.boolean(), error: z.string().optional(), message: z.string().optional() });
export type ApproveAllResult = z.infer<typeof ApproveAllResult>;

/** What changed, in the order the digest shows it. */
export const DigestGroup = z.enum(["shipped", "escalated", "needs_you", "closed"]);
export type DigestGroup = z.infer<typeof DigestGroup>;

export const Digest = z.object({ since: z.string().nullable(), groups: z.array(z.object({ group: DigestGroup, taskIds: z.array(z.string()) })) });
export type Digest = z.infer<typeof Digest>;

export const NoticeKind = z.enum(["needs_you", "escalated", "paused", "gate_overdue", "stage_overdue", "jira_moved", "pr", "shipped", "closed"]);
export type NoticeKind = z.infer<typeof NoticeKind>;

export const NoticeTone = z.enum(["plain", "warn", "bad", "good"]);
export type NoticeTone = z.infer<typeof NoticeTone>;

/** Ids, a kind, and the machine's words for it as it stands now. */
export const Notice = z.object({
  id: z.string(),
  kind: NoticeKind,
  ref: z.object({ entity: z.enum(["task", "pr"]), id: z.string() }),
  at: z.string(),
  seenAt: z.string().nullable(),
  /** The sentence: "The plan for LUNA-41 is ready". Null when what it is about is gone. Absent from an older machine. */
  title: z.string().nullable().optional(),
  /** The part of `title` a client draws as a chip: "LUNA-41", "pandacode #212". */
  key: z.string().nullable().optional(),
  /** A second line: "hooks.test.ts · in Build". */
  line: z.string().nullable().optional(),
  tone: NoticeTone.nullable().optional(),
  /** The person who did it (a PR's): a login; null when it is the machine. */
  actor: z.string().nullable().optional(),
});
export type Notice = z.infer<typeof Notice>;

/** `values` of `settings/inbox`. */
export const InboxSettings = z.object({
  /** The kinds no notice is made of. */
  muted: z.array(NoticeKind).default([]),
});
export type InboxSettings = z.infer<typeof InboxSettings>;

/** What `POST /inbox/{key}/act` runs on an item that is not a ticket's: a draft posted (`approve`) or kept back (`ignore`), an image approved (`approve`), an MCP login started (`login`). */
export const InboxHint = z.enum(["approve", "ignore", "login"]);
export type InboxHint = z.infer<typeof InboxHint>;

/** `episode` is the one the person saw: a draft or an image that moved since is refused (409 `stale_item`). */
export const InboxActInput = z.object({ action: InboxHint, episode: z.string().min(1).max(500) }).strict();
export type InboxActInput = z.infer<typeof InboxActInput>;

/** The item as it stands after (null when it left the list), and the page a login opens (null for the rest). */
export const InboxActed = z.object({ item: InboxItem.nullable(), url: z.string().nullable() });
export type InboxActed = z.infer<typeof InboxActed>;
