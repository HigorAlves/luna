import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { type AgentToken, type ChangeSet, type ChangeSetInput, type ChangeSource, type PullRequest, type Task, type TaskDetail, columnOf } from "@hardness/contracts";
import { SiteRequiredError } from "@application/jira/jira.ts";
import { Refusal } from "@application/tickets/refusal.ts";
import type { SessionReads, SessionToolsOptions } from "../ports.ts";
import { SessionTools } from "../session-tools.ts";

const SITE = "acme.atlassian.net";
const A = "0b9f2a4e-3f0f-4d35-9f1e-0d6a3f1f7a11";
const B = "0b9f2a4e-3f0f-4d35-9f1e-0d6a3f1f7a12";
const SET = "0b9f2a4e-3f0f-4d35-9f1e-0d6a3f1f7a99";
const NOW = new Date("2026-12-27T12:00:00.000Z");
const CALLER: AgentToken = { id: "tok1", label: "Claude Code in app", session: "s1", createdAt: "", expiresAt: "", lastUsedAt: null };
const TERMINAL: AgentToken = { ...CALLER, id: "tok2", label: "My terminal", session: null };

const task = (over: Partial<Task> = {}): Task => {
  const state = over.state ?? "awaiting_approval";
  return {
    id: A, title: "Resume a run", description: "Use --resume.", criteria: [], state, column: columnOf(state, null, null), route: "feature", identifier: "LUNA-14", projectRef: { id: "p1", name: "Luna", prefix: "LUNA", hue: 1 }, labelRefs: [], manualPriority: "none",
    source: { kind: "luna", by: "person" }, editedBySession: [], jira: null, session: null, record: null, waitingOnYou: true, running: false, queued: false, reason: null, hold: null, spentUsd: null, workedMs: null, retries: { total: 0 }, lastRun: null, gate: null, buildPhase: null,
    activity: null, shipWait: null, failedCheck: null, repo: "github.com/acme/app", branch: "feat/resume", splitInto: [], dependsOn: [], createdAt: "2026-12-20T12:00:00.000Z", updatedAt: "2026-12-27T10:00:00.000Z", ...over,
  } as unknown as Task;
};
const pr = { repo: "acme/app", number: 42, title: "Resume a run", author: "ana", headRef: "feat/resume", baseRef: "main", isDraft: false, reviewDecision: null, checks: { state: "passing", passed: 1, total: 1, failed: [], all: [] }, body: null } as unknown as PullRequest;
const jira = (key: string) => ({ key, url: `https://${SITE}/browse/${key}`, site: SITE, status: "To Do" }) as Task["jira"];

const STEPS = [{ id: "c1", taskId: A, text: "Parse", done: true, order: 1, seq: 4 }, { id: "c2", taskId: A, text: "Write", done: false, order: 2, seq: 5 }];

/** The tools over places that answer, each of which a test can change. */
function wire({ tasks = [task()], reads = {}, waitMs = 1000, ...over }: { tasks?: Task[]; reads?: Partial<SessionReads>; waitMs?: number } & Partial<Omit<SessionToolsOptions, "reads">> = {}) {
  const asked: string[] = [];
  const note = <T>(name: string, value: T) => (async (...args: unknown[]) => (asked.push([name, ...args.filter((a) => a !== undefined)].join(" ")), value)) as (...args: never[]) => Promise<T>;
  const all: SessionReads = {
    tickets: async () => tasks.map((t) => ({ task: t, since: new Date("2026-12-27T11:00:00.000Z") })),
    detail: note("detail", { stageRuns: [], approvals: [], events: [], artifacts: [], reports: { build: null, verify: null }, ship: null, pr: null, plan: null, tests: null, criteriaStatus: [], questions: [], engines: [] } as unknown as TaskDetail),
    comments: note("comments", []),
    subtasks: async () => STEPS,
    timeline: note("timeline", { since: "", totals: { wallMs: 0, agentsMs: 0, onYouMs: 0, waitingForStartMs: 0, notTriagedMs: 0 }, stages: [], next: null, movesBack: 0, nextCursor: null } as never),
    livePr: note("livePr", { pr: null, at: null, problems: [] }),
    diff: note("diff", { base: "a", head: "b", files: [{ path: "src/run.ts", status: "M", added: 1, removed: 0 }] } as never),
    projects: async () => [{ id: "p1", name: "Luna", prefix: "LUNA" }],
    pulls: () => ({ prs: [pr], error: null }),
    pull: note("pull", { repo: "acme/app", number: 42, state: "open", facts: pr, threads: [], reviews: [], files: [], comments: [] } as never),
    patch: note("patch", { path: "src/run.ts", previousPath: null, patch: "+resume()", truncated: false }),
    backlog: async () => [{ id: "b1", title: "Dark mode", text: "At night", repo: null, demand: 1, size: "M", stale: false, blockedBy: [] } as never],
    jiraSearch: note("jiraSearch", [{ key: "PLAT-12", summary: "Export", status: "To Do", issueType: "Story", url: "", site: SITE }]),
    jira: {
      siteNamed: (site) => site ?? SITE,
      detail: note("issue", { site: SITE, key: "PLAT-12", summary: "Export", status: "To Do", issueType: "Story", priority: null, labels: [], assignee: null, taskId: null, dueAt: null, description: "All the formats", comments: [] } as never),
      projects: async () => ({ projects: [{ site: SITE, id: "1", key: "PLAT", name: "Platform" }], sites: [] }),
      issueTypes: note("types", [{ id: "2", name: "Story", subtask: false, level: 0 }]),
      epics: note("epics", []),
      createFields: note("form", []),
      transitions: note("moves", []),
    },
    ...reads,
  };
  /** What was written on a ticket, in its order. */
  const wrote: unknown[] = [];
  const own: SessionToolsOptions["own"] = {
    pipeline: { noteSessionEdit: async (...args) => void wrote.push(["mark", ...args]), update: async (...args) => (wrote.push(["update", ...args]), null as never) },
    planner: {
      comment: async (id, body) => (wrote.push(["comment", id, body]), null as never),
      editSubtask: async (...args) => (wrote.push(["step", ...args]), null as never),
    },
    sessions: { report: async (id, { reportKey: _key, ...input }) => (wrote.push(["report", id, input]), null as never) },
  };
  let set: ChangeSet | null = null;
  const proposed: Array<{ input: ChangeSetInput; from: ChangeSource }> = [];
  const listeners = new Set<(id: string) => void>();
  const changes: SessionToolsOptions["changes"] = {
    propose: async (input, from) => {
      proposed.push({ input, from });
      return (set = { id: SET, title: input.title, why: input.why, from, state: "open", hash: "h", createdAt: "", decidedAt: null, replaces: null, rows: [] });
    },
    get: async (id) => (id === SET ? set : null),
    list: async ({ session } = {}) => (set && set.from.id === session ? [set] : []),
  };
  /** What the user does with the card. */
  const decide = (over: Partial<ChangeSet>) => {
    set = { ...set!, ...over };
    for (const listen of listeners) listen(SET);
  };
  const tools = new SessionTools({ reads: all, own, changes, onChange: (listen) => (listeners.add(listen), () => listeners.delete(listen)), redact: (text) => text.replaceAll("hunter2", "[secret:API]"), now: () => NOW, waitMs, ...over });
  const call = (name: string, args: Record<string, unknown> = {}, caller = CALLER, signal?: AbortSignal) => tools.call(name, args, caller, signal);
  return { tools, call, asked, proposed, decide, listeners, wrote };
}
const outside = (text: string): string => text.replace(/<untrusted-(\w+)[\s\S]*?<\/untrusted-\1>/g, "");

describe("the tools", () => {
  it("say what each takes and gives, and none of them applies anything", () => {
    const { tools } = wire();
    expect(tools.list.map((t) => t.name).sort()).toEqual(["backlog_list", "changes_propose", "changes_status", "jira_options", "jira_read", "jira_search", "luna_search", "pr_list", "pr_read", "task_check", "task_comment", "task_read", "task_status", "task_update", "ticket_list", "ticket_read", "work_status"]);
    expect(tools.list.filter((t) => !t.readOnly).map((t) => t.name)).toEqual(["changes_propose", "task_comment", "task_status", "task_check", "task_update"]);
    expect(tools.list.filter((t) => t.own).map((t) => t.name)).toEqual(["task_read", "task_comment", "task_status", "task_check", "task_update"]);
  });

  it("answer a wrong name, a wrong argument and a failure as a tool's error, in words", async () => {
    vi.spyOn(console, "error").mockImplementation(() => {});
    const { call } = wire({ reads: { backlog: async () => Promise.reject(new Error("the backlog is away")) } });
    expect(await call("changes_apply")).toEqual({ isError: true, text: "There is no tool changes_apply." });
    expect(await call("ticket_read")).toMatchObject({ isError: true, text: expect.stringContaining("ticket") });
    const failed = await call("backlog_list");
    expect(failed).toMatchObject({ isError: true, text: expect.stringContaining("the backlog is away") });
    // What failed may have quoted somebody.
    expect(outside(failed.text)).not.toContain("the backlog is away");
  });

  it("never give a secret of the machine, and use another mark each time", async () => {
    const { call } = wire({ tasks: [task({ description: "The key is hunter2" })] });
    const [one, two] = [await call("ticket_read", { ticket: "LUNA-14" }), await call("ticket_read", { ticket: "LUNA-14" })];
    expect(one.text).toContain("[secret:API]");
    expect(one.text).not.toContain("hunter2");
    const mark = (text: string) => /<untrusted-(\w+)/.exec(text)![1];
    expect(mark(one.text)).not.toBe(mark(two.text));
  });

  it("hold each agent to its own number of calls that reach Jira or GitHub", async () => {
    const { call } = wire();
    for (let n = 0; n < 20; n++) expect((await call("jira_search", { query: "export" })).isError).toBe(false);
    expect(await call("jira_search", { query: "export" })).toMatchObject({ isError: true, text: expect.stringContaining("a minute") });
    expect((await call("ticket_read", { ticket: "LUNA-14", sections: ["pr"] })).isError).toBe(true);
    expect((await call("ticket_read", { ticket: "LUNA-14" })).isError).toBe(false);
    expect((await call("jira_search", { query: "export" }, TERMINAL)).isError).toBe(false);
  });
});

describe("tickets", () => {
  const tasks = [task(), task({ id: B, identifier: "WEB-2", title: "Dark mode", projectRef: { id: "p2", name: "Site", prefix: "WEB", hue: 2 }, state: "draft", updatedAt: "2026-12-27T11:00:00.000Z", jira: jira("PLAT-12") } as Partial<Task>)];

  it("are listed newest first, by project, column and words", async () => {
    const { call } = wire({ tasks });
    const all = (await call("ticket_list")).text;
    expect(all.indexOf("WEB-2")).toBeLessThan(all.indexOf("LUNA-14"));
    for (const args of [{ project: "luna" }, { project: "Luna" }, { column: "plan" }, { query: "RESUME" }]) {
      const { text } = await call("ticket_list", args);
      expect(text).toContain("LUNA-14");
      expect(text).not.toContain("WEB-2");
    }
    expect((await call("ticket_list", { query: "nothing" })).text).toContain("No ticket fits.");
  });

  it("are found by number, by id, and by the Jira issue they hold", async () => {
    const { call } = wire({ tasks });
    for (const ticket of ["web-2", B, "PLAT-12", `${SITE}/PLAT-12`]) expect((await call("ticket_read", { ticket })).text).toContain(`WEB-2 · id ${B}`);
    expect(await call("ticket_read", { ticket: "PLAT-99" })).toMatchObject({ isError: true, text: "No ticket is called PLAT-99. jira_read reads an issue that is not on the board." });
  });

  it("ask which one when a name fits several", async () => {
    const { call } = wire({ tasks: [task(), task({ id: B, identifier: "LUNA-15", jira: jira("LUNA-14") })] });
    expect(await call("ticket_read", { ticket: "LUNA-14" })).toMatchObject({ isError: true, text: expect.stringContaining(B) });
    expect((await call("ticket_read", { ticket: `${SITE}/LUNA-14` })).text).toContain("LUNA-15");
  });

  it("read what the sections need, and nothing more", async () => {
    const { call, asked } = wire({ tasks });
    await call("ticket_read", { ticket: "LUNA-14", sections: ["comments"] });
    expect(asked).toEqual([`comments ${A}`]);
    asked.length = 0;
    await call("ticket_read", { ticket: "LUNA-14", sections: ["text", "parts"] });
    expect(asked).toEqual([]);
    const { text } = await call("ticket_read", { ticket: "LUNA-14", sections: ["text"], file: "src/run.ts" });
    expect(asked).toEqual([`diff ${A} src/run.ts`]);
    expect(text).toContain("src/run.ts +1 −0");
  });

  it("say which part could not be read, and give the others", async () => {
    const { call } = wire({ reads: { diff: async () => Promise.reject(new Error("it has no worktree")) } });
    const { isError, text } = await call("ticket_read", { ticket: "LUNA-14", sections: ["text", "diff"] });
    expect(isError).toBe(false);
    expect(text).toContain("Use --resume.");
    expect(text).toContain("it has no worktree");
  });

  it("in progress are on one page, with the pull request of each", async () => {
    const { call } = wire({ tasks: [...tasks, task({ id: "over", identifier: "LUNA-1", state: "archived" })] });
    const { text } = await call("work_status");
    expect(outside(text)).toContain("1 ticket in progress. 1 waits on the user.");
    expect(text).toContain("for 1h");
    expect(text).toContain("acme/app#42 · checks passing");
    expect(text).not.toContain("WEB-2");
    expect(text).not.toContain("LUNA-1 ");
  });
});

describe("the other places", () => {
  it("are searched together, and one that is away does not hide the rest", async () => {
    const { call } = wire({ reads: { jiraSearch: async () => Promise.reject(new Error("no token")) } });
    const { text } = await call("luna_search", { query: "resume" });
    expect(text).toContain("ticket · LUNA-14");
    expect(text).toContain("pull request · acme/app#42");
    expect(outside(text)).toContain("Not searched: Jira.");
    expect((await wire().call("luna_search", { query: "zebra" })).text).toContain("jira · ");
  });

  it("give one pull request, with one file's patch", async () => {
    const { call, asked } = wire();
    expect((await call("pr_read", { pr: "acme/app#42", file: "src/run.ts" })).text).toContain("+resume()");
    expect(asked).toEqual(["pull acme/app 42", "patch acme/app 42 src/run.ts"]);
    expect(await call("pr_read", { pr: "42" })).toEqual({ isError: true, text: "Name a pull request on github.com: owner/name#42." });
    expect((await call("pr_list", { repo: "ACME/app" })).text).toContain("acme/app#42");
    expect((await call("pr_list", { repo: "acme/other" })).text).toContain("No open pull request fits.");
  });

  it("say that GitHub was not read, instead of an empty list", async () => {
    const { call } = wire({ reads: { pulls: () => ({ prs: [], error: "no token" }) } });
    expect(await call("pr_list")).toMatchObject({ isError: true, text: expect.stringContaining("no token") });
  });

  it("never guess which site a bare key is on", async () => {
    const several = { siteNamed: (site?: string) => { if (site) return site; throw new SiteRequiredError([SITE, "beta.atlassian.net"]); } };
    const on = (sites: string[]) => {
      const w = wire({ reads: { jiraSearch: async () => sites.map((site) => ({ key: "PLAT-12", summary: "", status: null, issueType: null, url: "", site })) } });
      Object.assign((w.tools as unknown as { on: SessionToolsOptions }).on.reads.jira, several);
      return w;
    };
    const one = on([SITE]);
    expect((await one.call("jira_read", { issue: "PLAT-12" })).text).toContain("All the formats");
    expect(one.asked).toEqual([`issue ${SITE} PLAT-12`]);
    expect(await on([SITE, "beta.atlassian.net"]).call("jira_read", { issue: "PLAT-12" })).toMatchObject({ isError: true, text: `PLAT-12 is on ${SITE} and on beta.atlassian.net: name the site.` });
    expect(await on([]).call("jira_read", { issue: "PLAT-12" })).toMatchObject({ isError: true, text: "No site has PLAT-12." });
  });

  it("say what a Jira project takes, and where an issue can go", async () => {
    const { call, asked } = wire();
    expect((await call("jira_options")).text).toContain(`${SITE}/PLAT · Platform`);
    await call("jira_options", { issue: "PLAT-12", issueType: "story" });
    expect(asked).toEqual([`types ${SITE} PLAT`, `epics ${SITE} PLAT`, `form ${SITE} PLAT 2`, `moves ${SITE} PLAT-12`]);
    expect(await call("jira_options", { project: "PLAT", issueType: "Saga" })).toMatchObject({ isError: true, text: "PLAT has no issue type Saga: it has Story." });
  });
});

describe("a proposal", () => {
  beforeEach(() => void vi.useFakeTimers());
  afterEach(() => void vi.useRealTimers());
  const card = { title: "Export\u202e, smaller", why: "It is too big", rows: [{ kind: "comment", on: "LUNA-14", body: "Not\u200b needed" }] };

  it("names tickets and issues as a person does, and holds only what a person can see", async () => {
    const w = wire({ waitMs: 0 });
    const answer = w.call("changes_propose", { ...card, of: `${SITE}/PLAT-9`, rows: [...card.rows, { kind: "create", ref: "csv", title: "CSV\nexport" }, { kind: "move", on: "PLAT-12", to: "Closed" }] });
    await vi.runAllTimersAsync();
    expect((await answer).isError).toBe(false);
    expect(w.proposed[0]!.from).toEqual({ kind: "session", id: "s1", label: "Claude Code in app" });
    expect(w.proposed[0]!.input).toMatchObject({
      title: "Export, smaller", of: { issue: { site: SITE, key: "PLAT-9" } },
      rows: [{ kind: "comment", on: { ticket: A }, body: "Not needed" }, { kind: "create", title: "CSV export", criteria: [] }, { kind: "move", on: { issue: { key: "PLAT-12" } }, to: "Closed" }],
    });
  });

  it("finds the project of the board that new tickets go in", async () => {
    const w = wire({ waitMs: 0 });
    const rows = [{ kind: "create", ref: "csv", title: "CSV" }];
    const answer = w.call("changes_propose", { ...card, rows, place: { project: "luna", jira: `${SITE}/PLAT`, parent: "PLAT-9" } }, TERMINAL);
    await vi.runAllTimersAsync();
    await answer;
    expect(w.proposed[0]).toMatchObject({ from: { kind: "terminal", id: "tok2", label: "My terminal" }, input: { place: { project: "p1", jira: { site: SITE, project: "PLAT", parent: "PLAT-9" } } } });
    expect(await w.call("changes_propose", { ...card, rows, place: { project: "Mars" } })).toMatchObject({ isError: true, text: "The board has no project Mars: it has Luna." });
  });

  it("says which row is wrong, and sends nothing", async () => {
    const w = wire();
    expect(await w.call("changes_propose", { ...card, rows: [{ kind: "comment", on: "LUNA-14" }] })).toMatchObject({ isError: true, text: expect.stringMatching(/rows\[0\]\.body/) });
    expect(await w.call("changes_propose", { ...card, rows: [{ kind: "move", on: "LUNA-14", to: "Done", body: "x" }] })).toMatchObject({ isError: true, text: expect.stringContaining("body") });
    expect(await w.call("changes_propose", { ...card, rows: [{ kind: "comment", on: "the big one", body: "x" }] })).toMatchObject({ isError: true, text: expect.stringContaining("the big one") });
    expect(w.proposed).toEqual([]);
  });

  it("waits for the user, and says what they did", async () => {
    const w = wire({ waitMs: 60_000 });
    const answer = w.call("changes_propose", card);
    await vi.advanceTimersByTimeAsync(10_000);
    w.decide({ state: "applying" });
    await vi.advanceTimersByTimeAsync(10);
    w.decide({ state: "applied", rows: [{ id: "1", state: "applied", message: null, made: null, kind: "comment", on: { ticket: null, issue: null }, body: "", listNew: false }] });
    expect((await answer).text).toContain(`Proposal ${SET}: the user applied it.`);
    expect(w.listeners.size).toBe(0);
  });

  it("comes back at once when a row is out of date, so that the session can write it again", async () => {
    const w = wire({ waitMs: 60_000 });
    const answer = w.call("changes_propose", card);
    await vi.advanceTimersByTimeAsync(10);
    w.decide({ rows: [{ id: "1", state: "open", message: "the text of PLAT-12 changed in Jira since", made: null, kind: "comment", on: { ticket: null, issue: null }, body: "", listNew: false }] });
    expect((await answer).text).toContain(`replaces: "${SET}"`);
  });

  it("does not wait for ever, nor for an agent that is gone", async () => {
    const w = wire({ waitMs: 60_000 });
    const answer = w.call("changes_propose", card);
    await vi.advanceTimersByTimeAsync(60_000);
    expect((await answer).text).toContain("The user has not answered yet.");
    const gone = new AbortController();
    const other = w.call("changes_propose", card, CALLER, gone.signal);
    await vi.advanceTimersByTimeAsync(10);
    gone.abort();
    expect((await other).text).toContain("The user has not answered yet.");
    expect(w.listeners.size).toBe(0);
  });

  it("gives back every reason why it cannot stand", async () => {
    const w = wire({ changes: { propose: async () => Promise.reject(new Refusal(400, "changes_invalid", "row 1: it changes nothing\nrow 2: no")), get: async () => null, list: async () => [] } });
    expect(await w.call("changes_propose", card)).toMatchObject({ isError: true, text: expect.stringContaining("row 1: it changes nothing\nrow 2: no") });
  });

  it("shows an agent its own proposals alone", async () => {
    const w = wire({ waitMs: 0 });
    const answer = w.call("changes_propose", card);
    await vi.runAllTimersAsync();
    await answer;
    expect((await w.call("changes_status", { id: SET })).text).toContain("it waits on the user");
    expect((await w.call("changes_status")).text).toContain(SET);
    expect(await w.call("changes_status", { id: SET }, TERMINAL)).toEqual({ isError: true, text: `You made no proposal ${SET}.` });
    expect((await w.call("changes_status", {}, TERMINAL)).text).toBe("You made no proposal.");
  });
});

describe("the ticket that a session holds", () => {
  const held = task({ state: "in_session", seq: 12, criteria: ["resumes"], session: { sessionId: "S1", agent: "codex" } } as unknown as Partial<Task>);
  const other = task({ id: B, identifier: "WEB-2", title: "Dark mode", state: "in_session", session: { sessionId: "s2", agent: "codex" } } as unknown as Partial<Task>);

  it("is read whole, with its steps by their place", async () => {
    const { text, isError } = await wire({ tasks: [other, held] }).call("task_read");
    expect(isError).toBe(false);
    for (const words of ["LUNA-14", "Use --resume.", "0. [x] Parse", "1. [ ] Write"]) expect(text).toContain(words);
    expect(text).not.toContain("Dark mode");
    expect(outside(text)).not.toContain("Use --resume.");
  });

  it("is named by the token alone: a session that holds none, and a terminal, can write on no ticket", async () => {
    const w = wire({ tasks: [other] });
    for (const [name, args] of [["task_read", {}], ["task_comment", { body: "x" }], ["task_status", { state: "done" }], ["task_check", { index: 0 }], ["task_update", { title: "x" }]] as const) {
      expect(await w.call(name, args)).toEqual({ isError: true, text: "This session holds no ticket. ticket_read reads any ticket, and changes_propose proposes a change to it." });
      expect((await w.call(name, args, TERMINAL)).isError).toBe(true);
    }
    expect(w.wrote).toEqual([]);
  });

  it("takes a comment by the agent's name", async () => {
    const w = wire({ tasks: [held] });
    expect(await w.call("task_comment", { body: "The parser is done" })).toEqual({ isError: false, text: "Posted on the ticket." });
    expect(w.wrote).toEqual([["comment", A, { body: "The parser is done", author: "session", name: "Codex", kind: "summary" }]]);
    expect(await w.call("task_comment", { body: "It is AKIAIOSFODNN7EXAMPLE" })).toEqual({ isError: true, text: "It holds something that reads as a secret: leave it out." });
    expect(w.wrote).toHaveLength(1);
  });

  it("shows where the work stands, on the board and on its page", async () => {
    const w = wire({ tasks: [held] });
    expect(await w.call("task_status", { state: "waitingOnYou", phase: "qa", reason: "Pick a\nheight" })).toEqual({ isError: false, text: "The ticket shows it." });
    const line = "Waiting on you · qa: Pick a height";
    expect(w.wrote).toEqual([["report", A, { sessionId: "S1", stage: "Build", status: "waiting", summary: line }], ["comment", A, { body: line, author: "session", name: "Codex", kind: "status" }]]);
    w.wrote.length = 0;
    await w.call("task_status", { state: "blocked" });
    await w.call("task_status", { state: "working" });
    expect(w.wrote.filter((one) => (one as string[])[0] === "report").map((one) => (one as [string, string, object])[2])).toMatchObject([{ status: "waiting", summary: "Blocked" }, { status: "working", summary: "Working" }]);
  });

  it("has a step ticked and unticked as the session's edit", async () => {
    const w = wire({ tasks: [held] });
    expect((await w.call("task_check", { index: 1 })).text).toBe("Ticked.");
    expect(w.wrote).toEqual([["mark", A, ["subtasks"], "S1"], ["step", A, "c2", { done: true }, 5]]);
    expect((await w.call("task_check", { index: 0, done: false })).text).toBe("Unticked.");
    expect(await w.call("task_check", { index: 2 })).toEqual({ isError: true, text: "The ticket has 2 subtasks, numbered from 0: task_read shows them." });
  });

  it("gets only the text that changed, as the session's edit of the version it was", async () => {
    const w = wire({ tasks: [held] });
    expect(await w.call("task_update", { title: "Resume a run", description: "Use --continue.", criteria: ["resumes"] })).toEqual({ isError: false, text: "Changed." });
    expect(w.wrote).toEqual([["mark", A, ["description"], "S1"], ["update", A, { description: "Use --continue." }, 12, "S1"]]);
    expect((await w.call("task_update", { title: "Resume a run" })).text).toBe("It says that already.");
    expect(await w.call("task_update", {})).toEqual({ isError: true, text: "Nothing to change: give a title, a description or criteria." });
    expect((await w.call("task_update", { description: "AKIAIOSFODNN7EXAMPLE" })).isError).toBe(true);
    expect(w.wrote).toHaveLength(2);
  });

  it("is handed over with a card, and so is what goes to GitHub", async () => {
    const w = wire({ tasks: [held], waitMs: 0 });
    const rows = [
      { kind: "hand_off", branch: "feat/resume", note: "Half done" },
      { kind: "pr_open", repo: "github.com/acme/app", branch: "feat/resume", title: "Resume a run" },
      { kind: "pr_comment", pr: "https://github.com/acme/app/pull/42", body: "Ready" },
      { kind: "pr_reply", pr: "acme/app#42", thread: "T1", body: "Done" },
    ];
    await w.call("changes_propose", { title: "Hand it over", why: "The rest is routine", rows });
    expect(w.proposed[0]!.input.rows).toEqual([
      { kind: "hand_off", branch: "feat/resume", note: "Half done" },
      { kind: "pr_open", repo: "acme/app", branch: "feat/resume", title: "Resume a run", body: "" },
      { kind: "pr_comment", pr: { repo: "acme/app", number: 42 }, body: "Ready" },
      { kind: "pr_reply", pr: { repo: "acme/app", number: 42 }, thread: "T1", body: "Done" },
    ]);
    expect(await w.call("changes_propose", { title: "x", why: "y", rows: [{ kind: "pr_comment", pr: "the big one", body: "x" }] })).toEqual({ isError: true, text: "Name a pull request on github.com: owner/name#42." });
  });
});
