import { describe, expect, it } from "vitest";

import { areaOf } from "../../api/stream.ts";
import { GitHubActivityKind, GitHubActivityQuery, GitHubSeenInput, PrBlockerKind, PrLineCommentInput, PrResolveInput, PrUpdateBranchInput } from "../github.ts";

const SHA = "a".repeat(40);

describe("GitHubActivityQuery", () => {
  it("takes nothing", () => {
    expect(GitHubActivityQuery.parse({})).toEqual({});
  });

  it("takes all three and coerces the limit", () => {
    const q = GitHubActivityQuery.parse({ since: "2026-01-02T03:04:05+02:00", limit: "20", cursor: "abc" });
    expect(q).toEqual({ since: "2026-01-02T03:04:05+02:00", limit: 20, cursor: "abc" });
  });

  it("refuses a limit out of range and a since that is not a time", () => {
    expect(GitHubActivityQuery.safeParse({ limit: 0 }).success).toBe(false);
    expect(GitHubActivityQuery.safeParse({ limit: 201 }).success).toBe(false);
    expect(GitHubActivityQuery.safeParse({ since: "yesterday" }).success).toBe(false);
  });
});

describe("GitHubSeenInput", () => {
  it("takes a time with an offset", () => {
    expect(GitHubSeenInput.safeParse({ at: "2026-01-02T03:04:05Z" }).success).toBe(true);
    expect(GitHubSeenInput.safeParse({ at: "2026-01-02T03:04:05.123+02:00" }).success).toBe(true);
  });

  it("refuses another key", () => {
    expect(GitHubSeenInput.safeParse({ at: "2026-01-02T03:04:05Z", extra: 1 }).success).toBe(false);
  });
});

describe("PrLineCommentInput", () => {
  const full = { commitId: SHA, path: "src/a.ts", line: 4, side: "LEFT", startLine: 2, body: "why?" };

  it("takes a full input", () => {
    expect(PrLineCommentInput.parse(full)).toEqual(full);
  });

  it("defaults the side to RIGHT", () => {
    const { side: _side, startLine: _start, ...rest } = full;
    expect(PrLineCommentInput.parse(rest).side).toBe("RIGHT");
  });

  it("refuses a short commit, an empty body and another key", () => {
    expect(PrLineCommentInput.safeParse({ ...full, commitId: "abc123" }).success).toBe(false);
    expect(PrLineCommentInput.safeParse({ ...full, body: "  \n" }).success).toBe(false);
    expect(PrLineCommentInput.safeParse({ ...full, extra: 1 }).success).toBe(false);
  });
});

describe("PrUpdateBranchInput", () => {
  it("takes a full head and refuses a short one", () => {
    expect(PrUpdateBranchInput.safeParse({ expectedHead: SHA }).success).toBe(true);
    expect(PrUpdateBranchInput.safeParse({ expectedHead: "abc123" }).success).toBe(false);
  });
});

describe("PrResolveInput", () => {
  it("takes false, to open a thread again", () => {
    expect(PrResolveInput.parse({ resolved: false })).toEqual({ resolved: false });
  });
});

describe("the enums", () => {
  it("GitHubActivityKind holds the thirteen kinds", () => {
    expect(GitHubActivityKind.options).toHaveLength(13);
    expect(GitHubActivityKind.options).toEqual(expect.arrayContaining(["opened", "reviewed", "threads", "behind", "conflict"]));
  });

  it("PrBlockerKind holds the ten kinds", () => {
    expect(PrBlockerKind.options).toHaveLength(10);
  });
});

describe("the stream", () => {
  it("puts github.feed in the github area", () => {
    expect(areaOf("github.feed")).toBe("github");
  });
});
