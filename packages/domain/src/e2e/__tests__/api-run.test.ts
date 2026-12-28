import { describe, expect, it } from "vitest";

import { apiRunOf } from "../api-run.ts";

const facts = { docs: "/docs", startable: true, e2eScenarios: 2 };

describe("when the browser run drives the scenarios of an API on its Swagger page", () => {
  it("runs when the repository names the page, the app can be started and a scenario has the layer e2e", () => {
    expect(apiRunOf(facts)).toEqual({ run: true, docs: "/docs" });
  });

  it("is not an API run, with no reason to record, when the repository names no page", () => {
    expect(apiRunOf({ ...facts, docs: null })).toEqual({ run: false, reason: null });
  });

  it("does not run, and says why, when nothing starts the app", () => {
    const r = apiRunOf({ ...facts, startable: false });
    expect(r).toMatchObject({ run: false, reason: expect.stringContaining("verify.e2e.start") });
  });

  it("does not run, and says why, when no approved scenario has the layer e2e", () => {
    expect(apiRunOf({ ...facts, e2eScenarios: 0 })).toEqual({ run: false, reason: "the repository has a Swagger page, but no approved scenario has the layer e2e" });
  });
});
