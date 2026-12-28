#if !APPSTORE
import Foundation
import LunaMachine
import Testing
@testable import Luna
import LunaCore
import LunaDesign
@testable import BuddyEngine

/// What sessions and a person agree on about tickets, as the machine keeps it, and each session's limited token.
@MainActor
struct MachineChangesTests {
    private let machine = FakeMachine()
    private final class Say { var on = true; var now = Date(timeIntervalSince1970: 1_798_300_000) }
    private let world = Say()
    private let session = UUID()

    private func rig(_ sets: [String] = [], serves: Bool = true) -> MachineChangesDomain {
        machine.answer("GET /capabilities", 200, #"{"version":"1","areas":[{"id":"tickets","enabled":true}\#(serves ? #",{"id":"agentMcp","enabled":true}"# : "")]}"#)
        machine.answer("GET /changes", 200, ChangeJSON.list(sets))
        machine.answer("GET /agent/tokens", 200, #"{"tokens":[]}"#)
        let link = MachineLink(client: MachineClient(transport: machine, tokens: { _ in "t" }), isTestHost: false)
        return MachineChangesDomain(link: link, now: { [world] in world.now }, desk: { nil }, isOn: { [world] in world.on })
    }
    private func live(_ domain: MachineChangesDomain) async throws {
        domain.statusChanged(.live)
        try await domain.readAfterReady(nil)
    }
    private func says(_ domain: MachineChangesDomain, _ id: String?) {
        domain.heard(StreamMessage.read(ServerSentEvent(event: "changes.changed", data: #"{"type":"changes.changed"\#(id.map { #","id":"\#($0)""# } ?? "")}"#)))
    }
    private func token(_ id: String, hours: Double = 72) -> String {
        #"{"id":"\#(id)","label":"l","session":"s","createdAt":"2026-12-26T10:00:00.000Z","expiresAt":"\#(MachineDate.text(world.now.addingTimeInterval(hours * 3600)))","lastUsedAt":null,"token":"secret-\#(id)"}"#
    }

    // MARK: The sets

    @Test func whatWaitsIsReadOnceTheMachineServesIt() async throws {
        let domain = rig([ChangeJSON.set(session: session)])
        #expect(machine.requests.isEmpty)
        try await live(domain)
        #expect(domain.sets.map(\.id) == ["c1"] && domain.refusal == nil)
        domain.forget()
        #expect(domain.sets.isEmpty)
    }

    /// An older machine has no such thing: nothing is asked of it, and a session keeps the tools Luna has.
    @Test func anOlderMachineIsAskedNothing() async throws {
        let domain = rig([ChangeJSON.set(session: session)], serves: false)
        try await live(domain)
        #expect(domain.sets.isEmpty && machine.count("GET /changes") == 0)
        #expect(await domain.tools(session: session, label: "Claude Code in Checkout") == nil && machine.count("POST /agent/tokens") == 0)
    }

    /// Off is as if never built; on again, it is read then.
    @Test func offNothingIsAsked() async throws {
        let domain = rig([ChangeJSON.set(session: session)])
        world.on = false
        try await live(domain)
        says(domain, "c1")
        #expect(await domain.tools(session: session, label: "l") == nil && machine.requests.isEmpty)
        world.on = true
        domain.reread(nil)
        await eventually("it is read") { domain.sets.count == 1 }
    }

    @Test func aChangeReadsThatOneAgain() async throws {
        let domain = rig([ChangeJSON.set("c1", session: session), ChangeJSON.set("c2", at: "2026-12-26T11:00:00.000Z")])
        try await live(domain)
        machine.answer("GET /changes/c1", 200, ChangeJSON.set("c1", session: session, state: "applying", rows: [ChangeJSON.comment(state: "applied"), ChangeJSON.move(state: "sending")]))
        says(domain, "c1")
        await eventually("it goes") { domain.sets.first?.state == .applying }
        #expect(domain.sets.map(\.id) == ["c1", "c2"] && machine.count("GET /changes") == 1, "the other isn't read for it")
        machine.answer("GET /changes/c1", 200, ChangeJSON.set("c1", session: session, state: "applied"))
        says(domain, "c1")
        await eventually("it is done") { domain.sets.first?.state == .applied }
        domain.putAway("c1")
        #expect(domain.sets.map(\.id) == ["c2"])
        machine.answer("GET /changes/c2", 200, ChangeJSON.set("c2", state: "dismissed"))
        says(domain, "c2")
        await eventually("it was put away elsewhere") { domain.sets.isEmpty }
    }

    /// What was decided while Luna wasn't listening is no longer in the list: each is read once, to say what it came to.
    @Test func whatWasDecidedMeanwhileIsReadOnItsOwn() async throws {
        let domain = rig([ChangeJSON.set("c1", session: session), ChangeJSON.set("c2", session: session), ChangeJSON.set("c3", session: session)])
        try await live(domain)
        machine.answer("GET /changes", 200, ChangeJSON.list([ChangeJSON.set("c3", session: session)]))
        machine.answer("GET /changes/c1", 200, ChangeJSON.set("c1", session: session, state: "applied"))
        machine.refuse("GET /changes/c2", 404, "not_found")
        try await domain.readAfterReady(nil)
        #expect(domain.sets.map(\.id) == ["c1", "c3"] && domain.sets.first?.state == .applied)
    }

    @Test func anApplySendsTheHashAndTheRowsAndKeepsWhatItCameTo() async throws {
        let domain = rig([ChangeJSON.set(session: session)])
        try await live(domain)
        machine.answer("POST /changes/c1/apply", 200, ChangeJSON.set(session: session, state: "partial", rows: [ChangeJSON.comment(state: "applied"), ChangeJSON.move(state: "failed", message: "no")]))
        let now = try await domain.applyChanges("c1", hash: "h1", rows: ["r1", "r2"])
        #expect(now?.state == .partial && domain.sets.first == now)
        #expect(machine.last("POST /changes/c1/apply")?.json == ["hash": "h1", "rows": ["r1", "r2"]])
        // A refusal carries the set as it is now: it is what shows.
        machine.refuse("POST /changes/c1/apply", 409, "changes_stale", message: "A ticket changed.", current: ChangeJSON.set(session: session, rows: [ChangeJSON.comment(message: "it changed"), ChangeJSON.move()]))
        await #expect(throws: MachineError.self) { _ = try await domain.applyChanges("c1", hash: "h1", rows: ["r2"]) }
        #expect(domain.sets.first?.rows.first?.message == "it changed")
    }

    // MARK: The tokens

    @Test func aSessionHasOneTokenAndItIsMadeAnewBeforeItEnds() async throws {
        let domain = rig()
        #expect(await domain.tools(session: session, label: "l") == nil, "nothing before it is on the stream")
        try await live(domain)
        machine.answer("POST /agent/tokens", 201, token("k1"))
        // The run about to start and the spare after it ask at once.
        async let one = domain.tools(session: session, label: "Claude Code in " + String(repeating: "x", count: 200))
        async let two = domain.tools(session: session, label: "Claude Code in x")
        let both = await (one, two)
        #expect(both.0 == HarnessTools(url: "http://127.0.0.1:4318/agent/mcp", token: "secret-k1") && both.0 == both.1 && machine.count("POST /agent/tokens") == 1)
        let sent = try #require(machine.last("POST /agent/tokens")?.json)
        #expect(sent["session"]?.string == session.uuidString.lowercased() && sent["hours"]?.int == 72 && (sent["label"]?.string?.count ?? 0) <= 100)
        world.now += 47 * 3600
        #expect(await domain.tools(session: session, label: "l")?.token == "secret-k1")
        world.now += 2 * 3600
        machine.answer("POST /agent/tokens", 201, token("k2"))
        #expect(await domain.tools(session: session, label: "l")?.token == "secret-k2")
        #expect(machine.count("DELETE /agent/tokens/k1") == 0, "a run still going has it")
    }

    /// Only one that says so has the tools for the ticket that a session holds: with an older one Luna's own stay.
    @Test func theMachineSaysWhetherItHasTheTicketsOwnTools() async throws {
        let domain = rig()
        machine.answer("GET /capabilities", 200, #"{"version":"2.7.0","areas":[{"id":"agentMcp","enabled":true,"ownTicket":true}]}"#)
        try await live(domain)
        machine.answer("POST /agent/tokens", 201, token("k1"))
        #expect(await domain.tools(session: session, label: "l")?.ownTicket == true)
        machine.answer("GET /capabilities", 200, #"{"version":"2.6.0","areas":[{"id":"agentMcp","enabled":true}]}"#)
        try await domain.readAfterReady(nil)
        #expect(await domain.tools(session: session, label: "l")?.ownTicket == false)
    }

    @Test func aMachineThatRefusesOneLeavesTheSessionWithout() async throws {
        let domain = rig()
        try await live(domain)
        machine.refuse("POST /agent/tokens", 400, "invalid")
        #expect(await domain.tools(session: session, label: "l") == nil)
        domain.statusChanged(.down("The Harness isn't running."))
        machine.answer("POST /agent/tokens", 201, token("k1"))
        #expect(await domain.tools(session: session, label: "l") == nil && machine.count("POST /agent/tokens") == 1, "the run starts at once, with Luna's own tools")
    }

    @Test func aClosedSessionsTokensOpenNothingAnyMore() async throws {
        let domain = rig(), other = UUID()
        try await live(domain)
        for id in ["k1", "k2", "k3"] { machine.answer("DELETE /agent/tokens/\(id)", 204, "") }
        machine.answer("POST /agent/tokens", 201, token("k1", hours: 1))
        _ = await domain.tools(session: session, label: "l")
        machine.answer("POST /agent/tokens", 201, token("k2"))
        _ = await domain.tools(session: session, label: "l")
        domain.ended(session: session)
        await eventually("both it had") { machine.count("DELETE /agent/tokens/k1") == 1 && machine.count("DELETE /agent/tokens/k2") == 1 }
        // Closed while one was being made: it isn't left behind.
        machine.answer("POST /agent/tokens", 201, token("k3"))
        machine.hold("POST /agent/tokens")
        let asked = Task { await domain.tools(session: other, label: "l") }
        await eventually("it is asked") { machine.count("POST /agent/tokens") == 3 }
        domain.ended(session: other)
        machine.release("POST /agent/tokens")
        #expect(await asked.value == nil)
        await eventually("the late one too") { machine.count("DELETE /agent/tokens/k3") == 1 }
    }

    @Test func offRevokesThemAll() async throws {
        let domain = rig()
        try await live(domain)
        machine.answer("DELETE /agent/tokens/k1", 204, "")
        machine.answer("POST /agent/tokens", 201, token("k1"))
        _ = await domain.tools(session: session, label: "l")
        world.on = false
        domain.endAll()
        await eventually("revoked") { machine.count("DELETE /agent/tokens/k1") == 1 }
        #expect(await domain.tools(session: session, label: "l") == nil)
    }

    /// One a person revoked, or that a machine started anew never made, is not given to a run again.
    @Test func oneTheMachineDoesNotListIsMadeAgain() async throws {
        let domain = rig()
        try await live(domain)
        machine.answer("POST /agent/tokens", 201, token("k1"))
        _ = await domain.tools(session: session, label: "l")
        machine.answer("GET /agent/tokens", 200, #"{"tokens":[{"id":"k1","label":"l","session":"s","createdAt":"c","expiresAt":"e","lastUsedAt":null}]}"#)
        try await domain.readAfterReady(nil)
        #expect(await domain.tools(session: session, label: "l")?.token == "secret-k1")
        machine.answer("GET /agent/tokens", 200, #"{"tokens":[]}"#)
        try await domain.readAfterReady(nil)
        machine.answer("POST /agent/tokens", 201, token("k2"))
        #expect(await domain.tools(session: session, label: "l")?.token == "secret-k2")
        domain.forget()
        #expect(await domain.tools(session: session, label: "l") == nil, "not read yet")
        try await live(domain)
        machine.answer("POST /agent/tokens", 201, token("k3"))
        #expect(await domain.tools(session: session, label: "l")?.token == "secret-k3", "another machine's opens nothing here")
    }
}
#endif
