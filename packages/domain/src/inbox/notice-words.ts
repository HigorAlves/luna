// A notice in words: what the machine says of one, as its subject stands now. A client draws `key` as a chip inside `title`. Pure.
import { type NoticeKind, type NoticeTone, type PullRequest, type Task, columnOf } from "@hardness/contracts";
import { shortRepo } from "./inbox.ts";

/** What a notice is about, as the machine holds it now. */
export interface NoticeSubject {
  task: Pick<Task, "id" | "title" | "identifier" | "state" | "resumeTo" | "reason" | "lastRun" | "jira" | "failedCheck" | "archiveReason" | "splitInto"> | null;
  pr: Pick<PullRequest, "repo" | "number" | "title" | "split" | "author" | "reviewRequestedBy" | "checks"> | null;
}

export interface NoticeWords {
  title: string;
  key: string;
  line: string | null;
  tone: NoticeTone;
  actor: string | null;
}

const LINE_MAX = 200;

/** The gate's word, by the state a task waits in. */
const GATE_WORD: Partial<Record<Task["state"], string>> = {
  awaiting_approval: "plan",
  awaiting_test_check: "test check",
  awaiting_design: "design",
  awaiting_setup: "setup",
  awaiting_answers: "questions",
  awaiting_ship: "ship",
  reviewing_memory: "rules to keep",
};

/** The first line of a text, cut to what a row can hold; null when it is empty. */
function firstLine(text: string | null | undefined): string | null {
  const line = text?.split("\n")[0]?.trim().slice(0, LINE_MAX);
  return line || null;
}

const lowerFirst = (text: string): string => text.charAt(0).toLowerCase() + text.slice(1);

function taskWords(kind: Exclude<NoticeKind, "pr">, t: NonNullable<NoticeSubject["task"]>): NoticeWords {
  const key = t.identifier ?? t.title;
  const words = (title: string, tone: NoticeTone, line: string | null): NoticeWords => ({ title, key, line: firstLine(line), tone, actor: null });
  switch (kind) {
    case "needs_you": {
      const title: Partial<Record<Task["state"], string>> = {
        awaiting_approval: `The plan for ${key} is ready`,
        awaiting_test_check: `The test check for ${key} is ready`,
        awaiting_design: `The design for ${key} is ready`,
        awaiting_setup: `The setup of ${key} waits for you`,
        awaiting_answers: `${key} has questions before the plan`,
        awaiting_ship: `${key} is ready to ship`,
        reviewing_memory: `The rules ${key} learned are ready`,
      };
      return words(title[t.state] ?? `${key} needs you`, "plain", t.reason);
    }
    case "escalated": {
      const reason = t.reason?.trim();
      const what = t.failedCheck ?? firstLine(t.lastRun?.summary);
      const stage = t.lastRun ? `in ${columnOf(t.lastRun.stage, null)}` : null;
      const line = [what, stage].filter(Boolean).join(" · ");
      return words(reason ? `${key} stopped: ${lowerFirst(reason)}` : `${key} stopped`, "bad", line || null);
    }
    case "gate_overdue":
      return words(`${key}'s ${GATE_WORD[t.state] ?? "gate"} is late`, "warn", null);
    case "stage_overdue":
      return words(`${key} is late in ${columnOf(t.state, t.resumeTo)}`, "warn", null);
    case "paused":
      return words(`${key} paused at the usage limit`, "plain", null);
    case "jira_moved":
      return words(t.jira?.status ? `${key} moved to ${t.jira.status} in Jira` : `${key} moved in Jira`, "plain", t.title);
    case "shipped":
      return words(`${key} reached Ship`, "good", t.title);
    case "closed":
      if (t.archiveReason === "split") return words(`${key} was split into ${t.splitInto?.length ? `${t.splitInto.length} tickets` : "smaller tickets"}`, "plain", t.title);
      return words(t.state === "archived" ? `${key} was archived` : `${key} closed`, "plain", t.title);
  }
}

function prWords(p: NonNullable<NoticeSubject["pr"]>): NoticeWords {
  const key = `${shortRepo(p.repo)} #${p.number}`;
  const actor = p.split === "review_requested" ? (p.reviewRequestedBy ?? null) : null;
  const words = (title: string, tone: NoticeTone, line: string | null = p.title): NoticeWords => ({ title, key, line: firstLine(line), tone, actor });
  switch (p.split) {
    case "review_requested":
      return words(actor ? `${actor} asked you to review ${key}` : `Your review is asked on ${key}`, "plain");
    case "ci_failed":
      return words(`CI failed on ${key}`, "bad", p.checks.failed.map((c) => c.name).join(", "));
    case "changes_requested":
      return words(`Changes were asked on ${key}`, "warn");
    case "ready_to_merge":
      return words(`${key} is ready to merge`, "good");
    default:
      return words(`${key} needs you`, "plain");
  }
}

/** A notice in words, from what it is about as it stands now; null when that is gone. Pure. */
export function noticeWords(kind: NoticeKind, subject: NoticeSubject): NoticeWords | null {
  if (kind === "pr") return subject.pr ? prWords(subject.pr) : null;
  return subject.task ? taskWords(kind, subject.task) : null;
}
