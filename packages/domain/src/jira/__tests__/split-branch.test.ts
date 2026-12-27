import type { JiraLink } from "@hardness/contracts";
import { describe, expect, it } from "vitest";

import { partBranchOf, splitBranchOf } from "../jira-link.ts";

const jira = { key: "DISC-290", url: "https://acme.atlassian.net/browse/DISC-290", issueType: "Story" } as JiraLink;
const origin = { id: "11111111-aaaa-4aaa-8aaa-aaaaaaaaaaaa", title: "Export orders", route: "feature", jira, source: null };

describe("the branch the parts of a split are named from", () => {
  it("is the ticket's key under the type of the work, not Jira's issue type", () => {
    expect(splitBranchOf(origin)).toBe("feat/DISC-290");
    expect(splitBranchOf({ ...origin, record: { kind: "bug" } })).toBe("fix/DISC-290");
    expect(splitBranchOf({ ...origin, record: { kind: "docs" } })).toBe("docs/DISC-290");
  });

  it("is the repository's own pattern when it has one", () => {
    expect(splitBranchOf(origin, "team/{key}-{slug}")).toBe("team/DISC-290-export-orders");
  });

  it("is none for a card with no Jira ticket", () => {
    expect(splitBranchOf({ ...origin, jira: null })).toBeNull();
  });

  it("is the part's own branch for a part that is split again", () => {
    const part = { ...origin, card: { splitBranch: "feat/DISC-290", splitPart: { n: 2 } } };
    expect(partBranchOf(part)).toBe("feat/DISC-290-part-2");
    expect(splitBranchOf(part)).toBe("feat/DISC-290-part-2");
  });
});
