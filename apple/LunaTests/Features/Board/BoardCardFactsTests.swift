import Foundation
import LunaMachine
import Testing
@testable import Luna

/// The card's new facts: read from the machine's list, never from a second call.
struct BoardCardFactsTests {
    @Test func theCardsNewFactsComeFromTheList() {
        let facts = MachineBoardMap.facts(TicketJSON.ticket([
            "workedMs": 5_400_000, "diff": ["added": 212, "removed": 38], "tests": ["passed": 12, "total": 14],
            "retries": ["verify": 1, "e2e": 0, "ci": 1, "total": 2], "dependsOn": ["t-1", "t-2"], "splitPart": ["n": 2, "of": 3],
            "stages": ["implementer": "claude:sonnet", "verifier": "codex:gpt-5"], "classification": ["sizeBucket": "M"],
        ]))
        #expect(facts.workedMs == 5_400_000)
        #expect(facts.diff == .init(added: 212, removed: 38) && facts.tests == .init(passed: 12, total: 14))
        #expect(facts.retries == 2 && facts.dependsOn == ["t-1", "t-2"] && facts.part == .init(n: 2, of: 3))
        #expect(facts.engines == ["Claude Code", "Codex"] && facts.size == "M")
    }

    @Test func eachEngineIsNamedOnce() {
        let facts = MachineBoardMap.facts(TicketJSON.ticket(["stages": ["a": "claude:opus", "b": "claude:sonnet"]]))
        #expect(facts.engines == ["Claude Code"])
    }

    @Test func anEndedCardSaysWhenItWasCancelledOrSplit() {
        func word(_ reason: WireValue) -> String? { MachineBoardMap.facts(TicketJSON.ticket(["state": "archived", "column": "Done", "archiveReason": reason])).endedWord }
        #expect(word("cancelled") == "Cancelled" && word("split") == "Split")
        #expect(word("rejected") == nil && word(.null) == nil)
    }

    @Test func aTicketWithoutThemSaysNone() {
        let facts = MachineBoardMap.facts(TicketJSON.ticket())
        #expect(facts.workedMs == nil && facts.diff == nil && facts.tests == nil && facts.retries == nil)
        #expect(facts.dependsOn == nil && facts.part == nil && facts.engines == nil && facts.size == nil)
    }

    @Test func theBoardReadsTheOpenedStagesAndAViewsOptions() {
        var options = BoardViewOptions()
        options.cardSize = .detailed
        var source = MachineBoardMap.Source()
        source.settings = ["client": MachineBoardClient.planner(settings: BoardSettings(), view: BoardViewOptions(), collapsed: ["done"], opened: ["intake", "plan"])]
        source.local.opened = ["build"]
        #expect(MachineBoardMap.board(source).opened == [.intake, .plan], "the planner's, over this Mac's")
        source.settings = nil
        #expect(MachineBoardMap.board(source).opened == [.build], "this Mac's, before the planner was read")

        let id = TicketJSON.id.uuidString.lowercased()
        source.planner.heard(.entityUpdated(StreamEntity(kind: .view, id: id, seq: 3,
            value: ["id": .string(id), "seq": 3, "name": "Sized", "filter": [:], "options": (try? WireValue(encoding: options)) ?? .null])))
        #expect(MachineBoardMap.board(source).savedViews.first?.options == options)

        let other = "0f8c1d1e-0000-4000-8000-0000000000c2"
        source.planner.heard(.entityUpdated(StreamEntity(kind: .view, id: other, seq: 4, value: ["id": .string(other), "seq": 4, "name": "Plain", "filter": [:]])))
        let plain = MachineBoardMap.board(source).savedViews.first { $0.name == "Plain" }
        #expect(plain != nil && plain?.options == nil, "a view without options takes the board's")
    }

    @Test func aNewFactMakesTheCardAgain() {
        func ticket(_ changes: [String: WireValue] = [:]) -> MachineTicket { TicketJSON.ticket(changes) }
        var source = MachineBoardMap.Source(tickets: ["t": ticket(["workedMs": 1000])])
        let made = MachineBoardMap.Made()
        _ = MachineBoardMap.board(source, made: made)
        #expect(made.fresh == 1)
        _ = MachineBoardMap.board(source, made: made)
        #expect(made.fresh == 0)
        source.tickets["t"] = ticket(["workedMs": 2000])
        let board = MachineBoardMap.board(source, made: made)
        #expect(made.fresh == 1 && board.tasks[0].machine?.workedMs == 2000)
    }
}
