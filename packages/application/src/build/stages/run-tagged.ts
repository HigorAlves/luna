// The machine's own run of the tests the writer tagged: the repo's test checks, narrowed to those files, in the card's sandbox. The judge reads what
// the runner printed, not the writer's account of it. A check that cannot be narrowed safely is not run: this never runs a whole suite.
import type { CheckSpec, ServiceSpec } from "@hardness/contracts";
import { checkCommand, isTestCheck } from "@hardness/domain/verify";
import { narrowLine, narrowedArgv } from "@hardness/domain/verify";
import type { Trust } from "@hardness/domain/shared";
import { withPutBack, type PutBackTree } from "@application/sandbox/put-back.ts";
import { runChecks } from "@application/verify/stages/sweep.ts";

/** The whole run may take this long; the tagged files are a few tests. */
const RUN_TAGGED_MS = 10 * 60_000;

export interface RunTaggedDeps {
  exec: Parameters<typeof runChecks>[0]["exec"];
  policy: (repoPath: string) => Promise<{ checks: CheckSpec[] | null; services: Record<string, ServiceSpec> }>;
  timeoutMs?: number;
  /** What puts the worktree back after the run. Without it the run's files stay. */
  tree?: PutBackTree;
}

export async function runTaggedChecks(
  deps: RunTaggedDeps,
  input: { worktree: string; repoPath: string; files: string[]; env: NodeJS.ProcessEnv; trust?: Trust; signal?: AbortSignal; onBlocked?: Parameters<typeof runChecks>[0]["onBlocked"] },
): Promise<{ text: string } | null> {
  try {
    const { checks, services } = await deps.policy(input.repoPath);
    const commands = (checks ?? [])
      .filter(isTestCheck)
      .flatMap((c) => {
        // A check that runs in a folder reads its files relative to it.
        const folder = c.cwd && c.cwd !== "." ? `${c.cwd.replace(/\/+$/, "")}/` : "";
        const own = folder ? input.files.filter((f) => f.startsWith(folder)).map((f) => f.slice(folder.length)) : input.files;
        if (own.length === 0) return [];
        // The check's own line says how to run a few files (a setup file first, say); it wins over the machine's guess.
        const line = c.narrow ? narrowLine(c.narrow, own) : null;
        if (c.narrow && !line) return [];
        const base = checkCommand(line ? { ...c, run: line } : c);
        const argv = line ? base.argv : narrowedArgv(base.argv, own);
        return argv ? [{ ...base, argv, cmd: argv[argv.length - 1]! }] : [];
      });
    if (commands.length === 0) return null;
    const run = await withPutBack(deps.tree, input.worktree, () => runChecks({ commands, exec: deps.exec, cwd: input.worktree, env: input.env, services, repoPath: input.repoPath, stage: "implementing", timeoutMs: deps.timeoutMs ?? RUN_TAGGED_MS, ...(input.trust ? { trust: input.trust } : {}), ...(input.signal ? { signal: input.signal } : {}), ...(input.onBlocked ? { onBlocked: input.onBlocked } : {}) }));
    if (run.aborted || run.missingTool) return null;
    const texts = commands.flatMap((c) => run.ended?.[c.name]?.text ?? []);
    return texts.length > 0 ? { text: texts.join("\n") } : null;
  } catch {
    return null;
  }
}
