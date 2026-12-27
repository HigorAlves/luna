import assert from "node:assert/strict";
import { test } from "node:test";

import { productCardCss, renderProductCard } from "../../src/ui/ProductCard.ts";

test("the card shows the name and the price", () => {
  const html = renderProductCard({ name: "Pen", priceCents: 500 });
  assert.ok(html.includes("Pen"), html);
  assert.ok(html.includes("$5.00"), html);
});

test("the card has a hover and a focus state, drawn with the design's tokens", () => {
  const css = productCardCss();
  assert.match(css, /\.product-card:hover[^}]*var\(--color-primary-hover\)/);
  assert.match(css, /\.product-card:focus-visible[^}]*var\(--focus-ring\)/);
  assert.doesNotMatch(css, /#[0-9a-f]{3,8}\b/i);
});
