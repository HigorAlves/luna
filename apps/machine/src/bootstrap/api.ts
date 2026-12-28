// The HTTP API over everything built.
import { serve } from "@hono/node-server";
import { fileStore as economyStore } from "@hardness/adapters/economy";
import { taskDiff } from "@hardness/adapters/git";
import { gitIdentity } from "@hardness/adapters/git";
import { createApp } from "@hardness/adapters/http";
import { createMcpApi } from "@hardness/adapters/http";
import { instanceIdOf } from "@hardness/adapters/persistence";
import { pgRepoSignals } from "@hardness/adapters/persistence";
import { exec } from "@hardness/adapters/process";
import { approveRepoBase, waitingDraftSource } from "@hardness/application/sandbox";
import { GIT } from "@hardness/application/shared";
import { Container } from "../container.ts";
import { readinessProblems } from "@hardness/application/projects";
import { loadCursor } from "@hardness/application/ship";
import { shipViewOf } from "@hardness/application/ship";
import { tracingOf } from "@hardness/application/agents";
import type { Machine } from "./machine.ts";
import { economyOf, repoHealth } from "./repo-health.ts";

/** What keeps the machine from working, as `/health` says it. The identity is read on each call, so a machine fixed in place turns healthy without a restart; the stub reason is fixed at boot. */
export const machineProblems = async (m: Machine): Promise<string[]> =>
  readinessProblems({ github: m.serviceCredentials.primary("github")?.source ?? null, githubUndecided: m.settings.undecided().includes("github"), identity: await gitIdentity(process.cwd()), stubReason: m.stubReason });

/**
 * A person approves the exact base the repository's luna.yaml (on the user's checkout) names now, or the exact key of the Dockerfile its devcontainer builds
 * now, on the default branch or at the commit of a draft that waits; any other is refused. A draft counts only while its ref still names the commit of its
 * proof. One function for the route and for the Inbox: both show the same Dockerfile, so both approve by the same rules.
 */
export const baseApproval =
  (m: Pick<Machine, "agentDeps" | "knownRepos" | "policies">) =>
  async (repo: string, base: string): Promise<{ ok: true } | { ok: false; reason: string }> => {
    const { agentDeps: deps } = m;
    if (!deps) return { ok: false, reason: "repository images are off on this machine" };
    const draftSourceOf = waitingDraftSource({ images: deps.repoImages, source: deps.imageSource, git: Container.get(GIT) });
    return approveRepoBase({ knownRepos: m.knownRepos, policyOf: (r) => m.policies.for(r), sourceOf: (r) => deps.imageSource.for(r), draftSourceOf, approvals: deps.approvals, approved: (r) => deps.repoImages.approved(r) }, repo, base);
  };

export function buildApp(m: Machine): ReturnType<typeof createApp> {
  const { config, db, policies, telemetry, bus, stubs, engineBudgets, credentials, repoMap, pulls, prDesk, prTasks, packRuns, qaImageReady, mcpClients, jiraTasks, backlog, ticketMachine, knownRepos, compliance } = m;
  const economy = economyOf(m);
  const approveBase = baseApproval(m);
  /** The MCP servers (RFC 0013): tokens in the state dir, the OAuth redirect at the board's address (`MACHINE_PUBLIC_URL`, else this machine's own port). */
  const { store: mcpStore, redirect: mcpRedirect, mcpFor } = mcpClients;
  return createApp({
    areas: m.areas,
    idempotency: m.idempotency,
    // A database that cannot be read says so everywhere else: `/health` goes on without its identity.
    about: async () => {
      const instanceId = await instanceIdOf(db).catch(() => null);
      return { ...(instanceId ? { instanceId } : {}), version: config.version };
    },
    prDesk,
    reposDir: config.reposDir,
    policies,
    qaImage: qaImageReady,
    mcp: createMcpApi({ mcp: mcpFor(), store: mcpStore, redirectUrl: mcpRedirect }),
    knownRepos,
    // The ticket chat's planner reads only the repo map and the remembered repos: a task's repoPath is a client's word.
    chatRepos: () => repoMap.checkouts(),
    sandboxPolicy: config.sandboxPolicy,
    engineRelay: config.egress.relay,
    tracing: () => tracingOf(telemetry),
    problems: () => machineProblems(m),
    approveBase,
    ...(economy ? { economy } : {}),
    repoHealth: repoHealth(m),
    resolveRepo: (given) => m.repoRefs.pathOf(given),
    db,
    pipeline: m.pipeline,
    bus,
    backlog,
    tickets: ticketMachine,
    compliance,
    stubs,
    pulls,
    prTasks,
    jira: jiraTasks,
    ...(packRuns ? { runs: packRuns } : {}),
    screen: m.ticketScreen,
    ...(m.configProofs ? { configProofs: m.configProofs } : {}),
    // A repo's own runs and cost: its stage runs, the guard's stops and the ledger. Read-only, so it has its own view of the economy's files.
    repoSignals: pgRepoSignals(db, economyStore(config.stateDir)),
    sla: (task) => m.slaClocks.for(task),
    slaAll: (tasks) => m.slaClocks.forAll(tasks),
    shipView: async (taskId) => shipViewOf(await loadCursor(config.stateDir, taskId)),
    taskDiff: (worktreePath, repoPath, file) => taskDiff(exec, worktreePath, repoPath, file),
    credentials,
    engineBudgets,
    access: { host: config.host, port: config.port, publicPort: config.publicPort, token: config.apiToken },
  });
}

export function serveApi(m: Machine): ReturnType<typeof serve> {
  const { config, real } = m;
  const app = buildApp(m);
  const server = serve({ fetch: app.fetch, port: config.port, hostname: config.host }, (info) => {
    const agents = [...new Set([...Object.keys(real), "verifying", "delivering", "shipping"])];
    console.log(
      `machine listening on http://${config.host}:${info.port} · real stages: ${agents.join(", ")} · up to ${config.maxConcurrentTasks} task(s) at once${config.apiToken ? " · API token required" : ""}`,
    );
  });
  return server;
}
