import { describe, expect, it } from "vitest";

import { specNamesScenario } from "../kept-spec.ts";

const spec = (title: string) => `import { test, expect } from "x";\ntest(${title}, async ({ page }) => {\n  await expect(page).toHaveTitle("Cart");\n});\n`;

describe("whether a kept spec is still the spec of a scenario", () => {
  it("is when the scenario's title is a string of the spec, in any of the three quotes", () => {
    expect(specNamesScenario(spec('"A coupon lowers the total"'), "A coupon lowers the total")).toBe(true);
    expect(specNamesScenario(spec("'A coupon lowers the total'"), "A coupon lowers the total")).toBe(true);
    expect(specNamesScenario(spec("`A coupon lowers the total`"), "A coupon lowers the total")).toBe(true);
    expect(specNamesScenario(spec(JSON.stringify('The "Pay" button asks once')), 'The "Pay" button asks once')).toBe(true);
    expect(specNamesScenario(spec("'It\\'s the user\\'s cart'"), "It's the user's cart")).toBe(true);
  });

  it("is not when the plan gave that number to another scenario, or when the title is only a part of another", () => {
    expect(specNamesScenario(spec('"A coupon lowers the total"'), "The cart shows its total")).toBe(false);
    expect(specNamesScenario(spec('"A coupon lowers the total twice"'), "A coupon lowers the total")).toBe(false);
    expect(specNamesScenario(spec('"x"'), "")).toBe(false);
  });
});
