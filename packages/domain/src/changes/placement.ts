// Where a new issue goes in Jira when it comes out of another one, and as what (RFC 0018). Pure.

/** An issue type of the project; `level` is Jira's own (1 an epic, 0 a story, -1 a sub-task), absent when the site did not say. */
export interface PlaceType {
  name: string;
  subtask: boolean;
  level?: number;
}

/** The issue that the new one comes from. */
export interface PlaceOrigin {
  key: string;
  type: string | null;
  level: number | null;
  parent: string | null;
}

export type Placement = { type: string; parent: string | null; /** The issue it is linked to; null when it comes from none, or goes under it. */ linkTo: string | null } | { problem: string };

const EPIC = /\bepic\b/i;
export const isEpic = (issue: Pick<PlaceOrigin, "type" | "level">): boolean => (issue.level === null ? EPIC.test(issue.type ?? "") : issue.level > 0);
const levelOf = (type: PlaceType): "epic" | "story" | "subtask" => (type.subtask ? "subtask" : (type.level === undefined ? EPIC.test(type.name) : type.level > 0) ? "epic" : "story");

export function placeNewIssue({ types, of, type: wanted, parent = null }: { types: readonly PlaceType[]; of: PlaceOrigin | null; /** What was asked for; without it, what fits the place. */ type?: string | undefined; /** Where it goes when it comes from no issue. */ parent?: string | null | undefined }): Placement {
  const named = (name: string | null) => types.find((t) => t.name.toLowerCase() === name?.toLowerCase());
  const under = of !== null && isEpic(of);
  const stories = types.filter((t) => levelOf(t) === "story");
  const type = wanted !== undefined ? named(wanted) : ((of && !under ? named(of.type) : undefined) ?? stories.find((t) => /^story$/i.test(t.name)) ?? stories.find((t) => /^task$/i.test(t.name)) ?? stories[0]);
  if (!type) return { problem: wanted !== undefined && types.length > 0 ? `the project has no issue type ${wanted}: it has ${types.map((t) => t.name).join(", ")}` : "the project takes no new issue" };
  const level = levelOf(type);
  const linkTo = of?.key ?? null;
  if (level === "epic") return { type: type.name, parent: null, linkTo };
  if (level === "subtask") {
    if (under) return { problem: `a ${type.name} goes under a story, not under an epic` };
    // Out of a sub-task it goes beside it; out of a story, under it.
    const beside = of !== null && (of.level === null ? named(of.type)?.subtask === true : of.level < 0);
    const on = of === null ? parent : beside ? of.parent : of.key;
    return on === null ? { problem: `a ${type.name} needs a parent` } : { type: type.name, parent: on, linkTo: beside ? linkTo : null };
  }
  if (of === null) return { type: type.name, parent, linkTo: null };
  return under ? { type: type.name, parent: of.key, linkTo: null } : { type: type.name, parent: of.parent, linkTo };
}
