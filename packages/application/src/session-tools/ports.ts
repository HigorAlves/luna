// What the tools of the machine's MCP server read (RFC 0018). They write only on the ticket that the caller's session holds: anything else goes to the change
// sets as a proposal, and waits there for the person.
import type { BacklogEntry, Comment, JiraIssueHit, PrDetail, PrFilePatch, PullRequest, Subtask, Task, TaskDetail, TaskDiff, TaskPrView, TaskTimeline } from "@hardness/contracts";

import type { ChangeSets } from "@application/changes/change-sets.ts";
import type { JiraIssues } from "@application/jira/jira-issues.ts";
import type { OwnTicketPort } from "./own-ticket.ts";

/** Every place a tool reads. A place that is not set up on this machine throws, in words for a person. */
export interface SessionReads {
  /** Every ticket, with when it entered its state. */
  tickets(): Promise<Array<{ task: Task; since: Date | null }>>;
  detail(id: string): Promise<TaskDetail>;
  comments(id: string): Promise<Comment[]>;
  subtasks(id: string): Promise<Subtask[]>;
  timeline(id: string): Promise<TaskTimeline>;
  livePr(id: string): Promise<TaskPrView>;
  diff(id: string, file?: string): Promise<TaskDiff>;
  /** The projects of the board. */
  projects(): Promise<Array<{ id: string; name: string; prefix: string }>>;
  /** The open pull requests as last read, and why they could not be. */
  pulls(): { prs: readonly PullRequest[]; error: string | null };
  pull(repo: string, number: number): Promise<PrDetail>;
  patch(repo: string, number: number, path: string): Promise<PrFilePatch>;
  backlog(): Promise<BacklogEntry[]>;
  jiraSearch(query: string, site?: string): Promise<JiraIssueHit[]>;
  jira: Pick<JiraIssues, "createFields" | "detail" | "epics" | "issueTypes" | "projects" | "siteNamed" | "transitions">;
}

export interface SessionToolsOptions {
  reads: SessionReads;
  own: OwnTicketPort;
  changes: Pick<ChangeSets, "get" | "list" | "propose">;
  /** Hears the id of each change set that moved on; answers what stops it. */
  onChange(listen: (id: string) => void): () => void;
  /** Takes the machine's own secrets out of an answer. */
  redact(text: string): string;
  now?: () => Date;
  /** How long a proposal waits for the person before it answers. */
  waitMs?: number;
}
