// The devcontainer a setup proposes (RFC 0019), as files of the repository. The proposal gives a folder and three texts. The machine names
// the files, so a model's text never chooses a path.
import { devcontainerOf } from "./devcontainer.ts";

/** The name the machine writes a proposed Dockerfile under, beside its devcontainer.json. */
export const SETUP_DOCKERFILE = "Dockerfile";

export interface ProposedDevcontainer {
  dir: ".devcontainer" | ".devcontainer/luna";
  json: string;
  dockerfile: string;
  dockerignore?: string | undefined;
}

/** The files of the proposal, as paths from the repository root: `devcontainer.json`, the Dockerfile, and its own ignore file when the proposal has one. */
export function setupDevcontainerFiles(proposed: ProposedDevcontainer): Array<{ path: string; text: string }> {
  return [
    { path: `${proposed.dir}/devcontainer.json`, text: proposed.json },
    { path: `${proposed.dir}/${SETUP_DOCKERFILE}`, text: proposed.dockerfile },
    ...(proposed.dockerignore !== undefined ? [{ path: `${proposed.dir}/${SETUP_DOCKERFILE}.dockerignore`, text: proposed.dockerignore }] : []),
  ];
}

/** Why the machine would not build the proposal's Dockerfile from its devcontainer.json; null when it would. */
export function setupDevcontainerProblem(proposed: ProposedDevcontainer): string | null {
  const parsed = devcontainerOf(proposed.json);
  if (!parsed.ok) return parsed.reason;
  if (parsed.image) return `devcontainer.json names the image ${JSON.stringify(parsed.image.slice(0, 200))} and a Dockerfile: the image wins, and the Dockerfile is not built. Write the base as the Dockerfile's FROM line`;
  if (parsed.dockerfile?.dockerfile.replace(/^\.\//, "") !== SETUP_DOCKERFILE) return `devcontainer.json does not build the Dockerfile beside it: write "build": { "dockerfile": "${SETUP_DOCKERFILE}", "context": "<the repository root>" }`;
  return null;
}

/**
 * Why the Dockerfile that the machine would build at the proposal's commit (`builds`, a path from the repository root) is not the proposal's own;
 * null when it is. The gate shows the proposal's file and its approval approves a key, so the two must be one file. The machine reads
 * `.devcontainer/luna/devcontainer.json` first: a repository that has one keeps a proposal in `.devcontainer` unread.
 */
export function setupDockerfileMismatch(proposed: Pick<ProposedDevcontainer, "dir">, builds: string): string | null {
  const own = `${proposed.dir}/${SETUP_DOCKERFILE}`;
  if (builds === own) return null;
  const other = builds.replace(/\s+/g, " ").slice(0, 200);
  return `the machine would build ${other}, not the proposal's ${own}: the repository has a devcontainer that the machine reads first (.devcontainer/luna/devcontainer.json comes before .devcontainer/devcontainer.json). Write the proposal's devcontainer in that folder (dir: ".devcontainer/luna"), or leave the devcontainer out to keep the repository's own`;
}
