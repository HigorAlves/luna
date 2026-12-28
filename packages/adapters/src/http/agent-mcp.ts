// The machine's tools as an MCP server over HTTP (RFC 0018). It keeps nothing between two requests: each has a server and a transport of its own.
// Which tools it lists follows the token: one of the `setup` scope gets the setup tools alone (RFC 0019).
import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { WebStandardStreamableHTTPServerTransport } from "@modelcontextprotocol/sdk/server/webStandardStreamableHttp.js";

import type { SessionTools } from "@hardness/application/session-tools";
import type { AgentToken } from "@hardness/contracts";

export type AgentTools = Pick<SessionTools, "list" | "call">;

const INSTRUCTIONS =
  "The user's tickets, their pull requests and Jira, as Luna's machine has them. Read a ticket before you talk about it, and use work_status for what is in progress. " +
  "When you and the user agree on a change to tickets or on something to write on GitHub, propose it with changes_propose: the user reads it on a card, and nothing is written before they apply it. Never say that a change is made because you proposed it.";
const OF_A_SESSION = " When this session holds a ticket, task_read reads it: say where the work stands with task_status and task_comment.";
/** What a token of the `setup` scope reads in place of the rest (RFC 0019): it has these three tools and no other. */
const OF_SETUP =
  "repo_health says how Luna's machine sees a repository: its project, its settings, its image and what stops it. " +
  "config_check checks a luna.yaml's text, and config_prove proves a branch in the sandbox before any merge. They change nothing: a person links the project, imports the settings and approves an image, in Luna.";
/** The tools that wait, for a person or for a check to end: their answer is a stream, which stays open where a silent request would be given up. */
const WAITS: ReadonlySet<unknown> = new Set(["changes_propose", "config_prove"]);

const waits = (message: unknown): boolean => (Array.isArray(message) ? message : [message]).some((one: { method?: unknown; params?: { name?: unknown } } | null) => one?.method === "tools/call" && WAITS.has(one.params?.name));

export async function answerMcp({ tools, agent, request, message, version, keepAliveMs }: { tools: AgentTools; agent: AgentToken; request: Request; message: unknown; version: string; keepAliveMs?: number | undefined }): Promise<Response> {
  // A scope that this machine does not know gets the smaller set of tools.
  const all = agent.scope === "full";
  const server = new McpServer({ name: "luna-machine", version }, { instructions: !all ? OF_SETUP : agent.session === null ? INSTRUCTIONS : INSTRUCTIONS + OF_A_SESSION });
  for (const { name, description, input, readOnly, own, setup } of tools.list) {
    // A terminal holds no ticket.
    if (own && agent.session === null) continue;
    if (!all && !setup) continue;
    server.registerTool(name, { description, inputSchema: input.shape, annotations: { readOnlyHint: readOnly, destructiveHint: false } }, async (args: unknown, { signal }: { signal: AbortSignal }) => {
      const { text, isError, structured } = await tools.call(name, args, agent, signal);
      // The fixed words of an answer go beside its text, for a client that reads no text. A tool that has none answers as before.
      return { content: [{ type: "text" as const, text }], isError, ...(structured ? { structuredContent: structured } : {}) };
    });
  }
  const stream = waits(message);
  const transport = new WebStandardStreamableHTTPServerTransport({ enableJsonResponse: !stream, ...(keepAliveMs === undefined ? {} : { keepAliveMs }) });
  await server.connect(transport);
  // Closing the server ends its calls: nobody reads their answers.
  request.signal.addEventListener("abort", () => void server.close(), { once: true });
  const response = await transport.handleRequest(request, { parsedBody: message });
  if (!stream) await server.close();
  return response;
}
