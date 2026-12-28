// What a change set (RFC 0018) asks of the pipeline beyond the board's own buttons: an end that says what a ticket became and leaves Jira
// to the set, and an answer held to the gate it was written for.
import { TestPipeline } from "@hardness/testing/pipeline";
import type { DataSource } from "typeorm";
import { afterAll, beforeAll, beforeEach, describe, expect, it } from "vitest";

import { cardOf } from "@hardness/domain/shared";
import { TransitionError } from "@hardness/domain/tasks";
import { freshTestDatabase } from "@hardness/testing/database";
import { previewOn } from "@hardness/testing/policies";
import { StaleGateError } from "../pipeline.ts";
import { StubStages } from "../stages/stubs.ts";

let db: DataSource;
const stubs = new StubStages();
const page: Array<[string, string, string]> = [];

beforeAll(async () => {
  db = await freshTestDatabase();
});
afterAll(async () => {
  await db.destroy();
});
beforeEach(async () => {
  await db.query("truncate tasks cascade");
  stubs.reset();
  page.length = 0;
});
const make = () => new TestPipeline(db, stubs.runnerFor, { inline: true, policies: previewOn, hasConfig: () => true, comment: async (...said) => void page.push(said) });

describe("a ticket that ends as split into tickets of their own", () => {
  it("says which ones it became, on its card, in its history and on its page, and makes none of them a part of it", async () => {
    const pipeline = make();
    const origin = await pipeline.createTask({ title: "Everything", repoPath: "/r/app" });
    const csv = await pipeline.createTask({ title: "CSV", repoPath: "/r/app" });
    const pdf = await pipeline.createTask({ title: "PDF", repoPath: "/r/app", stack: { dependsOn: [csv.id] } });
    expect(await pipeline.archive(origin.id, "split", { quiet: true, splitInto: [csv.id, pdf.id] })).toMatchObject({ state: "archived", archiveReason: "split" });
    expect(cardOf(await pipeline.get(origin.id)).splitInto).toEqual([csv.id, pdf.id]);
    const events = await pipeline.events(origin.id);
    expect(events.find((e) => e.kind === "card.split")?.payload).toEqual({ children: 2, via: "changes" });
    expect(events.find((e) => e.kind === "transition")?.payload).toMatchObject({ to: "archived", archiveReason: "split", quiet: true });
    expect(page).toEqual([[origin.id, "Split into 2 tickets. Each one has its own pull request.\n\n1. CSV\n2. PDF (after part 1)", expect.any(String)]]);
    expect(cardOf(await pipeline.get(csv.id)).splitFrom).toBeUndefined();
  });

  it("keeps nothing of it when the ticket ended before", async () => {
    const pipeline = make();
    const origin = await pipeline.createTask({ title: "Everything", repoPath: "/r/app" });
    const csv = await pipeline.createTask({ title: "CSV", repoPath: "/r/app" });
    await pipeline.archive(origin.id, "cancelled");
    await expect(pipeline.archive(origin.id, "split", { splitInto: [csv.id] })).rejects.toBeInstanceOf(TransitionError);
    expect(cardOf(await pipeline.get(origin.id)).splitInto).toBeUndefined();
    expect(page).toEqual([]);
  });

  it("is an ordinary end with no such words when a person archives it", async () => {
    const pipeline = make();
    const task = await pipeline.createTask({ title: "Everything", repoPath: "/r/app" });
    await pipeline.archive(task.id, "cancelled");
    expect((await pipeline.events(task.id)).find((e) => e.kind === "transition")?.payload).not.toHaveProperty("quiet");
  });
});

describe("an answer to the questions of a gate", () => {
  it("goes to the gate it names, and to no other", async () => {
    stubs.plan("triage", { outcome: "needs_input", detail: { questions: [{ question: "Which format?", recommended: null }] } });
    const pipeline = make();
    const task = await pipeline.createTask({ title: "Export", repoPath: "/r/app" });
    await pipeline.start(task.id);
    const [gate] = await pipeline.approvals(task.id);
    expect(gate).toMatchObject({ kind: "awaiting_answers", decision: null });
    await expect(pipeline.answer(task.id, { "Which format?": "CSV" }, { gate: "00000000-0000-4000-8000-000000000000" })).rejects.toBeInstanceOf(StaleGateError);
    expect((await pipeline.approvals(task.id))[0]).toMatchObject({ decision: null });
    await pipeline.answer(task.id, { "Which format?": "CSV" }, { gate: gate!.id });
    expect((await pipeline.approvals(task.id))[0]).toMatchObject({ decision: "answered", response: { answers: { "Which format?": "CSV" } } });
  });
});
