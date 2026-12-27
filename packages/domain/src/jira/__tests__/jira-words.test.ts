import { ArchiveReason, TaskState } from "@hardness/contracts";
import { describe, expect, it } from "vitest";

import { archivedNotice, contextAsk, mergedNotice, questionsComment } from "@domain/pipeline/notices.ts";
import { evidenceWords, jiraWords } from "../jira-words.ts";

describe("what the machine writes on a Jira ticket", () => {
  it("never names the machine, its board, an agent, a card id or a settings file", () => {
    const merged = { title: "Login", prUrl: "https://github.com/o/a/pull/7", mergedSha: "9c1f0e2a7b", howToVerify: "run the checks in luna.yaml" };
    const texts = [
      jiraWords.pickedUp,
      jiraWords.merged(merged),
      jiraWords.escalated(null),
      jiraWords.notPickedUp("needs production credentials"),
      jiraWords.brief([{ question: "Which bar?", recommended: "the global bar" }], "unclear"),
      ...TaskState.options.flatMap((state) => [jiraWords.needsYou(state), jiraWords.reminder(state, new Date("2026-10-28T12:00:00Z"))]),
      ...ArchiveReason.options.map(archivedNotice),
      mergedNotice(null, null),
      mergedNotice("1234abcd-0000", null),
      contextAsk(["repository", "reporter", "text"]).body,
      questionsComment([{ question: "Which?", recommended: null }]).body,
      ...evidenceWords([{ label: "Login", url: "https://x.example/1", attached: true }], 0),
    ];
    for (const text of texts) expect(text).not.toMatch(/luna|\bboard\b|\bagent\b|\btask #|\bcard\b|_/i);
  });

  it("says where to check a change only at a public address", () => {
    const at = (howToVerify: string | null) => jiraWords.merged({ title: "Login", prUrl: "https://github.com/o/a/pull/7", mergedSha: null, howToVerify });
    expect(at("https://preview.acme.com/login")).toBe("Merged: Login — https://github.com/o/a/pull/7.\n\nCheck it here: https://preview.acme.com/login");
    for (const internal of [null, "http://localhost:3000", "https://localhost:3000", "https://127.0.0.1/x", "files/qa/steps.jsonl", "run the checks in luna.yaml"]) expect(at(internal)).toBe("Merged: Login — https://github.com/o/a/pull/7.");
  });

  it("lists the evidence, and says it is attached only when all of it is", () => {
    const a = { label: "Login", url: "https://x.example/1", attached: true };
    const b = { label: "Error [x](y)", url: "https://x.example/2", attached: false };
    expect(evidenceWords([], 0)).toEqual([]);
    expect(evidenceWords([a], 0)).toEqual(["", "Test evidence, attached to this ticket:", "- [Login](https://x.example/1)"]);
    expect(evidenceWords([a, b], 3)).toEqual(["", "Test evidence:", "- [Login](https://x.example/1)", "- [Error x (y)](https://x.example/2)", "- 3 more on the pull request"]);
  });
});
