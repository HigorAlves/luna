// OpenAPI route definitions of the agents' door (RFC 0018): the tokens that open the machine's MCP server, and the server itself.
import { AgentToken, AgentTokenInput, NewAgentToken } from "@hardness/contracts";
import { createRoute, z } from "@hono/zod-openapi";

import { AGENT_MCP_PATH } from "../../access.ts";
import { ApiErrorSchema, errorResponses, jsonBody, jsonContent } from "../../openapi/schemas.ts";

const TAGS = ["Agents"];

export const AgentTokenSchema = z.object(AgentToken.shape).openapi("AgentToken");
export const NewAgentTokenSchema = z.object(NewAgentToken.shape).openapi("NewAgentToken");
const AgentTokenInputSchema = z.object(AgentTokenInput.shape).strict().openapi("AgentTokenInput");

export const makeAgentTokenRoute = createRoute({
  operationId: "createAgentToken",
  method: "post",
  path: "/agent/tokens",
  tags: TAGS,
  summary: "Make a limited token for an agent",
  description:
    `It opens \`POST ${AGENT_MCP_PATH}\` and no other route: whoever holds it reads tickets, pull requests and Jira, and proposes changes, which only a person applies. The answer is the one time that \`token\` is shown. ` +
    "`session` names the session that it is for: its proposals are that session's. Without it they are a terminal's, and wait in the inbox. It lives for `hours`: left out, a day for a session and 90 days for a terminal. " +
    "`scope` says which tools it opens: `full` (left out) opens every tool, and `setup` opens only `repo_health`, `config_check` and `config_prove`. A `setup` token takes no `session`. The answer says the `scope` that the token has.",
  request: jsonBody(AgentTokenInputSchema),
  responses: { 201: jsonContent(NewAgentTokenSchema, "The token, with its value"), ...errorResponses(400) },
});

export const listAgentTokensRoute = createRoute({
  operationId: "listAgentTokens",
  method: "get",
  path: "/agent/tokens",
  tags: TAGS,
  summary: "The limited tokens that work now",
  description: "Newest first, without their values.",
  responses: { 200: jsonContent(z.object({ tokens: z.array(AgentTokenSchema) }), "The tokens"), ...errorResponses() },
});

export const revokeAgentTokenRoute = createRoute({
  operationId: "revokeAgentToken",
  method: "delete",
  path: "/agent/tokens/{id}",
  tags: TAGS,
  summary: "Revoke a limited token",
  description: "It opens nothing from then on. What was proposed with it stays.",
  request: { params: z.object({ id: z.string().openapi({ param: { name: "id", in: "path" }, description: "The token's id" }) }) },
  responses: { 204: { description: "Revoked" }, ...errorResponses(404) },
});

const Message = z.looseObject({});
const McpBody = z.union([Message, z.array(Message)]).openapi("McpMessage");
const McpAnswer = z.looseObject({ jsonrpc: z.literal("2.0") }).openapi("McpAnswer");
const refused = (description: string) => ({ content: { "application/json": { schema: z.union([McpAnswer, ApiErrorSchema]) } }, description });
const AGENT_SECURITY = [{ agentToken: [] }];

export const agentMcpRoute = createRoute({
  operationId: "agentMcp",
  method: "post",
  path: AGENT_MCP_PATH,
  tags: TAGS,
  summary: "The machine's MCP server",
  description:
    "Streamable HTTP of the Model Context Protocol, without a session: each request stands alone. It takes an agent's token (`POST /agent/tokens`) and never the machine's own, also on a machine that asks for none. " +
    "An answer is JSON. A call of `changes_propose`, which waits for a person, or of `config_prove`, which waits for a check to end, is a stream of events: each waits 4 minutes at most. An agent makes 120 calls a minute at most, and 20 of them can reach Jira or GitHub. No tool applies what it proposes: `POST /changes/{id}/apply` does, with the machine's token. " +
    "A token of the `setup` scope lists and runs only `repo_health`, `config_check` and `config_prove`. Every other token has those three beside its own tools.",
  security: AGENT_SECURITY,
  request: jsonBody(McpBody),
  responses: {
    ...errorResponses(),
    200: { content: { "application/json": { schema: z.union([McpAnswer, z.array(McpAnswer)]) }, "text/event-stream": { schema: McpAnswer } }, description: "The answer" },
    202: { description: "A notification, which has no answer" },
    400: refused("Not a message of the protocol"),
    406: refused("`Accept` must name `application/json` and `text/event-stream`"),
  },
});

const noStream = (method: "get" | "delete", operationId: string) =>
  createRoute({
    operationId,
    method,
    path: AGENT_MCP_PATH,
    tags: TAGS,
    summary: "Not served",
    description: "The machine's MCP server opens no stream of its own and keeps no session: a client goes on without.",
    security: AGENT_SECURITY,
    responses: { ...errorResponses(401), 405: { content: { "application/json": { schema: ApiErrorSchema } }, description: "Only POST (`method_not_allowed`)" } },
  });
export const agentMcpStreamRoute = noStream("get", "agentMcpStream");
export const agentMcpEndRoute = noStream("delete", "agentMcpEnd");
