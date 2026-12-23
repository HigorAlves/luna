import Foundation
import LunaMachine
import Testing
@testable import Luna

/// A ritual's day: read from the machine's route, or worked out on the Mac when an older machine has none.
@MainActor
struct BoardDayReaderTests {
    private static let day = #"""
    {"day":"2026-12-01","timeZone":"UTC","from":"2026-12-01T00:00:00.000Z","to":"2026-12-02T00:00:00.000Z","plannedAt":null,"shutDownAt":null,
     "tickets":[],"totals":{"closed":1,"archived":0,"focusSeconds":600,"agentMs":0,"agentUsd":0}}
    """#

    @Test func aDayIsKept() async throws {
        let rig = MachineBoardRig()
        try await rig.live()
        rig.machine.answer("GET /planner/days/2026-12-01", 200, Self.day)
        let reader = BoardDayReader()
        await reader.read(rig.domain, day: "2026-12-01")
        #expect(reader.days["2026-12-01"]?.totals.closed == 1 && !reader.unsupported && reader.spentLast24h == nil)
        #expect(rig.machine.count("GET /metrics") == 0)
    }

    @Test func aMissingRouteIsSaidAndTheSpendIsRead() async throws {
        let rig = MachineBoardRig()
        try await rig.live()
        rig.machine.answer("GET /planner/days/2026-12-01", 404, #"{"error":"not_found","message":"no route"}"#)
        rig.machine.answer("GET /metrics", 200, #"{"since":"1d","budget":{"dailyUsd":40,"spentTodayUsd":12.4}}"#)
        let reader = BoardDayReader()
        await reader.read(rig.domain, day: "2026-12-01")
        #expect(reader.unsupported && reader.days.isEmpty && reader.spentLast24h == 12.4)
    }

    @Test func noSourceReadsNothing() async {
        let reader = BoardDayReader()
        await reader.read(nil, day: "2026-12-01")
        #expect(reader.days.isEmpty && !reader.unsupported)
    }
}
