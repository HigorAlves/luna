// A change set (RFC 0018): what a session and a person agreed on about tickets, as one proposal. A session sends `ChangeSetInput`, the machine
// fills in what each row would do and keeps it, and only a person's Apply writes it to Jira and to the board.
import { z } from "zod";

import { isSafeBranch } from "../github/github.ts";
import { JIRA_TEXT_MAX, JiraKey } from "../jira/jira-text.ts";

export const CHANGE_ROWS_MAX = 40;
/** The new tickets one set may make. */
export const CHANGE_CREATES_MAX = 20;
/** The sets one session may have waiting. */
export const OPEN_CHANGE_SETS_MAX = 3;

const Words = z.string().trim().min(1);
const Issue = z.object({ site: z.string().min(1).max(255).optional(), key: JiraKey }).strict();
/** A label as Jira takes it: no spaces. */
const Label = z.string().regex(/^\S+$/, "a label has no spaces").max(255);

/** What a row is about: a ticket of the board or an issue. The machine finds the other one when they are linked. */
export const ChangeTarget = z
  .object({ ticket: z.uuid().optional(), issue: Issue.optional() })
  .strict()
  .refine((on) => (on.ticket === undefined) !== (on.issue === undefined), "name a ticket or an issue, not both");
export type ChangeTarget = z.infer<typeof ChangeTarget>;

const Edit = z
  .object({
    kind: z.literal("edit"),
    on: ChangeTarget,
    title: Words.max(255).optional(),
    description: z.string().max(JIRA_TEXT_MAX).optional(),
    /** The board's acceptance criteria. In Jira they are a part of the description. */
    criteria: z.array(Words.max(1000)).max(50).optional(),
    /** Jira's alone. */
    labels: z.array(Label).max(50).optional(),
    priority: Words.max(100).optional(),
  })
  .strict();
const Create = z
  .object({
    kind: z.literal("create"),
    /** What the other rows of the set name it by. */
    ref: z.string().regex(/^[\w-]{1,40}$/),
    title: Words.max(255),
    description: z.string().max(JIRA_TEXT_MAX).default(""),
    criteria: z.array(Words.max(1000)).max(50).default([]),
    /** Left out: the type of the issue it comes from, or a story under an epic. */
    issueType: Words.max(100).optional(),
    labels: z.array(Label).max(50).optional(),
    priority: Words.max(100).optional(),
    /** The project's own fields, by field id, held to its create form. */
    fields: z.record(z.string().min(1).max(100), z.unknown()).optional(),
    /** The refs of the new tickets it waits for. */
    after: z.array(z.string().max(40)).max(CHANGE_CREATES_MAX).default([]),
  })
  .strict();
const Comment = z
  .object({
    kind: z.literal("comment"),
    on: ChangeTarget,
    body: Words.max(JIRA_TEXT_MAX),
    /** The machine adds the list of the tickets that the set made. */
    listNew: z.boolean().default(false),
  })
  .strict();
const Move = z.object({ kind: z.literal("move"), on: ChangeTarget, /** The status, by name. */ to: Words.max(255), fields: z.record(z.string().min(1).max(100), z.unknown()).optional() }).strict();
const Archive = z.object({ kind: z.literal("archive"), on: ChangeTarget, reason: z.enum(["not_needed", "split"]) }).strict();
const Answer = z.object({ kind: z.literal("answer"), on: ChangeTarget, answers: z.array(z.object({ /** Its id or its words. */ question: Words.max(2000), answer: Words.max(4000) }).strict()).min(1).max(50) }).strict();
const SendBack = z.object({ kind: z.literal("send_back"), on: ChangeTarget, note: Words.max(2000) }).strict();
const ApprovePlan = z.object({ kind: z.literal("approve_plan"), on: ChangeTarget }).strict();

const Branch = z.string().refine(isSafeBranch, "not a name that git takes for a branch");
/** What GitHub takes in one text. */
const PullText = z.string().max(65_536);
/** The ticket that the session holds goes to the machine's own stages: the machine knows which one it is, so the row names none. */
const HandOff = z.object({ kind: z.literal("hand_off"), /** The session's branch, as context for the first stage. */ branch: Branch.optional(), note: Words.max(8000).optional() }).strict();
const PullTarget = z.object({ repo: z.string().max(200).regex(/^[\w.-]+\/[\w.-]+$/, "must be owner/name"), number: z.number().int().min(1) }).strict();
const PrOpen = z.object({ kind: z.literal("pr_open"), repo: PullTarget.shape.repo, /** On GitHub already: the machine pushes nothing. */ branch: Branch, /** Left out: the default branch. */ base: Branch.optional(), title: Words.max(256), body: PullText.default("") }).strict();
const PrComment = z.object({ kind: z.literal("pr_comment"), pr: PullTarget, body: PullText.trim().min(1) }).strict();
const PrReply = z.object({ kind: z.literal("pr_reply"), pr: PullTarget, /** The id of a review thread. */ thread: z.string().min(1).max(200), body: PullText.trim().min(1) }).strict();

export const ChangeInput = z.discriminatedUnion("kind", [Edit, Create, Comment, Move, Archive, Answer, SendBack, ApprovePlan, HandOff, PrOpen, PrComment, PrReply]);
export type ChangeInput = z.infer<typeof ChangeInput>;
export type ChangeKind = ChangeInput["kind"];

export const ChangeSetInput = z
  .object({
    title: Words.max(200),
    /** Why, in a sentence or two: what the person reads first. */
    why: Words.max(2000),
    /** The ticket or the issue that the new tickets come from: they go beside it, or under it when it is an epic, and are linked to it. */
    of: ChangeTarget.optional(),
    /** Where new tickets go when they come from none. Without a Jira project they are on the board alone. */
    place: z
      .object({
        jira: z.object({ site: z.string().min(1).max(255).optional(), project: z.string().regex(/^[A-Z][A-Z0-9_]*$/).max(50), parent: JiraKey.optional() }).strict().optional(),
        /** A project of the planner. */
        project: z.string().min(1).max(100).optional(),
      })
      .strict()
      .optional(),
    rows: z.array(ChangeInput).min(1).max(CHANGE_ROWS_MAX),
    /** The open set of the same session that this one takes the place of. */
    replaces: z.uuid().optional(),
  })
  .strict();
export type ChangeSetInput = z.infer<typeof ChangeSetInput>;

/** A set waits (`open`), is being applied, has rows that did not go through (`partial`), or is over. */
export const ChangeSetState = z.enum(["open", "applying", "partial", "applied", "dismissed", "replaced"]);
export type ChangeSetState = z.infer<typeof ChangeSetState>;

/** `held`: not done, because an earlier row failed. `unknown`: it was sent and nobody knows the outcome, so it is never sent again. `skipped`: the person unticked it. */
export const ChangeRowState = z.enum(["open", "sending", "applied", "failed", "held", "unknown", "skipped"]);
export type ChangeRowState = z.infer<typeof ChangeRowState>;

const Ref = z.object({
  /** Null for an issue that no open ticket holds. `label` is what the board calls it: its title when it has no number. */
  ticket: z.object({ id: z.string(), label: z.string(), title: z.string(), column: z.string() }).nullable(),
  issue: z.object({ site: z.string(), key: z.string(), url: z.string(), title: z.string(), status: z.string().nullable() }).nullable(),
});
export const ChangeRef = Ref;
export type ChangeRef = z.infer<typeof ChangeRef>;

/** What a row made: a new ticket's issue and draft, or a pull request, whose `key` is `owner/name#42`. */
export const ChangeMade = z.object({ key: z.string().nullable(), url: z.string().nullable(), ticket: z.string().nullable() });
export type ChangeMade = z.infer<typeof ChangeMade>;

const Row = z.object({
  /** Names the row in `POST /changes/{id}/apply`. */
  id: z.string(),
  state: ChangeRowState,
  /** Why it did not go through, or what to know of how it did. */
  message: z.string().nullable(),
  made: ChangeMade.nullable(),
});
const Text = z.union([z.string(), z.array(z.string())]).nullable();
const Pull = z.object({ repo: z.string(), number: z.number().int(), title: z.string(), url: z.string() });
/** The account that writes on GitHub. */
const Writer = z.string();

export const ChangeRow = z.discriminatedUnion("kind", [
  Row.extend({ kind: z.literal("edit"), on: Ref, fields: z.array(z.object({ field: z.enum(["title", "description", "criteria", "labels", "priority"]), before: Text, after: Text })), /** The kinds of block of Jira's description that become plain words. */ loses: z.array(z.string()), /** The pictures of Jira's description, which stay. */ media: z.number().int() }),
  Row.extend({
    kind: z.literal("create"),
    ref: z.string(),
    title: z.string(),
    description: z.string(),
    criteria: z.array(z.string()),
    /** Null: on the board alone. */
    issue: z.object({ site: z.string(), project: z.string(), type: z.string(), parent: z.string().nullable(), labels: z.array(z.string()), priority: z.string().nullable(), fields: z.record(z.string(), z.unknown()) }).nullable(),
    after: z.array(z.string()),
    /** The issue it will be linked to. */
    linkTo: z.string().nullable(),
  }),
  Row.extend({ kind: z.literal("comment"), on: Ref, body: z.string(), listNew: z.boolean() }),
  Row.extend({ kind: z.literal("move"), on: Ref, from: z.string().nullable(), to: z.string(), fields: z.record(z.string(), z.unknown()) }),
  Row.extend({ kind: z.literal("archive"), on: Ref, reason: z.enum(["not_needed", "split"]) }),
  Row.extend({ kind: z.literal("answer"), on: Ref, answers: z.array(z.object({ question: z.string(), answer: z.string() })) }),
  Row.extend({ kind: z.literal("send_back"), on: Ref, note: z.string() }),
  Row.extend({ kind: z.literal("approve_plan"), on: Ref, plan: z.object({ brief: z.string(), steps: z.number().int(), risk: z.string().nullable() }) }),
  Row.extend({
    kind: z.literal("hand_off"),
    on: Ref,
    /** The text that the machine's stages would start on. */
    title: z.string(),
    description: z.string(),
    criteria: z.array(z.string()),
    /** The parts of it that a session wrote and no person has edited since. `before` is null when the text before is not known. */
    changed: z.array(z.object({ field: z.enum(["title", "description", "criteria"]), before: Text })),
    branch: z.string().nullable(),
    note: z.string().nullable(),
  }),
  Row.extend({ kind: z.literal("pr_open"), repo: z.string(), branch: z.string(), base: z.string(), title: z.string(), body: z.string(), as: Writer }),
  Row.extend({ kind: z.literal("pr_comment"), pr: Pull, body: z.string(), as: Writer }),
  Row.extend({ kind: z.literal("pr_reply"), pr: Pull, /** The last words of the thread are the ones it answers. */ thread: z.object({ id: z.string(), path: z.string().nullable(), line: z.number().int().nullable(), last: z.object({ author: z.string(), body: z.string() }).nullable() }), body: z.string(), as: Writer }),
]);
export type ChangeRow = z.infer<typeof ChangeRow>;

/** Who proposed it: a session that Luna runs, or an agent in a terminal, whose sets wait in the inbox. */
export const ChangeSource = z.object({ kind: z.enum(["session", "terminal"]), id: z.string(), label: z.string() });
export type ChangeSource = z.infer<typeof ChangeSource>;

export const ChangeSet = z.object({
  id: z.string(),
  title: z.string(),
  why: z.string(),
  from: ChangeSource,
  state: ChangeSetState,
  /** Names what the rows say: an Apply gives back the one it was shown. */
  hash: z.string(),
  createdAt: z.string(),
  /** When a person applied it, or put it away. */
  decidedAt: z.string().nullable(),
  replaces: z.string().nullable(),
  rows: z.array(ChangeRow),
});
export type ChangeSet = z.infer<typeof ChangeSet>;

/** `POST /changes/{id}/apply`. */
export const ApplyChangesInput = z
  .object({
    hash: z.string().min(1).max(100),
    /** The ticked rows. */
    rows: z.array(z.string().min(1).max(40)).min(1).max(CHANGE_ROWS_MAX),
    /** Who approves, by name, for a plan that needs more than one. */
    approver: z.string().trim().min(1).max(100).optional(),
  })
  .strict();
export type ApplyChangesInput = z.infer<typeof ApplyChangesInput>;

/** `GET /changes`: newest first. Without `state`, the sets that wait for a person. */
export const ChangesQuery = z.object({ session: z.string().min(1).max(200).optional(), state: z.enum(["waiting", "all"]).optional() });
export type ChangesQuery = z.infer<typeof ChangesQuery>;
