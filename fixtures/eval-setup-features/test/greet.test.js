import assert from "node:assert/strict";
import { test } from "node:test";

import { greet } from "../src/greet.js";

test("greet reads the greeting word from .env", () => {
  assert.equal(greet("Ada"), "hello, Ada");
});
