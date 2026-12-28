// OpenAPI route definitions of the repositories area: health, base approval, setup, config proposals and the luna.yaml checks.
// Every response schema is held to the type the handler's source returns with `expectSame`.
import { type Effort, EffortId, EngineId, PackId, ProposalsInput, SetupRepoInput, ConfigCheckInput, ConfigProveInput, type RepoHealth } from "@hardness/contracts";
import { createRoute, z } from "@hono/zod-openapi";

import type { ProofJob } from "@hardness/application/projects";
import type { AppProof, Proof, ProofImage } from "@hardness/application/projects";
import type { ConfigChange, Candidate, RepoSignal } from "@hardness/domain/projects";
import type { ConfigCheck } from "@hardness/domain/projects";
import { errorResponses, expectSame, jsonBody, jsonContent, type Same } from "../../openapi/schemas.ts";
import { TaskSchema } from "../../openapi/task.schema.ts";

const TAGS = ["Repos"];

export const RepoHealthSchema = z
  .object({
    repo: z.string().openapi({ example: "/Users/me/shop", description: "The checkout's path" }),
    image: z.object({
      inUse: z.string(),
      base: z.string().nullable(),
      builtAt: z.string().nullable(),
      lastFailure: z.string().nullable(),
      pendingBase: z.string().nullable(),
      pendingDockerfile: z.object({ path: z.string(), key: z.string(), changed: z.boolean(), ref: z.string().optional().openapi({ description: "The branch or the commit of the draft that waits; absent for the default branch's own Dockerfile" }), commit: z.string().optional().openapi({ description: "The commit that the draft's proof read the Dockerfile at. An approval is refused once `ref` names another commit" }) }).optional(),
    }),
    bounds: z.array(z.string()).optional(),
    notes: z.array(z.string()).optional(),
    graph: z.object({
      on: z.boolean(),
      commit: z.string().nullable(),
      behind: z.number().nullable(),
      graphify: z.string().nullable(),
      builtAt: z.string().nullable(),
      building: z.boolean(),
      lastFailure: z.string().nullable(),
    }),
    activity: z
      .object({
        status: z.enum(["needs_you", "failing", "ready", "idle"]),
        queued: z.number(),
        recent: z.array(z.enum(["passed", "needs_you", "failed"])),
        week: z.object({ runs: z.number(), firstPassRate: z.number().nullable(), escalationRate: z.number().nullable(), costUsd: z.number() }),
      })
      .optional(),
  })
  .openapi("RepoHealth");
expectSame<Same<z.infer<typeof RepoHealthSchema>, RepoHealth>>();

export const ConfigCheckSchema = z
  .object({ ok: z.boolean(), problems: z.array(z.string()), warnings: z.array(z.string()), unknownKeys: z.array(z.string()) })
  .openapi("ConfigCheck");
expectSame<Same<z.infer<typeof ConfigCheckSchema>, ConfigCheck>>();

const AppProofSchema = z
  .object({
    ok: z.boolean(),
    seconds: z.number(),
    reason: z.string().optional(),
    needsSecrets: z.array(z.string()).optional().openapi({ description: "The secrets the app start and its seed name, when a draft did not start the app for them" }),
    logTail: z.string().optional(),
    refused: z.array(z.string()),
  })
  .openapi("AppProof");
expectSame<Same<z.infer<typeof AppProofSchema>, AppProof>>();

const ProofSchema = z
  .object({
    proof: z.array(z.object({ name: z.string(), cmd: z.string(), ok: z.boolean(), tail: z.string() })),
    app: AppProofSchema.nullable(),
    log: z.string(),
    refused: z.array(z.string()).openapi({ description: "Hosts a check or the app tried to reach that no list names (`host:port`)" }),
    bounds: z.array(z.string()).optional(),
  })
  .openapi("ConfigProof");
expectSame<Same<z.infer<typeof ProofSchema>, Proof>>();

const ProofReportSchema = z.object({ name: z.string(), cmd: z.string(), ok: z.boolean(), tail: z.string() });
const ProofImageSchema = z
  .object({
    kind: z.enum(["dockerfile", "base", "machine"]).openapi({ description: "Built from the devcontainer's Dockerfile, a base that the config or the devcontainer names, or the machine's own image" }),
    from: z.string().openapi({ description: "The same in a few words", example: "built from .devcontainer/Dockerfile" }),
    notes: z.array(z.string()).openapi({ description: "What the machine does not apply of the devcontainer at the draft's commit" }),
    warnings: z.array(z.string()).openapi({ description: "What the image does not have of the config's `toolchains`" }),
  })
  .openapi("ConfigProofImage");
expectSame<Same<z.infer<typeof ProofImageSchema>, ProofImage>>();
const jobBase = {
  id: z.string(),
  repoPath: z.string(),
  startedAt: z.string(),
  draft: z.boolean().openapi({ description: "A proof of a commit, a text or a command the caller named, not of the stored settings on the default branch" }),
  ref: z.string().optional().openapi({ description: "The ref the request named" }),
  commit: z.string().optional().openapi({ description: "The commit a draft is proven at" }),
  configFrom: z.enum(["text", "file", "settings"]).openapi({ description: "Where the config under proof came from: the `text` of the request, `luna.yaml` at the draft's commit (`file`), or the settings in the machine" }),
  image: ProofImageSchema.optional().openapi({ description: "What a draft's checks run in, once its image is ready. A draft that brings no image of its own runs in the machine's, and `kind` says so" }),
};
export const ProofJobSchema = z
  .union([
    z.object({ ...jobBase, state: z.literal("running"), reports: z.array(ProofReportSchema).openapi({ description: "The checks that ended so far" }) }),
    z.object({ ...jobBase, state: z.literal("blocked"), finishedAt: z.string(), dockerfile: z.object({ path: z.string(), key: z.string().openapi({ description: "What `POST /repos/base/approve` takes as `base`" }) }) }),
    z.object({ ...jobBase, state: z.literal("done"), finishedAt: z.string(), check: ConfigCheckSchema, proof: ProofSchema.nullable(), suggestedAllow: z.array(z.string()) }),
    z.object({ ...jobBase, state: z.literal("failed"), finishedAt: z.string(), error: z.string() }),
  ])
  .openapi("ConfigProofJob");
expectSame<Same<z.infer<typeof ProofJobSchema>, ProofJob>>();

const CandidateSchema = z.object({
  engine: EngineId,
  effort: EffortId.nullable(),
  n: z.number(),
  quality: z.number(),
  costPerCase: z.number(),
  at: z.string(),
  model: z.string().nullable().optional(),
});
expectSame<Same<z.infer<typeof CandidateSchema>, Candidate>>();
const RepoSignalSchema = z.object({ runs: z.number(), escalations: z.number(), stuck: z.number(), costUsd: z.number(), engines: z.partialRecord(EngineId, z.number()).optional() });
expectSame<Same<z.infer<typeof RepoSignalSchema>, RepoSignal>>();

export const ConfigChangeSchema = z
  .object({
    pack: PackId,
    engine: z.object({ from: EngineId, to: EngineId }).nullable(),
    effort: z.object({ from: EffortId, to: EffortId }).nullable(),
    why: z.string(),
    evidence: z.object({ current: CandidateSchema, next: CandidateSchema, signal: RepoSignalSchema }),
  })
  .openapi("ConfigChange");
expectSame<Same<z.infer<typeof ConfigChangeSchema>, ConfigChange>>();
expectSame<Same<Effort, z.infer<typeof EffortId>>>();

type ProposalAnswer = { changes: ConfigChange[]; taskId: string | null; skipped?: Array<{ pack: z.infer<typeof PackId>; reason: string }> };
export const ProposalAnswerSchema = z
  .object({
    changes: z.array(ConfigChangeSchema),
    taskId: z.string().nullable().openapi({ description: "The `config` card waiting at the setup gate; null when there is nothing to propose" }),
    skipped: z.array(z.object({ pack: PackId, reason: z.string() })).optional().openapi({ description: "Packs left out because no single engine ran 80% of their runs" }),
  })
  .openapi("ConfigProposal");
expectSame<Same<z.infer<typeof ProposalAnswerSchema>, ProposalAnswer>>();

export const listReposRoute = createRoute({
  operationId: "listRepos",
  method: "get",
  path: "/repos",
  tags: TAGS,
  summary: "Each repository the machine knows, with its sandbox image and code graph",
  description: "From the repo map, the repos dir and live tasks. An empty list when the machine keeps no graphs or images. Text (a base's name, a failure reason) is flattened and capped.",
  responses: { 200: jsonContent(z.array(RepoHealthSchema), "The repositories"), ...errorResponses() },
});

/** What the handler reads by hand (`repo` and `base`, both non-empty strings): the schema describes it, and accepts anything so the handler's own 400 stays. */
const ApproveBaseBody = z
  .unknown()
  .openapi({
    type: "object",
    properties: { repo: { type: "string", description: "A repository the machine knows" }, base: { type: "string", description: "The image reference luna.yaml or the devcontainer names now, or `dockerfile=sha256:<hex>`: the key of the default branch's Dockerfile, or of a draft that waits" } },
    required: ["repo", "base"],
  });

export const approveBaseRoute = createRoute({
  operationId: "approveRepoBase",
  method: "post",
  path: "/repos/base/approve",
  tags: TAGS,
  summary: "Approve a repository's base image",
  description: "Approves that exact base for that repository, so the machine pulls or builds from it. An approved base is trusted with the stage's credential, like code you run yourself. A Dockerfile's key names no commit: the key of a draft that waits (`GET /repos`, `image.pendingDockerfile` with a `ref`) is approved here too, and counts after the merge. A 400 follows when the repository is not one the machine knows, when `base` is not what the checkout or a waiting draft names now, when the draft's `ref` names another commit than its proof read, or when the policy refuses it. The route is absent when the machine has no base approval.",
  request: jsonBody(ApproveBaseBody),
  responses: {
    200: jsonContent(z.object({ repo: z.string(), base: z.string(), approved: z.literal(true) }), "The base is approved"),
    ...errorResponses(400),
  },
});

export const setupRepoRoute = createRoute({
  operationId: "setupRepo",
  method: "post",
  path: "/repos/setup",
  tags: TAGS,
  summary: "Start a setup task for a checkout",
  description: "A setup-only task (route `setup`), started at once. Its one gate shows the proposed settings (`config`, as luna.yaml text), the proposed devcontainer (`devcontainer`: `{ dir, json, dockerfile, dockerignore?, key? }`) and the proof per check. The machine commits the proposal on a branch of its own and proves that commit as a draft. A gate with `blocked: { path, key }` waits for its Dockerfile: approving it approves that key and runs the proof, and the task comes back to the gate (409 `image_not_approved` when the machine refuses the key). Approving a gate that is not blocked saves the settings in the machine, pushes the branch and opens a draft pull request with `luna.yaml` and the devcontainer files. The task closes when the pull request opened, and the gate then has `pr: { url, number }`. When the push or GitHub fails, the task stays at the gate, and a second approval tries again. A repository that can have no pull request (no GitHub remote, or no account) closes without one. The machine writes no file in the checkout.",
  request: jsonBody(SetupRepoInput),
  responses: { 201: jsonContent(TaskSchema, "The setup task"), ...errorResponses(400, 409) },
});

export const proposalsRoute = createRoute({
  operationId: "proposeConfig",
  method: "post",
  path: "/repos/proposals",
  tags: TAGS,
  summary: "Propose engine and effort changes to a repo's settings",
  description: "The scorecards come in the body; the repo's settings and its own run signals of the last 30 days are read here, a fixed rule picks at most 3 changes, and a non-empty result waits at the setup gate as a `config` card (`taskId`). 404 `unknown_repo` when the machine does not know the path; 422 `invalid_config` when the new settings would not load.",
  request: jsonBody(ProposalsInput),
  responses: { 200: jsonContent(ProposalAnswerSchema, "The changes proposed and the card that holds them"), ...errorResponses(400, 404, 409, 422) },
});

export const checkConfigRoute = createRoute({
  operationId: "checkConfig",
  method: "post",
  path: "/repos/config/check",
  tags: TAGS,
  summary: "Check a luna.yaml's text",
  description: "Checks the text as the machine reads it, writing nothing. Every schema problem is listed; `unknownKeys` are the dotted paths the machine would ignore (a misspelt key, usually).",
  request: jsonBody(ConfigCheckInput),
  responses: { 200: jsonContent(ConfigCheckSchema, "The check's result"), ...errorResponses(400) },
});

export const proveConfigRoute = createRoute({
  operationId: "proveConfig",
  method: "post",
  path: "/repos/config/prove",
  tags: TAGS,
  summary: "Prove a repository's settings, or a draft of them, in the sandbox",
  description: "Starts a job that runs the checks of a config once in the repository's proof clone; read it with `GET /repos/config/prove/{id}`. With only `repoPath`, the config is the repository's settings in the machine (never its luna.yaml), on the default branch. A `ref`, a `text` or a `smoke` makes it a draft: the text (else `luna.yaml` at the commit, else the settings) is proven at that commit, on its own policy and the commit's own devcontainer, with no project secret. The job's `image` says what a draft's checks run in. `checks` names the checks to run. Without it, every check runs, then the app start. With it, the app starts only when the list names `luna-app`. One proof runs for a repository at a time: the same request is answered with the running job, any other with 409 `proof_running` and that job's id in `job`. 400 for a ref the checkout does not have, a check the config does not name, or a `smoke` with a config that has a check named `agent smoke`. 503 `sandbox_off` when the machine has no sandbox.",
  request: jsonBody(ConfigProveInput),
  responses: { 202: jsonContent(ProofJobSchema, "The proof job"), ...errorResponses(400, 409, 503) },
});

export const proofJobRoute = createRoute({
  operationId: "getConfigProof",
  method: "get",
  path: "/repos/config/prove/{id}",
  tags: TAGS,
  summary: "Read a luna.yaml proof job",
  description: "Jobs live in memory: a restart forgets them (404).",
  request: { params: z.object({ id: z.string().openapi({ param: { name: "id", in: "path" }, description: "The job's id" }) }) },
  responses: { 200: jsonContent(ProofJobSchema, "The job: running (with the reports of the checks that ended), blocked (a draft's Dockerfile waits for approval), done or failed"), ...errorResponses(404) },
});
