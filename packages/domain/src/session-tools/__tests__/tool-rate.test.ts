import { describe, expect, it } from "vitest";

import { CALLS_A_MINUTE, OUTSIDE_CALLS_A_MINUTE, ToolRate } from "../tool-rate.ts";

describe("how often an agent may ask", () => {
  it("counts the calls that go outside apart from the rest", () => {
    const rate = new ToolRate();
    for (let i = 0; i < OUTSIDE_CALLS_A_MINUTE; i += 1) expect(rate.take("a", true, 0)).toBe(true);
    expect(rate.take("a", true, 0)).toBe(false);
    expect(rate.take("a", false, 0)).toBe(true);
    // Each token has its own, and a refused call is not counted.
    expect(rate.take("b", true, 0)).toBe(true);
    for (let i = 0; i < CALLS_A_MINUTE - OUTSIDE_CALLS_A_MINUTE - 1; i += 1) expect(rate.take("a", false, 0)).toBe(true);
    expect(rate.take("a", false, 0)).toBe(false);
  });

  it("starts again after a minute", () => {
    const rate = new ToolRate();
    for (let i = 0; i < OUTSIDE_CALLS_A_MINUTE; i += 1) rate.take("a", true, 0);
    expect(rate.take("a", true, 59_999)).toBe(false);
    expect(rate.take("a", true, 60_000)).toBe(true);
  });
});
