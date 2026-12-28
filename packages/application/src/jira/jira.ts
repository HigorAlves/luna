// The Jira port: everything the machine asks Jira Cloud, as typed calls over one API token.
// The REST v3 adapter implements it; tests pass a fake. Every method throws a `JiraError`
// carrying Jira's own words when a call fails; a 401 is a `JiraAuthError` (the token was
// rejected or has expired), an unknown issue a `JiraNotFoundError`. Descriptions and comments
// cross the port as markdown: the adapter converts Atlassian Document Format both ways.

import { isFenced } from "@application/ops/fence.ts";

import type { JiraComment, JiraIssue, JiraField, JiraLinkType, JiraText } from "@hardness/domain/jira";
export type { JiraComment, JiraIssue, JiraField, JiraLinkType, JiraText } from "@hardness/domain/jira";

export class JiraError extends Error {
  constructor(
    message: string,
    /** The HTTP status, when the failure was an HTTP answer. */
    readonly status: number | null = null,
  ) {
    super(message);
    this.name = "JiraError";
  }
}

/** Jira answered 401: the token was rejected or has expired. */
export class JiraAuthError extends JiraError {
  constructor(
    message: string,
    /** When Jira said the token expires, if it said. */
    readonly expiresAt: string | null = null,
  ) {
    super(message, 401);
    this.name = "JiraAuthError";
  }
}

/** Jira answered 403: the token is good and may not do this (a permission, a scope, or a captcha on the account). */
export class JiraForbiddenError extends JiraError {
  constructor(message: string) {
    super(message, 403);
    this.name = "JiraForbiddenError";
  }
}

/** Jira answered 429, or the site is still inside the pause it asked for. */
export class JiraRateLimitError extends JiraError {
  constructor(
    message: string,
    /** How long Jira asked to wait; null when it did not say. */
    readonly retryAfterMs: number | null = null,
  ) {
    super(message, 429);
    this.name = "JiraRateLimitError";
  }
}

/** Jira refused a write for its fields: the words of each, by field id. */
export class JiraFieldsError extends JiraError {
  constructor(
    message: string,
    readonly fields: Record<string, string>,
    status = 400,
  ) {
    super(message, status);
    this.name = "JiraFieldsError";
  }
}

/** Several sites are configured and the call names none: 409 `site_required`. */
export class SiteRequiredError extends JiraError {
  constructor(readonly sites: readonly string[]) {
    super(`several Jira sites are configured: name one (${sites.join(", ")})`);
    this.name = "SiteRequiredError";
  }
}

/** The named site has no credential: 404 `unknown_site`. */
export class UnknownSiteError extends JiraError {
  constructor(site: string) {
    super(`no Jira site ${site.slice(0, 255)} is configured`);
    this.name = "UnknownSiteError";
  }
}

/** What a log line may say about a failed Jira call: the kind and the status. Jira's own words can quote an issue, and Jira text is never logged. */
export function jiraWhy(error: unknown): string {
  if (isFenced(error)) return "stopped";
  if (error instanceof JiraAuthError) return "the token was refused (401)";
  if (error instanceof JiraRateLimitError) return "rate limited (429)";
  if (error instanceof JiraNotFoundError) return "no such issue (404)";
  if (error instanceof SiteRequiredError || error instanceof UnknownSiteError || error instanceof NoJiraTokenError) return error.message;
  if (error instanceof JiraError) return error.status === null ? "Jira was not reached" : `Jira answered ${error.status}`;
  // A fault in the machine's own code (not Jira's words, which never reach a log): say what it was.
  if (error instanceof TypeError || error instanceof ReferenceError) return `${error.name}: ${error.message}`;
  return error instanceof Error ? error.name : "failed";
}

/** No issue with that key, or none the token may see. */
export class JiraNotFoundError extends JiraError {
  constructor(readonly key: string) {
    super(`Jira has no issue ${key} (or the token cannot see it)`, 404);
    this.name = "JiraNotFoundError";
  }
}

/** Jira is not configured: `MACHINE_JIRA_SITE`, `MACHINE_JIRA_EMAIL` and `MACHINE_JIRA_TOKEN` are unset. */
export class NoJiraTokenError extends JiraError {
  constructor() {
    super("Jira is not configured: set MACHINE_JIRA_SITE, MACHINE_JIRA_EMAIL and MACHINE_JIRA_TOKEN");
    this.name = "NoJiraTokenError";
  }
}

export interface JiraMe {
  accountId: string;
  displayName: string;
  email: string | null;
  /** The account's (and so the site's, for due dates) IANA timezone, e.g. `America/Sao_Paulo`; null when Jira left it out. */
  timeZone: string | null;
}



/** A transition the issue can take right now. */
export interface JiraTransition {
  id: string;
  name: string;
  to: { name: string; categoryKey: string | null };
  /** It opens a screen in Jira; only its fields can be set on the way. */
  hasScreen?: boolean;
  /** The screen's fields, when they were asked for. */
  fields?: JiraField[];
}


export interface JiraProject {
  id: string;
  key: string;
  name: string;
}

export interface JiraIssueType {
  id: string;
  name: string;
  subtask: boolean;
  /** 1 an epic, 0 a story, -1 a sub-task; absent when the site did not say. */
  level?: number;
}

/** A comment as Jira took it. */
export interface JiraPosted {
  id: string;
}

export interface JiraSearchPage {
  issues: JiraIssue[];
  nextPageToken: string | null;
}

export interface JiraStatusName {
  name: string;
  categoryKey: string | null;
}

/** What a new issue may have besides its title and its text. */
export interface JiraNewIssueMore {
  /** The epic it goes under, or the story of a sub-task. */
  parent?: string;
  labels?: string[];
  /** By name. */
  priority?: string;
  /** The project's own fields, by field id, in the shape Jira takes. */
  fields?: Record<string, unknown>;
}

export interface Jira {
  /** Who the token belongs to. */
  me(): Promise<JiraMe>;
  /** The issue with its description and comments as markdown. */
  issue(key: string): Promise<JiraIssue>;
  /** The parts of an issue that an edit can write, its description field alone. */
  text(key: string): Promise<JiraText>;
  /** The transitions available from the issue's current status. */
  transitions(key: string, options?: { fields?: boolean }): Promise<JiraTransition[]>;
  /** Performs one transition, setting `fields` on the way when given. */
  transition(key: string, id: string, fields?: Record<string, unknown>): Promise<void>;
  /** Posts a comment; `text` is markdown. Answers the comment's id when Jira gave one. */
  comment(key: string, text: string): Promise<JiraPosted | void>;
  /** Sets fields on the issue, e.g. `{ customfield_10045: "https://…" }`. A rich text is `{ markdown }`, with the `media` it keeps (`JiraText.media`). */
  editFields(key: string, fields: Record<string, unknown>): Promise<void>;
  /** One page of a JQL search, newest-updated first as the JQL orders it. */
  search(jql: string, options?: { maxResults?: number; nextPageToken?: string | null }): Promise<JiraSearchPage>;
  /** About how many issues a JQL matches. */
  count(jql: string): Promise<number>;
  /** Creates an issue; the description is markdown. */
  createIssue(project: string, issueType: string, summary: string, descriptionMarkdown: string, more?: JiraNewIssueMore): Promise<{ key: string; url: string }>;
  /** The kinds of link the site knows. */
  linkTypes(): Promise<JiraLinkType[]>;
  /** Links two issues: `from` has the type's outward words on `to` ("PLAT-1 split to PLAT-2"). */
  linkIssues(type: string, from: string, to: string): Promise<void>;
  /** Every status name the project's workflows use. */
  statuses(projectKey: string): Promise<JiraStatusName[]>;
  /** The projects the token can see. */
  projects(): Promise<JiraProject[]>;
  /** The issue types a project's issues can be created as. */
  issueTypes(projectKey: string): Promise<JiraIssueType[]>;
  /** The create form of one issue type. */
  createFields(projectKey: string, issueTypeId: string): Promise<JiraField[]>;
  /** Every field of the site. */
  fields(): Promise<JiraField[]>;
  /** Attaches a file to the issue. `url` is where a person opens it. */
  attach(key: string, file: { name: string; contentType: string; data: Uint8Array }): Promise<{ id: string; url: string }>;
  /** The issue's attachments, as references. */
  attachments(key: string): Promise<JiraAttachment[]>;
  /** A text attachment (md, txt, csv; 1 MB at most) as text; any other file is refused. */
  downloadAttachment(id: string): Promise<{ name: string; mimetype: string; text: string }>;
  /** A person's photo; null when the person has none or the site does not know them. */
  avatar(accountId: string): Promise<{ bytes: Uint8Array; contentType: string } | null>;
}

export interface JiraAttachment {
  id: string;
  name: string;
  mimetype: string;
  size: number;
}

/** A Jira key like `PLAT-123`, as a whole token. */
export const JIRA_KEY = /\b([A-Z][A-Z0-9_]+-\d+)\b/;

/** The first Jira key in a text, or null. */
export function findJiraKey(text: string): string | null {
  return JIRA_KEY.exec(text)?.[1] ?? null;
}

/** The issue's page on the site: `https://acme.atlassian.net/browse/PLAT-123`. */
export function issueUrl(site: string, key: string): string {
  return `${site.replace(/\/+$/, "")}/browse/${key}`;
}

/** The port with nothing behind it: every call fails with the same clear reason. */
export function noTokenJira(): Jira {
  const refuse = () => Promise.reject(new NoJiraTokenError());
  return {
    me: refuse,
    issue: refuse,
    text: refuse,
    transitions: refuse,
    transition: refuse,
    comment: refuse,
    editFields: refuse,
    search: refuse,
    count: refuse,
    createIssue: refuse,
    linkTypes: refuse,
    linkIssues: refuse,
    statuses: refuse,
    projects: refuse,
    issueTypes: refuse,
    createFields: refuse,
    fields: refuse,
    attach: refuse,
    attachments: refuse,
    downloadAttachment: refuse,
    avatar: refuse,
  };
}

export { messageOf } from "@application/shared/github.ts";
