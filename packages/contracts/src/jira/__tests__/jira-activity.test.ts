import { describe, expect, it } from "vitest";

import { areaOf } from "../../api/stream.ts";
import { JiraActivityQuery, JiraOutcomeKind, JiraSeenInput } from "../jira.ts";

describe("JiraActivityQuery", () => {
  it("takes nothing", () => {
    expect(JiraActivityQuery.parse({})).toEqual({});
  });

  it("takes all four", () => {
    const query = { since: "2026-12-01T10:00:00Z", site: "acme.atlassian.net", limit: 20, cursor: "abc" };
    expect(JiraActivityQuery.parse(query)).toEqual(query);
  });

  it("coerces a limit from a query string", () => {
    expect(JiraActivityQuery.parse({ limit: "20" }).limit).toBe(20);
  });

  it("refuses a limit of 0 and of 201", () => {
    expect(JiraActivityQuery.safeParse({ limit: 0 }).success).toBe(false);
    expect(JiraActivityQuery.safeParse({ limit: 201 }).success).toBe(false);
  });

  it("refuses a since that is not a time", () => {
    expect(JiraActivityQuery.safeParse({ since: "yesterday" }).success).toBe(false);
  });
});

describe("JiraSeenInput", () => {
  it("takes a time with an offset", () => {
    expect(JiraSeenInput.parse({ at: "2026-12-01T10:00:00.250+02:00" })).toEqual({ at: "2026-12-01T10:00:00.250+02:00" });
  });

  it("refuses another key", () => {
    expect(JiraSeenInput.safeParse({ at: "2026-12-01T10:00:00Z", extra: 1 }).success).toBe(false);
  });
});

describe("JiraOutcomeKind", () => {
  it("holds the seven kinds", () => {
    expect(JiraOutcomeKind.options).toEqual(["intake.brief", "intake.declined", "intake.held", "intake.compliance", "intake.drafted", "site.failed", "site.back"]);
  });
});

describe("areaOf", () => {
  it("puts jira.activity in the jira area", () => {
    expect(areaOf("jira.activity")).toBe("jira");
  });
});
