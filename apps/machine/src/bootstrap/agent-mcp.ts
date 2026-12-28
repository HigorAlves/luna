// The machine's MCP server for agents (RFC 0018): the tokens that open it, and its tools over the same parts that the routes and the loops read.
import { taskDiff } from "@hardness/adapters/git";
import { ticketReads } from "@hardness/adapters/http";
import { PgAgentTokenStore } from "@hardness/adapters/persistence";
import { exec } from "@hardness/adapters/process";
import { LivePr, PrWrites } from "@hardness/application/github";
import { AgentTokens, type SessionReads, SessionTools } from "@hardness/application/session-tools";
import { loadCursor, shipViewOf } from "@hardness/application/ship";
import { Planner, Sessions } from "@hardness/application/tickets";
import { secretRedactor } from "@hardness/domain/shared";
import type { Machine } from "./machine.ts";

export function buildAgentMcp(m: Machine): Pick<Machine, "agentTokens" | "sessionTools"> {
  const { prDesk } = m;
  const tickets = ticketReads({
    db: m.db,
    pipeline: m.pipeline,
    policies: m.policies,
    sla: (task) => m.slaClocks.for(task),
    slaAll: (tasks) => m.slaClocks.forAll(tasks),
    shipView: async (taskId) => shipViewOf(await loadCursor(m.config.stateDir, taskId)),
    taskDiff: (worktreePath, repoPath, file) => taskDiff(exec, worktreePath, repoPath, file),
    serialize: m.serialize,
    livePr: new LivePr({ facts: (repo, number) => prDesk.light(repo, number), lookup: (repo, branch) => prDesk.lookup(repo, branch) }),
    clock: () => new Date(),
  });
  const planner = new Planner(m.ticketStores.planner);
  const pullWrites = new PrWrites({ github: m.github });
  const reads: SessionReads = {
    tickets: () => tickets.list(),
    detail: (id) => tickets.detail(id),
    comments: (id) => tickets.comments(id),
    subtasks: (id) => planner.subtasks(id),
    timeline: (id) => tickets.timeline(id, { view: "stages", before: null, limit: 50 }),
    livePr: (id) => tickets.pr(id),
    diff: (id, file) => tickets.diff(id, file),
    projects: async () => (await m.projectDirectory.rows()).filter((row) => row.archived !== true).map((row) => ({ id: row.id, name: String(row.name ?? ""), prefix: String(row.prefix ?? "") })),
    pulls: () => {
      // The inbox's list holds what involves you; the other one every repository that you reach, and it is read more rarely.
      const { snapshot, all } = m.pulls;
      const named = new Set(snapshot.prs.map((pr) => `${pr.repo}#${pr.number}`));
      return { prs: [...snapshot.prs, ...all.prs.filter((pr) => !named.has(`${pr.repo}#${pr.number}`))], error: snapshot.error ?? all.error };
    },
    pull: (repo, number) => prDesk.detail(repo, number),
    patch: (repo, number, path) => pullWrites.patch(repo, number, path),
    backlog: () => m.backlog.list(),
    jiraSearch: (query, site) => m.jiraTasks.search(query, site),
    jira: m.jira.issues,
  };
  return {
    agentTokens: new AgentTokens({ store: new PgAgentTokenStore(m.db) }),
    sessionTools: new SessionTools({
      reads,
      own: { pipeline: m.pipeline, planner, sessions: new Sessions(m.pipeline) },
      changes: m.changes,
      onChange: (listen) => m.bus.subscribe((message) => void (message.type === "changes.changed" && listen(message.id))),
      redact: (text) => secretRedactor(m.secretsNow())(text),
    }),
  };
}
