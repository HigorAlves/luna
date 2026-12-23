import Foundation
import LunaMachine

/// What the Insights panel shows: the board's flow, from fields the machine sends (`/metrics`, `/metrics/series`) and the
/// tickets that show. Pure; a part the machine does not send stays nil, and the panel leaves it out.
struct BoardInsights: Equatable, Sendable {
    struct StageCount: Equatable, Sendable { let stage: BoardStage; let count: Int }
    struct Day: Equatable, Sendable { let day: String; let closed: Int }

    /// Intake to Ship, from the shown open tickets.
    var onBoard: [StageCount] = []
    /// The last 14 days, oldest first.
    var closed: [Day] = []
    /// The last 7 of them.
    var closedThisWeek = 0
    var mergesPerWeek: Double? = nil
    var cycleMedianMs: Double? = nil, cycleP90Ms: Double? = nil
    var firstPassBuild: Double? = nil
    var firstPassVerify: Double? = nil
    var spentTodayUsd: Double? = nil, dailyUsd: Double? = nil
    var slotsBusy: Int? = nil, slotsMax: Int? = nil
    /// `queueDepth`.
    var waiting: Int? = nil

    /// The share of a stage's runs that should pass (`FloorScoreboard.passTarget` reads this).
    nonisolated static let passTarget = 0.7

    /// Evidence and Ship each have their own runs. Intake has none, so it has no first pass.
    nonisolated static let runStates: [BoardStage: [String]] = [
        .triage: ["triage"], .plan: ["test_design"], .build: ["implementing"],
        .verify: ["verifying", "e2e", "ci_watch"], .evidence: ["evidence"], .ship: ["shipping"],
    ]

    nonisolated static func make(open: [BoardTask], metrics: OpsMetrics?, series: OpsSeries?) -> BoardInsights {
        var out = BoardInsights()
        let counts = Dictionary(grouping: open.filter { !$0.isDone }, by: BoardLogic.stage(of:)).mapValues(\.count)
        out.onBoard = BoardStage.allCases.filter { $0 != .done }.map { StageCount(stage: $0, count: counts[$0] ?? 0) }
        // Days are "YYYY-MM-DD", so the text order is the date order.
        let days = (series?.days ?? []).sorted { $0.day < $1.day }.suffix(14).map { Day(day: $0.day, closed: $0.closed) }
        out.closed = days
        out.closedThisWeek = days.suffix(7).reduce(0) { $0 + $1.closed }
        guard let metrics else { return out }
        out.mergesPerWeek = metrics.mergesPerWeek
        out.cycleMedianMs = metrics.cycle.median
        out.cycleP90Ms = metrics.cycle.p90
        out.firstPassBuild = metrics.firstPass["implementing"]
        out.firstPassVerify = metrics.firstPass["verifying"]
        out.spentTodayUsd = metrics.spentTodayUsd
        out.dailyUsd = metrics.dailyUsd
        out.slotsBusy = metrics.slotsActive
        out.slotsMax = metrics.slotsMax
        out.waiting = metrics.queueDepth
        return out
    }

    /// passed ÷ (passed + failed + aborted) over the stage's run states in `scoreboard.passRate`; nil when none ran.
    nonisolated static func firstPass(_ stage: BoardStage, scoreboard: OpsScoreboard?) -> Double? {
        guard let states = runStates[stage], let rows = scoreboard?.passRate else { return nil }
        let mine = rows.filter { states.contains($0.stage) }
        let passed = mine.reduce(0) { $0 + $1.passed }
        let total = mine.reduce(0) { $0 + $1.passed + $1.failed + $1.aborted }
        return total > 0 ? Double(passed) / Double(total) : nil
    }
}
