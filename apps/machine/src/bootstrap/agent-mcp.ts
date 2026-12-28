// The machine's MCP server for agents (RFC 0018): the tokens that open it, and its tools over the same parts that the routes and the loops read.
// The setup tools (RFC 0019) read one repository through the parts that `GET /repos`, the projects and the proofs on demand read.
import { isAbsolute, relative, resolve } from "node:path";

import { taskDiff, worktreeMainOf } from "@hardness/adapters/git";
import { ticketReads } from "@hardness/adapters/http";
import { PgAgentTokenStore } from "@hardness/adapters/persistence";
import { exec } from "@hardness/adapters/process";
import { LivePr, PrWrites } from "@hardness/application/github";
import { GITHUB, wireSource } from "@hardness/application/projects";
import { AgentTokens, type SessionReads, SessionTools, type SetupReads } from "@hardness/application/session-tools";
import { GIT } from "@hardness/application/shared";
import { loadCursor, shipViewOf } from "@hardness/application/ship";
import { Planner, Sessions } from "@hardness/application/tickets";
import { CONFIG_FILE, isProjectActive } from "@hardness/domain/projects";
import { secretRedactor } from "@hardness/domain/shared";
import { Container } from "../container.ts";
import { machineProblems } from "./api.ts";
import type { Machine } from "./machine.ts";
import { repoHealth } from "./repo-health.ts";

/** The most of a luna.yaml that the machine reads, as anywhere. */
const CONFIG_MAX_BYTES = 256 * 1024;

/** Whether `path` is `root` or inside it. */
const isWithin = (root: string, path: string): boolean => {
  const rel = relative(root, path);
  return rel === "" || (!rel.startsWith("..") && !isAbsolute(rel));
};

/** What the setup tools read of the machine and of one repository. Nothing here links, imports or approves. */
export function setupReads(m: Machine): SetupReads {
  const git = Container.get(GIT);
  const slugOf = async (path: string): Promise<string | null> => (await m.repoRefs.nameOf(path))?.slice(GITHUB.length) ?? null;
  /** The checkout that the machine knows and that holds `path`, the deepest one; null when it knows none there. Paths are compared: nothing is read. */
  const knownRootOf = async (path: string): Promise<string | null> => {
    const deepest = (roots: string[]): string | null => roots.map((root) => resolve(root)).filter((root) => isWithin(root, path)).sort((a, b) => b.length - a.length)[0] ?? null;
    // The map, the links and the open tickets first. The scan of the repositories folder only when they do not hold the path.
    return deepest(await m.knownRepos()) ?? deepest(await m.repoMap.checkouts().catch(() => []));
  };
  return {
    machine: async () => ({ problems: await machineProblems(m), agents: !!m.agentDeps, image: m.config.runnerImage, reposDir: m.config.reposDir }),
    async checkout(named) {
      // `owner/name` is the machine's own checkout of it, as the routes resolve it.
      const byName = await m.repoRefs.pathOf(named);
      if (byName) return { path: resolve(byName), slug: await slugOf(byName) };
      if (!isAbsolute(named)) return null;
      const asked = resolve(named);
      // A path is any folder that a caller names, and git in a folder obeys that folder's own config. So the path is first held against the
      // checkouts that the machine knows, with no git: a folder inside one stands for it. A worktree is outside its checkout, and its `.git`
      // file names the checkout: that file is read as text, and what it names counts only when the machine knows it.
      const ofWorktree = async (): Promise<string | null> => {
        const main = await worktreeMainOf(asked);
        return main === null ? null : knownRootOf(main);
      };
      const root = (await knownRootOf(asked)) ?? (await ofWorktree());
      if (!root) return null;
      // From here git runs, in a checkout of the machine's own. The machine's checkout of the same repository is the one that answers.
      const slug = await slugOf(root);
      const own = slug ? await m.repoRefs.pathOf(slug) : null;
      return { path: resolve(own ?? root), slug };
    },
    health: async (path) => (await repoHealth(m, [path])())[0]!,
    async project(path) {
      const address = await m.repoAddressOf(path);
      if (!address) return null;
      const rows = (await m.projectDirectory.rows()).filter((row) => typeof row.repo === "string" && row.repo.toLowerCase() === address.toLowerCase());
      const row = rows.find((one) => one.archived !== true);
      return row ? { name: String(row.name ?? ""), prefix: typeof row.prefix === "string" ? row.prefix : null, active: isProjectActive(row) } : null;
    },
    async settings(path) {
      // The row as it is kept: no file is read, so nothing is imported here.
      const row = await m.policies.settings.get(await m.policies.settings.keyOf(path));
      return row && row.source !== "pipeline_md" ? { source: wireSource(row.source), rev: row.rev, importedAt: row.importedAt, values: row.values } : null;
    },
    async configFile(path) {
      const head = await git.defaultBranchCommit(path).catch(() => null);
      if (!head) return { branch: null, file: { kind: "absent" } };
      const blob = await git.blobAt(path, head.commit, CONFIG_FILE, CONFIG_MAX_BYTES);
      return { branch: head.ref.replace(/^refs\/(?:remotes\/origin|heads)\//, ""), file: blob.kind === "file" ? { kind: "file", text: blob.text } : blob.kind === "absent" ? { kind: "absent" } : { kind: "other" } };
    },
  };
}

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
      setup: setupReads(m),
      proofs: m.configProofs,
      own: { pipeline: m.pipeline, planner, sessions: new Sessions(m.pipeline) },
      changes: m.changes,
      onChange: (listen) => m.bus.subscribe((message) => void (message.type === "changes.changed" && listen(message.id))),
      redact: (text) => secretRedactor(m.secretsNow())(text),
    }),
  };
}
