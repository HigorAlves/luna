// The text of an issue as a person edits it: what says it changed since it was read, and the link that ties a breakdown's issues to the
// one they came from. Pure.
import { createHash } from "node:crypto";

import type { JiraLinkType, JiraText } from "./jira-types.ts";

/**
 * Names the text an edit was written against. Jira's own `updated` moves with every comment, so an edit held to it would be refused for a
 * change that takes nothing from it.
 */
export function textVersion(text: JiraText): string {
  return createHash("sha256").update(JSON.stringify([text.summary, text.description, [...text.labels].sort(), text.priority, text.media])).digest("hex").slice(0, 32);
}

/** The link type that says one issue was split into another: the site's own, else a plain relation; null when it has neither. */
export function splitLinkType(types: readonly JiraLinkType[]): JiraLinkType | null {
  return types.find((t) => /\bsplit\b/i.test(`${t.name} ${t.inward} ${t.outward}`)) ?? types.find((t) => /^relate[sd]?\b/i.test(t.name)) ?? null;
}
