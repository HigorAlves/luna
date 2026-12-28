// What a session wrote over in its ticket (RFC 0018): the text before is kept on the row, so that a hand-off can show it. It goes to no client. Pure.
import type { TaskSession } from "@hardness/contracts";

import type { TaskRow } from "./task.ts";

export interface TextBefore {
  title?: string;
  description?: string;
  criteria?: string[];
}
/** A ticket's session as the row keeps it. */
export type HeldSession = TaskSession & { before?: TextBefore };

export const TEXT_FIELDS = ["title", "description", "criteria"] as const;
type TextField = (typeof TEXT_FIELDS)[number];
type Written = Pick<TaskRow, TextField | "editedBySession" | "session">;

/** The text to keep as a session writes `fields`. A field that is a session's already has its text kept, or it was another session's and nobody knows it. */
export const writtenOver = (task: Written, fields: readonly string[]): TextBefore => ({
  ...task.session?.before,
  ...Object.fromEntries(TEXT_FIELDS.filter((field) => fields.includes(field) && !(field in (task.editedBySession ?? {}))).map((field) => [field, task[field]])),
});

/** The parts of the text that are a session's words, each with the text before; null when that is not known. */
export function changedText(task: Written): Array<{ field: TextField; before: string | string[] | null }> {
  return TEXT_FIELDS.flatMap((field) => {
    if (!(field in (task.editedBySession ?? {}))) return [];
    const before = task.session?.before?.[field] ?? null;
    return JSON.stringify(before) === JSON.stringify(task[field]) ? [] : [{ field, before }];
  });
}

export const sessionView = ({ before: _before, ...session }: HeldSession): TaskSession => session;
