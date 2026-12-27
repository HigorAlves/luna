// What a change set reads and writes: the board through the pipeline, and Jira through the use cases its routes call.
import type { JiraIssues } from "@application/jira/jira-issues.ts";
import type { Pipeline } from "@application/pipeline/pipeline.ts";
import type { ChangeSetStore } from "./change-set-store.ts";

export interface ChangeSetsOptions {
  store: ChangeSetStore;
  pipeline: Pick<Pipeline, "answer" | "approvals" | "archive" | "createTaskOnce" | "decide" | "findByJiraKey" | "get" | "glance" | "notePersonEdit" | "update">;
  jira: Pick<JiraIssues, "about" | "canCreate" | "canMove" | "comment" | "create" | "edit" | "import" | "issueTypes" | "linkSplit" | "siteNamed" | "text" | "transition">;
  /** Writes on a ticket's own page, once for each `once`. */
  comment(taskId: string, text: string, once: string): Promise<void>;
  /** A planner project, with its repository (`host/owner/name`); null when there is none. */
  projectOf(id: string): Promise<{ repo: string | null } | null>;
  /** A set was made or moved on (`changes.changed`). */
  changed?(id: string): void;
  now?: () => Date;
}
