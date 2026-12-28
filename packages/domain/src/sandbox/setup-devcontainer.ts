// The devcontainer a setup proposes (RFC 0019), as files of the repository. The proposal gives a folder and three texts. The machine names
// the files, so a model's text never chooses a path.
import { devcontainerBuildAt, devcontainerOf } from "./devcontainer.ts";
import { dockerfileKey } from "./dockerfile-key.ts";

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
 * Why the Dockerfile that the machine would build at the proposal's commit (`builds`) is not the proposal's own; null when it is. The gate shows the
 * proposal's texts and its approval approves a key, so the whole key is compared: the file's text, the args, the context and the ignore file. The
 * machine reads `.devcontainer/luna/devcontainer.json` first, and a repository that has one can build the proposal's Dockerfile with its own args and
 * context.
 */
export function setupDockerfileMismatch(proposed: ProposedDevcontainer, builds: { path: string; key: string }): string | null {
  const own = `${proposed.dir}/${SETUP_DOCKERFILE}`;
  const read = "the repository has a devcontainer that the machine reads first (.devcontainer/luna/devcontainer.json comes before .devcontainer/devcontainer.json)";
  const change = `Write the proposal's devcontainer in that folder (dir: ".devcontainer/luna"), or leave the devcontainer out to keep the repository's own`;
  if (builds.path !== own) return `the machine would build ${builds.path.replace(/\s+/g, " ").slice(0, 200)}, not the proposal's ${own}: ${read}. ${change}`;
  const parsed = devcontainerOf(proposed.json);
  const build = parsed.ok && parsed.dockerfile ? devcontainerBuildAt(proposed.dir, parsed.dockerfile) : null;
  if (build?.ok && builds.key === dockerfileKey({ text: proposed.dockerfile, args: build.args, context: build.contextRel, ignore: proposed.dockerignore })) return null;
  return `the machine would build ${own} with build args, a context or an ignore file that the proposal does not have: ${read}. ${change}`;
}
