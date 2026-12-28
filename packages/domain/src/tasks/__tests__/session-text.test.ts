import { describe, expect, it } from "vitest";

import { changedText, sessionView, writtenOver } from "../session-text.ts";
import type { TaskRow } from "../task.ts";

const row = (over: Partial<TaskRow> = {}): TaskRow => ({ title: "Export", description: "All the formats", criteria: ["writes CSV"], editedBySession: null, session: { sessionId: "s1" }, ...over }) as unknown as TaskRow;
const holder = (before: object) => ({ sessionId: "s1", before }) as unknown as TaskRow["session"];

describe("the text that a session writes over", () => {
  it("is kept the first time that a field is a session's", () => {
    expect(writtenOver(row(), ["title", "subtasks"])).toEqual({ title: "Export" });
    expect(writtenOver(row({ editedBySession: { title: "at" }, session: holder({ title: "First" }) }), ["title", "criteria"])).toEqual({ title: "First", criteria: ["writes CSV"] });
    // An earlier session's words are there already: what they replaced is not known.
    expect(writtenOver(row({ editedBySession: { title: "at" } }), ["title"])).toEqual({});
  });

  it("is what a hand-off shows beside the text of now, when it is known", () => {
    const marks = { title: "at", description: "at", criteria: "at", subtasks: "at" };
    expect(changedText(row({ editedBySession: marks, session: holder({ title: "First", criteria: ["writes CSV"] }) }))).toEqual([{ field: "title", before: "First" }, { field: "description", before: null }]);
    expect(changedText(row())).toEqual([]);
  });

  it("goes to no client", () => {
    expect(sessionView(holder({ title: "First" })!)).toEqual({ sessionId: "s1" });
  });
});
