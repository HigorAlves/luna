import Foundation
import LunaMachine
import Testing
@testable import Luna
import LunaCore
import LunaDesign
@testable import BuddyEngine

/// Consent is the person's click: a set of changes shows as a card, and only the click on it applies the ticked rows, once.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ChangeDeskTests {
    @MainActor
    final class World {
        var on = true
        var now = Date(timeIntervalSince1970: 1_798_300_000)
        var turn = 1
        var session: AgentSession
        var isClosed = false
        var told: [(UUID, String)] = []
        var said: [String] = []
        var handedOver: [(UUID, UUID)] = []
        init() { session = AgentSession(id: UUID(), kind: .claudeCode, cwd: URL(fileURLWithPath: "/w/checkout"), title: "Checkout"); session.status = .working }
        /// The session's own call, waiting.
        func calls(_ title: String = "Split the checkout story", finished: Bool = false) {
            var record = ToolRecord.changesProposal(id: UUID().uuidString, title: title)
            record.finished = finished
            session.messages.append(AgentMessage(role: .tool, text: "", tool: record))
        }
    }

    private let source = FakeChanges(), world = World()
    private var session: UUID { world.session.id }
    private func rig(_ sets: String...) -> ChangeDesk {
        let world = world
        let desk = ChangeDesk(isOn: { world.on }, session: { $0 == world.session.id && !world.isClosed ? world.session : nil }, turn: { _ in world.turn },
                              tell: { world.told.append(($0, $1)) }, say: { world.said.append($0) }, handedOver: { world.handedOver.append(($0, $1)) }, now: { world.now })
        source.sets = sets.map(ChangeJSON.read)
        desk.take(source)
        return desk
    }
    /// Drawn, and read for a second.
    private func read(_ desk: ChangeDesk, _ id: String = "c1") { desk.shown(id); world.now += 1 }

    // MARK: What shows

    @Test func aCardIsItsSessionsAndATerminalsIsTheInboxs() {
        let desk = rig(ChangeJSON.set("c1", session: session), ChangeJSON.set("c2"), ChangeJSON.set("c3", session: UUID()), ChangeJSON.set("c4", session: session, state: "applied"))
        #expect(desk.cards(of: session).map(\.id) == ["c1", "c4"], "what was applied stays until it is put away")
        #expect(desk.waiting.map(\.id) == ["c1"], "not one of a session on another Mac, nor what is over")
        #expect(desk.set(inbox: "changes:c2")?.id == "c2" && desk.set(inbox: "changes:c1") == nil && desk.set(inbox: "task:c2") == nil)
        world.on = false
        #expect(desk.cards(of: session).isEmpty && desk.waiting.isEmpty && desk.set(inbox: "changes:c2") == nil)
    }

    // MARK: The click

    @Test func aClickAppliesWhatIsTickedWithTheHashThatWasShown() async {
        let desk = rig(ChangeJSON.set(session: session))
        source.answer = { [session] _ in ChangeJSON.read(ChangeJSON.set(session: session, state: "applied", rows: [ChangeJSON.comment(state: "applied"), ChangeJSON.move(state: "skipped")])) }
        world.calls()
        let card = desk.cards(of: session)[0]
        read(desk)
        await desk.apply("c1", shown: card, rows: ["r1", "gone"])
        #expect(source.applied.map(\.id) == ["c1"] && source.applied[0].hash == "h1" && source.applied[0].rows == ["r1"])
        #expect(world.told.isEmpty && desk.refusals.isEmpty, "its own call hears it")
        await desk.apply("c1", shown: card, rows: ["r1", "r2"])
        #expect(source.applied.count == 1, "it is over")
    }

    /// The machine ends the binding: this Mac's run of it ends too, once it went through and not before.
    @Test func aTicketHandedOverEndsItsRunHere() async {
        let ticket = UUID(), desk = rig(ChangeJSON.set(session: session, rows: [ChangeJSON.handOff(ticket: ticket), ChangeJSON.pullComment()]))
        source.answer = { [session] _ in ChangeJSON.read(ChangeJSON.set(session: session, state: "partial", rows: [ChangeJSON.handOff(ticket: ticket, state: "failed"), ChangeJSON.pullComment(state: "applied")])) }
        read(desk)
        await desk.apply("c1", shown: desk.cards(of: session)[0], rows: ["h", "q"])
        #expect(world.handedOver.isEmpty)
        source.answer = { [session] _ in ChangeJSON.read(ChangeJSON.set(session: session, state: "applied", rows: [ChangeJSON.handOff(ticket: ticket, state: "applied"), ChangeJSON.pullComment(state: "applied")])) }
        await desk.apply("c1", shown: desk.cards(of: session)[0], rows: ["h"])
        #expect(world.handedOver.map(\.0) == [ticket] && world.handedOver.map(\.1) == [session])
    }

    /// Under a pointer that was clicking something else, or a second click on what came in its place.
    @Test func aCardTakesNoClickInItsFirstSecondNorAfterItMoved() async {
        let desk = rig(ChangeJSON.set(session: session))
        let card = desk.cards(of: session)[0]
        await desk.apply("c1", shown: card, rows: ["r1"])
        #expect(source.applied.isEmpty && desk.refusals["c1"] == ChangeDesk.unread, "never drawn")
        desk.shown("c1")
        world.now += 0.9
        #expect(!desk.isReady("c1"))
        await desk.apply("c1", shown: card, rows: ["r1"])
        #expect(source.applied.isEmpty)
        world.now += 0.1
        #expect(desk.isReady("c1"))
        desk.shown("c1")
        #expect(!desk.isReady("c1"), "drawn again, it is new under the pointer")
        world.now += 1
        source.sets = [ChangeJSON.read(ChangeJSON.set(session: session, hash: "h2"))]
        await desk.apply("c1", shown: card, rows: ["r1"])
        #expect(source.applied.isEmpty && desk.refusals["c1"] == ChangeDesk.moved)
    }

    @Test func twoClicksApplyOnce() async {
        let desk = rig(ChangeJSON.set(session: session)), gate = ManualSleeper()
        source.answer = { [session] _ in await gate.sleep(.seconds(1)); return ChangeJSON.read(ChangeJSON.set(session: session, state: "applied")) }
        let card = desk.cards(of: session)[0]
        read(desk)
        let first = Task { await desk.apply("c1", shown: card, rows: ["r1", "r2"]) }
        await gate.untilWaiting(1)
        #expect(desk.isApplying(card))
        await desk.apply("c1", shown: card, rows: ["r1", "r2"])
        await desk.dismiss("c1")
        #expect(source.applied.count == 1 && source.dismissed.isEmpty, "what is on its way can't be called back")
        gate.fire()
        await first.value
        #expect(!desk.isApplying(desk.cards(of: session)[0]))
    }

    @Test func theMachineAwayIsSaidAndNothingIsSent() async {
        let desk = rig(ChangeJSON.set(session: session))
        source.refusal = "The Harness isn't running."
        read(desk)
        await desk.apply("c1", shown: desk.cards(of: session)[0], rows: ["r1"])
        await desk.dismiss("c1")
        #expect(source.applied.isEmpty && source.dismissed.isEmpty && desk.refusals["c1"] == "The Harness isn't running." && world.told.isEmpty)
    }

    // MARK: What the session hears

    @Test func aSessionWhoseCallEndedIsToldByAMessage() async {
        let desk = rig(ChangeJSON.set(session: session))
        source.answer = { [session] _ in ChangeJSON.read(ChangeJSON.set(session: session, state: "partial", rows: [ChangeJSON.comment(state: "applied"), ChangeJSON.move(state: "failed", message: "no")])) }
        world.calls(finished: true)
        read(desk)
        await desk.apply("c1", shown: desk.cards(of: session)[0], rows: ["r1", "r2"])
        #expect(world.told.map(\.0) == [session] && world.told[0].1.contains("the user applied 1 of 2 changes"))
        // Retry goes under the same hash, with what is left.
        source.answer = { [session] _ in ChangeJSON.read(ChangeJSON.set(session: session, state: "applied")) }
        await desk.apply("c1", shown: desk.cards(of: session)[0], rows: ["r1", "r2"])
        #expect(source.applied.last?.rows == ["r2"] && world.told.count == 2)
    }

    /// A turn that was stopped has no call to hear it: neither before the click nor while it goes.
    @Test func aStoppedTurnIsToldToo() async {
        let desk = rig(ChangeJSON.set("c1", session: session), ChangeJSON.set("c2", session: session))
        world.calls()
        world.session.status = .idle
        read(desk)
        await desk.dismiss("c1")
        #expect(source.dismissed == ["c1"] && world.told.count == 1 && world.told[0].1.contains("put it away"))
        world.session.status = .working
        source.answer = { [world] _ in world.turn += 1; return ChangeJSON.read(ChangeJSON.set("c2", session: world.session.id, state: "applied")) }
        read(desk, "c2")
        await desk.apply("c2", shown: desk.cards(of: session)[0], rows: ["r1"])
        #expect(world.told.count == 2)
    }

    @Test func aTicketThatChangedSendsNothingAndTheSessionHears() async {
        let desk = rig(ChangeJSON.set(session: session))
        let stale = ChangeJSON.set(session: session, rows: [ChangeJSON.comment(message: "it changed"), ChangeJSON.move()])
        source.answer = { [source] _ in
            source.sets = [ChangeJSON.read(stale)]
            throw MachineError.api(status: 409, code: "changes_stale", message: "row r1: it changed", current: nil)
        }
        read(desk)
        await desk.apply("c1", shown: desk.cards(of: session)[0], rows: ["r1"])
        #expect(world.told.count == 1 && world.told[0].1.contains("nothing was applied"))
        #expect(desk.refusals["c1"] == nil, "the row says it")
        source.answer = { _ in throw MachineError.api(status: 409, code: "changes_busy", message: "Another set is being applied.", current: nil) }
        await desk.apply("c1", shown: desk.cards(of: session)[0], rows: ["r1"])
        #expect(world.told.count == 1 && desk.refusals["c1"] == "Another set is being applied.", "that is the person's to see")
    }

    /// Its line leaves the Inbox as it is applied, so what it came to is said.
    @Test func aTerminalsIsSaidToThePerson() async {
        let desk = rig(ChangeJSON.set("c2"))
        source.answer = { _ in ChangeJSON.read(ChangeJSON.set("c2", state: "applied", rows: [ChangeJSON.comment(state: "applied"), ChangeJSON.move(state: "applied")])) }
        read(desk, "c2")
        await desk.apply("c2", shown: source.sets[0], rows: ["r1", "r2"])
        #expect(world.told.isEmpty && world.said == ["“Split the checkout story”: all 2 changes are done."])
    }

    @Test func aSessionThatClosedMeanwhileIsSaidToThePersonAndTheRestIsDropped() async {
        let desk = rig(ChangeJSON.set(session: session))
        world.calls()
        source.answer = { [world] _ in
            world.isClosed = true
            return ChangeJSON.read(ChangeJSON.set(session: world.session.id, state: "partial", rows: [ChangeJSON.comment(state: "applied"), ChangeJSON.move(state: "failed", message: "no")]))
        }
        read(desk)
        await desk.apply("c1", shown: desk.cards(of: session)[0], rows: ["r1", "r2"])
        #expect(world.told.isEmpty && world.said == ["“Split the checkout story”: 1 of 2 changes is done. 1 did not go through."])
        await soon { source.dismissed == ["c1"] }
    }

    // MARK: Leave it, close it, turn it off

    @Test func leavingTheRestPutsTheCardAway() async {
        let desk = rig(ChangeJSON.set(session: session, state: "partial", rows: [ChangeJSON.comment(state: "applied"), ChangeJSON.move(state: "failed")]))
        await desk.dismiss("c1")
        #expect(source.dismissed == ["c1"] && desk.cards(of: session).isEmpty)
    }

    @Test func aClosedSessionsCardsAndTokensGo() async {
        let desk = rig(ChangeJSON.set("c1", session: session), ChangeJSON.set("c2"), ChangeJSON.set("c3", session: session, state: "applied"), ChangeJSON.set("c4", session: session, state: "applying"))
        desk.closed(session: session)
        await soon { source.dismissed == ["c1"] }
        #expect(source.ends == [session] && source.sets.map(\.id) == ["c2", "c4"] && world.told.isEmpty, "one on its way goes to its end")
    }

    @Test func offClosesThemAllAndTheSessionsHaveNoTools() async {
        let desk = rig(ChangeJSON.set("c1", session: session), ChangeJSON.set("c2"), ChangeJSON.set("c3", session: UUID()))
        #expect(await desk.tools(for: session)?.token == "t")
        world.on = false
        desk.closeAll()
        await soon { source.endedAll == 1 }
        #expect(source.dismissed == ["c1"], "not a terminal's, nor another Mac's")
        #expect(await desk.tools(for: session) == nil && source.asked.count == 1)
    }

    // MARK: The tools

    @Test func aRunAsksForItsOwnSessionAndASideQuestionHasNone() async {
        let desk = rig()
        #expect(await desk.tools(for: session) == HarnessTools(url: "u", token: "t"))
        #expect(source.asked.first?.0 == session && source.asked.first?.1 == "Claude Code in Checkout")
        #expect(await desk.tools(for: UUID()) == nil)
        world.session.sideOf = UUID()
        #expect(await desk.tools(for: session) == nil && source.asked.count == 1)
        desk.take(nil)
        world.session.sideOf = nil
        #expect(await desk.tools(for: session) == nil, "no machine, no tools of it")
    }
}
