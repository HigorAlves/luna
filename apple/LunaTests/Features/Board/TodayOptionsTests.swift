import Foundation
import Testing
@testable import Luna

/// Today's Display (Luna's own, kept in the planner's client) and "Not today" as its own stamp.
struct TodayOptionsTests {
    private func decode(_ json: String) throws -> TodayViewOptions {
        try JSONDecoder().decode(TodayViewOptions.self, from: Data(json.utf8))
    }

    @Test func theDefaultsAreTheStudys() {
        let o = TodayViewOptions()
        #expect(o.notPlanned == .show && o.hours == .day && o.freeTime && o.weekends == .dim && o.doneToday)
    }

    @Test func aValueANewerLunaWroteTakesTheDefault() throws {
        let o = try decode(#"{"hours":"week","weekends":"nope"}"#)
        #expect(o.hours == .day && o.weekends == .dim)
        let kept = try decode(#"{"hours":"all","notPlanned":"fold","freeTime":false,"doneToday":false,"weekends":"hide"}"#)
        #expect(kept.hours == .all && kept.notPlanned == .fold && !kept.freeTime && !kept.doneToday && kept.weekends == .hide)
        #expect(try decode("{}") == TodayViewOptions())
    }

    @Test func aBoardWithoutTodayViewStillOpens() throws {
        let board = try JSONDecoder().decode(Board.self, from: Data("{}".utf8))
        #expect(board.todayView == TodayViewOptions())
        var changed = Board()
        changed.todayView.hours = .fit
        let round = try JSONDecoder().decode(Board.self, from: JSONEncoder().encode(changed))
        #expect(round.todayView.hours == .fit)
    }

    @Test func settingsWithoutTheSkipsStillRead() throws {
        let s = try JSONDecoder().decode(BoardSettings.self, from: Data("{}".utf8))
        #expect(s.planSkippedOn == nil && s.shutDownSkippedOn == nil)
    }

    @MainActor
    @Test func notTodayIsNotPlanned() {
        let store = BoardStore(folders: ProjectFolders(defaults: nil))
        store.putOff(.planning, on: "2026-12-23")
        #expect(store.board.settings.planSkippedOn == "2026-12-23" && store.board.settings.plannedOn == nil)
        #expect(store.board.settings.planningPutAway(on: "2026-12-23") && !store.board.settings.planningPutAway(on: "2026-12-24"))
        #expect(!store.board.settings.shutdownPutAway(on: "2026-12-23"))
        store.putOff(.shutdown, on: "2026-12-23")
        #expect(store.board.settings.shutDownSkippedOn == "2026-12-23" && store.board.settings.shutDownOn == nil)
        #expect(store.board.settings.shutdownPutAway(on: "2026-12-23"))
    }

    @MainActor
    @Test func todaysDisplayIsSavedAtOnce() {
        let store = BoardStore(folders: ProjectFolders(defaults: nil))
        var o = TodayViewOptions()
        o.weekends = .hide
        store.setTodayView(o)
        #expect(store.board.todayView.weekends == .hide)
    }
}
