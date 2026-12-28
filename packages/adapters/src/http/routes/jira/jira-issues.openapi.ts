// OpenAPI route definitions of Jira's own issues: the lists over every site, one issue, its comments and transitions, projects and
// fields, an issue with no ticket, the import into tickets and the mapping in force. A site is named by its address (`acme.atlassian.net`).
import {
  COLUMNS,
  JIRA_TEXT_MAX,
  JiraActivityBy,
  JiraActivityQuery,
  type JiraActivityItem,
  JiraActivityKind,
  type JiraActivityPage,
  JiraActivityTone,
  JiraCommentInput,
  JiraEditInput,
  type JiraCommentView,
  JiraImportInput,
  type JiraFieldView,
  type JiraHistoryEntry,
  type JiraIssueDetail,
  type JiraIssuePage,
  type JiraIssueRow,
  type JiraIssueText,
  JiraIssueView,
  JiraNewIssueInput,
  JiraProblemCode,
  JiraSeenInput,
  type JiraRepoView,
  type JiraRowComment,
  type JiraRowEvent,
  type JiraRowTicket,
  type JiraSiteRead,
  JiraTransitionInput,
  type JiraTransitionView,
  TaskState,
} from "@hardness/contracts";
import { createRoute, z } from "@hono/zod-openapi";

import { CONTENT_TYPES } from "../ops/file-response.ts";
import { errorResponses, expectSame, jsonBody, jsonContent, type Same } from "../../openapi/schemas.ts";

const TAGS = ["Jira"];
const SITE = { example: "acme.atlassian.net", description: "The site's address" };
const KEY = z.string().regex(/^[A-Z][A-Z0-9_]{0,40}-\d{1,9}$/, "a Jira key like PLAT-123");
const PROJECT = z.string().regex(/^[A-Z][A-Z0-9_]{0,40}$/, "a Jira project key like PLAT");

const SiteParams = z.object({ site: z.string().max(255).openapi({ param: { name: "site", in: "path" }, ...SITE }) });
const IssueParams = SiteParams.extend({ key: KEY.openapi({ param: { name: "key", in: "path" }, example: "PLAT-123" }) });
const ProjectParams = SiteParams.extend({ project: PROJECT.openapi({ param: { name: "project", in: "path" }, example: "PLAT" }) });
const TypeParams = ProjectParams.extend({ issueType: z.string().regex(/^\d{1,20}$/, "an issue type's id").openapi({ param: { name: "issueType", in: "path" }, example: "10001" }) });
const SiteQuery = z.object({ site: z.string().max(255).optional().openapi({ ...SITE, description: "One site; every site without it" }) });
/** Optional in the schema so that a missing one is 428, not 400. */
const SendHeaders = z.object({ "idempotency-key": z.string().optional().openapi({ description: "Required, 1 to 200 characters: the same key and request answers what the first one did. 428 without it" }) });
const SENT = "409: `idempotency_conflict` (the key came with another request), `idempotency_pending` (the first one's outcome was never recorded: it may have been sent).";

const ProblemSchema = z.object({ code: JiraProblemCode, message: z.string() }).nullable();
export const JiraSiteReadSchema = z
  .object({
    site: z.string().openapi(SITE),
    error: z.string().nullable(),
    problem: ProblemSchema,
    readAt: z.string().nullable().openapi({ description: "When its rows were read; null when they never were" }),
    stale: z.boolean().openapi({ description: "The site failed: its rows are the ones last read" }),
  })
  .openapi("JiraSiteRead");
expectSame<Same<z.infer<typeof JiraSiteReadSchema>, JiraSiteRead>>();

export const JiraActivityItemSchema = z
  .object({
    id: z.string(),
    at: z.string(),
    site: z.string().nullable(),
    key: z.string().nullable(),
    taskId: z.string().nullable(),
    kind: JiraActivityKind,
    by: JiraActivityBy,
    text: z.string(),
    short: z.string(),
    strong: z.string().nullable(),
    detail: z.string().nullable(),
    quote: z.string().nullable(),
    tone: JiraActivityTone,
  })
  .openapi("JiraActivityItem");
expectSame<Same<z.infer<typeof JiraActivityItemSchema>, JiraActivityItem>>();
export const JiraActivityPageSchema = z.object({ items: z.array(JiraActivityItemSchema), cursor: z.string().nullable(), seenAt: z.string().nullable() }).openapi("JiraActivityPage");
expectSame<Same<z.infer<typeof JiraActivityPageSchema>, JiraActivityPage>>();

const RowTicketSchema = z
  .object({
    id: z.string(),
    state: TaskState,
    stage: z.enum(COLUMNS),
    blocked: z.object({ wanted: z.string(), current: z.string().nullable(), why: z.string(), at: z.string() }).nullable(),
    syncedAt: z.string().nullable(),
  })
  .openapi("JiraRowTicket");
expectSame<Same<z.infer<typeof RowTicketSchema>, JiraRowTicket>>();
const RowEventSchema = z.object({ kind: JiraActivityKind, by: JiraActivityBy, text: z.string(), strong: z.string().nullable(), at: z.string(), tone: JiraActivityTone }).openapi("JiraRowEvent");
expectSame<Same<z.infer<typeof RowEventSchema>, JiraRowEvent>>();
const RowCommentSchema = z.object({ author: z.string(), authorId: z.string().nullable(), at: z.string(), mine: z.boolean(), excerpt: z.string() }).openapi("JiraRowComment");
expectSame<Same<z.infer<typeof RowCommentSchema>, JiraRowComment>>();
const HistorySchema = z
  .object({ at: z.string(), author: z.string(), authorId: z.string().nullable(), field: z.string(), from: z.string().nullable(), to: z.string().nullable(), text: z.string(), strong: z.string().nullable() })
  .openapi("JiraHistory");
expectSame<Same<z.infer<typeof HistorySchema>, JiraHistoryEntry>>();

const PersonSchema = z.object({ id: z.string(), name: z.string().nullable() }).nullable();
const ActionSchema = z.object({ id: z.enum(["comment", "transition", "import"]), allowed: z.boolean(), reason: z.string().nullable(), confirm: z.string().nullable() }).openapi("JiraItemAction");
export const JiraIssueRowSchema = z
  .object({
    id: z.string().openapi({ example: "acme.atlassian.net/PLAT-123" }),
    site: z.string(),
    key: z.string(),
    url: z.string(),
    project: z.string(),
    summary: z.string(),
    status: z.string().nullable(),
    statusCategory: z.string().nullable().openapi({ description: "`new`, `indeterminate` or `done`" }),
    issueType: z.string().nullable(),
    priority: z.string().nullable(),
    dueAt: z.string().nullable(),
    labels: z.array(z.string()),
    updated: z.string().nullable(),
    assignee: PersonSchema,
    reporter: PersonSchema,
    taskId: z.string().nullable().openapi({ description: "The open ticket linked to it" }),
    actions: z.array(ActionSchema),
    ticket: RowTicketSchema.nullable().optional(),
    lastEvent: RowEventSchema.nullable().optional(),
    commentCount: z.number().int().nullable().optional(),
    lastComment: RowCommentSchema.nullable().optional(),
  })
  .openapi("JiraIssueRow");
expectSame<Same<z.infer<typeof JiraIssueRowSchema>, JiraIssueRow>>();

const CommentSchema = z.object({ id: z.string().nullable(), author: z.string(), authorId: z.string().nullable(), body: z.string().openapi({ description: "Markdown" }), created: z.string() }).openapi("JiraComment");
expectSame<Same<z.infer<typeof CommentSchema>, JiraCommentView>>();
export const JiraIssueDetailSchema = JiraIssueRowSchema.extend({ description: z.string().openapi({ description: "Markdown" }), components: z.array(z.string()), comments: z.array(CommentSchema), history: z.array(HistorySchema).optional(), activity: z.array(JiraActivityItemSchema).optional() }).openapi("JiraIssueDetail");
expectSame<Same<z.infer<typeof JiraIssueDetailSchema>, JiraIssueDetail>>();

const IssuePageSchema = z.object({ issues: z.array(JiraIssueRowSchema), sites: z.array(JiraSiteReadSchema), cursor: z.string().nullable() }).openapi("JiraIssuePage");
expectSame<Same<z.infer<typeof IssuePageSchema>, JiraIssuePage>>();

const FieldSchema = z
  .object({ id: z.string(), name: z.string(), required: z.boolean(), hasDefault: z.boolean(), type: z.string(), items: z.string().nullable(), custom: z.string().nullable(), allowed: z.array(z.object({ id: z.string(), name: z.string() })).nullable() })
  .openapi("JiraField");
expectSame<Same<z.infer<typeof FieldSchema>, JiraFieldView>>();
const TransitionSchema = z.object({ id: z.string(), name: z.string(), to: z.object({ name: z.string(), category: z.string().nullable() }), hasScreen: z.boolean(), fields: z.array(FieldSchema) }).openapi("JiraTransition");
expectSame<Same<z.infer<typeof TransitionSchema>, JiraTransitionView>>();
const RepoViewSchema = z
  .object({
    repo: z.string().openapi({ example: "github.com/acme/app" }),
    site: z.string().nullable(),
    problem: z.enum(["no_site", "site_required", "unknown_site"]).nullable(),
    mapped: z.boolean().openapi({ description: "Whether its project settings name a Jira site (`jira.site`); else it is on the only site there is" }),
    project: z.string().nullable(),
    intake: z.object({ jql: z.string(), everySecs: z.number(), lastPolledAt: z.string().nullable().optional(), error: z.string().nullable().optional() }).nullable(),
    on: z.record(z.string(), z.string()),
    comments: z.enum(["none", "milestones", "gates"]),
    fields: z.record(z.string(), z.record(z.string(), z.string())),
    branch: z.string(),
  })
  .openapi("JiraRepo");
expectSame<Same<z.infer<typeof RepoViewSchema>, JiraRepoView>>();

export const listIssuesRoute = createRoute({
  operationId: "listJiraIssues",
  method: "get",
  path: "/jira/issues",
  tags: TAGS,
  summary: "Issues of every site",
  description: "`view`: `mine` (assigned to you and open, the default), `done` (yours, done this week), `reported`, `watching`, `recent` (changed this week), `intake` (what the repositories' intakes match). Newest first. A site that fails keeps its rows as last read and says so in `sites`.",
  request: {
    query: SiteQuery.extend({
      view: JiraIssueView.optional(),
      project: PROJECT.optional(),
      status: z.string().max(255).optional(),
      q: z.string().max(255).optional().openapi({ description: "Words to look for in the issues' text" }),
      limit: z.coerce.number().int().min(1).max(50).optional(),
      cursor: z.string().max(20_000).optional(),
    }),
  },
  responses: { 200: jsonContent(IssuePageSchema, "The issues"), ...errorResponses(400, 404, 409, 422, 429, 502) },
});

export const readIssueRoute = createRoute({
  operationId: "readJiraIssue",
  method: "get",
  path: "/jira/issues/{site}/{key}",
  tags: TAGS,
  summary: "One issue with its comments",
  request: { params: IssueParams },
  responses: { 200: jsonContent(JiraIssueDetailSchema, "The issue"), ...errorResponses(400, 404, 409, 422, 429, 502) },
});

const IssueTextSchema = z
  .object({
    site: z.string(),
    key: z.string(),
    summary: z.string(),
    description: z.string().openapi({ description: "Markdown, the description field alone. A picture or a file stands in it as `(attachment)`" }),
    labels: z.array(z.string()),
    priority: z.string().nullable(),
    version: z.string().openapi({ description: "Names this text: an edit gives it back. A comment does not change it" }),
    media: z.number().int().openapi({ description: "How many pictures and files the description holds" }),
    loses: z.array(z.string()).openapi({ description: "The kinds of block that an edit of the description turns into plain words, such as `panel`" }),
  })
  .openapi("JiraIssueText");
expectSame<Same<z.infer<typeof IssueTextSchema>, JiraIssueText>>();

export const readIssueTextRoute = createRoute({
  operationId: "readJiraIssueText",
  method: "get",
  path: "/jira/issues/{site}/{key}/text",
  tags: TAGS,
  summary: "The text of an issue, to edit it",
  description: "`GET /jira/issues/{site}/{key}` adds the project's rich-text fields to the description; this is the description field alone.",
  request: { params: IssueParams },
  responses: { 200: jsonContent(IssueTextSchema, "The text and its version"), ...errorResponses(400, 404, 409, 422, 429, 502) },
});

export const editIssueRoute = createRoute({
  operationId: "editJiraIssue",
  method: "patch",
  path: "/jira/issues/{site}/{key}",
  tags: TAGS,
  summary: "Edit an issue's text",
  description: `Writes only what is given. \`description\` is markdown: a line that says \`(attachment)\` keeps the picture or file that stood there, and one left out goes to the end. 409 \`jira_changed\`: the text is not \`version\`'s any more, and nothing was sent. ${SENT}`,
  request: { params: IssueParams, headers: SendHeaders, ...jsonBody(JiraEditInput) },
  responses: { 200: jsonContent(JiraIssueDetailSchema, "The issue after the edit"), ...errorResponses(400, 404, 409, 422, 428, 429, 502) },
});

export const commentIssueRoute = createRoute({
  operationId: "commentJiraIssue",
  method: "post",
  path: "/jira/issues/{site}/{key}/comments",
  tags: TAGS,
  summary: "Comment on an issue",
  description: `\`body\` is markdown, ${JIRA_TEXT_MAX} characters at most; \`[~accountid:…]\` mentions. ${SENT}`,
  request: { params: IssueParams, headers: SendHeaders, ...jsonBody(JiraCommentInput) },
  responses: { 201: jsonContent(z.object({ id: z.string().nullable(), url: z.string() }).openapi("JiraCommentPosted"), "The comment's id, and its address"), ...errorResponses(400, 404, 409, 422, 428, 429, 502) },
});

export const listTransitionsRoute = createRoute({
  operationId: "listJiraTransitions",
  method: "get",
  path: "/jira/issues/{site}/{key}/transitions",
  tags: TAGS,
  summary: "The transitions an issue can take now",
  description: "Each with its screen's fields: which are required, and what each may take.",
  request: { params: IssueParams },
  responses: { 200: jsonContent(z.object({ transitions: z.array(TransitionSchema) }).openapi("JiraTransitions"), "The transitions"), ...errorResponses(400, 404, 409, 422, 429, 502) },
});

export const transitionIssueRoute = createRoute({
  operationId: "transitionJiraIssue",
  method: "post",
  path: "/jira/issues/{site}/{key}/transitions",
  tags: TAGS,
  summary: "Move an issue",
  description: `By the transition's \`id\`, or by the status it leads \`to\`. \`fields\` by field id: an option by its name or id, a person by account id, a rich text as markdown. 422 \`fields_required\` (nothing was sent) or \`jira_refused\`, each with \`fields\`: the words of each. 409 \`no_transition\`. ${SENT}`,
  request: { params: IssueParams, headers: SendHeaders, ...jsonBody(JiraTransitionInput) },
  responses: { 200: jsonContent(JiraIssueDetailSchema, "The issue after the move"), ...errorResponses(400, 404, 409, 422, 428, 429, 502) },
});

export const createIssueRoute = createRoute({
  operationId: "createJiraIssueAlone",
  method: "post",
  path: "/jira/issues",
  tags: TAGS,
  summary: "Create an issue with no ticket",
  description: `\`description\` is markdown. \`parent\` is an epic's key, or a story's for a sub-task. \`fields\` are the project's own by field id, held to its create form: 422 \`fields_required\` (nothing was sent), with the words of each. An issue from a ticket is \`POST /tasks/{id}/jira/create\`. ${SENT}`,
  request: { headers: SendHeaders, ...jsonBody(JiraNewIssueInput) },
  responses: { 201: jsonContent(JiraIssueRowSchema, "The issue"), ...errorResponses(400, 404, 409, 422, 428, 429, 502) },
});

export const importIssuesRoute = createRoute({
  operationId: "importJiraIssues",
  method: "post",
  path: "/jira/import",
  tags: TAGS,
  summary: "Make tickets from issues",
  description: `At most 50, each by itself: an issue with an open ticket answers it (\`created: false\`). Without \`repo\`, a ticket takes the one repository \`settings/jira\` maps to the issue's project. ${SENT}`,
  request: { headers: SendHeaders, ...jsonBody(JiraImportInput) },
  responses: {
    201: jsonContent(
      z
        .object({
          results: z.array(
            z.union([
              z.object({ site: z.string(), key: z.string(), ok: z.literal(true), taskId: z.string(), created: z.boolean(), start: z.union([z.object({ ok: z.literal(true), state: TaskState }), z.object({ ok: z.literal(false), error: z.string(), message: z.string() })]).nullable() }),
              z.object({ site: z.string(), key: z.string(), ok: z.literal(false), error: z.string(), message: z.string() }),
            ]),
          ),
        })
        .openapi("JiraImport"),
      "One result per issue, in order",
    ),
    ...errorResponses(400, 404, 409, 422, 428, 429, 502),
  },
});

export const listProjectsRoute = createRoute({
  operationId: "listJiraProjects",
  method: "get",
  path: "/jira/projects",
  tags: TAGS,
  summary: "The projects the tokens can see",
  request: { query: SiteQuery },
  responses: { 200: jsonContent(z.object({ projects: z.array(z.object({ site: z.string(), id: z.string(), key: z.string(), name: z.string() })), sites: z.array(JiraSiteReadSchema) }).openapi("JiraProjects"), "The projects, and how each site answered"), ...errorResponses(400, 404, 409, 422, 429, 502) },
});

export const listStatusesRoute = createRoute({
  operationId: "listJiraStatuses",
  method: "get",
  path: "/jira/sites/{site}/projects/{project}/statuses",
  tags: TAGS,
  summary: "The statuses a project's workflows use",
  request: { params: ProjectParams },
  responses: { 200: jsonContent(z.object({ statuses: z.array(z.object({ name: z.string(), category: z.string().nullable() })) }).openapi("JiraStatuses"), "The statuses"), ...errorResponses(400, 404, 409, 422, 429, 502) },
});

const PHOTO_TYPES = CONTENT_TYPES.filter((type) => /^image\/(png|jpeg|gif|webp)$/.test(type));
const AvatarParams = SiteParams.extend({ accountId: z.string().regex(/^[A-Za-z0-9:_-]{1,128}$/, "a Jira account id").openapi({ param: { name: "accountId", in: "path" }, example: "5b10ac8d82e05b22cc7d4ef5" }) });

export const getJiraAvatarRoute = createRoute({
  operationId: "getJiraAvatar",
  method: "get",
  path: "/jira/sites/{site}/people/{accountId}/avatar",
  tags: TAGS,
  summary: "A Jira person's photo",
  description: "The 48 px photo that the site holds, read by the machine: the client never sends a URL. 404 `no_avatar` when the person has none, or the site is inside a rate limit.",
  request: { params: AvatarParams },
  responses: {
    200: {
      description: "The photo (never SVG)",
      content: Object.fromEntries(PHOTO_TYPES.map((type) => [type, { schema: z.string().openapi({ format: "binary" }) }])),
    },
    ...errorResponses(400, 404, 409, 429, 502),
  },
});

export const listIssueTypesRoute = createRoute({
  operationId: "listJiraIssueTypes",
  method: "get",
  path: "/jira/sites/{site}/projects/{project}/issue-types",
  tags: TAGS,
  summary: "The types a project's issues can be created as",
  request: { params: ProjectParams },
  responses: { 200: jsonContent(z.object({ issueTypes: z.array(z.object({ id: z.string(), name: z.string(), subtask: z.boolean(), level: z.number().int().optional().openapi({ description: "1 an epic, 0 a story, -1 a sub-task; absent when the site did not say" }) })) }).openapi("JiraIssueTypes"), "The types"), ...errorResponses(400, 404, 409, 422, 429, 502) },
});

export const listCreateFieldsRoute = createRoute({
  operationId: "listJiraCreateFields",
  method: "get",
  path: "/jira/sites/{site}/projects/{project}/issue-types/{issueType}/fields",
  tags: TAGS,
  summary: "The create form of one issue type",
  request: { params: TypeParams },
  responses: { 200: jsonContent(z.object({ fields: z.array(FieldSchema) }).openapi("JiraCreateFields"), "The fields"), ...errorResponses(400, 404, 409, 422, 429, 502) },
});

export const listFieldsRoute = createRoute({
  operationId: "listJiraFields",
  method: "get",
  path: "/jira/sites/{site}/fields",
  tags: TAGS,
  summary: "Every field of a site",
  description: "What a mapping's `fields` can name.",
  request: { params: SiteParams },
  responses: { 200: jsonContent(z.object({ fields: z.array(FieldSchema) }).openapi("JiraFields"), "The fields"), ...errorResponses(400, 404, 409, 422, 429, 502) },
});

export const countIssuesRoute = createRoute({
  operationId: "countJiraIssues",
  method: "get",
  path: "/jira/count",
  tags: TAGS,
  summary: "About how many issues a JQL matches",
  description: "For an intake's JQL while it is typed. 409 `site_required` with several sites and none named; 422 `jira_refused` in Jira's words for a JQL it cannot read.",
  request: { query: SiteQuery.extend({ jql: z.string().trim().min(1).max(4000) }) },
  responses: { 200: jsonContent(z.object({ count: z.number() }).openapi("JiraCount"), "The count"), ...errorResponses(400, 404, 409, 422, 429, 502) },
});

export const listMappingsRoute = createRoute({
  operationId: "listJiraMappings",
  method: "get",
  path: "/jira/mapping",
  tags: TAGS,
  summary: "Each repository's Jira as it is in force",
  description: "Its project settings' `jira` block, as in force. It is changed with `PATCH /projects/{id}/settings`.",
  responses: { 200: jsonContent(z.object({ repos: z.array(RepoViewSchema) }).openapi("JiraMapping"), "The repositories the machine knows"), ...errorResponses() },
});

export const listActivityRoute = createRoute({
  operationId: "listJiraActivity",
  method: "get",
  path: "/jira/activity",
  tags: TAGS,
  summary: "What happened to the issues and the sites",
  description: "Newest first, in the machine's words. `limit` is 50 and at most 200. `seenAt` is where the person last looked (`POST /jira/seen`).",
  request: { query: JiraActivityQuery },
  responses: { 200: jsonContent(JiraActivityPageSchema, "The activity"), ...errorResponses(400) },
});

export const markJiraSeenRoute = createRoute({
  operationId: "markJiraSeen",
  method: "post",
  path: "/jira/seen",
  tags: TAGS,
  summary: "The activity was looked at",
  description: "Never moves back, and never past now.",
  request: jsonBody(JiraSeenInput),
  responses: { 204: { description: "The mark moved" }, ...errorResponses(400) },
});
