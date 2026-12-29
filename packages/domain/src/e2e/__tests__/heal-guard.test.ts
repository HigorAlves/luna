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
      ["test(", "test.skip(", "`skip`"],
      ["test(", "test.fixme(", "`fixme`"],
      ["test(", "test.only(", "`only`"],
      ["test(", "test.describe.skip(", "`skip`"],
      ['  await page.goto("/cart");', '  test.fail();\n  await page.goto("/cart");', "`fail`"],
      ['  await page.goto("/cart");', '  test.skip(true, "flaky");\n  await page.goto("/cart");', "`skip`"],
      ['  await page.goto("/cart");', '  test["skip"]();\n  await page.goto("/cart");', "`skip`"],
      ['  await page.goto("/cart");', '  const { skip } = test;\n  await page.goto("/cart");', "`skip`"],
      ['  await page.goto("/cart");', '  test.describe.configure({ retries: 3 });\n  await page.goto("/cart");', "`retries`"],
      ['  await page.goto("/cart");', '  try { await page.goto("/cart"); } catch {}', "try"],
      ['  await page.click("#apply");', '  await page.click("#apply").catch(() => {});', ".catch("],
    ] as const) {
      expect(refused(BEFORE.replace(from, to)), to).toContain(word);
    }
  });

  it("reads a string, a template and a regular expression as text, not as code", () => {
    const before = spec('  await page.fill("#q", "expect(1).toBe(2) // not a comment");\n  await page.fill("#r", `test.skip( ${1} )`);\n  await expect(page.locator("#out")).toHaveText(/it\'s (done|ok)\\)/i);');
    expect(healGuard(before, before.replace('"#q"', '"[name=q]"'))).toEqual({ ok: true });
    expect(refused(before.replace("(done|ok)", "(done|ok|failed)"), before)).toMatch(/changed an assertion/);
  });

  it("reads a regular expression after an arrow and after `return`, so its quote hides no assertion", () => {
    for (const helper of ["const quoted = (s) => /['\"]/.test(s);", "function quoted(s) { return /it's/.test(s); }"]) {
      const before = spec(`  ${helper}\n  await expect(page.locator(".a")).toHaveText("x");`);
      expect(refused(before.replace('"x"', '"y"'), before), helper).toMatch(/changed an assertion/);
    }
  });

  it("does not read a word of a selector as code", () => {
    const after = BEFORE.replace('page.click("#apply")', 'page.locator("a.skip-link, .only, button.fail").first().click()');
    expect(healGuard(BEFORE, after)).toEqual({ ok: true });
  });

  it("refuses an assertion that no longer runs: after a return, in a branch, in a callback or in a hook", () => {
    const line = '  await expect(page.locator(".total")).toHaveText("$90.00");';
    expect(refused(BEFORE.replace(line, `  return;\n${line}`))).toContain("`return`");
    for (const moved of [
      `  if (false) {\n  ${line}\n  }`,
      '  if (false) await expect(page.locator(".total")).toHaveText("$90.00");',
      `  page.on("pageerror", async () => {\n  ${line}\n  });`,
      '  false && (await expect(page.locator(".total")).toHaveText("$90.00"));',
    ]) {
      expect(refused(BEFORE.replace(line, moved)), moved).toMatch(/where an assertion runs/);
    }
    const hook = BEFORE.replace(`${line}\n`, "").replace(/\n$/, `\ntest.afterEach(async ({ page }) => {\n${line}\n});\n`);
    expect(refused(hook)).toMatch(/changed an assertion|where an assertion runs/);
  });

  it("refuses an assertion that is no longer awaited, or whose failure a wrapper takes", () => {
    const call = 'expect(page.locator(".total")).toHaveText("$90.00")';
    for (const loose of [`  ${call};`, `  void ${call};`, `  await Promise.allSettled([${call}]);`, `  await Promise.race([${call}, page.waitForTimeout(1)]);`]) {
      expect(refused(BEFORE.replace(`  await ${call};`, loose)), loose).toMatch(/where an assertion runs/);
    }
    const both = spec(`  await Promise.all([\n    page.waitForURL("/done"),\n    ${call},\n  ]);`);
    expect(healGuard(both, both.replace('"/done"', '"**/done"'))).toEqual({ ok: true });
    expect(refused(both.replace("Promise.all(", "Promise.allSettled("), both)).toMatch(/where an assertion runs/);
  });

  it("refuses a swapped `try`: the count is equal, but the assertion is now inside it", () => {
    const before = spec('  try { await page.click("#cookie"); } catch {}\n  await expect(page.locator(".a")).toHaveText("x");');
    const after = spec('  await page.click("#cookie");\n  try { await expect(page.locator(".a")).toHaveText("x"); } catch {}');
    expect(refused(after, before)).toMatch(/where an assertion runs/);
  });

  it("refuses another value of a name that an assertion compares with", () => {
    const before = spec('  const want = "$90.00";\n  const { rows } = { rows: 3 };\n  await expect(page.locator(".total")).toHaveText(want);\n  await expect(page.locator("tr")).toHaveCount(rows);');
    expect(healGuard(before, before.replace('".total"', '"#total"'))).toEqual({ ok: true });
    expect(refused(before.replace('const want = "$90.00"', "const want = /.*/"), before)).toContain("`want`");
    expect(refused(before.replace("rows: 3", "rows: 0"), before)).toContain("`rows`");
    expect(refused(before.replace("  await expect(page.locator(\".total\"))", "  { const want = /.*/;\n  await expect(page.locator(\".total\"))").replace("toHaveText(want);", "toHaveText(want); }"), before)).toMatch(/`want`|where an assertion runs/);
  });

  it("refuses a subject that is a fixed value, and a locator that also matches something else", () => {
    const before = spec('  await expect(await page.locator(".t").textContent()).toBe("$90");');
    expect(healGuard(before, before.replace('".t"', '"#t"'))).toEqual({ ok: true });
    expect(refused(before.replace('await page.locator(".t").textContent()', '"$90"'), before)).toMatch(/fixed value/);
    expect(refused(BEFORE.replace('page.locator(".total")', 'page.locator(".total").or(page.locator("body"))'))).toContain(".or(");
  });

  it("refuses a page that the spec itself makes, and matchers that it replaces", () => {
    for (const forged of [
      '  await page.route("**/cart", (route) => route.fulfill({ body: "$90.00" }));',
      '  await page.setContent("<p class=total>$90.00</p>");',
      '  await page.evaluate(() => { document.querySelector(".total").textContent = "$90.00"; });',
      '  expect.extend({ toHaveText() { return { pass: true, message: () => "" }; } });',
    ]) {
      expect(refused(BEFORE.replace('  await page.click("#apply");', `  await page.click("#apply");\n${forged}`)), forged).toMatch(/added/);
    }
  });

  it("keeps the wait out of the matcher: a longer wait goes before the assertion", () => {
    expect(refused(BEFORE.replace(".not.toBeVisible()", ".not.toBeVisible({ timeout: 15000 })"))).toMatch(/changed an assertion.*before the assertion/);
    const after = BEFORE.replace('  await expect(page.locator(".total"))', '  await page.locator(".total").waitFor({ timeout: 15000 });\n  await page.waitForFunction(() => document.readyState === "complete");\n  await expect(page.locator(".total"))');
    expect(healGuard(BEFORE, after)).toEqual({ ok: true });
  });

  it("lets the function of a poll change, never what the poll must give, nor an assertion inside a retried block", () => {
    const before = spec('  await expect.poll(() => page.locator(".row").count(), { timeout: 5000 }).toBe(3);\n  await expect(async () => {\n    await expect(page.locator(".a")).toHaveText("x");\n  }).toPass();');
    expect(healGuard(before, before.replace('".row"', '"tr.row"').replace("5000", "9000").replace('".a"', '"#a"'))).toEqual({ ok: true });
    expect(refused(before.replace(".toBe(3)", ".toBe(0)"), before)).toMatch(/changed an assertion/);
    expect(refused(before.replace('toHaveText("x")', 'toHaveText("y")'), before)).toMatch(/changed an assertion/);
  });

  it("allows what the spec already had", () => {
    const before = spec('  try { await page.click("#cookie-ok", { timeout: 1000 }); } catch {}\n  await expect(page).toHaveTitle("Cart");');
    expect(healGuard(before, before.replace('"#cookie-ok"', '"#accept"'))).toEqual({ ok: true });
  });
});
