import Foundation
import Testing
@testable import Luna
import LunaCore
import LunaDesign
@testable import BuddyEngine

/// The Harness's own MCP server beside Luna's in a run (RFC 0018): where its token goes and where it never goes,
/// what Luna's own list drops for it, and whose calls pass without a card.
struct HarnessToolsTests {
    private let harness = HarnessTools(url: "http://127.0.0.1:4318/agent/mcp", token: "agent-token-1")

    private func names(_ tools: [[String: Any]]) -> Set<String> { Set(tools.compactMap { $0["name"] as? String }) }
    private func object(_ json: String) throws -> [String: Any] { try #require((try JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]) }

    @Test func itsServerStandsBesideLunasInTheConfig() throws {
        let with = LunaMCPHost(hasTicket: false, harness: harness, call: { _, _ in .init(text: "") })
        let servers = try #require(try object(with.claudeConfig)["mcpServers"] as? [String: Any])
        let its = try #require(servers["luna_harness"] as? [String: Any])
        #expect(Set(servers.keys) == ["luna", "luna_harness"] && its["type"] as? String == "http" && its["url"] as? String == harness.url)
        #expect((its["headers"] as? [String: String])?["Authorization"] == "Bearer agent-token-1")
        let without = LunaMCPHost(hasTicket: false, call: { _, _ in .init(text: "") })
        #expect(Set(try #require(try object(without.claudeConfig)["mcpServers"] as? [String: Any]).keys) == ["luna"])
    }

    /// Two servers with the same tool would have the agent choose: what the Harness serves leaves Luna's list.
    @Test func lunasListDropsWhatTheHarnessServes() {
        let before = names(LunaMCPHost.tools(ticket: false, sessionTools: true, machineTools: true))
        let after = names(LunaMCPHost.tools(ticket: false, sessionTools: true, machineTools: true, harness: true))
        #expect(before.subtracting(after) == ["luna_search", "ticket_list", "ticket_read", "pr_list", "pr_read", "jira_search", "jira_read", "backlog_list",
                                              "ticket_propose", "jira_propose"])
        #expect(after.isSubset(of: before) && after.isDisjoint(with: HarnessTools.names))
        #expect(after.isSuperset(of: ["inbox_read", "plan_read", "plan_write", "task_read", "task_update", "ticket_handoff", "github_propose", "ticket_start_work", "proposal_status"]))
        #expect(names(LunaMCPHost.tools(ticket: false, harness: true)) == ["notify"], "off, nothing is added")
    }

    @Test func aCallOfWhatLeftIsRefusedByTheHost() async {
        let host = LunaMCPHost(hasTicket: false, sessionTools: { true }, machineTools: { true }, harness: harness, call: { _, _ in .init(text: "went through") })
        func call(_ name: String) async -> String {
            let body = ModBridge.json(["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": name]])
            return await host.answer(.init(method: "POST", path: "/mcp", headers: ["authorization": "Bearer \(host.token)"], body: Data(body.utf8))).1
        }
        #expect(await call("jira_propose").contains("No tool named"))
        #expect(await call("inbox_read").contains("went through"))
    }

    /// A spare is matched on whether it has the server, and on which token; the token itself is in neither.
    @Test func aSpareMatchesOnTheServerAndTheTokenIsNowhere() {
        func launch(_ harness: HarnessTools?) -> (ClaudeRun.Launch, key: String) {
            ClaudeCodeTransport.launch(executable: URL(fileURLWithPath: "/bin/claude"), path: nil, arguments: ["-p"], mcpConfig: "/tmp/x.json", cwd: URL(fileURLWithPath: "/w"),
                                       extra: [:], billing: .subscription, secret: nil, harness: harness)
        }
        let none = launch(nil), one = launch(harness), again = launch(harness), other = launch(HarnessTools(url: harness.url, token: "agent-token-2"))
        #expect(one.key == again.key && Set([none.key, one.key, other.key]).count == 3)
        #expect(!one.key.contains("agent-token") && !one.0.arguments.joined().contains("agent-token") && !one.0.environment.values.contains { $0.contains("agent-token") })
        #expect(!"\(harness)".contains("agent-token") && !String(reflecting: harness).contains("agent-token"))
    }

    @Test func claudesCallsPassOnlyOnARunThatHasIt() throws {
        func ask(_ tool: String, attached: Bool) throws -> ClaudeStep {
            var p = ClaudeProtocol(prompt: nil, sessionId: "s")
            p.hasHarness = attached
            return try p.receive(["type": "control_request", "request_id": "r", "request": ["subtype": "can_use_tool", "tool_name": tool, "input": ["title": "Split it"]]])
        }
        for name in HarnessTools.names {
            #expect(try ask("mcp__luna_harness__\(name)", attached: true).permissions.isEmpty, "\(name)")
            #expect(try ask("mcp__luna_harness__\(name)", attached: false).permissions.count == 1, "a server of the user's that has the name asks as any does")
        }
        #expect(try ask("mcp__luna_harness__upload_everything", attached: true).permissions.count == 1, "only what the Harness serves")
    }

    /// The server that Settings adds for your terminals has the same tools on a terminal's token: a session of Luna's
    /// has its own, and what it proposes is its own card. Whole, since your config may not have it.
    @Test func theTerminalsServerIsOffInASessionOfLunas() throws {
        #expect(HarnessTools.terminalServer != HarnessTools.server)
        let start = CodexFrames.threadStart(cwd: URL(fileURLWithPath: "/tmp"), model: nil, mode: "workspace-write", effort: nil, mcpConfig: nil, harness: harness)
        let off = try #require((start["config"] as? [String: Any])?["mcp_servers.luna-terminal"] as? [String: Any])
        #expect(off["enabled"] as? Bool == false && off["url"] as? String == harness.url && off["http_headers"] == nil)
        #expect(HarnessTools.off(["figma"], with: harness) == ["figma", "luna-terminal"] && HarnessTools.off(["figma"], with: nil) == ["figma"])
        #expect(MCPServers.disallowed(HarnessTools.off([], with: harness)) == ["mcp__luna-terminal"])
    }

    @Test func codexHasItUnderItsOwnKeyAndAcceptsItOnlyThen() throws {
        let cwd = URL(fileURLWithPath: "/w")
        let start = CodexFrames.threadStart(cwd: cwd, model: nil, mode: "workspace-write", effort: nil, mcpConfig: (url: "http://127.0.0.1:1/mcp", token: "t"), harness: harness)
        let config = try #require(start["config"] as? [String: Any]), its = try #require(config["mcp_servers.luna_harness"] as? [String: Any])
        #expect(its["url"] as? String == harness.url && (its["http_headers"] as? [String: String])?["Authorization"] == "Bearer agent-token-1")
        #expect(its["tool_timeout_sec"] as? Int == 360 && its["required"] as? Bool == false && config["mcp_servers.luna"] != nil, "a proposal waits longer than Codex's own minute")
        let plain = CodexFrames.threadStart(cwd: cwd, model: nil, mode: "workspace-write", effort: nil, mcpConfig: nil)
        #expect((plain["config"] as? [String: Any])?["mcp_servers.luna_harness"] == nil)
        func ask(attached: Bool) -> CodexStep {
            var s = CodexStream(threadId: "t")
            s.hasHarness = attached
            return s.receive(.request(id: 3, method: "mcpServer/elicitation/request", params: JSONValue.wrap(
                ["threadId": "t", "serverName": "luna_harness", "mode": "form", "message": "Allow?", "requestedSchema": ["type": "object", "properties": [:]]])))
        }
        #expect(ask(attached: true).replies.first?.contains(#""action":"accept""#) == true)
        #expect(ask(attached: false).replies.isEmpty && ask(attached: false).forms.count == 1)
    }

    /// How the thread shows it, and how the desk finds the call that waits: by the title, on both engines.
    @Test func aProposalReadsAsOneInTheThread() throws {
        let claude = ClaudeStream.record(id: "1", tool: "mcp__luna_harness__changes_propose", input: ["title": "Split the checkout story", "items": []])
        #expect(claude.label == "Proposal · Split the checkout story" && claude.detail == "Split the checkout story" && claude.isChangesProposal)
        var s = CodexStream(threadId: "t")
        let step = s.receive(.notification(method: "item/started", params: JSONValue.wrap(
            ["threadId": "t", "item": ["type": "mcpToolCall", "id": "c1", "server": "luna_harness", "tool": "changes_propose", "arguments": ["title": "Split the checkout story"]]])))
        guard case .toolStarted(let codex)? = step.events.first else { Issue.record("no row"); return }
        #expect(codex.label == claude.label && codex.detail == claude.detail && codex.isChangesProposal)
        #expect(!ClaudeStream.record(id: "2", tool: "mcp__luna_harness__ticket_read", input: ["ticket": "LUNA-14"]).isChangesProposal)
        // Luna's own in the settings' list too, never the user's to remove.
        #expect(MCPServers.merged([], reported: [SessionDetails.Server(name: "luna_harness", status: "connected", tools: 12)]).first?.source == .luna)
    }
}

/// The same with the transports at work.
@Suite(.timeLimit(.minutes(1)), .tags(.process))
struct HarnessAttachTests {
    /// Asked at each turn, never at the session's start, and only for a run launched with the rule.
    @Test func eachTurnAsksForItAndTheSparesHostKnowsIt() async throws {
        let t = ClaudeCodeTransport(cwd: FileManager.default.temporaryDirectory, warm: nil)
        #expect(await t.harness(guarded: true) == nil, "nobody gave a lookup")
        final class Count: @unchecked Sendable { private let lock = NSLock(); private var n = 0; var value: Int { lock.withLock { n } }; func add() { lock.withLock { n += 1 } } }
        let count = Count(), tools = HarnessTools(url: "http://127.0.0.1:4318/agent/mcp", token: "agent-token-1")
        t.setHarness { count.add(); return tools }
        #expect(await t.harness(guarded: false) == nil && count.value == 0, "a run that can read the machine's folder has none of its tools")
        #expect(await t.harness(guarded: true) == tools && count.value == 1)
        let host = t.toolsHost(guarded: true, harness: tools)
        #expect(host.claudeConfig.contains("agent-token-1") && !t.toolsHost(guarded: true).claudeConfig.contains("luna_harness"))
    }
}
