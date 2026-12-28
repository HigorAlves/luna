// The agents' area (RFC 0018): the limited tokens, and the MCP server that they open.
import { agentErrors, agentRoutes } from "@hardness/adapters/http";
import type { AreaFactory } from "./index.ts";

export const agentArea: AreaFactory = (m) => ({
  id: "agentMcp",
  routes: agentRoutes({ tokens: m.agentTokens, tools: m.sessionTools, version: m.config.version }),
  // A client asks before it connects a session here: an older machine has no such entry.
  capabilities: () => ({ id: "agentMcp", enabled: true, ownTicket: true, setupTools: true }),
  onError: agentErrors,
});
