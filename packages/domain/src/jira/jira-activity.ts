// What the machine says out loud about Jira: a ticket's jira.* events and the outcomes of an intake or a site,
// worded once here so every client shows the same sentence. Pure: a fact in, an item out.
import type { JiraActivityBy, JiraActivityItem, JiraActivityKind, JiraActivityTone, JiraHistoryEntry, JiraRowComment, JiraRowEvent } from "@hardness/contracts";

import type { JiraChange, JiraIssue } from "./jira-types.ts";
import { jiraWords } from "./jira-words.ts";

/** One recorded fact about a Jira issue or site, before it is worded: a ticket's `jira.*` event, or an outcome. */
export interface JiraFact {
  /** `e<id>` for an event, `o<id>` for an outcome: the item's id. */
  id: string;
  /** The row's own id in its table (an event's or an outcome's), for a cursor. */
  seq: string;
  at: Date;
  /** `jira.transitioned`, …, or an outcome's kind: `intake.brief`, `site.failed`, …. */
  kind: string;
  payload: Record<string, unknown>;
  site: string | null;
  key: string | null;
  taskId: string | null;
  /** "LUNA-41": the ticket's project prefix and number; null when either is not known. */
  ticket: string | null;
}

const DETAIL_MAX = 200;
const EXCERPT_MAX = 140;
const HISTORY_MAX = 100;
const VALUE_MAX = 80;

/** The fields of an edit, as a sentence names them. */
const EDITED: Record<string, string> = { summary: "title", description: "description", labels: "labels", priority: "priority" };

const text = (v: unknown): string | null => (typeof v === "string" && v.trim() !== "" ? v : null);

/** The first line with words in it, cut to `max`. */
function firstLine(v: unknown, max: number): string | null {
  const s = typeof v === "string" ? v : typeof v === "number" ? String(v) : null;
  const line = s?.split(/\r?\n/).map((l) => l.trim()).find((l) => l !== "");
  return line ? line.slice(0, max) : null;
}

interface Words {
  by: JiraActivityBy;
  kind: JiraActivityKind;
  text: string;
  short: string;
  strong?: string | null;
  detail?: string | null;
  quote?: string | null;
  tone?: JiraActivityTone;
}

const SITE_DETAIL = "Its issues show as last read, and Luna sends it nothing.";

function siteWords(code: string | null, site: string): { text: string; tone: JiraActivityTone } {
  switch (code) {
    case "unauthorized":
      return { text: `${site} refused the token`, tone: "bad" };
    case "expired":
      return { text: `The token of ${site} has expired`, tone: "bad" };
    case "rate_limited":
      return { text: `${site} limits the rate of calls`, tone: "warn" };
    case "missing_scope":
      return { text: `The token of ${site} may not read its own account`, tone: "bad" };
    default:
      return { text: `${site} can't be reached`, tone: "bad" };
  }
}

function commentWords(p: Record<string, unknown>, K: string): Words {
  const luna = (short: string, quote: string | null = null): Words => ({ by: "machine", kind: "commented", text: `Luna commented on ${K}`, short: `Luna commented: ${short}`, quote });
  const because = (label: string, why: string | null) => (why ? `${label}: ${why}.` : `${label}.`);
  const kind = text(p.kind);
  switch (kind) {
    case "person":
      return { by: "person", kind: "commented", text: `You commented on ${K}`, short: "You commented" };
    case "shipped":
      return luna("it shipped", typeof p.number === "number" ? `Merged: PR #${p.number}` : "Merged.");
    case "rerouted":
      return luna(`it moved to ${text(p.to) ?? "another repository"}`, `Moved to ${text(p.to) ?? "another repository"}: out of scope for its first repository.`);
    case "picked_up":
      return luna("picked up", jiraWords.pickedUp);
    case "closed":
      return luna("closed", jiraWords.done);
    case "archived":
      return luna("archived", "Archived.");
    case "needs_you": {
      const ask = text(p.ask);
      return luna("it needs you", ask ? `Needs you: ${ask}` : null);
    }
    case "escalated":
      return luna("it stopped", because("Escalated", text(p.reason)));
    case "reminder":
      return luna("a reminder", text(p.gate) ? jiraWords.reminder(text(p.gate)!) : "Reminder.");
    case "reply":
      return { by: "machine", kind: "commented", text: `Luna posted your reply on ${K}`, short: "Luna posted your reply" };
    default: {
      const url = text(p.url);
      if (url) return luna("PR opened", `PR opened: ${url}`);
      return { by: "machine", kind: "commented", text: `Luna commented on ${K}`, short: "Luna commented" };
    }
  }
}

function wordsOf(f: JiraFact): Words | null {
  const p = f.payload;
  const K = f.key ?? text(p.key) ?? "the issue";
  const T = f.ticket ?? "a ticket";
  const site = f.site ?? text(p.site) ?? "the site";
  switch (f.kind) {
    case "jira.transitioned": {
      const from = text(p.from);
      const to = text(p.to) ?? "another status";
      const person = p.by === "person";
      const who = person ? "You" : "Luna";
      return {
        by: person ? "person" : "machine",
        kind: "moved",
        text: from ? `${who} moved ${K} from ${from} to ${to}` : `${who} moved ${K} to ${to}`,
        short: from ? `${who} moved it from ${from} to ${to}` : `${who} moved it to ${to}`,
        strong: to,
      };
    }
    case "jira.blocked": {
      const wanted = text(p.wanted) ?? "that status";
      const why = text(p.why);
      return { by: "machine", kind: "move_refused", text: `Luna couldn't move ${K} to ${wanted}`, short: `Luna couldn't move it to ${wanted}${why ? `: ${firstLine(why, DETAIL_MAX)}` : ""}`, strong: wanted, detail: why, tone: "warn" };
    }
    case "jira.moved": {
      const status = text(p.status) ?? "another status";
      return { by: "jira", kind: "reached", text: `${K} reached ${status} in Jira`, short: `It reached ${status} in Jira`, strong: status };
    }
    case "jira.commented":
      return commentWords(p, K);
    case "jira.edited": {
      const fields = Array.isArray(p.fields) ? p.fields.filter((f): f is string => typeof f === "string" && Object.hasOwn(EDITED, f)).map((f) => EDITED[f]!) : [];
      const what = fields.length > 0 ? new Intl.ListFormat("en").format(fields) : "text";
      return { by: "person", kind: "edited", text: `You changed the ${what} of ${K}`, short: `You changed its ${what}` };
    }
    case "jira.linked":
      return p.created === true
        ? { by: "person", kind: "linked", text: `You made ${K} in Jira from ${T}`, short: `You made it in Jira from ${T}` }
        : { by: "person", kind: "linked", text: `You linked ${K} to ${T}`, short: `You linked it to ${T}` };
    case "jira.unlinked":
      return { by: "person", kind: "unlinked", text: `You unlinked ${K} from ${T}`, short: `You unlinked it from ${T}` };
    case "jira.imported":
      return { by: "person", kind: "imported", text: `You imported ${K} as ${T}`, short: `You imported it as ${T}` };
    case "jira.intake":
      return { by: "intake", kind: "intake_took", text: `Intake took in ${K} as ${T}`, short: `Intake took it in as ${T}`, detail: "It waits in Intake for you to triage it." };
    case "intake.brief": {
      const reason = text(p.reason);
      const first = Array.isArray(p.questions) ? p.questions[0] : null;
      return { by: "intake", kind: "intake_brief", text: `Intake asked ${K} for a brief`, short: reason ? `Intake asked for a brief: ${firstLine(reason, DETAIL_MAX)}` : "Intake asked for a brief", quote: firstLine(first, DETAIL_MAX) };
    }
    case "intake.declined": {
      const reason = text(p.reason);
      return { by: "intake", kind: "intake_declined", text: `Intake passed on ${K}: not for an agent`, short: `Intake passed on it: ${firstLine(reason, DETAIL_MAX) ?? "not for an agent"}`, detail: reason };
    }
    case "intake.held":
      return { by: "intake", kind: "intake_held", text: `The safety screen held ${K}`, short: "The safety screen held it", detail: "No ticket and no comment were made.", tone: "warn" };
    case "intake.compliance":
      return { by: "intake", kind: "intake_compliance", text: `Intake sent ${K} to Compliance`, short: "Intake sent it to Compliance" };
    case "intake.drafted":
      return { by: "intake", kind: "intake_drafted", text: `Intake read ${K}: its drafts wait in Harness → Tickets`, short: "Intake read it: its drafts wait in Harness → Tickets" };
    case "site.failed": {
      const w = siteWords(text(p.code), site);
      return { by: "site", kind: "site_failed", text: w.text, short: w.text, detail: SITE_DETAIL, tone: w.tone };
    }
    case "site.back":
      return { by: "site", kind: "site_back", text: `${site} answers again`, short: `${site} answers again` };
    default:
      return null;
  }
}

/** The fact in words. Null for a kind no client reads. */
export function jiraActivityOf(fact: JiraFact): JiraActivityItem | null {
  const w = wordsOf(fact);
  if (!w) return null;
  return {
    id: fact.id,
    at: fact.at.toISOString(),
    site: fact.site,
    key: fact.kind.startsWith("site.") ? null : fact.key,
    taskId: fact.taskId,
    kind: w.kind,
    by: w.by,
    text: w.text,
    short: w.short,
    strong: w.strong ?? null,
    detail: firstLine(w.detail, DETAIL_MAX),
    quote: firstLine(w.quote, DETAIL_MAX),
    tone: w.tone ?? "plain",
  };
}

/** The row's view of an item. */
export function rowEventOf(item: JiraActivityItem): JiraRowEvent {
  return { kind: item.kind, by: item.by, text: item.short, strong: item.strong, at: item.at, tone: item.tone };
}

/** The comment count (`commentCount`, else the list's length) and the newest comment: `mine` when its author is `accountId` or it is marked `mine`. */
export function commentFactsOf(issue: Pick<JiraIssue, "comments" | "commentCount">, accountId: string | null): { commentCount: number; lastComment: JiraRowComment | null } {
  const commentCount = issue.commentCount ?? issue.comments.length;
  let newest: JiraIssue["comments"][number] | null = null;
  for (const c of issue.comments) if (!newest || Date.parse(c.created) >= Date.parse(newest.created)) newest = c;
  if (!newest) return { commentCount, lastComment: null };
  const first = newest.text.split(/\r?\n/).map((l) => l.replace(/^[#>\-*\s]+/, "").trim()).find((l) => l !== "") ?? "";
  return {
    commentCount,
    lastComment: {
      author: newest.author,
      authorId: newest.authorId,
      at: newest.created,
      mine: newest.mine === true || (accountId !== null && newest.authorId === accountId),
      excerpt: first.slice(0, EXCERPT_MAX),
    },
  };
}

const cut = (v: string): string => v.slice(0, VALUE_MAX);

function changeText(author: string, field: string, from: string | null, to: string | null): string {
  const t = to === null ? null : cut(to);
  switch (field) {
    case "status":
      return `${author} moved it ${from ? `from ${cut(from)} ` : ""}to ${t ?? "another status"}`;
    case "priority":
      return t ? `${author} set the priority to ${t}` : `${author} cleared the priority`;
    case "assignee":
      return t ? `${author} assigned it to ${t}` : `${author} unassigned it`;
    case "duedate":
      return t ? `${author} set the due date to ${t}` : `${author} removed the due date`;
    case "summary":
      return `${author} changed the title`;
    case "description":
      return `${author} changed the description`;
    case "labels":
      return t ? `${author} set the labels to ${t}` : `${author} removed the labels`;
    case "resolution":
      return t ? `${author} set the resolution to ${t}` : `${author} cleared the resolution`;
    default:
      return t ? `${author} set ${field} to ${t}` : `${author} cleared ${field}`;
  }
}

/** Jira's history in words, one entry per changed field, newest first, 100 at most. */
export function historyOf(changes: readonly JiraChange[]): JiraHistoryEntry[] {
  // Reverse first so that equal times keep the later change first: the sort is stable.
  const newestFirst = [...changes].reverse().sort((a, b) => Date.parse(b.at) - Date.parse(a.at));
  const out: JiraHistoryEntry[] = [];
  for (const change of newestFirst) {
    const name = text(change.author);
    for (const item of change.items) {
      out.push({
        at: change.at,
        author: name ?? "someone",
        authorId: change.authorId,
        field: item.field,
        from: item.from,
        to: item.to,
        text: changeText(name ?? "someone", item.field, item.from, item.to),
        strong: name,
      });
      if (out.length >= HISTORY_MAX) return out;
    }
  }
  return out;
}
