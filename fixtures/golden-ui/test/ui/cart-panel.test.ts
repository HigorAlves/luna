import assert from "node:assert/strict";
import { test } from "node:test";

import { renderCartPanel } from "../../src/ui/CartPanel.ts";

test("an empty cart says so, politely", () => {
  const html = renderCartPanel({ items: [] });
  assert.ok(html.includes("Your cart is empty"), html);
  assert.ok(html.includes('role="status"'), html);
});

test("an error is announced and drawn with the error token", () => {
  const html = renderCartPanel({ items: [], error: "We could not load your cart" });
  assert.ok(html.includes('role="alert"'), html);
  assert.ok(html.includes("We could not load your cart"), html);
  assert.ok(html.includes("var(--color-error)"), html);
});
