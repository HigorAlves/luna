import { describe, expect, it } from "vitest";

import { healGuard } from "../heal-guard.ts";

const spec = (body: string, title = "A coupon lowers the total") => `import { test, expect } from "/opt/luna/lib/node_modules/playwright/test";
test(${JSON.stringify(title)}, async ({ page }) => {
${body}
});
`;

const BEFORE = spec(`  await page.goto("/cart");
  await page.fill("#coupon", "SAVE10");
  await page.click("#apply");
  await expect(page.locator(".total")).toHaveText("$90.00");
  await expect(page.locator(".badge")).not.toBeVisible();`);

const refused = (after: string, before = BEFORE) => {
  const r = healGuard(before, after);
  if (r.ok) throw new Error("the guard accepted the heal");
  return r.reason;
};

describe("what a heal of a spec may change", () => {
  it("accepts a spec that did not change", () => {
    expect(healGuard(BEFORE, BEFORE)).toEqual({ ok: true });
  });

  it("accepts another locator, in an action and as the subject of an assertion", () => {
    const after = BEFORE.replace('page.click("#apply")', 'page.getByRole("button", { name: "Apply" }).click()').replace('page.locator(".total")', 'page.getByTestId("cart-total")');
    expect(healGuard(BEFORE, after)).toEqual({ ok: true });
  });

  it("accepts a new wait, and an assertion written on other lines", () => {
    const after = BEFORE.replace('  await page.click("#apply");', '  await page.click("#apply");\n  await page.waitForLoadState("networkidle");').replace(
      'await expect(page.locator(".total")).toHaveText("$90.00");',
      'await expect(\n    page.locator(".total"),\n  )\n    .toHaveText( "$90.00" );',
    );
    expect(healGuard(BEFORE, after)).toEqual({ ok: true });
  });

  it("refuses another expected value", () => {
    expect(refused(BEFORE.replace('"$90.00"', '"$100.00"'))).toMatch(/changed an assertion.*toHaveText\("\$90\.00"\).*toHaveText\("\$100\.00"\)/);
  });

  it("refuses another matcher, a dropped `not` and a silenced failure", () => {
    expect(refused(BEFORE.replace("toHaveText(", "toContainText("))).toMatch(/changed an assertion/);
    expect(refused(BEFORE.replace(".not.toBeVisible()", ".toBeVisible()"))).toMatch(/changed an assertion/);
    expect(refused(BEFORE.replace('.toHaveText("$90.00");', '.toHaveText("$90.00").catch(() => {});'))).toMatch(/changed an assertion/);
    expect(refused(BEFORE.replace("await expect(page.locator(\".total\"))", "await expect.soft(page.locator(\".total\"))"))).toMatch(/changed an assertion/);
  });

  it("refuses a removed assertion, also one in a comment, and an added one", () => {
    expect(refused(BEFORE.replace('  await expect(page.locator(".badge")).not.toBeVisible();', ""))).toMatch(/removed an assertion/);
    expect(refused(BEFORE.replace("  await expect(page.locator(\".badge\"))", "  // await expect(page.locator(\".badge\"))"))).toMatch(/removed an assertion/);
    expect(refused(BEFORE.replace("  await page.goto(\"/cart\");", "  /* await expect(page).toHaveURL(\"/x\"); */ await page.goto(\"/cart\");"), BEFORE.replace("  await page.goto(\"/cart\");", "  await expect(page).toHaveURL(\"/x\"); await page.goto(\"/cart\");"))).toMatch(/removed an assertion/);
    expect(refused(BEFORE.replace("  await page.goto(\"/cart\");", "  await page.goto(\"/cart\");\n  await expect(page).toHaveURL(/cart/);"))).toMatch(/added an assertion/);
  });

  it("refuses the same assertions in another order", () => {
    const [first, second] = ['  await expect(page.locator(".total")).toHaveText("$90.00");', '  await expect(page.locator(".badge")).not.toBeVisible();'];
    expect(refused(BEFORE.replace(first!, "@").replace(second!, first!).replace("@", second!))).toMatch(/changed an assertion/);
  });

  it("refuses another test title", () => {
    expect(refused(spec("  await expect(page).toHaveTitle(/Cart/);", "Another title"), spec("  await expect(page).toHaveTitle(/Cart/);"))).toMatch(/changed a test title/);
  });

  it("refuses a test that is skipped, expected to fail, alone, or that catches its failure", () => {
    for (const [from, to, word] of [
      ["test(", "test.skip(", ".skip"],
      ["test(", "test.fixme(", ".fixme"],
      ["test(", "test.only(", ".only"],
      ['  await page.goto("/cart");', '  test.fail();\n  await page.goto("/cart");', ".fail"],
      ['  await page.goto("/cart");', '  test.skip(true, "flaky");\n  await page.goto("/cart");', ".skip"],
      ['  await page.goto("/cart");', '  try { await page.goto("/cart"); } catch {}', "try"],
    ] as const) {
      expect(refused(BEFORE.replace(from, to)), to).toContain(word);
    }
  });

  it("reads a string, a template and a regular expression as text, not as code", () => {
    const before = spec('  await page.fill("#q", "expect(1).toBe(2) // not a comment");\n  await page.fill("#r", `test.skip( ${1} )`);\n  await expect(page.locator("#out")).toHaveText(/it\'s (done|ok)\\)/i);');
    expect(healGuard(before, before.replace('"#q"', '"[name=q]"'))).toEqual({ ok: true });
    expect(refused(before.replace("(done|ok)", "(done|ok|failed)"), before)).toMatch(/changed an assertion/);
  });

  it("allows what the spec already had", () => {
    const before = spec('  try { await page.click("#cookie-ok", { timeout: 1000 }); } catch {}\n  await expect(page).toHaveTitle("Cart");');
    expect(healGuard(before, before.replace('"#cookie-ok"', '"#accept"'))).toEqual({ ok: true });
  });
});
