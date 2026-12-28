// What the tools of the machine's MCP server read (RFC 0018). They write only on the ticket that the caller's session holds: anything else goes to the change
// sets as a proposal, and waits there for the person. The setup tools (RFC 0019) read one repository, and prove its config in the sandbox.
import type { BacklogEntry, Comment, JiraIssueHit, PrDetail, PrFilePatch, PullRequest, RepoHealth, Subtask, Task, TaskDetail, TaskDiff, TaskPrView, TaskTimeline } from "@hardness/contracts";

import type { ChangeSets } from "@application/changes/change-sets.ts";
import type { JiraIssues } from "@application/jira/jira-issues.ts";
import type { ConfigProofs } from "@application/projects/config-proofs.ts";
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

/** What the setup tools read of the machine and of one repository (RFC 0019). Nothing here writes: no project is linked, no file imported, no image approved. */
export interface SetupReads {
  /** The machine itself: what keeps it from working (in its own words), whether its stages are real, its own image, and where it looks for checkouts. */
  machine(): Promise<{ problems: string[]; agents: boolean; image: string; reposDir: string | null }>;
  /** The checkout that a name stands for: `owner/name`, a checkout's path, or a folder inside one. `slug` is its `owner/name` on GitHub. Null when the machine sees none. */
  checkout(named: string): Promise<{ path: string; slug: string | null } | null>;
  /** The repository's row of `GET /repos`. */
  health(path: string): Promise<RepoHealth>;
  /** Its project on the board; null when it has none. */
  project(path: string): Promise<{ name: string; prefix: string | null; active: boolean } | null>;
  /** Its settings as the machine keeps them; null when it keeps none. No file is read. */
  settings(path: string): Promise<{ source: "imported" | "setup" | "person"; rev: number; importedAt: string | null; values: Record<string, unknown> } | null>;
  /** `luna.yaml` at the default branch's commit, never the working tree. `branch` is null for a checkout with no default branch; `other` is a file that is too big, or no regular file. */
  configFile(path: string): Promise<{ branch: string | null; file: { kind: "file"; text: string } | { kind: "absent" } | { kind: "other" } }>;
}

export interface SessionToolsOptions {
  reads: SessionReads;
  setup: SetupReads;
  /** The proofs on demand; absent on a machine with no sandbox. */
  proofs?: Pick<ConfigProofs, "start" | "changed"> | undefined;
  own: OwnTicketPort;
  changes: Pick<ChangeSets, "get" | "list" | "propose">;
  /** Hears the id of each change set that moved on; answers what stops it. */
  onChange(listen: (id: string) => void): () => void;
  /** Takes the machine's own secrets out of an answer. */
  redact(text: string): string;
  now?: () => Date;
  /** How long a proposal waits for the person, and a proof for its next check, before it answers. */
  waitMs?: number;
}
