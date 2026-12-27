import assert from "node:assert/strict";
import { test } from "node:test";

import { renderEmailField } from "../../src/ui/EmailField.ts";

test("the label is tied to the input and the hint describes it", () => {
  const html = renderEmailField({ value: "", hint: "We send the receipt here" });
  assert.ok(html.includes('<label for="email">'), html);
  assert.ok(html.includes('id="email"'), html);
  assert.ok(html.includes('aria-describedby="email-hint"'), html);
});

test("an error marks the input invalid and is announced", () => {
  const html = renderEmailField({ value: "x", hint: "We send the receipt here", error: "Enter an email like name@example.com" });
  assert.ok(html.includes('aria-invalid="true"'), html);
  assert.ok(html.includes('aria-describedby="email-hint email-error"'), html);
  assert.ok(html.includes('role="alert"'), html);
});
