import { describe, expect, it } from "vitest";

import { showsKnownSecret } from "../known-secret.ts";

const values = { DATABASE_URL: "postgres://app:hunter2-prod@db/app", DEBUG: "true", PIN: "1234" };

describe("whether a text on the film shows a secret that the machine gave the app", () => {
  it("does when the value is there, with any label and however the text recognition split or cased it", () => {
    expect(showsKnownSecret("build id: postgres://app:hunter2-prod@db/app", values)).toBe(true);
    expect(showsKnownSecret("build id:\npostgres://app: Hunter2-prod\n@db/app", values)).toBe(true);
    expect(showsKnownSecret(encodeURIComponent(values.DATABASE_URL), values)).toBe(true);
  });

  it("does not for another text, nor for a value so short that a page shows it by chance", () => {
    expect(showsKnownSecret("Total: $90.00", values)).toBe(false);
    expect(showsKnownSecret("true 1234", values)).toBe(false);
    expect(showsKnownSecret("anything", {})).toBe(false);
  });
});
