import type { DataSource } from "typeorm";
import { afterAll, beforeAll, beforeEach, describe, expect, it } from "vitest";

import { type ChangeInput, type ChangeSet, ChangeSetInput, type ChangeSource, JiraSettings } from "@hardness/contracts";
import { cardOf } from "@hardness/domain/shared";
import { jiraOf } from "@hardness/domain/jira";
import { freshTestDatabase } from "@hardness/testing/database";
import { ACME, type FakeJiraOptions, siteSet } from "@hardness/testing/jira";
import { memoryChangeSetStore } from "@hardness/testing/memory-change-set-store";
import { TestPipeline } from "@hardness/testing/pipeline";
import { PREVIEW_ON } from "@hardness/testing/policies";
import { NoPullError } from "@application/github/pulls.ts";
import { JiraError } from "@application/jira/jira.ts";
import { JiraIssues } from "@application/jira/jira-issues.ts";
import { JiraMapping } from "@application/jira/jira-mapping.ts";
import { JiraSync } from "@application/jira/jira-sync.ts";
import { KeyedLock } from "@application/jira/keyed-lock.ts";
import { StubStages } from "@application/pipeline/stages/stubs.ts";
import { GitHubError, NoAccountError } from "@application/shared/github.ts";
import { Refusal } from "@application/tickets/refusal.ts";
import { Sessions } from "@application/tickets/sessions.ts";
import type { ChangeGitHub } from "../change-ports.ts";
import { ChangeSets } from "../change-sets.ts";

let db: DataSource;
const stubs = new StubStages();
beforeAll(async () => {
  db = await freshTestDatabase();
});
afterAll(async () => {
  await db.destroy();
});
beforeEach(async () => {
  await db.query("truncate tasks cascade");
  stubs.reset();
});

const TYPES = [
  { id: "1", name: "Epic", subtask: false, level: 1 },
  { id: "2", name: "Story", subtask: false, level: 0 },
];
const CLOSE = { "To Do": [{ id: "9", name: "Close", to: { name: "Closed", categoryKey: "done" } }], Closed: [] };
const SESSION: ChangeSource = { kind: "session", id: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa", label: "Export" };

/** GitHub with one repository: its branches, its pull request 42 with one thread, and what was written there. */
function fakeHub() {
  const writes: string[] = [];
  const state = { login: "ana", branches: ["main", "feat/csv"], open: null as { url: string; number: number; isDraft: boolean } | null };
  const url = (n: number) => `https://github.com/acme/app/pull/${n}`;
  const github: ChangeGitHub = {
    viewer: async (repo) => (repo === "acme/app" ? { login: state.login, teams: [] } : Promise.reject(new NoAccountError(`no account is chosen for ${repo}`))),
    defaultBranch: async () => "main",
    branchHead: async (_repo, branch) => (state.branches.includes(branch) ? "abc" : null),
    lookup: async () => state.open,
    detail: async (repo, number) =>
      number === 42
        ? ({ repo, number, state: "open", facts: { title: "CSV export", url: url(42) }, threads: [{ id: "T1", path: "src/csv.ts", line: 7, resolved: false, outdated: false, comments: [{ author: "ben", body: "Why?", at: "" }, { author: "ben", body: "Quote the commas", at: "" }] }], reviews: [], files: [] } as unknown as Awaited<ReturnType<ChangeGitHub["detail"]>>)
        : Promise.reject(new NoPullError(repo, number)),
    comment: async (repo, number, body) => (writes.push(`comment ${repo}#${number}: ${body}`), { id: "1", url: url(number) }) as never,
    reply: async (repo, number, thread, body) => (writes.push(`reply ${repo}#${number} ${thread}: ${body}`), { id: "2", url: url(number) }) as never,
    openBranch: async ({ repo, branch, base, title }) => (writes.push(`open ${repo} ${branch} into ${base}: ${title}`), (state.open = { url: url(43), number: 43, isDraft: false })),
  };
  return { github, writes, state };
}

/** A pipeline whose events feed the Jira sync, the machine's Jira over a fake site, and the change sets over both. */
function wire(over: Partial<FakeJiraOptions> = {}) {
  const set = siteSet({
    [ACME]: {
      issues: [
        { key: "PLAT-1", summary: "Export", description: "All the formats", parent: "PLAT-9", level: 0 },
        { key: "PLAT-9", summary: "Reports", issueType: "Epic", level: 1 },
      ],
      transitions: CLOSE,
      issueTypes: TYPES,
      linkTypes: [{ id: "1", name: "Issue split", inward: "split from", outward: "split to" }],
      ...over,
    },
  });
  const jira = set.fakes[ACME]!;
  const policy = { ...PREVIEW_ON, jira: { project: "PLAT", intake: null, on: { archived: "Closed" }, comments: "milestones" as const, fields: {}, branch: "{type}/{key}" } };
  const page: Array<[string, string]> = [];
  const told: string[] = [];
  let sync: JiraSync;
  const pipeline = new TestPipeline(db, stubs.runnerFor, { inline: true, hasConfig: () => true, jiraSites: () => [ACME], policies: { for: async () => policy }, onEvent: (event) => void sync.handle(event), comment: async (id, text) => void page.push([id, text]) });
  sync = new JiraSync({ pipeline, sites: set.sites, enabled: () => true });
  const mapping = new JiraMapping({ sites: set.sites, settings: () => JiraSettings.parse({}), repoOf: async () => null, policies: { for: async () => policy } });
  const issues = new JiraIssues({ sites: set.sites, mapping, pipeline, start: async (id) => pipeline.start(id), resolveRepo: async () => null, checkouts: async () => [], repoOf: async () => null, locks: new KeyedLock() });
  const store = memoryChangeSetStore();
  const hub = fakeHub();
  const sessions = new Sessions(pipeline);
  let at = Date.parse("2026-12-01T12:00:00Z");
  const changes = new ChangeSets({ store, pipeline, jira: issues, sessions, github: hub.github, comment: async (id, text) => void page.push([id, text]), projectOf: async (id) => (id === "p1" ? { repo: null } : null), changed: (id) => void told.push(id), now: () => new Date((at += 1000)) });
  /** The ticket of PLAT-1 on the board. */
  const export1 = async () => {
    const [row] = await issues.import({ issues: [{ site: ACME, key: "PLAT-1" }], start: false }, { home: { repo: "github.com/acme/app", repoPath: "/r/app" } });
    if (!row?.ok) throw new Error("not imported");
    return pipeline.get(row.taskId);
  };
  const propose = (rows: ChangeInput[], more: Record<string, unknown> = {}, from = SESSION) => changes.propose(ChangeSetInput.parse({ title: "Agreed", why: "It is too big", rows, ...more }), from);
  const all = (s: ChangeSet) => s.rows.map((row) => row.id);
  const apply = (s: ChangeSet, rows = all(s), more: Record<string, unknown> = {}) => changes.apply(s.id, { hash: s.hash, rows, ...more });
  return { ...set, jira, pipeline, sync, issues, store, changes, page, told, hub, sessions, export1, propose, apply };
}
const refused = async (promise: Promise<unknown>): Promise<Refusal> => {
  const error = await promise.then(() => null, (e: unknown) => e);
  expect(error).toBeInstanceOf(Refusal);
  return error as Refusal;
};
const states = (s: ChangeSet) => s.rows.map((row) => row.state);
const create = (ref: string, over: Record<string, unknown> = {}) => ({ kind: "create", ref, title: ref.toUpperCase(), description: `The ${ref} export`, criteria: [`writes ${ref}`], after: [], ...over }) as ChangeInput;

describe("a proposal", () => {
  it("shows what each row would do, from the board and from Jira, and writes nothing", async () => {
    const w = wire();
    const task = await w.export1();
    const set = await w.propose([{ kind: "edit", on: { ticket: task.id }, title: "Export as CSV", description: "CSV alone", labels: ["export"] }, { kind: "move", on: { issue: { key: "PLAT-1" } }, to: "closed" }]);
    expect(set).toMatchObject({ state: "open", from: SESSION, replaces: null, decidedAt: null });
    expect(set.rows[0]).toMatchObject({
      id: "1", kind: "edit", state: "open", made: null,
      on: { ticket: { id: task.id, title: "Export" }, issue: { site: ACME, key: "PLAT-1", status: "To Do" } },
      fields: [{ field: "title", before: "Export", after: "Export as CSV" }, { field: "description", before: "All the formats", after: "CSV alone" }, { field: "labels", before: [], after: ["export"] }],
    });
    expect(set.rows[1]).toMatchObject({ kind: "move", on: { ticket: { id: task.id } }, from: "To Do", to: "Closed" });
    expect(w.jira.writes).toEqual([]);
    expect((await w.changes.list({ state: "waiting" })).map((s) => s.id)).toEqual([set.id]);
    expect(set).not.toHaveProperty("home");
    expect(set.rows[0]).not.toHaveProperty("guard");
  });

  it("puts new tickets where the original is: under its epic, as its type, linked to it", async () => {
    const w = wire();
    const task = await w.export1();
    const set = await w.propose([create("csv"), create("pdf", { after: ["csv"] })], { of: { ticket: task.id } });
    expect(set.rows[1]).toMatchObject({ kind: "create", title: "PDF", after: ["csv"], linkTo: "PLAT-1", issue: { site: ACME, project: "PLAT", type: "Story", parent: "PLAT-9" } });
    const under = await w.propose([create("csv")], { of: { issue: { key: "PLAT-9" } } });
    expect(under.rows[0]).toMatchObject({ linkTo: null, issue: { type: "Story", parent: "PLAT-9" } });
    const board = await w.propose([create("csv")], { place: { project: "p1" } });
    expect(board.rows[0]).toMatchObject({ linkTo: null, issue: null });
  });

  it("says every reason why it cannot stand, by row, and keeps nothing", async () => {
    const w = wire();
    const task = await w.export1();
    const error = await refused(
      w.propose([
        { kind: "edit", on: { ticket: task.id }, title: "Export" },
        { kind: "move", on: { ticket: task.id }, to: "Done" },
        { kind: "answer", on: { ticket: task.id }, answers: [{ question: "Which?", answer: "CSV" }] },
        { kind: "comment", on: { issue: { key: "PLAT-404" } }, body: "Hello", listNew: false },
        { kind: "comment", on: { ticket: task.id }, body: "The key is AKIAIOSFODNN7EXAMPLE", listNew: false },
        { kind: "archive", on: { issue: { key: "PLAT-9" } }, reason: "not_needed" },
      ]),
    );
    expect(error).toMatchObject({ status: 400, code: "changes_invalid" });
    expect(error.extra.problems).toEqual([
      "row 1: it changes nothing",
      "row 2: PLAT-1 takes no transition to Done now",
      "row 3: Export asks nothing now",
      expect.stringMatching(/^row 4: .*PLAT-404/),
      "row 5: it holds something that reads as a secret",
      "row 6: PLAT-9 is not on the board, so there is nothing to archive",
    ]);
    expect(await w.changes.list({ state: "all" })).toEqual([]);
  });

  it("does not close an epic that is broken into stories", async () => {
    const w = wire();
    const error = await refused(w.propose([create("csv"), { kind: "move", on: { issue: { key: "PLAT-9" } }, to: "Closed" }], { of: { issue: { key: "PLAT-9" } } }));
    expect(error.extra.problems).toEqual(["row 2: PLAT-9 is an epic: it stays open while its new tickets are built"]);
  });

  it("holds a new issue to the project's create form", async () => {
    const w = wire({ fields: [{ id: "customfield_7", name: "Team", required: true, hasDefault: false, type: "string", items: null, custom: null, allowed: null }] });
    const error = await refused(w.propose([create("csv")], { of: { issue: { key: "PLAT-1" } } }));
    expect(error.extra.problems).toEqual(["row 1: Team is required"]);
  });

  it("answers the card that waits when the same session sends the same words again", async () => {
    const w = wire();
    const task = await w.export1();
    const note = (body: string, more: Record<string, unknown> = {}, from = SESSION) => w.propose([{ kind: "comment", on: { ticket: task.id }, body, listNew: false }], more, from);
    const first = await note("one");
    expect((await note("one")).id).toBe(first.id);
    expect((await note("one", {}, { ...SESSION, id: "s2" })).id).not.toBe(first.id);
    // A client that lost the answer sends the same call: the card it replaced is replaced already.
    const better = await note("two", { replaces: first.id });
    expect((await note("two", { replaces: first.id })).id).toBe(better.id);
    // One that is over is no answer: the user is asked again.
    await w.changes.dismiss(better.id);
    expect((await note("two")).id).not.toBe(better.id);
  });

  it("has three sets of a session wait at most, and takes the place of one of its own", async () => {
    const w = wire();
    const task = await w.export1();
    const note = (body: string, more = {}, from = SESSION) => w.propose([{ kind: "comment", on: { ticket: task.id }, body, listNew: false }], more, from);
    const first = await note("one");
    await note("two");
    await note("three");
    expect(await refused(note("four"))).toMatchObject({ status: 409, code: "changes_full" });
    const again = await note("one, better", { replaces: first.id });
    expect(await w.changes.get(first.id)).toMatchObject({ state: "replaced" });
    expect(await refused(note("other", { replaces: again.id }, { ...SESSION, id: "s2" }))).toMatchObject({ status: 409, code: "changes_closed" });
    expect(await note("other", {}, { ...SESSION, id: "s2" })).toMatchObject({ state: "open" });
    expect(await w.changes.list({ session: "s2" })).toHaveLength(1);
  });
});

describe("an apply", () => {
  it("writes an edit to Jira and to the board, and a person's click makes the text theirs", async () => {
    const w = wire();
    const task = await w.export1();
    await w.pipeline.noteSessionEdit(task.id, ["title"]);
    const set = await w.propose([{ kind: "edit", on: { ticket: task.id }, title: "Export as CSV", criteria: ["writes CSV"] }]);
    const done = await w.apply(set);
    expect(done).toMatchObject({ state: "applied", decidedAt: expect.any(String), rows: [{ state: "applied", message: null }] });
    expect(w.jira.writes).toEqual([["editFields", "PLAT-1", { summary: "Export as CSV" }]]);
    expect(await w.pipeline.get(task.id)).toMatchObject({ title: "Export as CSV", criteria: ["writes CSV"], editedBySession: null });
    expect(w.told.at(-1)).toBe(set.id);
  });

  it("keeps what the ticket holds of the issue's own fields when it edits the description", async () => {
    const w = wire();
    const task = await w.export1();
    const sections = "\n\n## Acceptance\n\nKeeps the header";
    await w.pipeline.update(task.id, { description: `All the formats${sections}` });
    const set = await w.propose([{ kind: "edit", on: { ticket: task.id }, description: "CSV alone" }]);
    expect(set.rows[0]).toMatchObject({ message: null, fields: [{ field: "description", before: "All the formats", after: "CSV alone" }] });
    await w.apply(set);
    expect((await w.pipeline.get(task.id)).description).toBe(`CSV alone${sections}`);
    expect((await refused(w.propose([{ kind: "edit", on: { ticket: task.id }, description: "CSV alone" }]))).extra.problems).toEqual(["row 1: it changes nothing"]);

    await w.pipeline.update(task.id, { description: "Written on the board" });
    const own = await w.propose([{ kind: "edit", on: { ticket: task.id }, description: "PDF too" }]);
    expect(own.rows[0]!.message).toBe("the ticket on the board has a description of its own, which this replaces too");
    await w.apply(own);
    expect((await w.pipeline.get(task.id)).description).toBe("PDF too");
  });

  it("breaks a story into tickets of their own, says so on it, closes it, and has Jira told once", async () => {
    const w = wire();
    const task = await w.export1();
    const set = await w.propose(
      [
        create("csv"),
        create("pdf", { after: ["csv"] }),
        { kind: "comment", on: { ticket: task.id }, body: "Split up.", listNew: true },
        { kind: "move", on: { ticket: task.id }, to: "Closed" },
        { kind: "archive", on: { ticket: task.id }, reason: "split" },
      ],
      { of: { ticket: task.id } },
    );
    const done = await w.apply(set);
    await w.sync.idle();
    expect(states(done)).toEqual(["applied", "applied", "applied", "applied", "applied"]);
    expect(w.jira.writes).toEqual([
      ["createIssue", "PLAT", "Story", "CSV", "The csv export\n\n## Criteria\n- [ ] writes csv", { parent: "PLAT-9" }],
      ["linkIssues", "Issue split", "PLAT-1", "PLAT-500"],
      ["createIssue", "PLAT", "Story", "PDF", "The pdf export\n\n## Criteria\n- [ ] writes pdf", { parent: "PLAT-9" }],
      ["linkIssues", "Issue split", "PLAT-1", "PLAT-501"],
      ["comment", "PLAT-1", "Split up.\n\n- [PLAT-500](https://acme.atlassian.net/browse/PLAT-500) CSV\n- [PLAT-501](https://acme.atlassian.net/browse/PLAT-501) PDF"],
      ["transition", "PLAT-1", "9", null],
    ]);
    const [csv, pdf] = done.rows.map((row) => row.made?.ticket);
    expect(await w.pipeline.get(csv!)).toMatchObject({ state: "draft", title: "CSV", repoPath: "/r/app", criteria: ["writes csv"] });
    expect(jiraOf(await w.pipeline.get(csv!))?.key).toBe("PLAT-500");
    expect(cardOf(await w.pipeline.get(pdf!))).toMatchObject({ dependsOn: [csv] });
    const origin = await w.pipeline.get(task.id);
    expect(origin).toMatchObject({ state: "archived", archiveReason: "split" });
    expect(cardOf(origin).splitInto).toEqual([csv, pdf]);
  });

  it("does only the ticked rows, and skips the others for good", async () => {
    const w = wire();
    const task = await w.export1();
    const set = await w.propose([{ kind: "comment", on: { ticket: task.id }, body: "Not needed.", listNew: false }, { kind: "archive", on: { ticket: task.id }, reason: "not_needed" }]);
    expect(states(await w.apply(set, ["2"]))).toEqual(["skipped", "applied"]);
    await w.sync.idle();
    expect(w.jira.writes).toEqual([]);
    expect(await w.pipeline.get(task.id)).toMatchObject({ state: "archived", archiveReason: "cancelled" });
  });

  it("makes new tickets on the board alone when there is no Jira project, one for each row however often it is asked", async () => {
    const w = wire();
    const set = await w.propose([create("csv")]);
    const [first, second] = await Promise.allSettled([w.apply(set), w.apply(set)]);
    expect([first.status, second.status].sort()).toEqual(["fulfilled", "rejected"]);
    expect(await w.apply(set)).toMatchObject({ state: "applied" });
    expect((await w.pipeline.list()).map((t) => [t.title, t.state])).toEqual([["CSV", "draft"]]);
    expect(w.jira.writes).toEqual([]);
  });

  it("sends nothing when the card is not the one that was shown, or a row is none of its own", async () => {
    const w = wire();
    const set = await w.propose([create("csv")]);
    expect(await refused(w.changes.apply(set.id, { hash: "other", rows: ["1"] }))).toMatchObject({ status: 409, code: "changes_moved", extra: { current: { id: set.id } } });
    expect(await refused(w.apply(set, ["1", "7"]))).toMatchObject({ status: 400, code: "unknown_row" });
    expect(await w.changes.get(set.id)).toMatchObject({ state: "open" });
    await w.changes.dismiss(set.id);
    expect(await refused(w.apply(set))).toMatchObject({ status: 409, code: "changes_closed" });
    expect(await refused(w.changes.apply("00000000-0000-4000-8000-000000000000", { hash: "x", rows: ["1"] }))).toMatchObject({ status: 404 });
  });

  it("sends nothing when one row is out of date, and says which", async () => {
    const w = wire();
    const task = await w.export1();
    const set = await w.propose([
      { kind: "comment", on: { ticket: task.id }, body: "New words.", listNew: false },
      { kind: "edit", on: { ticket: task.id }, title: "Export as CSV" },
      { kind: "move", on: { ticket: task.id }, to: "Closed" },
    ]);
    w.jira.issues.get("PLAT-1")!.summary = "Export, by hand";
    w.jira.issues.get("PLAT-1")!.status = "Blocked";
    const error = await refused(w.apply(set));
    expect(error).toMatchObject({ status: 409, code: "changes_stale" });
    const current = error.extra.current as ChangeSet;
    expect(current).toMatchObject({ state: "open" });
    expect(current.rows.map((row) => row.message)).toEqual([null, "the text of PLAT-1 changed in Jira since", "PLAT-1 is at Blocked now, not at To Do"]);
    expect(w.jira.writes).toEqual([]);
  });

  it("holds an edit to the board's text too", async () => {
    const w = wire();
    const task = await w.pipeline.createTask({ title: "Local", repoPath: "/r/app" });
    const set = await w.propose([{ kind: "edit", on: { ticket: task.id }, title: "Local, better" }]);
    await w.pipeline.update(task.id, { title: "By hand" });
    expect(((await refused(w.apply(set))).extra.current as ChangeSet).rows[0]!.message).toBe("the title of Local changed on the board since");
    expect((await w.pipeline.get(task.id)).title).toBe("By hand");
  });

  it("stops at a row that Jira refused, does not end the ticket, and goes on from there on another try", async () => {
    const w = wire();
    const task = await w.export1();
    const set = await w.propose([create("csv"), { kind: "archive", on: { ticket: task.id }, reason: "split" }], { of: { ticket: task.id } });
    const { linkIssues } = w.jira;
    w.jira.linkIssues = () => Promise.reject(new JiraError("no permission to link", 403));
    const partial = await w.apply(set);
    expect(partial).toMatchObject({ state: "partial", rows: [{ state: "failed", message: "no permission to link", made: { key: "PLAT-500", ticket: null } }, { state: "held" }] });
    expect((await w.pipeline.get(task.id)).state).toBe("draft");
    w.jira.linkIssues = linkIssues;
    const done = await w.apply(partial);
    expect(states(done)).toEqual(["applied", "applied"]);
    expect(w.jira.writes.filter((write) => write[0] === "createIssue")).toHaveLength(1);
  });

  it("never sends a new issue again when nobody knows that it was made", async () => {
    const w = wire();
    const set = await w.propose([create("csv"), create("pdf")], { of: { issue: { key: "PLAT-1" } } });
    const { createIssue } = w.jira;
    let calls = 0;
    w.jira.createIssue = async (...args) => {
      if (++calls === 1) throw new JiraError("the answer never came");
      return createIssue(...args);
    };
    const after = await w.apply(set);
    expect(states(after)).toEqual(["unknown", "applied"]);
    expect(after).toMatchObject({ state: "applied" });
    expect(await w.apply(set)).toMatchObject({ state: "applied" });
    expect(calls).toBe(2);
  });

  it("makes no ticket that waits for one that was not made", async () => {
    const w = wire();
    const set = await w.propose([create("csv"), create("pdf", { after: ["csv"] })], { of: { issue: { key: "PLAT-1" } } });
    const { createIssue } = w.jira;
    w.jira.createIssue = () => Promise.reject(new JiraError("bad", 400));
    const partial = await w.apply(set);
    expect(states(partial)).toEqual(["failed", "held"]);
    w.jira.createIssue = createIssue;
    expect(states(await w.apply(partial, ["2"]))).toEqual(["skipped", "applied"]);
  });

  it("does not send an edit or a move again that went through after all", async () => {
    const w = wire();
    const task = await w.export1();
    const set = await w.propose([{ kind: "edit", on: { ticket: task.id }, title: "Export as CSV" }, { kind: "move", on: { ticket: task.id }, to: "Closed" }]);
    const { editFields } = w.jira;
    w.jira.editFields = async (...args) => {
      await editFields(...args);
      throw new JiraError("the answer never came");
    };
    const partial = await w.apply(set);
    expect(partial).toMatchObject({ state: "partial", rows: [{ state: "failed", message: expect.stringContaining("it may have been made") }, { state: "held" }] });
    w.jira.issues.get("PLAT-1")!.status = "Closed";
    const writes = w.jira.writes.length;
    expect(states(await w.apply(partial))).toEqual(["applied", "applied"]);
    expect(w.jira.writes).toHaveLength(writes);
    expect((await w.pipeline.get(task.id)).title).toBe("Export as CSV");
  });

  it("says when a new ticket went in without its link, or without its draft", async () => {
    const w = wire({ linkTypes: [] });
    const task = await w.export1();
    const loose = await w.apply(await w.propose([create("csv")], { of: { ticket: task.id } }));
    expect(loose).toMatchObject({ state: "applied", rows: [{ message: expect.stringContaining("is not linked to PLAT-1"), made: { key: "PLAT-500", ticket: expect.any(String) } }] });
    w.issues.import = async () => [{ site: ACME, key: "PLAT-501", ok: false, error: "held_safety", message: "PLAT-501 is held by the safety screen: it makes no ticket" }];
    const held = await w.apply(await w.propose([create("pdf")], { of: { issue: { key: "PLAT-9" } } }));
    expect(held).toMatchObject({ state: "applied", rows: [{ message: "PLAT-501 is held by the safety screen: it makes no ticket", made: { key: "PLAT-501", ticket: null } }] });
  });

  it("does not archive a ticket that moved on since", async () => {
    const w = wire();
    const task = await w.pipeline.createTask({ title: "Local", repoPath: "/r/app", criteria: ["works"] });
    const set = await w.propose([{ kind: "archive", on: { ticket: task.id }, reason: "not_needed" }]);
    await w.pipeline.start(task.id);
    const error = await refused(w.apply(set));
    expect((error.extra.current as ChangeSet).rows[0]!.message).toMatch(/^Local is at \w+ now, not at /);
    expect((await w.pipeline.get(task.id)).state).toBe("awaiting_approval");
  });

  it("writes on the ticket's own page when it has no issue", async () => {
    const w = wire();
    const task = await w.pipeline.createTask({ title: "Local", repoPath: "/r/app" });
    await w.apply(await w.propose([{ kind: "comment", on: { ticket: task.id }, body: "Not needed.", listNew: false }]));
    expect(w.page).toEqual([[task.id, "Not needed."]]);
  });

  it("does not write a part's change on the issue that all the parts share", async () => {
    const w = wire();
    const origin = await w.export1();
    const part = await w.pipeline.createTask({ title: "Part", repoPath: "/r/app", jira: jiraOf(origin), noJiraDetection: true, stack: { splitFrom: origin.id, splitPart: { n: 1, of: 2 } } });
    const set = await w.propose([{ kind: "edit", on: { ticket: part.id }, title: "Part, better" }]);
    expect(set.rows[0]).toMatchObject({ on: { issue: null } });
    await w.apply(set);
    expect(w.jira.writes).toEqual([]);
    expect((await w.pipeline.get(part.id)).title).toBe("Part, better");
  });
});

describe("the gates after triage", () => {
  const asked = async (w: ReturnType<typeof wire>) => {
    stubs.plan("triage", { outcome: "needs_input", detail: { questions: [{ question: "Which format?", recommended: "CSV" }, { question: "How big?", recommended: null }] } });
    const task = await w.pipeline.createTask({ title: "Local", repoPath: "/r/app", criteria: ["works"] });
    await w.pipeline.start(task.id);
    return task.id;
  };
  const planned = async (w: ReturnType<typeof wire>) => {
    const task = await w.pipeline.createTask({ title: "Local", repoPath: "/r/app", criteria: ["works"] });
    await w.pipeline.start(task.id);
    expect((await w.pipeline.get(task.id)).state).toBe("awaiting_approval");
    return task.id;
  };

  it("answers every question of the open gate, by its id or its words", async () => {
    const w = wire();
    const id = await asked(w);
    const [gate] = await w.pipeline.approvals(id);
    const short = await refused(w.propose([{ kind: "answer", on: { ticket: id }, answers: [{ question: "Which format?", answer: "CSV" }] }]));
    expect(short.extra.problems).toEqual(['row 1: no answer to "How big?"']);
    const set = await w.propose([{ kind: "answer", on: { ticket: id }, answers: [{ question: `${gate!.id}#2`, answer: "1 GB" }, { question: "which format? ", answer: "CSV" }] }]);
    expect(set.rows[0]).toMatchObject({ answers: [{ question: "Which format?", answer: "CSV" }, { question: "How big?", answer: "1 GB" }] });
    expect(states(await w.apply(set))).toEqual(["applied"]);
    expect((await w.pipeline.approvals(id))[0]).toMatchObject({ decision: "answered", response: { answers: { "Which format?": "CSV", "How big?": "1 GB" } } });
  });

  it("sends a plan back with the note", async () => {
    const w = wire();
    const id = await planned(w);
    const [gate] = await w.pipeline.approvals(id);
    await w.apply(await w.propose([{ kind: "send_back", on: { ticket: id }, note: "Do CSV first" }]));
    expect((await w.pipeline.approvals(id)).find((a) => a.id === gate!.id)).toMatchObject({ decision: "sent_back", reason: "Do CSV first" });
  });

  it("approves the plan it showed, and not the one that took its place", async () => {
    const w = wire();
    const id = await planned(w);
    const set = await w.propose([{ kind: "approve_plan", on: { ticket: id } }]);
    expect(set.rows[0]).toMatchObject({ kind: "approve_plan", plan: { steps: expect.any(Number) } });
    await w.pipeline.decide(id, "changes_requested", "again");
    expect((await w.pipeline.get(id)).state).toBe("awaiting_approval");
    const error = await refused(w.apply(set));
    expect((error.extra.current as ChangeSet).rows[0]!.message).toBe("the gate of Local was answered since");
    const now = await w.propose([{ kind: "approve_plan", on: { ticket: id } }], { replaces: set.id });
    expect(states(await w.apply(now))).toEqual(["applied"]);
    expect((await w.pipeline.approvals(id)).filter((a) => a.decision === "approved" && a.kind === "awaiting_approval")).toHaveLength(1);
  });
});

describe("a set that is put away, or that a stop cut off", () => {
  it("is dismissed whole, and one that was applied in part keeps what it did", async () => {
    const w = wire();
    const open = await w.propose([create("csv")]);
    expect(await w.changes.dismiss(open.id)).toMatchObject({ state: "dismissed", decidedAt: expect.any(String), rows: [{ state: "skipped" }] });
    expect(await w.changes.dismiss(open.id)).toMatchObject({ state: "dismissed" });
    const set = await w.propose([create("csv"), create("pdf")], { of: { issue: { key: "PLAT-1" } } });
    const { createIssue } = w.jira;
    w.jira.createIssue = async (...args) => (args[2] === "PDF" ? Promise.reject(new JiraError("bad", 400)) : createIssue(...args));
    await w.apply(set);
    expect(await w.changes.dismiss(set.id)).toMatchObject({ state: "applied", rows: [{ state: "applied" }, { state: "skipped" }] });
    expect(await refused(w.changes.dismiss(set.id))).toMatchObject({ status: 409, code: "changes_closed" });
  });

  it("is settled at the next start: what may have been made is not made again, and the rest can be", async () => {
    const w = wire();
    const cut = await w.propose([create("csv"), create("pdf")], { of: { issue: { key: "PLAT-1" } } });
    const kept = (await w.store.take(cut.id, "open"))!;
    await w.store.save({ ...kept, rows: kept.rows.map((row, i) => ({ ...row, state: i === 0 ? ("sending" as const) : ("held" as const) })) });
    const early = await w.propose([create("ui")]);
    await w.store.take(early.id, "open");
    await w.changes.recover();
    const after = (await w.changes.get(cut.id))!;
    expect(after).toMatchObject({ state: "partial", rows: [{ state: "unknown", message: expect.stringContaining("look in Jira") }, { state: "held" }] });
    expect(await w.changes.get(early.id)).toMatchObject({ state: "open", rows: [{ state: "open" }] });
    expect(states(await w.apply(after, ["2"]))).toEqual(["unknown", "applied"]);
  });
});

describe("the ticket that a session holds, handed over", () => {
  const take = { sessionId: SESSION.id, agent: "claude-code" as const, client: "luna-notch" };
  /** A ticket that the session holds and gave a new description. */
  async function holding() {
    const w = wire();
    const { id } = await w.pipeline.createTask({ title: "Export", description: "All the formats", criteria: ["writes CSV"], repoPath: "/r/app" });
    await w.sessions.take(id, take);
    await w.pipeline.noteSessionEdit(id, ["description"], SESSION.id);
    await w.pipeline.update(id, { description: "CSV alone" }, null, SESSION.id);
    return { ...w, id };
  }

  it("shows the whole text that the stages start on, and what the session wrote over", async () => {
    const w = await holding();
    const set = await w.propose([{ kind: "hand_off", branch: "feat/csv", note: "The parser is done" }]);
    expect(set.rows[0]).toMatchObject({ kind: "hand_off", on: { ticket: { id: w.id } }, title: "Export", description: "CSV alone", criteria: ["writes CSV"], changed: [{ field: "description", before: "All the formats" }], branch: "feat/csv", note: "The parser is done" });
    expect((await w.pipeline.get(w.id)).state).toBe("in_session");
  });

  it("is proposed by its session alone", async () => {
    const w = await holding();
    const row = { kind: "hand_off" } as const;
    for (const from of [{ ...SESSION, id: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb" }, { ...SESSION, kind: "terminal" as const }]) expect((await refused(w.propose([row], {}, from))).extra.problems).toEqual(["row 1: this session holds no ticket to hand over"]);
  });

  it("is not proposed when the machine has nothing to start it in", async () => {
    const w = wire();
    const { id } = await w.pipeline.createTask({ title: "Export", repo: "github.com/acme/other" });
    await w.sessions.take(id, take);
    expect((await refused(w.propose([{ kind: "hand_off" }]))).extra.problems).toEqual(["row 1: the machine has no checkout of github.com/acme/other"]);
  });

  it("goes to the stages on the user's click, with the branch and the note", async () => {
    const w = await holding();
    const done = await w.apply(await w.propose([{ kind: "hand_off", branch: "feat/csv", note: "The parser is done" }]));
    expect(done).toMatchObject({ state: "applied", rows: [{ state: "applied", message: null }] });
    const task = await w.pipeline.get(w.id);
    expect(task).toMatchObject({ session: null, handoff: { branch: "feat/csv", note: "The parser is done" } });
    expect(["draft", "in_session"]).not.toContain(task.state);
  });

  it("is refused when the text changed since it was shown, or when the session holds it no more", async () => {
    const w = await holding();
    const set = await w.propose([{ kind: "hand_off" }]);
    await w.pipeline.update(w.id, { title: "Export, now" });
    const error = await refused(w.apply(set));
    expect(error).toMatchObject({ code: "changes_stale", message: "row 1: the title of Export changed on the board since" });
    expect((await w.pipeline.get(w.id)).state).toBe("in_session");
    await w.sessions.release(w.id, { force: true });
    expect((await refused(w.apply(set))).message).toBe("row 1: no session holds Export any more");
    await w.sessions.take(w.id, { ...take, sessionId: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb" });
    expect((await refused(w.apply(set))).message).toBe("row 1: another session holds Export now");
  });

  it("is not made twice when its answer was lost", async () => {
    const w = await holding();
    const set = await w.propose([{ kind: "hand_off" }]);
    const { handoff } = w.sessions;
    w.sessions.handoff = async (...args) => (await handoff.apply(w.sessions, args), Promise.reject(new Error("the connection dropped")));
    const cut = await w.apply(set);
    expect(cut).toMatchObject({ state: "partial", rows: [{ state: "failed", message: "the connection dropped" }] });
    w.sessions.handoff = async () => Promise.reject(new Error("asked again"));
    expect(await w.apply(cut)).toMatchObject({ state: "applied" });
  });

  it("says that a ticket which waits for others did not start", async () => {
    const w = wire();
    const first = await w.pipeline.createTask({ title: "Parser", repoPath: "/r/app" });
    const { id } = await w.pipeline.createTask({ title: "Export", repoPath: "/r/app", stack: { dependsOn: [first.id] } });
    await w.sessions.take(id, take);
    const done = await w.apply(await w.propose([{ kind: "hand_off" }]));
    expect(done.rows[0]).toMatchObject({ state: "applied", message: "it is a draft on the board, and starts once the tickets it waits for are done" });
  });
});

describe("what goes to GitHub", () => {
  const PR = { repo: "acme/app", number: 42 };
  const open = { kind: "pr_open", repo: "acme/app", branch: "feat/csv", title: "CSV export", body: "Writes CSV" } as const;

  it("shows where each goes, what it answers, and the account that writes it", async () => {
    const w = wire();
    const set = await w.propose([open, { kind: "pr_comment", pr: PR, body: "Ready" }, { kind: "pr_reply", pr: PR, thread: "T1", body: "Done" }]);
    const pr = { ...PR, title: "CSV export", url: "https://github.com/acme/app/pull/42" };
    expect(set.rows).toMatchObject([
      { kind: "pr_open", repo: "acme/app", branch: "feat/csv", base: "main", title: "CSV export", body: "Writes CSV", as: "ana" },
      { kind: "pr_comment", pr, body: "Ready", as: "ana" },
      { kind: "pr_reply", pr, thread: { id: "T1", path: "src/csv.ts", line: 7, last: { author: "ben", body: "Quote the commas" } }, body: "Done", as: "ana" },
    ]);
    expect(w.hub.writes).toEqual([]);
    const done = await w.apply(set);
    expect(done).toMatchObject({ state: "applied", rows: [{ made: { key: "acme/app#43", url: "https://github.com/acme/app/pull/43", ticket: null } }, { made: null }, { made: null }] });
    expect(w.hub.writes).toEqual(["open github.com/acme/app feat/csv into main: CSV export", "comment acme/app#42: Ready", "reply acme/app#42 T1: Done"]);
  });

  it("says every reason why it cannot stand", async () => {
    const w = wire();
    const error = await refused(
      w.propose([
        { ...open, branch: "main" },
        { ...open, branch: "feat/pdf" },
        { ...open, base: "release" },
        { ...open, repo: "acme/secret" },
        { kind: "pr_comment", pr: { ...PR, number: 7 }, body: "Ready" },
        { kind: "pr_comment", pr: PR, body: " /ship " },
        { kind: "pr_reply", pr: PR, thread: "T9", body: "Done" },
      ]),
    );
    expect(error.extra.problems).toEqual([
      "row 1: main is the default branch of acme/app: work on a branch of its own",
      "row 2: acme/app has no branch feat/pdf on GitHub: push it first",
      "row 3: acme/app has no branch release on GitHub to open it into",
      "row 4: no account is chosen for acme/secret",
      expect.stringMatching(/^row 5: .*acme\/app#7/),
      "row 6: a comment that is only /ship is the release approval: the user writes it on GitHub",
      "row 7: acme/app#42 has no review thread T9: pr_read names them",
    ]);
    w.hub.state.open = { url: "u", number: 43, isDraft: false };
    expect((await refused(w.propose([open]))).extra.problems).toEqual(["row 1: feat/csv has an open pull request already: acme/app#43"]);
  });

  it("does not write as another account than the one that was shown", async () => {
    const w = wire();
    const set = await w.propose([{ kind: "pr_comment", pr: PR, body: "Ready" }]);
    w.hub.state.login = "bot";
    expect((await refused(w.apply(set))).message).toBe("row 1: acme/app is written to as bot now, not as ana");
    expect(w.hub.writes).toEqual([]);
  });

  it("never sends a comment again when nobody knows that it was made, and says where to look", async () => {
    const w = wire();
    const set = await w.propose([{ kind: "pr_comment", pr: PR, body: "Ready" }]);
    w.hub.github.comment = async () => Promise.reject(new GitHubError("the connection dropped"));
    expect(await w.apply(set)).toMatchObject({ state: "applied", rows: [{ state: "unknown", message: "the connection dropped: look on GitHub before you do it again" }] });
  });

  it("can be tried again after GitHub refused it", async () => {
    const w = wire();
    const set = await w.propose([{ kind: "pr_comment", pr: PR, body: "Ready" }]);
    const { comment } = w.hub.github;
    w.hub.github.comment = async () => Promise.reject(new GitHubError("Forbidden", 403));
    const cut = await w.apply(set);
    expect(cut).toMatchObject({ state: "partial", rows: [{ state: "failed", message: "Forbidden" }] });
    w.hub.github.comment = comment;
    expect(await w.apply(cut)).toMatchObject({ state: "applied" });
  });

  it("opens one pull request for a branch, also when the answer to the first try was lost", async () => {
    const w = wire();
    const set = await w.propose([open]);
    const { openBranch } = w.hub.github;
    w.hub.github.openBranch = async (input) => (await openBranch(input), Promise.reject(new GitHubError("the connection dropped")));
    const cut = await w.apply(set);
    expect(cut).toMatchObject({ state: "partial", rows: [{ state: "failed" }] });
    expect(await w.apply(cut)).toMatchObject({ state: "applied", rows: [{ made: { key: "acme/app#43" }, message: "acme/app#43 was open already for feat/csv" }] });
    expect(w.hub.writes).toHaveLength(1);
  });
});
