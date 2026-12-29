import { describe, expect, it } from "vitest";

import { spokenText } from "./spoken.ts";

describe("what the voice says of a scene's text", () => {
  it("is the spoken form of each `{shown|spoken}`, and never the shown form beside it", () => {
    expect(spokenText("The total now reads {$90.00|ninety dollars}. The shopper types {SAVE10|save ten}.")).toBe("The total now reads ninety dollars. The shopper types save ten.");
  });

  it("leaves every other text as it is, a brace or a bar alone included", () => {
    for (const text of ["The cart opens.", "It shows { a: 1 }.", "a | b", "{open|", "{}"]) expect(spokenText(text)).toBe(text);
  });
});
