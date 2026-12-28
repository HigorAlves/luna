// The image a repository's stages run in: the machine's own, or one built for the repository from the base its own
// luna.yaml names (`sandbox.image.base`) with the machine's layer on top. The base is checked first (a plain reference,
// Linux, glibc, the host's architecture); a base that fails is refused with the reason and the repository runs on the
// machine's image. A build that fails throws `RepoImageError`, whose reason is untrusted text, flattened and capped.
import { imageSpecOf, repoImageTag, toolchainFindings, toolchainProbe, toolchainWarnings } from "@hardness/domain/sandbox";
import { safe } from "@hardness/domain/shared";
import { isDockerfileKey } from "@hardness/domain/sandbox";
import type { RepoDockerfile } from "./repo-image-source.ts";

export interface ImageBuildSpec {
  tag: string;
  base: string;
  baseDigest: string;
  machineImage: string;
  layerKey: string;
  signal?: AbortSignal;
}

/** The docker side, behind a port: `packages/adapters/src/docker/image-build.ts` is the real one. */
export interface ImageDocker {
  /** The key of the machine's layer: the label of the machine's image. */
  layerKey(machineImage: string): Promise<string>;
  /** Pulls the base and checks it: Linux, glibc, the host's architecture. */
  checkBase(base: string, signal?: AbortSignal, toolchains?: Record<string, string>, options?: { local?: boolean }): Promise<{ ok: true; digest: string; toolchainWarnings?: string[] } | { ok: false; reason: string }>;
  exists(tag: string): Promise<boolean>;
  /** The id of a local image; null when docker has none. A moved tag has a new id. */
  imageId(image: string): Promise<string | null>;
  /** Runs the toolchain probe of the declared tools in the image: no pull, no network, read-only. A docker error or a time out is `ok: false`, never a throw. */
  probeToolchains(image: string, toolchains: Record<string, string>, signal?: AbortSignal): Promise<{ ok: true; output: string } | { ok: false; reason: string }>;
  build(spec: ImageBuildSpec): Promise<{ ok: true } | { ok: false; log: string }>;
  /** Builds an approved Dockerfile of the repository on the default network (no secrets, no credentials); the log comes back either way. */
  buildDockerfile(spec: DockerfileBuildSpec): Promise<{ ok: true; log: string } | { ok: false; log: string }>;
}

export interface DockerfileBuildSpec {
  tag: string;
  /** The approved key: kept as a label on the image. */
  key: string;
  /** The approved bytes; a build runs these, not what the repository holds by then. */
  text: string;
  /** The approved Dockerfile's own .dockerignore, written beside the built copy so BuildKit reads it. */
  ignore?: string;
  /** The context is exported from `commit` of the repository (`git archive`): the default branch's, never the working tree. `contextRel` is `.` for the root. */
  repoPath: string;
  commit: string;
  contextRel: string;
  args: Record<string, string>;
  signal?: AbortSignal;
}

/** What happened to a repository's image, for the card that needed it (`taskId`): a row on its stream. Text is flattened and capped. */
export type RepoImageEvent = { taskId?: string; repoPath: string } & (
  | { kind: "image.build_started"; base: string }
  | { kind: "image.built"; image: string; base: string }
  | { kind: "image.refused"; base?: string; reason: string }
  /** A base the repository names that no person approved for it: not pulled, not built (a machine-only kind: a stage's own events are stored under `stage.`). */
  | { kind: "image.base_pending"; base: string }
  | { kind: "image.build_failed"; base: string; reason: string }
  /** A Dockerfile the repository builds from that no person approved (this exact content): not built. */
  | { kind: "image.dockerfile_pending"; path: string; key: string }
  /** An approved Dockerfile was built, on the default network; `log` is the capped tail of the build. */
  | { kind: "image.dockerfile_built"; image: string; path: string; log: string }
);

/** Why a repository runs on the image it does: `own_base` is its own base (or built Dockerfile); the others ran on the machine's image. */
export type ImageWhy = "no_base" | "pending" | "refused" | "build_failed" | "own_base";

export interface ToolchainCheck {
  /** Lines that end a card: a tool the image lacks, or a version that differs at the pin's precision. */
  stop: string[];
  note: string[];
  why: ImageWhy;
  /** The base the repository names, when it names one. */
  base?: string;
  /** Why a refused or failed base could not be used. */
  reason?: string;
}

/** What names a repository's image: a base, else the Dockerfile its devcontainer builds. */
export interface ImageSource {
  base?: string | null;
  dockerfile?: Pick<RepoDockerfile, "path" | "commit" | "contextRel" | "args" | "text" | "ignore" | "key"> | null;
}

/** The image of a draft, or why it has none. A draft never runs on the machine's image in place of the one it names. */
export type DraftImage =
  /** `warnings` say what the image does not have of the draft's `toolchains`: after the merge, a card stops at its toolchain step for the same. */
  | { ok: true; image: string; warnings?: string[] }
  /** No person approved this Dockerfile: nothing was built. */
  | { ok: false; why: "dockerfile_pending"; dockerfile: { path: string; key: string } }
  /** No person approved the base it names: nothing was pulled. */
  | { ok: false; why: "base_pending"; base: string }
  /** The base, or the image its Dockerfile built, cannot run a stage. */
  | { ok: false; why: "refused"; reason: string }
  | { ok: false; why: "build_failed"; reason: string };

export interface RepoImagesDeps {
  machineImage: string;
  /** The repository's `sandbox.image`, from its own luna.yaml as the machine already reads policy. */
  imageOf: (repoPath: string) => Promise<ImageSource | undefined>;
  /** The repository's `toolchains` from luna.yaml; the probe checks the image against them. */
  toolchainsOf?: (repoPath: string) => Promise<Record<string, string>>;
  slugOf: (repoPath: string) => string;
  /** The id of the tree that a Dockerfile's build context is at `commit` (`.` for the root). It is part of the built image's tag, so an image is
   *  reused only for the same context. The approved key covers the Dockerfile, not the files of its context. Throws when git cannot read it. */
  contextTree: (repoPath: string, commit: string, contextRel: string) => Promise<string>;
  docker: ImageDocker;
  /** The bases a person approved, per repository and exact reference; a base without it is neither pulled nor built. */
  approvals: { isApproved(repoPath: string, base: string): Promise<boolean>; /** Every reference and `dockerfile=` key approved for the repository. */ list?(repoPath: string): Promise<string[]> };
  /** How long a repository's resolved image is trusted before its base is looked at again (a floating tag moves). Default ten minutes. */
  ttlMs?: number;
  now?: () => number;
  onEvent?: (event: RepoImageEvent) => void;
}

export interface RepoImages {
  /** The image the repository's stages run in, built first when it names a base and has none yet. */
  ensure(repoPath: string, signal?: AbortSignal, taskId?: string): Promise<{ image: string }>;
  /** The reference the repository names that is waiting for a person; null when it names none, or its base is approved. */
  pending(repoPath: string): Promise<string | null>;
  /** The Dockerfile the repository builds from that waits for a person (`changed`: an earlier one was approved); null when it names none, or it is approved. */
  pendingDockerfile(repoPath: string): Promise<{ path: string; key: string; changed: boolean } | null>;
  /** A person approved the base the repository names now: what was remembered of its refusals and failures is forgotten. */
  approved(repoPath: string): void;
  /** What the last probes found wrong with its `toolchains` (stop and note lines); empty when nothing, or not probed yet. */
  warnings(repoPath: string): string[];
  /** Checks the `toolchains` of the settings against the image the repository runs in: its own base, else the machine's image. Probes once per image and toolchains. A probe that fails is a note, never a stop. Call it after `ensure`. */
  toolchainCheck(repoPath: string, signal?: AbortSignal): Promise<ToolchainCheck>;
  /** What this machine knows of the repository's own image: its tag, when it was built here, the last failure; null when it has none. */
  status(repoPath: string): { image: string; builtAt: string | null; lastFailure: string | null } | null;
  /** The image of a draft (RFC 0019): the approval check and the build steps of `ensure`, for a source the caller read at the draft's commit. It reads
   *  and writes nothing that a card reads (the resolved image, the status, the warnings, what is remembered of a failure), and emits no event.
   *  `ref` is what the person calls the draft (a branch, else its commit); `toolchains` are the draft's own. */
  ensureFrom(repoPath: string, source: ImageSource, options?: { signal?: AbortSignal; ref?: string; toolchains?: Record<string, string> }): Promise<DraftImage>;
  /** The Dockerfile of the repository's last draft that waits for a person, with the commit it was read at; null when none waits, or it is approved. */
  pendingDraft(repoPath: string): Promise<{ path: string; key: string; changed: boolean; commit: string; ref: string } | null>;
}

/** What the build steps report as they go. A card's `ensure` keeps each in the repository's memos; a draft keeps none. */
interface BuildNotes {
  emit(event: RepoImageEvent): void;
  /** A build failed; `image` is the tag it was building. Called before the throw. */
  failed(reason: string, image: string): void;
  warned(lines: string[]): void;
  /** The machine's layer was built on the base now. */
  built(image: string): void;
}
const NO_NOTES: BuildNotes = { emit() {}, failed() {}, warned() {}, built() {} };

export class RepoImageError extends Error {
  constructor(readonly reason: string) {
    super(reason);
    this.name = "RepoImageError";
  }
}

const REASON_CAP = 800;
const TAIL_LINES = 12;

/** The tail of a build log as one safe line: the reason is at the end, the rest is noise. */
export function logTail(log: string): string {
  const tail = log.trimEnd().split("\n").slice(-TAIL_LINES).join("\n");
  const flat = safe(tail);
  return flat.length > REASON_CAP ? `...${flat.slice(-REASON_CAP)}` : flat;
}

export function repoImages(deps: RepoImagesDeps): RepoImages {
  const resolved = new Map<string, { base: string; image: string; at: number; baseRef: string }>();
  /** Why the last `ensure` chose its image, and the reference a probe of that choice runs in. */
  const chose = new Map<string, { why: ImageWhy; base?: string; reason?: string; probeIn: string }>();
  const found = new Map<string, string[]>();
  const probed = new Map<string, Promise<{ ok: true; output: string } | { ok: false; reason: string }>>();
  /** A refusal or a failure of one base for one repository, remembered for a while so every stage, check and graph build does not pull again. */
  const memory = new Map<string, { at: number; refusal: string } | { at: number; failure: string }>();
  const waiting = new Set<string>();
  const warned = new Map<string, string[]>();
  /** The Dockerfile of each repository's last draft that had no approval. A later draft of the repository replaces it, or ends it. */
  const drafts = new Map<string, { path: string; key: string; commit: string; ref: string }>();
  const machineWhy = (repoPath: string, why: ImageWhy, extra: { base?: string; reason?: string } = {}) => {
    chose.set(repoPath, { why, ...extra, probeIn: deps.machineImage });
    return { image: deps.machineImage };
  };
  const queues = new Map<string, Promise<unknown>>();
  const now = deps.now ?? Date.now;
  const ttl = deps.ttlMs ?? 10 * 60_000;
  const statuses = new Map<string, { image: string; builtAt: string | null; lastFailure: string | null }>();
  const emit = (event: RepoImageEvent) => deps.onEvent?.(event);
  const keyOf = (repoPath: string, base: string) => `${repoPath}\0${base}`;
  /** One queue per base: a slow registry holds up the repositories that name it, not the others. */
  const queued = <T>(base: string, job: () => Promise<T>): Promise<T> => {
    const run = (queues.get(base) ?? Promise.resolve()).then(job, job);
    const tail = run.catch(() => undefined);
    queues.set(base, tail);
    void tail.then(() => queues.get(base) === tail && queues.delete(base));
    return run;
  };
  /** The caller stops waiting when it is aborted; the job itself carries on for whoever else asked. */
  const abortable = <T>(promise: Promise<T>, signal?: AbortSignal): Promise<T> => {
    if (!signal) return promise;
    return new Promise<T>((resolve, reject) => {
      const onAbort = () => reject(Object.assign(new Error("stopped while waiting for the repository's image"), { name: "AbortError" }));
      if (signal.aborted) return onAbort();
      signal.addEventListener("abort", onAbort, { once: true });
      promise.then(resolve, reject).finally(() => signal.removeEventListener("abort", onAbort));
    });
  };

  /** The build steps for an approved name: an approved Dockerfile is built first (reused by its tag, which names the file's key and its context's tree),
   *  then the base is checked and the machine's layer put on it. A base that fails its check is `ok: false`; a build that fails is told to `notes`, then thrown. */
  const construct = async (
    repoPath: string,
    target: { name: string; label: string; df: ImageSource["dockerfile"]; toolchains: Record<string, string>; signal?: AbortSignal; at: { repoPath: string; taskId?: string }; draft?: true },
    notes: BuildNotes,
  ): Promise<{ ok: true; image: string; baseRef: string } | { ok: false; reason: string }> => {
    const { name, label, df, toolchains, signal, at } = target;
    // A Dockerfile is built first (reused by its tag), then the built image is probed where it is, without a pull.
    let baseRef = name;
    if (df) {
      const ofKey = `hardness-devcontainer-${deps.slugOf(repoPath)}:${df.key.slice("dockerfile=sha256:".length, "dockerfile=sha256:".length + 12)}`;
      baseRef = ofKey;
      if (target.draft) {
        // A draft's commit and the default branch's can hold one approved Dockerfile and two contexts. So a draft's tag also names its context's tree: a
        // card never finds an image built from files nobody merged. A card's tag names the file alone, so a merge that changes another file rebuilds nothing.
        const tree = await deps.contextTree(repoPath, df.commit, df.contextRel).catch(() => "");
        if (!/^[0-9a-f]{40,64}$/.test(tree)) {
          // No tree, no tag: nothing is built, and nothing built for another context is used in its place.
          const reason = `git could not read the build context ${safe(df.contextRel).slice(0, 255)} at ${safe(df.commit).slice(0, 7)}`;
          notes.failed(reason, ofKey);
          throw new RepoImageError(reason);
        }
        baseRef = `${ofKey}-${tree.slice(0, 12)}`;
      }
      if (!(await deps.docker.exists(baseRef))) {
        notes.emit({ ...at, kind: "image.build_started", base: safe(label) });
        const out = await deps.docker.buildDockerfile({ tag: baseRef, key: df.key, text: df.text, ...(df.ignore !== undefined ? { ignore: df.ignore } : {}), repoPath, commit: df.commit, contextRel: df.contextRel, args: df.args, signal });
        if (!out.ok) {
          const reason = logTail(out.log);
          notes.failed(reason, baseRef);
          throw new RepoImageError(reason);
        }
        notes.emit({ ...at, kind: "image.dockerfile_built", image: baseRef, path: safe(df.path), log: logTail(out.log) });
      }
    }
    const checked = await deps.docker.checkBase(baseRef, signal, toolchains, df ? { local: true } : undefined);
    if (!checked.ok) return { ok: false, reason: logTail(checked.reason) };
    notes.warned((checked.toolchainWarnings ?? []).map((line) => safe(line).slice(0, 400)));
    const layerKey = await deps.docker.layerKey(deps.machineImage);
    const tag = repoImageTag(deps.slugOf(repoPath), checked.digest, layerKey);
    if (!(await deps.docker.exists(tag))) {
      notes.emit({ ...at, kind: "image.build_started", base: safe(label) });
      const built = await deps.docker.build({ tag, base: baseRef, baseDigest: checked.digest, machineImage: deps.machineImage, layerKey, signal });
      if (!built.ok) {
        const reason = logTail(built.log);
        notes.failed(reason, tag);
        throw new RepoImageError(reason);
      }
      notes.emit({ ...at, kind: "image.built", image: tag, base: safe(label) });
      notes.built(tag);
    }
    return { ok: true, image: tag, baseRef };
  };

  /** What a local image does not have of the declared toolchains, as a card's toolchain step finds it. A probe that does not run is one line that says so. */
  const lacking = async (image: string, toolchains: Record<string, string>, signal?: AbortSignal): Promise<string[]> => {
    if (!toolchainProbe(toolchains)) return [];
    const out = await deps.docker.probeToolchains(image, toolchains, signal).catch((error: unknown) => ({ ok: false as const, reason: error instanceof Error ? error.message : String(error) }));
    if (!out.ok) return [`toolchains: the probe did not run (${safe(out.reason).slice(0, 200)}), so the image is not checked`];
    return toolchainWarnings(toolchains, out.output).map((line) => safe(line).slice(0, 400));
  };

  return {
    status: (repoPath) => statuses.get(repoPath) ?? null,
    warnings: (repoPath) => [...new Set([...(warned.get(repoPath) ?? []), ...(found.get(repoPath) ?? [])])],
    async toolchainCheck(repoPath, signal) {
      if (!chose.has(repoPath)) await this.ensure(repoPath, signal).catch((error) => (error instanceof RepoImageError ? undefined : Promise.reject(error)));
      const { probeIn, ...why } = chose.get(repoPath) ?? { why: "no_base" as const, probeIn: deps.machineImage };
      const toolchains = (await deps.toolchainsOf?.(repoPath).catch(() => undefined)) ?? {};
      const result = (stop: string[], note: string[]): ToolchainCheck => {
        found.set(repoPath, [...stop, ...note].map((line) => safe(line).slice(0, 400)));
        return { stop, note, ...why };
      };
      if (!toolchainProbe(toolchains)) return result([], []);
      // The id changes when a tag moves, so a new image is probed again.
      const key = `${(await deps.docker.imageId(probeIn).catch(() => null)) ?? probeIn}\0${JSON.stringify(Object.entries(toolchains).sort(([a], [b]) => (a < b ? -1 : 1)))}`;
      let probe = probed.get(key);
      if (!probe) {
        probe = deps.docker.probeToolchains(probeIn, toolchains, signal).catch((error: unknown) => ({ ok: false as const, reason: error instanceof Error ? error.message : String(error) }));
        probed.set(key, probe);
      }
      const out = await probe;
      if (!out.ok) {
        probed.delete(key);
        return result([], [`toolchains: the probe did not run (${safe(out.reason).slice(0, 200)}), so the image is not checked`]);
      }
      const { stop, note } = toolchainFindings(toolchains, out.output);
      return result(stop, note);
    },
    approved(repoPath) {
      chose.delete(repoPath);
      for (const key of [...memory.keys()]) if (key.startsWith(`${repoPath}\0`)) memory.delete(key);
      resolved.delete(repoPath);
    },
    async pending(repoPath) {
      const spec = imageSpecOf(await deps.imageOf(repoPath));
      return spec.kind === "repo" && !(await deps.approvals.isApproved(repoPath, spec.base)) ? spec.base : null;
    },
    async pendingDockerfile(repoPath) {
      const source = await deps.imageOf(repoPath);
      const df = imageSpecOf(source).kind === "machine" ? source?.dockerfile : null;
      if (!df || (await deps.approvals.isApproved(repoPath, df.key))) return null;
      const changed = ((await deps.approvals.list?.(repoPath)) ?? []).some(isDockerfileKey);
      return { path: df.path, key: df.key, changed };
    },
    async ensure(repoPath, signal, taskId) {
      const at = { repoPath, ...(taskId ? { taskId } : {}) };
      const source = await deps.imageOf(repoPath);
      const spec = imageSpecOf(source);
      // A named base wins over a Dockerfile.
      const df = spec.kind === "machine" ? (source?.dockerfile ?? null) : null;
      if (spec.kind === "machine" && !df) return machineWhy(repoPath, "no_base");
      if (spec.kind === "refused") {
        emit({ ...at, kind: "image.refused", reason: safe(spec.reason) });
        return machineWhy(repoPath, "refused", { reason: safe(spec.reason) });
      }
      // What names the image: a base's reference, or the key of an approved Dockerfile.
      const name = df ? df.key : spec.kind === "repo" ? spec.base : "";
      const label = df ? `Dockerfile ${df.path}` : name;
      // Nothing of the base is touched, not even a pull, until a person approved this exact reference (or Dockerfile) for this repository.
      if (!(await deps.approvals.isApproved(repoPath, name))) {
        const key = keyOf(repoPath, name);
        if (!waiting.has(key)) {
          waiting.add(key);
          emit(df ? { ...at, kind: "image.dockerfile_pending", path: safe(df.path), key: name } : { ...at, kind: "image.base_pending", base: safe(name) });
        }
        return machineWhy(repoPath, "pending", { base: safe(label) });
      }
      const fresh = resolved.get(repoPath);
      if (fresh && fresh.base === name && now() - fresh.at < ttl) {
        chose.set(repoPath, { why: "own_base", base: safe(label), probeIn: fresh.baseRef });
        return { image: fresh.image };
      }
      const key = keyOf(repoPath, name);
      const remembered = memory.get(key);
      if (remembered && now() - remembered.at < ttl) {
        if ("failure" in remembered) {
          machineWhy(repoPath, "build_failed", { base: safe(label), reason: remembered.failure });
          throw new RepoImageError(remembered.failure);
        }
        return machineWhy(repoPath, "refused", { base: safe(label), reason: remembered.refusal });
      }
      return abortable(
        queued(name, async () => {
          const toolchains = (await deps.toolchainsOf?.(repoPath).catch(() => undefined)) ?? {};
          const out = await construct(repoPath, { name, label, df, toolchains, at, ...(signal ? { signal } : {}) }, {
            emit,
            failed: (reason, image) => {
              memory.set(key, { at: now(), failure: reason });
              emit({ ...at, kind: "image.build_failed", base: safe(label), reason });
              machineWhy(repoPath, "build_failed", { base: safe(label), reason });
              statuses.set(repoPath, { image: statuses.get(repoPath)?.image ?? image, builtAt: statuses.get(repoPath)?.builtAt ?? null, lastFailure: reason });
            },
            warned: (lines) => void warned.set(repoPath, lines),
            built: (image) => void statuses.set(repoPath, { image, builtAt: new Date(now()).toISOString(), lastFailure: null }),
          });
          if (!out.ok) {
            memory.set(key, { at: now(), refusal: out.reason });
            emit({ ...at, kind: "image.refused", base: safe(label), reason: out.reason });
            return machineWhy(repoPath, "refused", { base: safe(label), reason: out.reason });
          }
          const tag = out.image;
          memory.delete(key);
          resolved.set(repoPath, { base: name, image: tag, at: now(), baseRef: out.baseRef });
          chose.set(repoPath, { why: "own_base", base: safe(label), probeIn: out.baseRef });
          if (!statuses.get(repoPath) || statuses.get(repoPath)!.image !== tag) statuses.set(repoPath, { image: tag, builtAt: null, lastFailure: null });
          return { image: tag };
        }),
        signal,
      );
    },
    async pendingDraft(repoPath) {
      const draft = drafts.get(repoPath);
      if (!draft) return null;
      if (await deps.approvals.isApproved(repoPath, draft.key)) {
        drafts.delete(repoPath);
        return null;
      }
      const changed = ((await deps.approvals.list?.(repoPath)) ?? []).some(isDockerfileKey);
      return { ...draft, changed };
    },
    async ensureFrom(repoPath, source, options = {}) {
      const spec = imageSpecOf(source);
      // A named base wins over a Dockerfile, as in `ensure`.
      const df = spec.kind === "machine" ? (source.dockerfile ?? null) : null;
      // This draft is the repository's newest: an older draft's wait is over, whatever this one needs.
      drafts.delete(repoPath);
      if (spec.kind === "machine" && !df) return { ok: true, image: deps.machineImage, warnings: await lacking(deps.machineImage, options.toolchains ?? {}, options.signal) };
      if (spec.kind === "refused") return { ok: false, why: "refused", reason: safe(spec.reason) };
      const name = df ? df.key : spec.kind === "repo" ? spec.base : "";
      if (!(await deps.approvals.isApproved(repoPath, name))) {
        if (!df) return { ok: false, why: "base_pending", base: safe(name) };
        drafts.set(repoPath, { path: safe(df.path), key: df.key, commit: df.commit, ref: safe(options.ref ?? df.commit).slice(0, 255) });
        return { ok: false, why: "dockerfile_pending", dockerfile: { path: safe(df.path), key: df.key } };
      }
      const { signal } = options;
      // The draft's own warnings go back with its image. They are not kept for the repository's row, which is of the default branch.
      const warnings: string[] = [];
      try {
        const out = await abortable(
          queued(name, () => construct(repoPath, { name, label: df ? `Dockerfile ${df.path}` : name, df, toolchains: options.toolchains ?? {}, at: { repoPath }, draft: true, ...(signal ? { signal } : {}) }, { ...NO_NOTES, warned: (lines) => void warnings.push(...lines) })),
          signal,
        );
        return out.ok ? { ok: true, image: out.image, warnings } : { ok: false, why: "refused", reason: out.reason };
      } catch (error) {
        if (error instanceof RepoImageError) return { ok: false, why: "build_failed", reason: error.reason };
        throw error;
      }
    },
  };
}
