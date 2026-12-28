// The machine's MCP server and the tokens that open it, through the real door and with the SDK's own client.
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StreamableHTTPClientTransport } from "@modelcontextprotocol/sdk/client/streamableHttp.js";
import { HTTPException } from "hono/http-exception";
import { describe, expect, it } from "vitest";
import { ZodError } from "zod";

import { AgentTokens, SESSION_TOOLS, type SessionToolName, type ToolAnswer } from "@hardness/application/session-tools";
import type { AgentToken, NewAgentToken } from "@hardness/contracts";
import { memoryAgentTokenStore } from "@hardness/testing/memory-agent-token-store";
import { guard } from "../../../access.ts";
import { responseConformance, violations } from "../../../openapi/conformance.ts";
import { createOpenApiRouter } from "../../../openapi/router.ts";
import { fail } from "../../kit.ts";
import { agentErrors, agentRoutes } from "../agent.routes.ts";

const MACHINE = "machine-token";
type Asked = { name: string; args: unknown; caller: AgentToken; signal: AbortSignal | undefined };

function wire({ token = MACHINE as string | null, answer = async (_: Asked): Promise<ToolAnswer> => ({ text: "Nothing.", isError: false }) } = {}) {
  const asked: Asked[] = [];
  const tools = {
    list: Object.entries(SESSION_TOOLS).map(([name, { description, input, own }]) => ({ name: name as SessionToolName, description, input, readOnly: name !== "changes_propose", own: own ?? false })),
    call: async (name: string, args: unknown, caller: AgentToken, signal?: AbortSignal) => {
      const call = { name, args, caller, signal };
      asked.push(call);
      return answer(call);
    },
  };
  const app = createOpenApiRouter();
  app.use(responseConformance(app, (violation) => violations.push(violation)));
  app.use(guard({ host: "127.0.0.1", port: 4317, token }));
  app.onError((error, c) => agentErrors(error, c) ?? fail(c, error instanceof ZodError || error instanceof HTTPException ? 400 : 500, "invalid_request", error.message));
  app.route("/", agentRoutes({ tokens: new AgentTokens({ store: memoryAgentTokenStore() }), tools, keepAliveMs: 5 }));
  const send = async (method: string, path: string, body?: unknown, bearer: string | null = MACHINE, headers: Record<string, string> = {}) => {
    const response = await app.request(path, { method, headers: { ...(bearer === null ? {} : { authorization: `Bearer ${bearer}` }), ...(body === undefined ? {} : { "content-type": "application/json" }), ...headers }, ...(body === undefined ? {} : { body: typeof body === "string" ? body : JSON.stringify(body) }) });
    const text = await response.text();
    return { status: response.status, type: response.headers.get("content-type"), headers: response.headers, text, body: (/^\{|^\[/.test(text) ? JSON.parse(text) : null) as Record<string, unknown> };
  };
  const make = async (input: Record<string, unknown> = { label: "Claude Code in app", session: "s1" }) => (await send("POST", "/agent/tokens", input)).body as unknown as NewAgentToken;
  const connect = async (bearer: string) => {
    const types: Array<string | null> = [];
    const client = new Client({ name: "test", version: "1" });
    const transport = new StreamableHTTPClientTransport(new URL("http://127.0.0.1:4317/agent/mcp"), {
      requestInit: { headers: { authorization: `Bearer ${bearer}` } },
      fetch: async (url, init) => {
        const response = await app.request(String(url), init as RequestInit);
        types.push(response.headers.get("content-type"));
        return response;
      },
    });
    await client.connect(transport);
    return { client, types };
  };
  return { app, asked, send, make, connect };
}

const RPC = { jsonrpc: "2.0", id: 1, method: "tools/list", params: {} };
const ACCEPT = { accept: "application/json, text/event-stream" };

describe("the tokens of agents", () => {
  it("are made with the machine's token, shown once, listed and revoked", async () => {
    const { send } = wire();
    const made = await send("POST", "/agent/tokens", { label: "My terminal" });
    expect(made).toMatchObject({ status: 201, body: { label: "My terminal", session: null, lastUsedAt: null, token: expect.stringMatching(/^luna_agent_/) } });
    const listed = await send("GET", "/agent/tokens");
    expect(listed.body).toMatchObject({ tokens: [{ id: made.body.id, label: "My terminal" }] });
    expect(listed.text).not.toContain(made.body.token as string);
    expect((await send("DELETE", `/agent/tokens/${made.body.id}`)).status).toBe(204);
    expect(await send("DELETE", `/agent/tokens/${made.body.id}`)).toMatchObject({ status: 404, body: { error: "not_found" } });
    expect((await send("DELETE", "/agent/tokens/not-an-id")).status).toBe(404);
    expect((await send("POST", "/agent/tokens", { label: "" })).status).toBe(400);
  });

  it("make no other token, and open nothing but the MCP server", async () => {
    const { send, make } = wire();
    const { token } = await make();
    expect(await send("POST", "/agent/tokens", { label: "Another" }, token)).toMatchObject({ status: 401, body: { error: "unauthorized" } });
    expect((await send("GET", "/agent/tokens", undefined, token)).status).toBe(401);
  });
});

describe("the MCP server", () => {
  it("opens for an agent's token alone, also on a machine that asks for none", async () => {
    for (const token of [MACHINE, null]) {
      const { send, make } = wire({ token });
      for (const bearer of [null, MACHINE, "luna_agent_wrong"]) {
        const refused = await send("POST", "/agent/mcp", RPC, bearer, ACCEPT);
        expect(refused).toMatchObject({ status: 401, body: { error: "unauthorized", message: expect.stringContaining("POST /agent/tokens") } });
        expect(refused.headers.get("www-authenticate")).toBe("Bearer");
      }
      expect((await send("POST", "/agent/mcp", RPC, (await make()).token, ACCEPT)).status).toBe(200);
    }
  });

  it("stays closed to a token that was revoked, to a web page and to another host", async () => {
    const { send, make } = wire();
    const { id, token } = await make();
    expect((await send("POST", "/agent/mcp", RPC, token, { ...ACCEPT, origin: "https://evil.test" })).status).toBe(403);
    expect((await send("POST", "/agent/mcp", RPC, token, { ...ACCEPT, host: "evil.test" })).status).toBe(403);
    await send("DELETE", `/agent/tokens/${id}`);
    expect((await send("POST", "/agent/mcp", RPC, token, ACCEPT)).status).toBe(401);
  });

  it("lists the tools to the SDK's client, with what each takes, and says who calls one", async () => {
    const { connect, make, asked } = wire({ answer: async () => ({ text: "LUNA-14", isError: false }) });
    const { client, types } = await connect((await make()).token);
    const { tools } = await client.listTools();
    expect(tools.map((t) => t.name)).toEqual(Object.keys(SESSION_TOOLS));
    expect(tools.find((t) => t.name === "ticket_read")).toMatchObject({ annotations: { readOnlyHint: true }, inputSchema: { type: "object", required: ["ticket"], properties: { ticket: { type: "string" } } } });
    expect(tools.find((t) => t.name === "changes_propose")).toMatchObject({ annotations: { readOnlyHint: false, destructiveHint: false } });
    expect(client.getInstructions()).toContain("changes_propose");
    expect(await client.callTool({ name: "ticket_read", arguments: { ticket: "LUNA-14" } })).toMatchObject({ content: [{ type: "text", text: "LUNA-14" }] });
    expect(asked[0]).toMatchObject({ name: "ticket_read", args: { ticket: "LUNA-14" }, caller: { label: "Claude Code in app", session: "s1" } });
    // Answers are JSON; only what waits is a stream.
    expect(types.filter((type) => type?.startsWith("text/event-stream"))).toEqual([]);
    await client.close();
  });

  it("has the tools of a held ticket for a session alone", async () => {
    const { connect, make, asked } = wire();
    const names = async (input?: Record<string, unknown>) => {
      const { client } = await connect((await make(input)).token);
      const list = (await client.listTools()).tools.map((t) => t.name);
      const told = client.getInstructions();
      const wrote = await client.callTool({ name: "task_comment", arguments: { body: "Done" } });
      await client.close();
      return { list, told, wrote };
    };
    const terminal = await names({ label: "My terminal" });
    expect(terminal.list).toEqual(Object.keys(SESSION_TOOLS).filter((name) => !name.startsWith("task_")));
    expect(terminal.told).not.toContain("task_");
    expect(terminal.wrote).toMatchObject({ isError: true });
    expect(asked).toEqual([]);
    const session = await names();
    expect(session.list).toContain("task_comment");
    expect(session.told).toContain("task_status");
    expect(session.wrote).toMatchObject({ isError: false });
  });

  it("gives a tool's own error as one, and a wrong argument too", async () => {
    const { connect, make, asked } = wire({ answer: async () => ({ text: "No ticket is called LUNA-99.", isError: true }) });
    const { client } = await connect((await make()).token);
    expect(await client.callTool({ name: "ticket_read", arguments: { ticket: "LUNA-99" } })).toMatchObject({ isError: true, content: [{ text: "No ticket is called LUNA-99." }] });
    expect(await client.callTool({ name: "ticket_read", arguments: {} })).toMatchObject({ isError: true });
    expect(asked).toHaveLength(1);
    await client.close();
  });

  it("streams the call that waits for a person, and keeps it alive meanwhile", async () => {
    let answer: (text: ToolAnswer) => void = () => {};
    const { app, send, make } = wire({ answer: () => new Promise((resolve) => void (answer = resolve)) });
    const { token } = await make();
    const call = { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "changes_propose", arguments: { title: "Smaller", why: "Too big", rows: [{ kind: "comment", on: "LUNA-14", body: "x" }] } } };
    const response = await app.request("/agent/mcp", { method: "POST", headers: { authorization: `Bearer ${token}`, "content-type": "application/json", ...ACCEPT }, body: JSON.stringify(call) });
    expect(response.headers.get("content-type")).toContain("text/event-stream");
    setTimeout(() => answer({ text: "The user applied it.", isError: false }), 30);
    const text = await response.text();
    expect(text).toMatch(/^: /m);
    expect(text).toContain("The user applied it.");
    expect((await send("POST", "/agent/mcp", RPC, token, ACCEPT)).type).toContain("application/json");
  });

  it("tells a tool that its agent is gone", async () => {
    const seen: Array<AbortSignal | undefined> = [];
    const { app, make } = wire({ answer: ({ signal }) => new Promise((resolve) => (seen.push(signal), signal?.addEventListener("abort", () => resolve({ text: "", isError: false })))) });
    const gone = new AbortController();
    const call = { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "changes_propose", arguments: { title: "Smaller", why: "Too big", rows: [{ kind: "comment", on: "LUNA-14", body: "x" }] } } };
    const response = await app.request("/agent/mcp", { method: "POST", signal: gone.signal, headers: { authorization: `Bearer ${(await make()).token}`, "content-type": "application/json", ...ACCEPT }, body: JSON.stringify(call) });
    const reader = response.body!.getReader();
    await reader.read();
    expect(seen[0]?.aborted).toBe(false);
    gone.abort();
    await expect.poll(() => seen[0]?.aborted).toBe(true);
    await reader.cancel().catch(() => {});
  });

  it("has no stream of its own, and says what it does not understand", async () => {
    const { send, make } = wire();
    const { token } = await make();
    for (const method of ["GET", "DELETE"]) {
      const answer = await send(method, "/agent/mcp", undefined, token);
      expect(answer).toMatchObject({ status: 405, body: { error: "method_not_allowed" } });
      expect(answer.headers.get("allow")).toBe("POST");
    }
    expect(await send("POST", "/agent/mcp", "{", token, ACCEPT)).toMatchObject({ status: 400, body: { error: "invalid_request" } });
    expect(await send("POST", "/agent/mcp", { hello: 1 }, token, ACCEPT)).toMatchObject({ status: 400, body: { jsonrpc: "2.0", error: { code: -32700 } } });
    expect((await send("POST", "/agent/mcp", RPC, token, { accept: "application/json" })).status).toBe(406);
    expect((await send("POST", "/agent/mcp", { jsonrpc: "2.0", method: "notifications/initialized" }, token, ACCEPT)).status).toBe(202);
  });
});
