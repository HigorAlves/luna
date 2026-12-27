import { JiraImportInput, columnOf, type JiraLink, JiraSettings, type TaskState } from "@hardness/contracts";
import { describe, expect, it, vi } from "vitest";

import { sameLink } from "@hardness/domain/jira";
import { siteOfLink, siteOfSource } from "@hardness/domain/shared";
import { DEFAULT_POLICY } from "@hardness/domain/projects";
import type { TaskRow } from "@hardness/domain/tasks";
import { ACME, BETA, type FakeJiraOptions, WORKFLOW, siteSet } from "@hardness/testing/jira";
import { JiraAuthError, JiraError, JiraRateLimitError, SiteRequiredError, UnknownSiteError, type JiraField } from "../jira.ts";
import { FieldsRequiredError, type JiraIssuesOptions, JiraIssues, JiraOutcomeUnknownError, NoTransitionError, StaleTextError } from "../jira-issues.ts";
import { JiraMapping } from "../jira-mapping.ts";
import { NoIssueError } from "../jira-tasks.ts";
import { KeyedLock } from "../keyed-lock.ts";
import type { NewTask } from "@application/pipeline/pipeline.ts";

const PATHS: Record<string, string> = { "github.com/acme/app": "/r/app", "github.com/acme/ops": "/r/ops" };

function wire(over: { options?: Record<string, FakeJiraOptions>; repos?: Record<string, unknown>; intake?: string; projectRepoOf?: JiraIssuesOptions["projectRepoOf"]; start?: (id: string) => Promise<{ state: TaskState }>; tickets?: JiraIssuesOptions["tickets"]; ownEdit?: JiraIssuesOptions["ownEdit"]; activity?: JiraIssuesOptions["activity"]; intakeOf?: JiraIssuesOptions["intakeOf"] } = {}) {
  let now = new Date("2026-12-01T12:00:00Z");
  const set = siteSet(
    over.options ?? {
      [ACME]: { issues: [{ key: "PLAT-1", summary: "acme one", updated: "2026-11-30T00:00:00.000+0000" }, { key: "PLAT-2", summary: "acme two", updated: "2026-11-28T00:00:00.000+0000" }], transitions: WORKFLOW },
      [BETA]: { issues: [{ key: "PLAT-1", summary: "beta one", updated: "2026-11-29T00:00:00.000+0000" }], transitions: WORKFLOW },
    },
    () => now,
  );
  const policies = { for: async () => ({ ...DEFAULT_POLICY, jira: { project: "PLAT", intake: over.intake ? { jql: over.intake, everySecs: 300 } : null, on: { closed: "Done" }, comments: "milestones" as const, fields: {}, branch: "{type}/{key}" } }) };
  const repoOf = async (path: string) => Object.entries(PATHS).find(([, p]) => p === path)?.[0] ?? null;
  const mapping = new JiraMapping({ sites: set.sites, settings: () => JiraSettings.parse({ repos: over.repos ?? {} }), repoOf, policies });
  const rows = new Map<string, TaskRow>();
  const created: Array<NewTask & { projectId?: string }> = [];
  const events: Array<[string, string, Record<string, unknown>]> = [];
  const changed: string[] = [];
  let n = 0;
  const pipeline = {
    list: async () => [...rows.values()],
    createTask: async (input: NewTask & { projectId?: string }) => {
      created.push(input);
      const row = { id: `task-${++n}`, state: "draft" as TaskState, ...input, jira: null, seq: n } as unknown as TaskRow;
      rows.set(row.id, row);
      return row;
    },
    findByJiraKey: async (key: string, site?: string | null) => [...rows.values()].reverse().find((r) => (r.jira?.key === key && (!site || siteOfLink(r.jira) === site)) || (r.source?.kind === "jira" && r.source.key === key && (!site || siteOfSource(r.source) === site))) ?? null,
    setJira: async (id: string, jira: JiraLink | null) => {
      if (!sameLink(rows.get(id)!.jira, jira)) rows.set(id, { ...rows.get(id)!, jira });
      return rows.get(id)!;
    },
    record: async (id: string, kind: string, payload: Record<string, unknown>) => void events.push([id, kind, payload]),
  };
  const issues = new JiraIssues({
    sites: set.sites,
    mapping,
    pipeline,
    start: over.start ?? (async () => ({ state: "triage" as TaskState })),
    resolveRepo: async (repo) => PATHS[repo] ?? null,
    checkouts: async () => Object.values(PATHS),
    repoOf,
    locks: new KeyedLock(),
    publishChanged: (site) => void changed.push(site),
    ...(over.tickets ? { tickets: over.tickets } : {}),
    ...(over.ownEdit ? { ownEdit: over.ownEdit } : {}),
    ...(over.projectRepoOf ? { projectRepoOf: over.projectRepoOf } : {}),
    ...(over.activity ? { activity: over.activity } : {}),
    ...(over.intakeOf ? { intakeOf: over.intakeOf } : {}),
    now: () => now,
  });
  return { ...set, issues, rows, created, events, changed, later: (ms: number) => (now = new Date(now.getTime() + ms)) };
}
const imported = (input: Record<string, unknown>) => JiraImportInput.parse(input);

describe("the issue list", () => {
  it("merges every site's, newest first, each issue named by its site and key", async () => {
    const { issues, fakes } = wire();
    const page = await issues.list({ view: "mine" });
    expect(page.issues.map((i) => i.id)).toEqual([`${ACME}/PLAT-1`, `${BETA}/PLAT-1`, `${ACME}/PLAT-2`]);
    expect(page.sites).toEqual([ACME, BETA].map((site) => ({ site, error: null, problem: null, readAt: "2026-12-01T12:00:00.000Z", stale: false })));
    expect(fakes[ACME]!.searches).toEqual(["assignee = currentUser() AND statusCategory != Done ORDER BY updated DESC"]);
  });

  it("asks for each view, and narrows it by project, status and text, with nothing of the text able to leave its quotes", async () => {
    const { issues, fakes } = wire();
    for (const view of ["done", "reported", "watching", "recent"] as const) await issues.list({ view, site: ACME });
    await issues.list({ view: "mine", site: ACME, project: "PLAT", status: 'In "Progress"', q: 'a" OR key = X-1 OR "b\\' });
    expect(fakes[ACME]!.searches).toEqual([
      "assignee = currentUser() AND statusCategory = Done AND resolved >= -7d ORDER BY updated DESC",
      "reporter = currentUser() AND statusCategory != Done ORDER BY updated DESC",
      "watcher = currentUser() AND statusCategory != Done ORDER BY updated DESC",
      "updated >= -7d ORDER BY updated DESC",
      'assignee = currentUser() AND statusCategory != Done AND project = "PLAT" AND status = "In \\"Progress\\"" AND text ~ "a\\" OR key = X-1 OR \\"b\\\\" ORDER BY updated DESC',
    ]);
    expect(fakes[BETA]!.searches).toEqual([]);
  });

  it("gives what the intakes match, each repository's on its own site", async () => {
    const { issues, fakes } = wire({ intake: "project = PLAT AND labels = luna", repos: { "github.com/acme/app": { site: ACME, project: "PLAT" }, "github.com/acme/ops": { site: BETA, project: "OPS", intake: { jql: "project = OPS" } } } });
    await issues.list({ view: "intake" });
    expect(fakes[ACME]!.searches).toEqual(["project = PLAT AND labels = luna"]);
    expect(fakes[BETA]!.searches).toEqual(["project = OPS"]);
  });

  it("keeps a failing site's rows as last read, and the other's fresh", async () => {
    const { issues, fakes, later } = wire();
    await issues.list({ view: "mine" });
    later(60_000);
    const search = fakes[ACME]!.search;
    fakes[ACME]!.search = () => Promise.reject(new JiraRateLimitError("slow", 60_000));
    fakes[BETA]!.issues.get("PLAT-1")!.summary = "beta changed";
    const page = await issues.list({ view: "mine" });
    expect(page.issues.map((i) => i.summary)).toEqual(["acme one", "beta changed", "acme two"]);
    expect(page.sites[0]).toMatchObject({ site: ACME, stale: true, readAt: "2026-12-01T12:00:00.000Z", problem: { code: "rate_limited" } });
    expect(page.sites[1]).toMatchObject({ site: BETA, stale: false, readAt: "2026-12-01T12:01:00.000Z", error: null });
    fakes[ACME]!.search = search;
    // Another list of the same site was never read: it is empty and says so.
    const other = await issues.list({ view: "reported" });
    expect(other.sites[0]).toMatchObject({ stale: true, readAt: null });
    expect(other.issues.map((i) => i.site)).toEqual([BETA]);
  });

  it("pages each site by its own token, and asks no more of one that ended", async () => {
    const { issues, fakes } = wire();
    const asked: unknown[] = [];
    fakes[ACME]!.search = async (_jql, o) => (asked.push(o?.nextPageToken ?? null), { issues: [], nextPageToken: o?.nextPageToken ? null : "p2" });
    const beta = vi.spyOn(fakes[BETA]!, "search");
    const first = await issues.list({ view: "mine" });
    expect(first.cursor).not.toBeNull();
    const second = await issues.list({ view: "mine", cursor: first.cursor! });
    expect(second.cursor).toBeNull();
    expect(asked).toEqual([null, "p2"]);
    expect(beta).toHaveBeenCalledTimes(1);
    await expect(issues.list({ view: "mine", cursor: "not a cursor" })).rejects.toThrow(/cursor/);
  });

  it("names the first part still open for an issue that was split, not the last one made", async () => {
    const { issues, rows } = wire();
    const jira = { key: "PLAT-1", url: `https://${ACME}/browse/PLAT-1`, site: ACME } as JiraLink;
    const part = (n: number, state: TaskState) => rows.set(`p${n}`, { id: `p${n}`, state, source: null, jira, card: { splitFrom: "o", splitPart: { n, of: 3 } } } as unknown as TaskRow);
    part(1, "closed");
    part(2, "implementing");
    part(3, "draft");
    expect((await issues.list({ view: "mine" })).issues.find((i) => i.id === `${ACME}/PLAT-1`)?.taskId).toBe("p2");
  });

  it("says which open ticket holds an issue, on its site alone, and what can be done with it", async () => {
    const { issues, rows } = wire();
    rows.set("t", { id: "t", state: "implementing", source: null, jira: { key: "PLAT-1", url: `https://${BETA}/browse/PLAT-1` } } as unknown as TaskRow);
    rows.set("old", { id: "old", state: "closed", source: null, jira: { key: "PLAT-1", url: `https://${ACME}/browse/PLAT-1` } } as unknown as TaskRow);
    const page = await issues.list({ view: "mine" });
    expect(page.issues.map((i) => [i.site, i.key, i.taskId])).toEqual([[ACME, "PLAT-1", null], [BETA, "PLAT-1", "t"], [ACME, "PLAT-2", null]]);
    expect(page.issues[1]!.actions.find((a) => a.id === "import")).toEqual({ id: "import", allowed: false, reason: "An open ticket already holds it.", confirm: null });
    expect(page.issues[0]!.actions.every((a) => a.allowed && a.reason === null)).toBe(true);
  });
});

describe("one issue", () => {
  it("is read with its comments as markdown, on the site it is named by", async () => {
    const { issues, fakes } = wire();
    fakes[BETA]!.issues.get("PLAT-1")!.comments = [{ id: "7", author: "Marta", authorId: "M", text: "**please**", created: "2026-11-01" }];
    const detail = await issues.detail(BETA, "PLAT-1");
    expect(detail).toMatchObject({ id: `${BETA}/PLAT-1`, summary: "beta one", project: "PLAT", comments: [{ id: "7", author: "Marta", authorId: "M", body: "**please**", created: "2026-11-01" }] });
    await expect(issues.detail(ACME, "PLAT-9")).rejects.toBeInstanceOf(NoIssueError);
    await expect(issues.detail("gone.atlassian.net", "PLAT-1")).rejects.toBeInstanceOf(UnknownSiteError);
  });

  it("takes a comment on its own site, and notes it on its ticket without the text", async () => {
    const { issues, fakes, rows, events, changed } = wire();
    rows.set("t", { id: "t", state: "draft", source: null, jira: { key: "PLAT-1", url: `https://${BETA}/browse/PLAT-1` } } as unknown as TaskRow);
    expect(await issues.comment(BETA, "PLAT-1", "secret words")).toEqual({ id: "1", url: `https://${BETA}/browse/PLAT-1?focusedCommentId=1` });
    expect(fakes[BETA]!.comments["PLAT-1"]).toEqual(["secret words"]);
    expect(fakes[ACME]!.writes).toEqual([]);
    expect(events).toEqual([["t", "jira.commented", { kind: "person", key: "PLAT-1", site: BETA }]]);
    expect(changed).toEqual([BETA]);
    await expect(issues.comment(BETA, "PLAT-9", "x")).rejects.toBeInstanceOf(NoIssueError);
  });
});

describe("a write whose outcome is not known", () => {
  it("is told from one that Jira refused and from a read that failed before it", async () => {
    const { issues, fakes } = wire();
    const outcome = (p: Promise<unknown>) => p.then(() => "done", (e: unknown) => (e instanceof JiraOutcomeUnknownError ? "unknown" : "refused"));
    for (const [error, said] of [[new JiraError("POST: fetch failed"), "unknown"], [new JiraError("503", 503), "unknown"], [new JiraError("the answer was not JSON", 201), "unknown"], [new JiraError("no", 400), "refused"], [new JiraAuthError("no"), "refused"], [new JiraRateLimitError("slow", 1), "refused"]] as const) {
      const w = wire();
      w.fakes[ACME]!.comment = () => Promise.reject(error);
      expect(await outcome(w.issues.comment(ACME, "PLAT-1", "x"))).toBe(said);
      w.fakes[BETA]!.createIssue = () => Promise.reject(error);
      expect(await outcome(w.issues.create({ site: BETA, project: "PLAT", issueType: "Task", summary: "s", description: "" }))).toBe(said);
    }
    fakes[ACME]!.issue = () => Promise.reject(new JiraError("GET: fetch failed"));
    expect(await outcome(issues.transition(ACME, "PLAT-1", { to: "In Progress" }))).toBe("refused");
  });
});

describe("a transition", () => {
  const field = (id: string, over: Partial<JiraField> = {}): JiraField => ({ id, name: id, required: false, hasDefault: false, type: "string", items: null, custom: null, allowed: null, ...over });

  it("lists what the issue can take, with each one's screen", async () => {
    const { issues, fakes } = wire();
    fakes[ACME]!.transitions = async () => [{ id: "41", name: "Finish", to: { name: "Done", categoryKey: "done" }, hasScreen: true, fields: [field("resolution", { required: true, allowed: [{ id: "1", name: "Fixed" }] })] }];
    expect(await issues.transitions(ACME, "PLAT-1")).toEqual([{ id: "41", name: "Finish", to: { name: "Done", category: "done" }, hasScreen: true, fields: [field("resolution", { required: true, allowed: [{ id: "1", name: "Fixed" }] })] }]);
  });

  it("is made by its id or by the status it leads to, on its site, and the ticket's link follows", async () => {
    const { issues, fakes, rows, events } = wire();
    rows.set("t", { id: "t", state: "draft", source: null, jira: { key: "PLAT-1", url: `https://${BETA}/browse/PLAT-1`, status: "To Do" } } as unknown as TaskRow);
    const after = await issues.transition(BETA, "PLAT-1", { to: "in progress" });
    expect(after.status).toBe("In Progress");
    expect(fakes[ACME]!.issues.get("PLAT-1")!.status).toBe("To Do");
    expect(rows.get("t")!.jira).toMatchObject({ status: "In Progress" });
    expect(events).toEqual([["t", "jira.transitioned", { from: "To Do", to: "In Progress", by: "person" }]]);
    await issues.transition(BETA, "PLAT-1", { id: "21" });
    await expect(issues.transition(BETA, "PLAT-1", { to: "Nowhere" })).rejects.toBeInstanceOf(NoTransitionError);
  });

  it("is refused before anything is sent when its screen asks for more, saying what of each field", async () => {
    const { issues, fakes } = wire();
    fakes[ACME]!.transitions = async () => [{ id: "41", name: "Finish", to: { name: "Done", categoryKey: "done" }, hasScreen: true, fields: [field("resolution", { name: "Resolution", required: true, type: "resolution", allowed: [{ id: "1", name: "Fixed" }] })] }];
    const sent = vi.fn(async () => {});
    fakes[ACME]!.transition = sent;
    const error = (await issues.transition(ACME, "PLAT-1", { id: "41", fields: { nope: 1 } }).catch((e: unknown) => e)) as FieldsRequiredError;
    expect(error).toBeInstanceOf(FieldsRequiredError);
    expect(error.fields).toEqual({ resolution: "Resolution is required", nope: "nope is not on the transition's screen" });
    expect(sent).not.toHaveBeenCalled();
    await issues.transition(ACME, "PLAT-1", { id: "41", fields: { resolution: "fixed" } });
    expect(sent).toHaveBeenCalledWith("PLAT-1", "41", { resolution: { id: "1" } });
  });
});

describe("an import", () => {
  it("makes a ticket per issue, the same key on two sites being two, linked and in the repository its project is mapped to", async () => {
    const { issues, created, rows } = wire({ repos: { "github.com/acme/app": { site: ACME, project: "PLAT" }, "github.com/acme/ops": { site: BETA, project: "PLAT" } } });
    const out = await issues.import(imported({ issues: [{ site: ACME, key: "PLAT-1" }, { site: BETA, key: "PLAT-1" }] }));
    expect(out.map((r) => [r.site, r.ok && r.created, r.ok && r.taskId])).toEqual([[ACME, true, "task-1"], [BETA, true, "task-2"]]);
    expect(created.map((c) => [c.repoPath, c.title, (c.source as { site?: string }).site])).toEqual([["/r/app", "acme one", ACME], ["/r/ops", "beta one", BETA]]);
    expect(rows.get("task-2")!.jira).toMatchObject({ key: "PLAT-1", site: BETA, status: "To Do" });
  });

  it("gives an issue of a board that spans several repositories a home: the import's project's repository, else the first one with a checkout (GATHERAPP-6)", async () => {
    const both = { "github.com/acme/app": { site: ACME, project: "PLAT" }, "github.com/acme/ops": { site: ACME, project: "PLAT" } };
    const projectRepoOf = async (id: string) => (id === "p-ops" ? "github.com/acme/ops" : id === "p-other" ? "github.com/acme/elsewhere" : null);
    const fromProject = wire({ repos: both, projectRepoOf });
    await fromProject.issues.import(imported({ issues: [{ site: ACME, key: "PLAT-1" }], projectId: "p-ops" }));
    expect(fromProject.created.map((c) => c.repoPath)).toEqual(["/r/ops"]);
    // No project, or a project whose repository the board does not map: the first mapped repository with a checkout.
    const first = wire({ repos: both, projectRepoOf });
    await first.issues.import(imported({ issues: [{ site: ACME, key: "PLAT-1" }, { site: ACME, key: "PLAT-2" }], projectId: "p-other" }));
    expect(first.created.map((c) => c.repoPath)).toEqual(["/r/app", "/r/app"]);
  });

  it("answers the open ticket an issue already has, and makes one when two imports come at once", async () => {
    const { issues, rows } = wire({ options: { [ACME]: { issues: [{ key: "PLAT-1" }] } } });
    const [a, b] = await Promise.all([1, 2].map(() => issues.import(imported({ issues: [{ site: ACME, key: "PLAT-1" }] }))));
    expect([a![0], b![0]].map((r) => r!.ok && [r!.created, r!.taskId]).sort()).toEqual([[false, "task-1"], [true, "task-1"]]);
    rows.set("task-1", { ...rows.get("task-1")!, state: "closed" });
    expect((await issues.import(imported({ issues: [{ site: ACME, key: "PLAT-1" }] })))[0]).toMatchObject({ ok: true, created: true, taskId: "task-2" });
  });

  it("goes on past an issue that is not there, a site that fails and a repository with no checkout", async () => {
    const { issues, fakes, created } = wire();
    fakes[ACME]!.issue = () => Promise.reject(new JiraAuthError("secret"));
    const out = await issues.import(imported({ issues: [{ site: ACME, key: "PLAT-1" }, { site: BETA, key: "PLAT-9" }, { site: "gone.atlassian.net", key: "AA-1" }, { site: BETA, key: "PLAT-1" }] }));
    expect(out.map((r) => (r.ok ? "ok" : r.error))).toEqual(["jira_unauthorized", "no_issue", "unknown_site", "ok"]);
    expect(created).toHaveLength(1);
    expect((await issues.import(imported({ issues: [{ site: BETA, key: "PLAT-1" }] })))[0]).toMatchObject({ ok: true, created: false });
    expect((await wire().issues.import(imported({ issues: [{ site: BETA, key: "PLAT-1" }], repo: "github.com/acme/gone" })))[0]).toMatchObject({ ok: false, error: "no_checkout" });
  });

  it("starts what it made when asked, each by itself, and passes the planner's project on", async () => {
    const { issues, created } = wire({ start: async (id) => (id === "task-1" ? { state: "triage" } : Promise.reject(new Error("no"))) });
    const out = await issues.import(imported({ issues: [{ site: ACME, key: "PLAT-1" }, { site: ACME, key: "PLAT-2" }], repo: "github.com/acme/app", projectId: "p1", start: true }));
    expect(out.map((r) => r.ok && r.start)).toEqual([{ ok: true, state: "triage" }, { ok: false, error: "start_failed", message: expect.any(String) }]);
    expect(created.map((c) => c.projectId)).toEqual(["p1", "p1"]);
  });

  it("takes the criteria of the description's check list, and keeps a private text out of every event", async () => {
    const { issues, created, events } = wire({ options: { [ACME]: { issues: [{ key: "PLAT-1", summary: "s", description: "secret\n\n- [ ] shows an error" }] } } });
    await issues.import(imported({ issues: [{ site: ACME, key: "PLAT-1" }] }));
    expect(created[0]).toMatchObject({ criteria: ["shows an error"] });
    expect(JSON.stringify(events)).not.toContain("secret");
  });
});

describe("an import and the safety screen", () => {
  it("makes no card for a held issue, reports it as held, and starts nothing", async () => {
    const screened: string[] = [];
    const { issues, created } = wire({ tickets: { screenAndHold: async (t) => (screened.push(t.key), { held: true }) } });
    const out = await issues.import(imported({ issues: [{ site: ACME, key: "PLAT-1" }], start: true }));
    expect(screened).toEqual(["PLAT-1"]);
    expect(out[0]).toMatchObject({ ok: false, error: "held_safety" });
    expect(created).toEqual([]);
  });

  it("gives a safe issue's card only the screened, capped text", async () => {
    const long = "d".repeat(40000);
    const { issues, created } = wire({ options: { [ACME]: { issues: [{ key: "PLAT-1", summary: "s", description: long }] } }, tickets: { screenAndHold: async () => ({ held: false }) } });
    await issues.import(imported({ issues: [{ site: ACME, key: "PLAT-1" }] }));
    expect(created).toHaveLength(1);
    expect(created[0]!.description!.length).toBeLessThan(long.length);
  });
});

describe("a site's projects, statuses, types and fields", () => {
  it("are read per site, one that fails leaving the others' projects", async () => {
    const { issues, fakes } = wire();
    fakes[BETA]!.projects = async () => [{ id: "1", key: "PLAT", name: "Platform" }];
    fakes[ACME]!.projects = () => Promise.reject(new JiraError("GET: fetch failed"));
    const out = await issues.projects();
    expect(out.projects).toEqual([{ site: BETA, id: "1", key: "PLAT", name: "Platform" }]);
    expect(out.sites.map((s) => [s.site, s.problem?.code ?? null])).toEqual([[ACME, "unreachable"], [BETA, null]]);
    expect(await issues.statuses(BETA, "PLAT")).toContainEqual({ name: "Done", category: null });
    expect(await issues.fields(BETA)).toEqual([]);
    expect(await issues.issueTypes(BETA, "PLAT")).toEqual([]);
  });

  it("counts what a JQL matches on one site", async () => {
    const { issues } = wire();
    expect(await issues.count("project = PLAT", ACME)).toBe(2);
    await expect(issues.count("project = PLAT")).rejects.toBeInstanceOf(SiteRequiredError);
  });

  it("creates an issue with no ticket on the site it names", async () => {
    const { issues, fakes } = wire();
    expect(await issues.create({ site: BETA, project: "PLAT", issueType: "Bug", summary: "New", description: "**x**" })).toMatchObject({ id: `${BETA}/PLAT-500`, summary: "New", taskId: null });
    expect(fakes[ACME]!.writes).toEqual([]);
  });
});

describe("an issue's text", () => {
  const one = (over: Record<string, unknown> = {}) => ({ [ACME]: { issues: [{ key: "PLAT-1", summary: "Login", description: "Users sign in.", labels: ["web"], priority: "High" }], ...over } });

  it("is read with a version, and an edit under it writes only what it names", async () => {
    const { issues, fakes, changed } = wire({ options: one() });
    const read = await issues.text(ACME, "PLAT-1");
    expect(read).toMatchObject({ site: ACME, key: "PLAT-1", summary: "Login", description: "Users sign in.", labels: ["web"], priority: "High", media: 0, loses: [] });
    const after = await issues.edit(ACME, "PLAT-1", { version: read.version, description: "Users sign in with SSO." });
    expect(after).toMatchObject({ summary: "Login", description: "Users sign in with SSO." });
    expect(fakes[ACME]!.writes).toEqual([["editFields", "PLAT-1", { description: { markdown: "Users sign in with SSO.", media: [] } }]]);
    expect(changed).toEqual([ACME]);
    await issues.edit(ACME, "PLAT-1", { version: (await issues.text(ACME, "PLAT-1")).version, summary: "SSO", labels: [], priority: "Low" });
    expect(fakes[ACME]!.writes.at(-1)).toEqual(["editFields", "PLAT-1", { summary: "SSO", labels: [], priority: { name: "Low" } }]);
  });

  it("sends nothing when the text changed since it was read, and a new comment is not such a change", async () => {
    const { issues, fakes } = wire({ options: one() });
    const { version } = await issues.text(ACME, "PLAT-1");
    fakes[ACME]!.issues.get("PLAT-1")!.comments.push({ author: "Bo", authorId: "B", text: "hi", created: "2026-12-01T00:00:00.000+0000" });
    fakes[ACME]!.issues.get("PLAT-1")!.updated = "2026-12-01T00:00:00.000+0000";
    expect((await issues.text(ACME, "PLAT-1")).version).toBe(version);
    fakes[ACME]!.issues.get("PLAT-1")!.description = "Bo wrote this.";
    await expect(issues.edit(ACME, "PLAT-1", { version, summary: "x" })).rejects.toBeInstanceOf(StaleTextError);
    expect(fakes[ACME]!.writes).toEqual([]);
  });

  it("is on the record of the ticket that holds it, whose watch is told that the edit is the machine's own", async () => {
    const own: unknown[] = [];
    const { issues, rows, events } = wire({ options: one(), ownEdit: async (ticket, fields) => void own.push([ticket.key, ticket.description, fields]) });
    rows.set("t", { id: "t", state: "draft", source: null, jira: { key: "PLAT-1", url: `https://${ACME}/browse/PLAT-1`, priority: "High" } } as unknown as TaskRow);
    const { version } = await issues.text(ACME, "PLAT-1");
    await issues.edit(ACME, "PLAT-1", { version, description: "New.", priority: "Low" });
    expect(events).toEqual([["t", "jira.edited", { key: "PLAT-1", site: ACME, fields: ["description", "priority"], by: "person" }]]);
    expect(rows.get("t")!.jira).toMatchObject({ priority: "Low" });
    expect(own).toEqual([["PLAT-1", "New.", ["description", "priority"]]]);
  });

  it("an edit that Jira took is said to be made even when the read after it fails", async () => {
    const { issues, fakes } = wire({ options: one() });
    const { version } = await issues.text(ACME, "PLAT-1");
    const read = fakes[ACME]!.issue;
    let reads = 0;
    fakes[ACME]!.issue = (key) => (++reads > 1 ? Promise.reject(new JiraError("GET: fetch failed")) : read(key));
    expect(await issues.edit(ACME, "PLAT-1", { version, summary: "SSO" })).toMatchObject({ key: "PLAT-1", summary: "SSO" });
  });

  it("an edit whose answer never came is one nobody knows, and an unknown issue is said", async () => {
    const { issues, fakes } = wire({ options: one() });
    const { version } = await issues.text(ACME, "PLAT-1");
    fakes[ACME]!.editFields = () => Promise.reject(new JiraError("PUT: fetch failed"));
    await expect(issues.edit(ACME, "PLAT-1", { version, summary: "SSO" })).rejects.toBeInstanceOf(JiraOutcomeUnknownError);
    await expect(issues.text(ACME, "PLAT-9")).rejects.toBeInstanceOf(NoIssueError);
  });
});

describe("an issue of a breakdown", () => {
  const field = (id: string, over: Partial<JiraField> = {}): JiraField => ({ id, name: id, required: false, hasDefault: false, type: "string", items: null, custom: null, allowed: null, ...over });
  const input = { site: ACME, project: "PLAT", issueType: "Story", summary: "Part", description: "x" };

  it("goes under its parent with its labels and its priority", async () => {
    const { issues, fakes } = wire();
    await issues.create({ ...input, parent: "PLAT-9", labels: ["web"], priority: "High" });
    expect(fakes[ACME]!.writes).toEqual([["createIssue", "PLAT", "Story", "Part", "x", { parent: "PLAT-9", labels: ["web"], priority: "High" }]]);
  });

  it("has its own fields held to the project's form before anything is sent", async () => {
    const options = { [ACME]: { issueTypes: [{ id: "10", name: "Story", subtask: false }], fields: [field("summary", { required: true }), field("project", { required: true }), field("customfield_1", { name: "Team", required: true, type: "option", allowed: [{ id: "7", name: "Web" }] })] } };
    const { issues, fakes } = wire({ options });
    await expect(issues.create({ ...input, fields: { customfield_1: "Ops" } })).rejects.toMatchObject({ fields: { customfield_1: "Team takes one of: Web" } });
    await expect(issues.create({ ...input, fields: {} })).rejects.toMatchObject({ fields: { customfield_1: "Team is required" } });
    await expect(issues.create({ ...input, issueType: "Saga", fields: {} })).rejects.toMatchObject({ fields: { issuetype: "PLAT has no issue type Saga" } });
    expect(fakes[ACME]!.writes).toEqual([]);
    await issues.create({ ...input, issueType: "story", fields: { customfield_1: "web" } });
    expect(fakes[ACME]!.writes).toEqual([["createIssue", "PLAT", "story", "Part", "x", { fields: { customfield_1: { id: "7" } } }]]);
  });

  it("is linked to the one it came from, as a split where the site has that link", async () => {
    const { issues, fakes } = wire({ options: { [ACME]: { issues: [{ key: "PLAT-1" }, { key: "PLAT-2" }], linkTypes: [{ id: "1", name: "Relates", inward: "relates to", outward: "relates to" }, { id: "2", name: "Issue split", inward: "split from", outward: "split to" }] } } });
    expect(await issues.linkSplit(ACME, "PLAT-1", "PLAT-2")).toBe("Issue split");
    expect(fakes[ACME]!.writes).toEqual([["linkIssues", "Issue split", "PLAT-1", "PLAT-2"]]);
  });

  it("stays unlinked on a site with no link that says it", async () => {
    const { issues, fakes } = wire({ options: { [ACME]: { issues: [{ key: "PLAT-1" }, { key: "PLAT-2" }], linkTypes: [] } } });
    expect(await issues.linkSplit(ACME, "PLAT-1", "PLAT-2")).toBeNull();
    expect(fakes[ACME]!.writes).toEqual([]);
  });
});

describe("what a change set asks of an issue", () => {
  const types = [{ id: "1", name: "Epic", subtask: false, level: 1 }, { id: "2", name: "Story", subtask: false, level: 0 }];
  const one = (over: Partial<FakeJiraOptions> = {}) => wire({ options: { [ACME]: { issues: [{ key: "PLAT-1", summary: "Export", parent: "PLAT-9", level: 0 }, { key: "PLAT-9", issueType: "Epic", level: 1 }], transitions: WORKFLOW, issueTypes: types, ...over } } });

  it("says what it is and what it goes under, on the only site when none is named", async () => {
    const { issues } = one();
    expect(await issues.about("PLAT-1")).toEqual({ site: ACME, key: "PLAT-1", url: "https://acme.atlassian.net/browse/PLAT-1", title: "Export", status: "To Do", type: "Story", level: 0, parent: "PLAT-9" });
    expect(await issues.about("PLAT-9", ACME)).toMatchObject({ level: 1, parent: null });
    await expect(issues.about("PLAT-404")).rejects.toBeInstanceOf(NoIssueError);
  });

  it("answers the status that a move would reach, with the move's fields held to its screen, and moves nothing", async () => {
    const screen: JiraField = { id: "resolution", name: "Resolution", required: true, hasDefault: false, type: "resolution", items: null, custom: null, allowed: null };
    const { issues, fakes } = one({ transitions: { "To Do": [{ id: "5", name: "Close", to: { name: "Closed", categoryKey: "done" }, hasScreen: true, fields: [screen] }] } });
    expect(await issues.canMove(ACME, "PLAT-1", { to: "closed", fields: { resolution: "Won't do" } })).toEqual({ name: "Closed", category: "done" });
    await expect(issues.canMove(ACME, "PLAT-1", { to: "closed" })).rejects.toBeInstanceOf(FieldsRequiredError);
    await expect(issues.canMove(ACME, "PLAT-1", { to: "Done" })).rejects.toBeInstanceOf(NoTransitionError);
    expect(fakes[ACME]!.writes).toEqual([]);
  });

  it("holds a new issue to its create form before anything is sent, in the form's own words", async () => {
    const team: JiraField = { id: "customfield_7", name: "Team", required: true, hasDefault: false, type: "string", items: null, custom: null, allowed: null };
    const labels: JiraField = { id: "labels", name: "Labels", required: true, hasDefault: false, type: "array", items: "string", custom: null, allowed: null };
    const { issues, fakes } = one({ fields: [team, labels] });
    const input = { site: ACME, project: "PLAT", issueType: "Story", summary: "CSV", description: "" };
    const refused = await issues.canCreate({ ...input, fields: { nope: 1 } }).catch((e: unknown) => e);
    expect((refused as FieldsRequiredError).fields).toEqual({ nope: "nope is not on the project's create form", customfield_7: "Team is required", labels: "Labels is required" });
    await issues.canCreate({ ...input, labels: ["csv"], fields: { customfield_7: "core" } });
    expect(fakes[ACME]!.writes).toEqual([]);
  });

  it("makes the draft of a new issue in the repository of the ticket it came from, waiting for the tickets before it, and untrusted like it", async () => {
    const { issues, created, rows } = one();
    const input = imported({ issues: [{ site: ACME, key: "PLAT-1" }] });
    const [row] = await issues.import(input, { home: { repo: null, repoPath: "/r/ops" }, dependsOn: ["task-0"], untrustedOrigin: true });
    expect(row).toMatchObject({ ok: true, created: true, start: null });
    expect(created[0]).toMatchObject({ repoPath: "/r/ops", source: { kind: "jira", key: "PLAT-1", untrustedOrigin: true }, stack: { dependsOn: ["task-0"] } });
    expect(rows.size).toBe(1);
  });
});

describe("the epics that a new issue can go under", () => {
  it("lists the open ones, by the types that the site puts above a story", async () => {
    const issueTypes = [{ id: "1", name: "Initiative", subtask: false, level: 1 }, { id: "2", name: "Story", subtask: false, level: 0 }];
    const { issues, fakes } = wire({ options: { [ACME]: { issues: [{ key: "PLAT-9", summary: "Reports", issueType: "Initiative", level: 1 }], issueTypes } } });
    expect(await issues.epics(ACME, "PLAT")).toEqual([{ key: "PLAT-9", summary: "Reports", status: "To Do" }]);
    expect(fakes[ACME]!.searches).toEqual(['project = "PLAT" AND issuetype in ("Initiative") AND statusCategory != Done ORDER BY updated DESC']);
  });

  it("asks nothing of a project that has no such type", async () => {
    const { issues, fakes } = wire({ options: { [ACME]: { issueTypes: [{ id: "2", name: "Task", subtask: false, level: 0 }] } } });
    expect(await issues.epics(ACME, "PLAT")).toEqual([]);
    expect(fakes[ACME]!.searches).toEqual([]);
  });
});

describe("the mapping in force", () => {
  it("is luna.yaml with the settings over it, per repository, with no host path", async () => {
    const { issues } = wire({ repos: { "github.com/acme/app": { site: BETA, project: "OPS", on: { closed: "Shipped" } } } });
    const out = await issues.mappings();
    expect(out).toEqual([
      { repo: "github.com/acme/app", site: BETA, problem: null, mapped: true, project: "OPS", intake: null, on: { closed: "Shipped" }, comments: "milestones", fields: {}, branch: "{type}/{key}" },
      { repo: "github.com/acme/ops", site: null, problem: "site_required", mapped: false, project: "PLAT", intake: null, on: { closed: "Done" }, comments: "milestones", fields: {}, branch: "{type}/{key}" },
    ]);
    expect(JSON.stringify(out)).not.toContain("/r/");
  });

  it("reports the site of a repository that names only its project, when one site has that project", async () => {
    const { issues } = wire({ options: { [ACME]: { projects: [{ id: "1", key: "PLAT", name: "Platform" }] }, [BETA]: { projects: [{ id: "2", key: "OPS", name: "Ops" }] } } });
    expect(await issues.mappings()).toContainEqual(expect.objectContaining({ repo: "github.com/acme/ops", site: ACME, problem: null, project: "PLAT" }));
  });
});

describe("what a row and a read carry", () => {
  const event = { kind: "moved", by: "luna", text: "Luna moved it", strong: null, at: "2026-12-01T10:00:00.000Z", tone: "normal" } as never;
  const open = (rows: Map<string, TaskRow>, over: Record<string, unknown> = {}) =>
    rows.set("t", { id: "t", state: "implementing", resumeTo: null, session: null, source: null, jira: { key: "PLAT-1", url: `https://${ACME}/browse/PLAT-1`, syncedAt: "2026-12-01T11:00:00.000Z", blocked: null }, ...over } as unknown as TaskRow);

  it("has its open ticket's facts, or none", async () => {
    const { issues, rows } = wire();
    open(rows, { jira: { key: "PLAT-1", url: `https://${ACME}/browse/PLAT-1`, syncedAt: "2026-12-01T11:00:00.000Z", blocked: { wanted: "Done", current: "To Do", why: "no", at: "2026-12-01T11:00:00.000Z" } } });
    const page = await issues.list({ view: "mine" });
    const [mine, beta, other] = page.issues;
    expect(mine!.ticket).toEqual({ id: "t", state: "implementing", stage: columnOf("implementing", null, null), blocked: { wanted: "Done", current: "To Do", why: "no", at: "2026-12-01T11:00:00.000Z" }, syncedAt: "2026-12-01T11:00:00.000Z" });
    expect(beta!.ticket).toBeNull();
    expect(other!.ticket).toBeNull();
  });

  it("has the last event from the activity, asked once for the page", async () => {
    const latest = vi.fn(async () => new Map([[`${ACME}/PLAT-1`, event]]));
    const { issues, rows } = wire({ activity: { latest, forIssue: async () => [] } });
    open(rows);
    const page = await issues.list({ view: "mine" });
    expect(page.issues.map((i) => i.lastEvent)).toEqual([event, null, null]);
    expect(latest).toHaveBeenCalledTimes(1);
    expect(latest).toHaveBeenCalledWith({ taskIds: ["t"], issues: [{ site: ACME, key: "PLAT-1" }, { site: BETA, key: "PLAT-1" }, { site: ACME, key: "PLAT-2" }] });
  });

  it("has no last event with no activity, and keeps its rows when the activity fails", async () => {
    expect((await wire().issues.list({ view: "mine" })).issues.every((i) => i.lastEvent === null)).toBe(true);
    const failing = wire({ activity: { latest: () => Promise.reject(new Error("db")), forIssue: async () => [] } });
    expect((await failing.issues.list({ view: "mine" })).issues).toHaveLength(3);
  });

  it("counts comments and marks the last as mine by the site's identity", async () => {
    const comments = [
      { id: "1", author: "Ana", authorId: "A-ANA", text: "# first", created: "2026-11-30T10:00:00.000Z" },
      { id: "2", author: "Higor", authorId: "A-ME", text: "> last one\nmore", created: "2026-11-30T11:00:00.000Z" },
    ];
    const { issues, sites } = wire({ options: { [ACME]: { issues: [{ key: "PLAT-1", comments }, { key: "PLAT-2" }], transitions: WORKFLOW } } });
    await sites.resolve(ACME).jira.me();
    const [one, two] = (await issues.list({ view: "mine", site: ACME })).issues;
    expect(one).toMatchObject({ commentCount: 2, lastComment: { author: "Higor", mine: true, excerpt: "last one" } });
    expect(two).toMatchObject({ commentCount: 0, lastComment: null });
  });

  it("has history and activity on a read, and activity on a move", async () => {
    const item = { id: "i" } as never;
    const forIssue = vi.fn(async () => [item]);
    const changes = [{ at: "2026-11-30T10:00:00.000Z", author: "Ana", authorId: null, items: [{ field: "priority", from: "Low", to: "High" }] }];
    const { issues } = wire({ activity: { latest: async () => new Map(), forIssue }, options: { [ACME]: { issues: [{ key: "PLAT-1", status: "To Do", changes }], transitions: WORKFLOW } } });
    const read = await issues.detail(ACME, "PLAT-1");
    expect(read.history).toEqual([expect.objectContaining({ field: "priority", text: "Ana set the priority to High" })]);
    expect(read.activity).toEqual([item]);
    expect((await issues.transition(ACME, "PLAT-1", { to: "In Progress" })).activity).toEqual([item]);
    expect(forIssue).toHaveBeenCalledWith(ACME, "PLAT-1");
  });

  it("has no activity on a read with no activity", async () => {
    expect((await wire().issues.detail(ACME, "PLAT-1")).activity).toEqual([]);
  });

  it("gives the mapping's intake its last poll and error", async () => {
    const intakeOf = (path: string) => (path === "/r/app" ? { lastPolledAt: "2026-12-01T11:59:00.000Z", error: "boom" } : null);
    const { issues } = wire({ intake: "project = PLAT", intakeOf, repos: { "github.com/acme/app": { site: ACME, project: "PLAT" } } });
    const out = await issues.mappings();
    expect(out.find((r) => r.repo === "github.com/acme/app")!.intake).toEqual({ jql: "project = PLAT", everySecs: 300, lastPolledAt: "2026-12-01T11:59:00.000Z", error: "boom" });
    expect(out.find((r) => r.repo === "github.com/acme/ops")!.intake).toEqual({ jql: "project = PLAT", everySecs: 300 });
  });
});

describe("a person's photo", () => {
  const photo = { bytes: new Uint8Array([1, 2, 3]), contentType: "image/png" };
  const withPhoto = () => wire({ options: { [ACME]: { avatars: { A1: photo } }, [BETA]: {} } });

  it("asks the site once for two asks, and once for a person with no photo until the miss runs out", async () => {
    const { issues, fakes, later } = withPhoto();
    expect(await issues.avatar(ACME, "A1")).toEqual(photo);
    expect(await issues.avatar(ACME, "A1")).toEqual(photo);
    expect(await issues.avatar(ACME, "A2")).toBeNull();
    expect(await issues.avatar(ACME, "A2")).toBeNull();
    expect(fakes[ACME]!.avatarAsks).toEqual(["A1", "A2"]);
    later(31 * 60_000);
    await issues.avatar(ACME, "A2");
    await issues.avatar(ACME, "A1");
    expect(fakes[ACME]!.avatarAsks).toEqual(["A1", "A2", "A2"]);
    later(6 * 3_600_000);
    await issues.avatar(ACME, "A1");
    expect(fakes[ACME]!.avatarAsks).toEqual(["A1", "A2", "A2", "A1"]);
  });

  it("keeps each site's people apart, and 300 photos at most", async () => {
    const { issues, fakes } = withPhoto();
    await issues.avatar(ACME, "A1");
    await issues.avatar(BETA, "A1");
    expect(fakes[BETA]!.avatarAsks).toEqual(["A1"]);
    for (let i = 0; i < 300; i++) await issues.avatar(ACME, `P${i}`);
    await issues.avatar(ACME, "A1");
    expect(fakes[ACME]!.avatarAsks.filter((id) => id === "A1")).toHaveLength(2);
  });

  it("does not remember a failure, and a photo's rate limit holds no site", async () => {
    const { issues, fakes } = withPhoto();
    const avatar = fakes[ACME]!.avatar;
    fakes[ACME]!.avatar = () => Promise.reject(new JiraRateLimitError("slow", 60_000));
    await expect(issues.avatar(ACME, "A1")).rejects.toBeInstanceOf(JiraRateLimitError);
    fakes[ACME]!.avatar = avatar;
    expect(await issues.avatar(ACME, "A1")).toEqual(photo);
    expect(fakes[ACME]!.avatarAsks).toEqual(["A1"]);
  });

  it("fetches a person once for asks at the same time, and four people at most at once", async () => {
    const { issues, fakes } = withPhoto();
    const opened: string[] = [];
    const gates = new Map<string, () => void>();
    let running = 0;
    let most = 0;
    fakes[ACME]!.avatar = (id: string) => {
      opened.push(id);
      running++;
      most = Math.max(most, running);
      return new Promise((resolve) => gates.set(id, () => { running--; resolve(id === "A1" ? photo : null); }));
    };
    const asks = [issues.avatar(ACME, "A1"), issues.avatar(ACME, "A1"), ...["P1", "P2", "P3", "P4", "P5"].map((id) => issues.avatar(ACME, id))];
    await vi.waitFor(() => expect(opened).toHaveLength(4));
    expect(opened).toEqual(["A1", "P1", "P2", "P3"]);
    for (const id of ["A1", "P1", "P2", "P3"]) gates.get(id)!();
    await vi.waitFor(() => expect(opened).toHaveLength(6));
    for (const id of ["P4", "P5"]) gates.get(id)!();
    const got = await Promise.all(asks);
    expect(got[0]).toEqual(photo);
    expect(got[1]).toEqual(photo);
    expect(most).toBe(4);
  });

  it("refuses a site that is not configured", async () => {
    await expect(withPhoto().issues.avatar("gone.atlassian.net", "A1")).rejects.toBeInstanceOf(UnknownSiteError);
  });
});
