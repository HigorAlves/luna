#if !APPSTORE
import Foundation
import LunaMachine
import Testing
@testable import Luna
import LunaCore
import LunaDesign
@testable import BuddyEngine

/// Settings → Harness → Terminals: a limited token shown once, the commands a person runs, and Revoke.
@MainActor
struct TerminalDeskTests {
    private let machine = FakeMachine()

    private func desk(serves: Bool = true, on: Bool = true) -> TerminalDesk {
        machine.answer("GET /capabilities", 200, #"{"version":"1","areas":[{"id":"tickets","enabled":true}\#(serves ? #",{"id":"agentMcp","enabled":true}"# : "")]}"#)
        machine.answer("GET /agent/tokens", 200, #"{"tokens":[\#(entry("k1")),\#(entry("k2", session: "u1"))]}"#)
        return TerminalDesk(client: { [machine] in MachineClient(transport: machine, tokens: { _ in "t" }) }, isOn: { on })
    }
    private func entry(_ id: String, session: String? = nil, used: String? = nil, token: String? = nil) -> String {
        #"{"id":"\#(id)","label":"Work laptop","session":\#(session.map { "\"\($0)\"" } ?? "null"),"createdAt":"2026-12-26T10:00:00.000Z","expiresAt":"2027-03-26T10:00:00.000Z","lastUsedAt":\#(used.map { "\"\($0)\"" } ?? "null")\#(token.map { #","token":"\#($0)""# } ?? "")}"#
    }

    /// A session's token is its session's: only a terminal's is listed.
    @Test func itListsYourTerminalsAlone() async {
        let desk = desk()
        #expect(!desk.serves && machine.requests.isEmpty)
        await desk.load()
        #expect(desk.serves && desk.entries.map(\.id) == ["k1"] && desk.problem == nil)
        desk.forget()
        #expect(!desk.serves && desk.entries.isEmpty)
    }

    @Test func anOlderHarnessAndTheFlagOffAskForNoToken() async {
        let old = desk(serves: false)
        await old.load()
        await old.make("Terminal")
        #expect(!old.serves && machine.count("GET /agent/tokens") == 0 && machine.count("POST /agent/tokens") == 0)
        let asked = machine.requests.count
        let off = desk(on: false)
        await off.load()
        #expect(!off.serves && machine.requests.count == asked)
    }

    /// The value is in the answer alone: held while the steps show, and gone with Done.
    @Test func aNewTokenIsShownOnce() async throws {
        let desk = desk()
        await desk.load()
        machine.answer("POST /agent/tokens", 201, entry("k3", token: "luna_agent_abcd1234"))
        await desk.make("  Work laptop ")
        let sent = try #require(machine.last("POST /agent/tokens")?.json)
        #expect(sent["label"]?.string == "Work laptop" && sent["session"] == nil && sent["hours"] == nil, "a terminal's: the Harness says how long")
        #expect(desk.steps.first?.copied == "export LUNA_HARNESS_TOKEN=luna_agent_abcd1234" && machine.count("GET /agent/tokens") == 2)
        desk.putAway()
        #expect(desk.steps.isEmpty && desk.made == nil)
        await desk.make("   ")
        #expect(machine.last("POST /agent/tokens")?.json?["label"]?.string == "Terminal", "with no name it has a plain one")
    }

    @Test func revokeEndsItThere() async {
        let desk = desk()
        await desk.load()
        machine.answer("POST /agent/tokens", 201, entry("k1", token: "luna_agent_abcd1234"))
        await desk.make("x")
        machine.answer("DELETE /agent/tokens/k1", 204, "")
        machine.answer("GET /agent/tokens", 200, #"{"tokens":[]}"#)
        await desk.revoke("k1")
        #expect(machine.count("DELETE /agent/tokens/k1") == 1 && desk.entries.isEmpty && desk.made == nil, "its steps would connect nothing")
    }

    @Test func whatFailedIsSaid() async {
        let desk = desk()
        await desk.load()
        machine.refuse("POST /agent/tokens", 500, "internal")
        await desk.make("x")
        #expect(desk.made == nil && desk.problem?.isEmpty == false && !desk.isBusy)
        machine.answer("POST /agent/tokens", 201, entry("k3", token: "luna_agent_abcd1234"))
        await desk.make("x")
        #expect(desk.problem == nil && desk.made != nil)
    }

    /// The pane reads the list each time it shows: that read holds no button and drops no click.
    @Test func aReadHoldsNoClick() async {
        let desk = desk()
        await desk.load()
        machine.answer("POST /agent/tokens", 201, entry("k3", token: "luna_agent_abcd1234"))
        machine.hold("GET /agent/tokens")
        let read = Task { await desk.load() }
        await eventually("the read is out") { machine.count("GET /agent/tokens") == 2 }
        #expect(!desk.isBusy)
        let click = Task { await desk.make("x") }
        await eventually("the token is made") { machine.count("POST /agent/tokens") == 1 && desk.made != nil }
        machine.release("GET /agent/tokens")
        await read.value
        await click.value
        #expect(desk.made?.id == "k3" && !desk.isBusy)
    }

    @Test func aPaneClosedMidReadSaysNothing() async {
        let desk = desk()
        machine.hold("GET /capabilities")
        let read = Task { await desk.load() }
        await eventually("the read is out") { machine.count("GET /capabilities") == 1 }
        read.cancel()
        await read.value
        #expect(desk.problem == nil && !desk.isBusy)
    }

    // MARK: The steps

    /// The token is in one command alone, as a variable: no config file and no argument of an agent's command holds it.
    @Test func theCommandsNameTheVariableAndNeverTheToken() {
        let steps = TerminalSteps.steps(url: "http://127.0.0.1:4318/agent/mcp", token: "luna_agent_abcd1234")
        #expect(steps.map(\.id) == ["token", "claude", "codex", "wait"])
        #expect(steps[0].shown == "export LUNA_HARNESS_TOKEN=••••1234", "never shown whole")
        #expect(steps[1].copied == "claude mcp add --scope user --transport http luna-terminal http://127.0.0.1:4318/agent/mcp --header 'Authorization: Bearer ${LUNA_HARNESS_TOKEN}'")
        #expect(steps[2].copied == "codex mcp add luna-terminal --url http://127.0.0.1:4318/agent/mcp --bearer-token-env-var LUNA_HARNESS_TOKEN")
        #expect(steps[3].copied == "tool_timeout_sec = 300", "a proposal waits 4 minutes for you, and Codex 60 seconds")
        for step in steps.dropFirst() { #expect(!(step.shown + step.copied).contains("abcd1234") && step.shown == step.copied, "\(step.id)") }
    }

    @Test func aRowSaysWhenItWasUsedAndWhenItEnds() throws {
        func row(_ used: String?) throws -> String {
            TerminalSteps.line(try JSONDecoder().decode(AgentTokenEntry.self, from: Data(entry("k1", used: used).utf8)), now: MachineDate.read("2026-12-26T12:00:00.000Z")!, timeZone: .gmt)
        }
        #expect(try row(nil) == "Not used yet · ends 26 Mar 2027")
        #expect(try row("2026-12-26T11:59:40.000Z") == "Used now · ends 26 Mar 2027")
        #expect(try row("2026-12-26T09:00:00.000Z") == "Used 3h ago · ends 26 Mar 2027")
        // The plugin's token is listed with a terminal's: its row says what it opens.
        let setup = try JSONDecoder().decode(AgentTokenEntry.self, from: Data(#"{"id":"k9","label":"Claude Code plugin","session":null,"scope":"setup","createdAt":"2026-12-26T10:00:00.000Z","expiresAt":"2027-03-26T10:00:00.000Z","lastUsedAt":null}"#.utf8))
        #expect(TerminalSteps.line(setup, now: MachineDate.read("2026-12-26T12:00:00.000Z")!, timeZone: .gmt) == "Setup tools only · Not used yet · ends 26 Mar 2027")
    }
}
#endif
