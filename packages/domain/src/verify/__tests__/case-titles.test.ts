import { describe, expect, it } from "vitest";

import { CASE_TITLE_MAX } from "@hardness/contracts";

import { caseTitleOf } from "../case-titles.ts";

const cases = [
  { id: "S1", title: "an empty cart reads Cart is empty" },
  { id: "S2", title: "two lines of one unit read 2 items" },
  { id: "S3", title: "three units across two lines read 3 items" },
];

describe("caseTitleOf: the approved case a Verify result names", () => {
  it("keeps a title copied exactly", () => {
    expect(caseTitleOf("two lines of one unit read 2 items", cases)).toBe("two lines of one unit read 2 items");
  });

  it("reads a title that opens with the case's id as that case, as the prompt prints `- S3 <title>`", () => {
    expect(caseTitleOf("S3 three units across two lines read 3 items", cases)).toBe("three units across two lines read 3 items");
    expect(caseTitleOf("S1: an empty cart reads Cart is empty", cases)).toBe("an empty cart reads Cart is empty");
    expect(caseTitleOf("[s2] two lines of one unit read 2 items", cases)).toBe("two lines of one unit read 2 items");
  });

  it("reads a title equal but for case, quotes, spacing and a closing stop", () => {
    expect(caseTitleOf("An empty cart reads  'Cart is empty'.", cases)).toBe("an empty cart reads Cart is empty");
  });

  it("keeps a reworded title, and an id no case has, as written: an unproven case", () => {
    expect(caseTitleOf("the cart counts units", cases)).toBe("the cart counts units");
    expect(caseTitleOf("S9 something else", cases)).toBe("S9 something else");
  });

  it("never reads a title that opens with one case's id as another case, whatever its words", () => {
    expect(caseTitleOf("S2 an empty cart reads Cart is empty", cases)).toBe("two lines of one unit read 2 items");
  });

  it("reads a title that copies a case's whole `then`, when the case's title is that `then` cut at the limit", () => {
    const then = `the invoice is held for review ${"and its lines are kept as they were ".repeat(4)}until a person approves it`;
    const cut = [...cases, { id: "S4", title: then.slice(0, CASE_TITLE_MAX) }];
    expect(caseTitleOf(then, cut)).toBe(then.slice(0, CASE_TITLE_MAX));
  });

  it("never reads a longer title as a case whose title was not cut, though it opens the same way", () => {
    expect(caseTitleOf("an empty cart reads Cart is empty and shows a button", cases)).toBe("an empty cart reads Cart is empty and shows a button");
  });
});
