import { describe, expect, it } from "vitest";

import { splitLinkType, textVersion } from "../jira-text.ts";
import type { JiraText } from "../jira-types.ts";

const text = (over: Partial<JiraText> = {}): JiraText => ({ summary: "Login page", description: "Users sign in.", labels: ["luna", "web"], priority: "High", media: [], loses: [], ...over });

describe("the version of an issue's text", () => {
  it("is the same for the same text, whatever the order of its labels", () => {
    expect(textVersion(text())).toBe(textVersion(text({ labels: ["web", "luna"] })));
  });

  it("changes with each part an edit can write, and with a picture added or taken away", () => {
    const others = [text({ summary: "Login" }), text({ description: "Users sign in" }), text({ labels: ["luna"] }), text({ priority: null }), text({ media: [{ type: "mediaSingle" }] })];
    expect(new Set([text(), ...others].map(textVersion)).size).toBe(6);
  });
});

describe("the link of a breakdown", () => {
  const type = (name: string, inward = name, outward = name) => ({ id: name, name, inward, outward });

  it("is the site's own split type when it has one", () => {
    expect(splitLinkType([type("Blocks"), type("Relates"), type("Issue split", "split from", "split to")])?.name).toBe("Issue split");
  });

  it("finds a renamed split type by its words", () => {
    expect(splitLinkType([type("Relates"), type("Breakdown", "is split from", "is split to")])?.name).toBe("Breakdown");
  });

  it("is a plain relation without one, and nothing on a site with neither", () => {
    expect(splitLinkType([type("Blocks"), type("Relates", "relates to", "relates to")])?.name).toBe("Relates");
    expect(splitLinkType([type("Blocks", "is blocked by", "blocks")])).toBeNull();
  });
});
