// What an agent calls a thing, read: a pull request, a Jira issue, a Jira project. A name that does not fit is null, and is never guessed at. Pure.

const REPO = "([A-Za-z0-9._-]+)\\/([A-Za-z0-9._-]+)";
const PULL = new RegExp(`^(?:github\\.com\\/)?${REPO}#(\\d{1,9})$`);
const PULL_LINK = new RegExp(`^https:\\/\\/github\\.com\\/${REPO}\\/pull\\/(\\d{1,9})(?:[/?#].*)?$`);
const SITE = "(?:https:\\/\\/)?([a-z0-9-]+(?:\\.[a-z0-9-]+)+)\\/";
const ISSUE = new RegExp(`^(?:${SITE}(?:browse\\/)?)?([A-Z][A-Z0-9_]+-\\d+)(?:[/?#].*)?$`, "i");
const PROJECT = new RegExp(`^(?:${SITE})?([A-Z][A-Z0-9_]+)$`, "i");
const isPath = (name: string): boolean => name === "." || name === "..";

/** "owner/name#42", or its link on github.com. */
export function pullNamed(text: string): { repo: string; number: number } | null {
  const found = PULL.exec(text.trim()) ?? PULL_LINK.exec(text.trim());
  if (!found) return null;
  const [, owner, name, number] = found as unknown as [string, string, string, string];
  return Number(number) > 0 && !isPath(owner) && !isPath(name) ? { repo: `${owner}/${name}`, number: Number(number) } : null;
}

/** "PLAT-12", "acme.atlassian.net/PLAT-12", or its link. */
export function issueNamed(text: string): { site?: string; key: string } | null {
  const found = ISSUE.exec(text.trim());
  return found ? { ...(found[1] ? { site: found[1].toLowerCase() } : {}), key: found[2]!.toUpperCase() } : null;
}

/** "PLAT", or "acme.atlassian.net/PLAT". */
export function jiraProjectNamed(text: string): { site?: string; project: string } | null {
  const found = PROJECT.exec(text.trim());
  return found ? { ...(found[1] ? { site: found[1].toLowerCase() } : {}), project: found[2]!.toUpperCase() } : null;
}
