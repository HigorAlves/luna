// No push of the machine's carries a secret (RFC 0021). Every push asks the git port where it goes (`pushRemote`), so the gate is there, once:
// Build's checkpoints, the delivery, the fixes on a PR and the merges all pass it. A scan that did not run does not stop a push; Verify's report says so.
import type { GitPort } from "@application/shared/ports/git.ts";
import { safe } from "@hardness/domain/shared";
import { type ChangeScanDeps, scanCommits } from "./change-scan.ts";

export interface PushGateDeps extends Omit<ChangeScanDeps, "git"> {
  /** The project of the ticket that works in this folder; null for a folder that is no ticket's (a person's own checkout). */
  projectAt: (worktreePath: string) => Promise<string | null>;
  headCommit: (worktreePath: string) => Promise<string>;
  /** The newest commit of the branch that the remote has already, or that is the project's; null when it cannot be said. */
  pushedBase: (worktreePath: string, repoPath: string) => Promise<string | null>;
}

const SHOWN = 3;
/** How a push that the gate stopped begins. It is the card's to repair, and the same push again is refused the same. */
const SECRET_HELD = "the change holds a secret";
export const holdsSecret = (error: string): boolean => error.startsWith(SECRET_HELD);

export function withPushGate<G extends Pick<GitPort, "pushRemote">>(git: G, deps: PushGateDeps): G {
  /** What stops the push, in words; null when nothing does. */
  async function secretIn(path: string): Promise<string | null> {
    if (!deps.scan.enabled) return null;
    const repoPath = await deps.projectAt(path);
    if (!repoPath) return null;
    const policy = await deps.policy(repoPath);
    if (policy.scan !== "block" || !policy.tools.includes("gitleaks")) return null;
    const [head, base] = await Promise.all([deps.headCommit(path), deps.pushedBase(path, repoPath)]);
    if (!base || base === head) return null;
    const { serious } = await scanCommits(deps, { worktreePath: path, repoPath, head, base, policy, tools: ["gitleaks"] });
    if (serious.length === 0) return null;
    const where = serious.slice(0, SHOWN).map((f) => `${safe(f.path).slice(0, 200)}:${f.line} (${f.scan!.rule})`);
    return `${SECRET_HELD}: ${where.join(", ")}${serious.length > SHOWN ? ` and ${serious.length - SHOWN} more` : ""}. Take it out of the branch's commits, and revoke it if it is real`;
  }
  return {
    ...git,
    async pushRemote(run, path, env) {
      const to = await git.pushRemote(run, path, env);
      if ("refused" in to) return to;
      const secret = await secretIn(path).catch((error: unknown) => {
        console.warn(`security scan: a push was not scanned: ${safe(error instanceof Error ? error.message : String(error)).slice(0, 300)}`);
        return null;
      });
      return secret ? { refused: secret, secret: true } : to;
    },
  };
}
