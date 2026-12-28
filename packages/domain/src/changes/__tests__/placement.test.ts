import { describe, expect, it } from "vitest";

import { placeNewIssue } from "../placement.ts";

const TYPES = [
  { name: "Epic", subtask: false, level: 1 },
  { name: "Bug", subtask: false, level: 0 },
  { name: "Story", subtask: false, level: 0 },
  { name: "Task", subtask: false, level: 0 },
  { name: "Sub-task", subtask: true, level: -1 },
];
const story = { key: "PLAT-1", type: "Story", level: 0, parent: "PLAT-9" };
const epic = { key: "PLAT-9", type: "Epic", level: 1, parent: null };

describe("placeNewIssue", () => {
  it("puts a story's new issue beside it, under the same epic, as the same type, and links it", () => {
    expect(placeNewIssue({ types: TYPES, of: story })).toEqual({ type: "Story", parent: "PLAT-9", linkTo: "PLAT-1" });
    expect(placeNewIssue({ types: TYPES, of: { ...story, parent: null } })).toEqual({ type: "Story", parent: null, linkTo: "PLAT-1" });
    expect(placeNewIssue({ types: TYPES, of: story, type: "bug" })).toEqual({ type: "Bug", parent: "PLAT-9", linkTo: "PLAT-1" });
  });

  it("puts an epic's under it, as a story, with no link beside the one that says so already", () => {
    expect(placeNewIssue({ types: TYPES, of: epic })).toEqual({ type: "Story", parent: "PLAT-9", linkTo: null });
    expect(placeNewIssue({ types: [{ name: "Initiative", subtask: false }, { name: "Task", subtask: false }], of: { ...epic, level: null } })).toEqual({ type: "Task", parent: "PLAT-9", linkTo: null });
  });

  it("puts a sub-task under the story it came from, and beside another sub-task", () => {
    expect(placeNewIssue({ types: TYPES, of: story, type: "Sub-task" })).toEqual({ type: "Sub-task", parent: "PLAT-1", linkTo: null });
    expect(placeNewIssue({ types: TYPES, of: { key: "PLAT-3", type: "Sub-task", level: -1, parent: "PLAT-1" } })).toEqual({ type: "Sub-task", parent: "PLAT-1", linkTo: "PLAT-3" });
  });

  it("puts a new epic under nothing", () => {
    expect(placeNewIssue({ types: TYPES, of: story, type: "Epic" })).toEqual({ type: "Epic", parent: null, linkTo: "PLAT-1" });
  });

  it("takes the place it is given when it comes from no issue", () => {
    expect(placeNewIssue({ types: TYPES, of: null, parent: "PLAT-9" })).toEqual({ type: "Story", parent: "PLAT-9", linkTo: null });
    expect(placeNewIssue({ types: TYPES, of: null })).toEqual({ type: "Story", parent: null, linkTo: null });
  });

  it("says what the project cannot take", () => {
    expect(placeNewIssue({ types: TYPES, of: story, type: "Spike" })).toEqual({ problem: "the project has no issue type Spike: it has Epic, Bug, Story, Task, Sub-task" });
    expect(placeNewIssue({ types: TYPES, of: epic, type: "Sub-task" })).toEqual({ problem: "a Sub-task goes under a story, not under an epic" });
    expect(placeNewIssue({ types: TYPES, of: null, type: "Sub-task" })).toEqual({ problem: "a Sub-task needs a parent" });
    expect(placeNewIssue({ types: [], of: null })).toEqual({ problem: "the project takes no new issue" });
  });
});
