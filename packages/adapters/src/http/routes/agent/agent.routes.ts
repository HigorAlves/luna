// The agents' door (RFC 0018): the limited tokens, and the MCP server that they open.
import type { Context } from "hono";
import { z } from "zod";

import type { AgentTokens } from "@hardness/application/session-tools";
import { notFound } from "@hardness/application/tickets";
import type { AgentToken } from "@hardness/contracts";
import { bearerOf } from "../../access.ts";
import { type AgentTools, answerMcp } from "../../agent-mcp.ts";
import { createOpenApiRouter } from "../../openapi/router.ts";
import { refusalAnswer } from "../preconditions.ts";
import { agentMcpEndRoute, agentMcpRoute, agentMcpStreamRoute, listAgentTokensRoute, makeAgentTokenRoute, revokeAgentTokenRoute } from "./agent.openapi.ts";

export interface AgentRouteDeps {
  tokens: Pick<AgentTokens, "holder" | "list" | "make" | "revoke">;
  tools: AgentTools;
  version?: string;
  /** How often a stream says that it is alive; tests shorten it. */
  keepAliveMs?: number;
}

export function agentRoutes({ tokens, tools, version = "dev", keepAliveMs }: AgentRouteDeps) {
  const app = createOpenApiRouter();
  app.openAPIRegistry.registerComponent("securitySchemes", "agentToken", { type: "http", scheme: "bearer", description: "A limited token of `POST /agent/tokens`" });

  app.openapi(makeAgentTokenRoute, async (c) => c.json(await tokens.make(c.req.valid("json")), 201));
  app.openapi(listAgentTokensRoute, async (c) => c.json({ tokens: await tokens.list() }, 200));
  app.openapi(revokeAgentTokenRoute, async (c) => {
    const { id } = c.req.valid("param");
    if (!z.uuid().safeParse(id).success) throw notFound("token");
    await tokens.revoke(id);
    return c.body(null, 204);
  });

  /** The door asks for no token here (access.ts), so this does, whatever the machine asks for elsewhere. */
  const holder = async (c: Context): Promise<AgentToken | null> => {
    const token = bearerOf(c);
    return token === null ? null : tokens.holder(token);
  };
  const stranger = (c: Context) => {
    c.header("WWW-Authenticate", "Bearer");
    return c.json({ error: "unauthorized", message: "the machine's MCP server takes an agent's token alone, not the machine's: POST /agent/tokens makes one" }, 401);
  };
  app.openapi(agentMcpRoute, async (c) => {
    const agent = await holder(c);
    if (!agent) return stranger(c);
    // The transport writes the protocol's own answers, which the document describes.
    return (await answerMcp({ tools, agent, request: c.req.raw, message: c.req.valid("json"), version, keepAliveMs })) as never;
  });
  const notServed = async (c: Context) => {
    if (!(await holder(c))) return stranger(c);
    c.header("Allow", "POST");
    return c.json({ error: "method_not_allowed", message: "the machine's MCP server takes POST alone" }, 405);
  };
  app.openapi(agentMcpStreamRoute, notServed);
  app.openapi(agentMcpEndRoute, notServed);
  return app;
}

export const agentErrors = (error: Error, c: Context): Response | null => refusalAnswer(error, c);
