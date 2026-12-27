// What other contracts need of a Jira issue. Its own module: jira.ts reads the task states from the package's root, which loads those contracts.
import { z } from "zod";

export const JiraKey = z.string().regex(/^[A-Z][A-Z0-9_]+-\d+$/, "a Jira key like PLAT-123");

/** A comment's or a description's text, at most what Jira takes. */
export const JIRA_TEXT_MAX = 32_767;
