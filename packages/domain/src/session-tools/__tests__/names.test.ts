import { describe, expect, it } from "vitest";

import { issueNamed, jiraProjectNamed, pullNamed } from "../names.ts";

describe("what an agent calls a thing", () => {
  it("reads a pull request by its name or its link, on github.com alone", () => {
    for (const text of ["acme/app#42", " github.com/acme/app#42 ", "https://github.com/acme/app/pull/42", "https://github.com/acme/app/pull/42/files"]) expect(pullNamed(text)).toEqual({ repo: "acme/app", number: 42 });
    for (const text of ["", "42", "acme/app#0", "../app#42", "acme/..#42", "https://evil.test/acme/app/pull/42", "acme/app/pull/42"]) expect(pullNamed(text)).toBeNull();
  });

  it("reads an issue by its key, its site and key, or its link", () => {
    expect(issueNamed("plat-12")).toEqual({ key: "PLAT-12" });
    for (const text of ["acme.atlassian.net/PLAT-12", "https://acme.atlassian.net/browse/PLAT-12", "https://Acme.atlassian.net/browse/PLAT-12?focusedCommentId=1"]) expect(issueNamed(text)).toEqual({ site: "acme.atlassian.net", key: "PLAT-12" });
    for (const text of ["", "PLAT", "the PLAT-12 issue", "acme/PLAT-12", "PLAT-12 OR 1=1"]) expect(issueNamed(text)).toBeNull();
  });

  it("reads a Jira project by its key, with its site or without", () => {
    expect(jiraProjectNamed("PLAT")).toEqual({ project: "PLAT" });
    expect(jiraProjectNamed("acme.atlassian.net/plat")).toEqual({ site: "acme.atlassian.net", project: "PLAT" });
    for (const text of ["", "PLAT-12", "a b", "acme/PLAT"]) expect(jiraProjectNamed(text)).toBeNull();
  });
});
