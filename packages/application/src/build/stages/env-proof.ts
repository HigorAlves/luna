// The machine's check of an agent's `env_broken` claim: it runs the card's scenario test files with the repository's own test line, and says whether the run reached the tests.
import { commonModeFailure, machineRedLines, testPassedInRun } from "@hardness/domain/build";
import { safe } from "@hardness/domain/shared";
import type { StageContext } from "@application/shared/ports.ts";

export interface EnvProofDeps {
  readSource?: (worktree: string, file: string) => Promise<string | null>;
  runTagged?: (context: StageContext, worktree: string, files: string[]) => Promise<{ text: string } | null>;
}

/** "reached": a test of the run got to its assertions. "failed": it did not, or one error failed every scenario. "none": the machine has no run to judge. */
export type EnvProof = { run: "reached" | "failed" | "none"; error?: string };

/** `files` are run as they are; `tests` are the scenarios whose files the run is read for. */
export async function proveEnv(deps: EnvProofDeps, round: StageContext, where: string, files: string[], tests: Array<{ id: string; file: string }>): Promise<EnvProof> {
  if (!deps.runTagged || !deps.readSource || files.length === 0) return { run: "none" };
  try {
    const ran = await deps.runTagged(round, where, files);
    if (!ran) return { run: "none" };
    const read = await Promise.all(tests.map(async ({ id, file }) => {
      const source = await deps.readSource!(where, file).catch(() => null);
      return source ? { id, file, source } : null;
    }));
    const found = read.flatMap((r) => (r ? [r] : []));
    const shared = found.length === read.length ? commonModeFailure(ran.text, found) : null;
    if (shared) return { run: "failed", error: safe(shared).slice(0, 200) };
    return { run: found.some((r) => machineRedLines(ran.text, r.file, r.source, r.id) !== null || testPassedInRun(ran.text, r.file, r.source, r.id)) ? "reached" : "failed" };
  } catch {
    return { run: "none" };
  }
}
