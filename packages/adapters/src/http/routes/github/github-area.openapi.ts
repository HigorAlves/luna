// OpenAPI route definitions of GitHub's accounts and a client's own writes on a PR: each route's request and every response it can give.
import { GitHubActivityQuery, GitHubSeenInput, PrLineCommentInput, PrResolveInput, PrUpdateBranchInput, type PrFilePatch } from "@hardness/contracts";
import { createRoute, z } from "@hono/zod-openapi";

import { CONTENT_TYPES } from "../ops/file-response.ts";
import { errorResponses, expectSame, jsonBody, jsonContent, type Same } from "../../openapi/schemas.ts";
import { GitHubActivityPageSchema, PrChecksViewSchema, PrTimelineSchema } from "./github.openapi.ts";
import { HostQuery } from "./host-query.openapi.ts";

export { HostQuery };

const TAGS = ["GitHub"];

const GitHubAccountSchema = z
  .object({
    id: z.string().openapi({ description: "The credential's id" }),
    host: z.string().openapi({ example: "github.com" }),
    login: z.string().nullable().openapi({ description: "Null until a first call told it" }),
    kind: z.literal("token").openapi({ description: "How the machine holds the account: a token, the environment's (`GITHUB_TOKEN`) or one it keeps. It reads no CLI sign-in and runs no GitHub App, so no other value exists yet" }),
    openPrCount: z.number().int().nullable().openapi({ description: "The open pull requests the machine's lists hold for this account (the inbox and the all-list, each PR once); null until a read of the account ended. Counted from the snapshots: no call to GitHub" }),
    repoCount: z.number().int().nullable().openapi({ description: "The repositories those pull requests are in; null until a read of the account ended. A repository with no open pull request is not counted" }),
    polledAt: z.string().nullable().openapi({ description: "When its PRs were last read" }),
    error: z.string().nullable().openapi({ description: "What the last read of its PRs failed with" }),
  })
  .openapi("GitHubAccount");

const Pick = z.string().openapi({ description: "The credential id of the account" });
const GitHubAccountsSchema = z
  .object({
    accounts: z.array(GitHubAccountSchema),
    owners: z.record(z.string(), Pick).openapi({ example: { "github.com/acme": "cred-1" }, description: "The default account of an owner, by `host/owner` in lower case" }),
    repos: z.record(z.string(), Pick).openapi({ example: { "github.com/acme/web": "cred-2" }, description: "The account of a repository, by `host/owner/name` in lower case; it comes before its owner's" }),
  })
  .openapi("GitHubAccounts");

const param = (name: string, example: string, description?: string) => z.string().openapi({ param: { name, in: "path" }, example, ...(description ? { description } : {}) });
const HOST = param("host", "github.com", "Only github.com works");
const PickInput = z.object({ account: z.string().min(1).nullable().openapi({ description: "A credential id; null clears the choice" }) });

export const accountsRoute = createRoute({
  operationId: "listGitHubAccounts",
  method: "get",
  path: "/github/accounts",
  tags: TAGS,
  summary: "The GitHub accounts, and which one each owner and repository uses",
  description: "A call goes to the account of its repository: the one picked for it, else its owner's default, else the only account there is. Otherwise it is refused with 409 `no_account`; it never goes as another account. No answer holds a secret.",
  responses: { 200: jsonContent(GitHubAccountsSchema, "The accounts and the choices"), ...errorResponses() },
});

export const pickOwnerRoute = createRoute({
  operationId: "chooseGitHubAccountOfOwner",
  method: "put",
  path: "/github/accounts/owners/{host}/{owner}",
  tags: TAGS,
  summary: "Choose the default account of an owner",
  description: "The PR lists are read again in the background. 404 `not_found` for an account that is not there, 400 `unsupported_host` for another host.",
  request: { params: z.object({ host: HOST, owner: param("owner", "acme") }), ...jsonBody(PickInput) },
  responses: { 200: jsonContent(GitHubAccountsSchema, "The accounts and the choices as they are now"), ...errorResponses(400, 404) },
});

export const pickRepoRoute = createRoute({
  operationId: "chooseGitHubAccountOfRepository",
  method: "put",
  path: "/github/accounts/repos/{host}/{owner}/{name}",
  tags: TAGS,
  summary: "Choose the account of a repository",
  description: "The PR lists are read again in the background. 404 `not_found` for an account that is not there, 400 `unsupported_host` for another host.",
  request: { params: z.object({ host: HOST, owner: param("owner", "acme"), name: param("name", "web") }), ...jsonBody(PickInput) },
  responses: { 200: jsonContent(GitHubAccountsSchema, "The accounts and the choices as they are now"), ...errorResponses(400, 404) },
});

const PrParams = z.object({ owner: param("owner", "acme"), name: param("name", "web"), number: param("number", "42", "A positive integer") });
const ThreadParams = PrParams.extend({ threadId: param("threadId", "PRRT_kwDO", "The review thread's id, as the PR's detail gives it") });
const KeyHeader = z.object({ "idempotency-key": z.string().optional().openapi({ description: "Required, 1 to 200 characters: a retry answers what the first request answered. Without it 428 `precondition_required`" }) });
const PostedSchema = z.object({ id: z.string(), url: z.string() }).openapi("Posted");
const Body = z.object({ body: z.string().max(65_536).refine((b) => b.trim().length > 0, "body: it is empty") });
const ONCE = "The key with another request is 409 `idempotency_conflict`; one whose first request has no recorded answer is 409 `idempotency_pending`, and is never sent again by itself. 409 `no_account` when no account is chosen for the repository.";

export const commentRoute = createRoute({
  operationId: "commentOnPullRequest",
  method: "post",
  path: "/github/prs/{owner}/{name}/{number}/comments",
  tags: TAGS,
  summary: "Comment on a PR",
  description: `Only from a person's click. 400 for a comment that is only \`/ship\`: that is the release approval, which a person writes on GitHub. ${ONCE}`,
  request: { params: PrParams, query: HostQuery, headers: KeyHeader, ...jsonBody(Body) },
  responses: { 201: jsonContent(PostedSchema, "The comment"), ...errorResponses(400, 404, 409, 428, 429, 502) },
});

export const replyRoute = createRoute({
  operationId: "replyToReviewThread",
  method: "post",
  path: "/github/prs/{owner}/{name}/{number}/threads/{threadId}/replies",
  tags: TAGS,
  summary: "Reply on a review thread",
  description: `Only from a person's click. 404 \`no_thread\` for a thread that is not this PR's. ${ONCE}`,
  request: { params: ThreadParams, query: HostQuery, headers: KeyHeader, ...jsonBody(Body) },
  responses: { 201: jsonContent(PostedSchema, "The reply"), ...errorResponses(400, 404, 409, 428, 429, 502) },
});

export const resolveRoute = createRoute({
  operationId: "resolveReviewThread",
  method: "post",
  path: "/github/prs/{owner}/{name}/{number}/threads/{threadId}/resolve",
  tags: TAGS,
  summary: "Resolve a review thread, or open it again",
  description: "Only from a person's click. `resolved: false` opens the thread again. 404 `no_thread` for a thread that is not this PR's; 409 `no_account` when no account is chosen for the repository.",
  request: { params: ThreadParams, query: HostQuery, ...jsonBody(PrResolveInput) },
  responses: { 200: jsonContent(z.object({ resolved: z.boolean() }), "The thread as it is now"), ...errorResponses(400, 404, 409, 429, 502) },
});

export const rerunRoute = createRoute({
  operationId: "rerunPullRequestChecks",
  method: "post",
  path: "/github/prs/{owner}/{name}/{number}/checks/rerun",
  tags: TAGS,
  summary: "Re-run the failed jobs of a PR's checks",
  description: `Re-runs the named workflow runs of the PR's head, or every one that failed; \`rerun\` says which were. 404 \`no_run\` for a run that is not on the head. ${ONCE}`,
  request: { params: PrParams, query: HostQuery, headers: KeyHeader, ...jsonBody(z.object({ runIds: z.array(z.string().regex(/^\d{1,20}$/, "a run id is a number")).min(1).max(50).optional() })) },
  responses: { 202: jsonContent(z.object({ rerun: z.array(z.string()) }), "The runs that were started again"), ...errorResponses(400, 404, 409, 428, 429, 502) },
});

const PrFilePatchSchema = z
  .object({
    path: z.string(),
    previousPath: z.string().nullable().openapi({ description: "The name before a rename" }),
    patch: z.string().nullable().openapi({ description: "Null for a binary file, a pure rename, or a patch GitHub left out" }),
    truncated: z.boolean().openapi({ description: "GitHub left the patch out because it is too large" }),
  })
  .openapi("PrFilePatch");
expectSame<Same<z.infer<typeof PrFilePatchSchema>, PrFilePatch>>();

export const patchRoute = createRoute({
  operationId: "getPullRequestFilePatch",
  method: "get",
  path: "/github/prs/{owner}/{name}/{number}/files/patch",
  tags: TAGS,
  summary: "One file's patch in a PR",
  description: "Read from GitHub on each call. 404 `no_file` for a file the PR does not change.",
  request: { params: PrParams, query: HostQuery.extend({ path: z.string().min(1).max(4096).openapi({ example: "src/app.ts" }) }) },
  responses: { 200: jsonContent(PrFilePatchSchema, "The patch"), ...errorResponses(400, 404, 409, 429, 502) },
});

export const listGitHubActivityRoute = createRoute({
  operationId: "listGitHubActivity",
  method: "get",
  path: "/github/activity",
  tags: TAGS,
  summary: "What happened on the pull requests",
  description: "Newest first, in the machine's words. `limit` is 50 and at most 200. `seenAt` is where the person last looked (`POST /github/seen`). 400 `invalid_request` for a cursor this machine did not write.",
  request: { query: GitHubActivityQuery },
  responses: { 200: jsonContent(GitHubActivityPageSchema, "The activity"), ...errorResponses(400) },
});

const PHOTO_TYPES = CONTENT_TYPES.filter((type) => /^image\/(png|jpeg|gif|webp)$/.test(type));
const AvatarParams = z.object({ login: z.string().regex(/^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})(?:\[bot\])?$/, "a GitHub login").openapi({ param: { name: "login", in: "path" }, example: "octocat" }) });

export const getGitHubAvatarRoute = createRoute({
  operationId: "getGitHubAvatar",
  method: "get",
  path: "/github/people/{login}/avatar",
  tags: TAGS,
  summary: "A GitHub person's photo",
  description: "The 64 px photo that GitHub holds, read by the machine: the client never sends a URL. 404 `no_avatar` when the person has none, or GitHub knows no such user.",
  request: { params: AvatarParams, query: HostQuery },
  responses: {
    200: {
      description: "The photo (never SVG)",
      content: Object.fromEntries(PHOTO_TYPES.map((type) => [type, { schema: z.string().openapi({ format: "binary" }) }])),
    },
    ...errorResponses(400, 404, 429, 502),
  },
});

export const markGitHubSeenRoute = createRoute({
  operationId: "markGitHubSeen",
  method: "post",
  path: "/github/seen",
  tags: TAGS,
  summary: "The activity was looked at",
  description: "Never moves back, and never past now.",
  request: jsonBody(GitHubSeenInput),
  responses: { 204: { description: "The mark moved" }, ...errorResponses(400) },
});

export const prTimelineRoute = createRoute({
  operationId: "getPullRequestActivity",
  method: "get",
  path: "/github/prs/{owner}/{name}/{number}/activity",
  tags: TAGS,
  summary: "One PR's story",
  description: "Read from GitHub on each call, with what the machine recorded of the PR.",
  request: { params: PrParams, query: HostQuery },
  responses: { 200: jsonContent(PrTimelineSchema, "The PR's story, newest first"), ...errorResponses(400, 404, 409, 429, 502) },
});

export const prChecksRoute = createRoute({
  operationId: "getPullRequestChecks",
  method: "get",
  path: "/github/prs/{owner}/{name}/{number}/checks",
  tags: TAGS,
  summary: "A PR's checks with the failing lines",
  description: "The checks of the head, and the failing lines of each failed workflow run (3 at most). The answer is kept for 60 seconds while the head stays. 404 `no_pull` for a PR with no head.",
  request: { params: PrParams, query: HostQuery },
  responses: { 200: jsonContent(PrChecksViewSchema, "The checks"), ...errorResponses(400, 404, 409, 429, 502) },
});

export const updateBranchRoute = createRoute({
  operationId: "updatePullRequestBranch",
  method: "post",
  path: "/github/prs/{owner}/{name}/{number}/update-branch",
  tags: TAGS,
  summary: "Update a PR's branch from its base",
  description: "GitHub merges the base into the branch, only while the head is `expectedHead`. 409 `head_moved` when it is not. Only from a person's click.",
  request: { params: PrParams, query: HostQuery, ...jsonBody(PrUpdateBranchInput) },
  responses: { 202: jsonContent(z.object({ updated: z.literal(true) }), "GitHub took the request"), ...errorResponses(400, 404, 409, 429, 502) },
});

export const lineCommentRoute = createRoute({
  operationId: "commentOnPullRequestLine",
  method: "post",
  path: "/github/prs/{owner}/{name}/{number}/threads",
  tags: TAGS,
  summary: "Comment on a line of a PR",
  description: `Opens a review thread on one line of the diff. 409 \`head_moved\` when \`commitId\` is not the head. Only from a person's click. 400 for a comment that is only \`/ship\`. ${ONCE}`,
  request: { params: PrParams, query: HostQuery, headers: KeyHeader, ...jsonBody(PrLineCommentInput) },
  responses: { 201: jsonContent(PostedSchema, "The comment"), ...errorResponses(400, 404, 409, 428, 429, 502) },
});
