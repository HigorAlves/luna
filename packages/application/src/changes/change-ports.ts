// What a change set reads and writes: the board through the pipeline, and Jira and GitHub through the use cases that their routes call.
import type { PrDeskPort } from "@application/github/pr-desk.ts";
import type { PrWrites } from "@application/github/pr-writes.ts";
import type { JiraIssues } from "@application/jira/jira-issues.ts";
import type { Pipeline } from "@application/pipeline/pipeline.ts";
import type { GitHub } from "@application/shared/github.ts";
import type { Sessions } from "@application/tickets/sessions.ts";
import type { ChangeSetStore } from "./change-set-store.ts";

/** Each call goes as the account of the repository it names, or is refused. */
export interface ChangeGitHub extends Pick<GitHub, "branchHead" | "defaultBranch" | "viewer">, Pick<PrDeskPort, "detail" | "lookup" | "openBranch">, Pick<PrWrites, "comment" | "reply"> {}

export interface ChangeSetsOptions {
  store: ChangeSetStore;
  pipeline: Pick<Pipeline, "answer" | "approvals" | "archive" | "createTaskOnce" | "decide" | "findByJiraKey" | "get" | "glance" | "list" | "notePersonEdit" | "requireCheckout" | "update">;
  jira: Pick<JiraIssues, "about" | "canCreate" | "canMove" | "comment" | "create" | "edit" | "import" | "issueTypes" | "linkSplit" | "siteNamed" | "text" | "transition">;
  sessions: Pick<Sessions, "handoff">;
  github: ChangeGitHub;
  /** Writes on a ticket's own page, once for each `once`. */
  comment(taskId: string, text: string, once: string): Promise<void>;
  /** A planner project, with its repository (`host/owner/name`); null when there is none. */
  projectOf(id: string): Promise<{ repo: string | null } | null>;
  /** A set was made or moved on (`changes.changed`). */
  changed?(id: string): void;
  now?: () => Date;
}
