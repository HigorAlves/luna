import Testing
import Foundation
import LunaMachine
@testable import Luna

/// Insights: the board's flow from the machine's numbers. Every figure comes from a field the machine sends.
struct BoardInsightsTests {
    private func task(_ n: Int, _ stage: BoardStage, done: Bool = false) -> BoardTask {
        var t = BoardTask(number: n, title: "Task \(n)", columnId: stage.rawValue, order: Double(n))
        if done { t.completedAt = Date() }
        return t
    }

    private func metrics(_ extra: String = "") throws -> OpsMetrics {
        let json = #"""
        {"since":"7d","cycleTimeMs":{"task":{"median":3600000,"p90":7200000}},
         "firstPassRate":{"implementing":0.5,"verifying":0.8},
         "flow":{"mergesPerWeek":{"value":2.4}},
         "budget":{"dailyUsd":40,"spentTodayUsd":12.4},
         "queue":{"depth":3,"slots":{"max":3,"active":2},"utilisation":0.5}\#(extra)}
        """#
        return try JSONDecoder().decode(OpsMetrics.self, from: Data(json.utf8))
    }

    private func series(_ count: Int) -> OpsSeries {
        let days = (1...count).map { i in
            try! JSONDecoder().decode(OpsSeries.Day.self, from: Data(#"{"day":"2026-12-\#(String(format: "%02d", i))","closed":\#(i)}"#.utf8))
        }
        return OpsSeries(days: days)
    }

    private func scoreboard(_ rows: String) throws -> OpsScoreboard {
        let json = #"{"timeToPr":{"open":0,"bySize":[]},"passRate":[\#(rows)],"failures":[],"helpers":[]}"#
        return try JSONDecoder().decode(OpsScoreboard.self, from: Data(json.utf8))
    }

    private func row(_ stage: String, passed: Int, failed: Int, aborted: Int) -> String {
        #"{"stage":"\#(stage)","runs":\#(passed + failed + aborted),"passed":\#(passed),"failed":\#(failed),"aborted":\#(aborted),"passRate":null}"#
    }

    // MARK: - make

    @Test func theBoardNowIsCountedPerStageAndDoneIsLeftOut() {
        let open = [task(1, .intake), task(2, .build), task(3, .build), task(4, .ship), task(5, .done, done: true)]
        let insights = BoardInsights.make(open: open, metrics: nil, series: nil)
        #expect(insights.onBoard.map(\.stage) == [.intake, .triage, .plan, .build, .verify, .evidence, .ship])
        #expect(insights.onBoard.map(\.count) == [1, 0, 0, 2, 0, 0, 1])
    }

    @Test func noMetricsLeavesTheBoardsPartOnly() {
        let insights = BoardInsights.make(open: [task(1, .plan)], metrics: nil, series: nil)
        #expect(insights.closed.isEmpty && insights.closedThisWeek == 0)
        #expect(insights.mergesPerWeek == nil && insights.cycleMedianMs == nil && insights.cycleP90Ms == nil)
        #expect(insights.firstPassBuild == nil && insights.firstPassVerify == nil)
        #expect(insights.spentTodayUsd == nil && insights.dailyUsd == nil)
        #expect(insights.slotsBusy == nil && insights.slotsMax == nil && insights.waiting == nil)
        #expect(insights.onBoard.first { $0.stage == .plan }?.count == 1)
    }

    @Test func theLastFourteenDaysComeOldestFirstAndTheWeekIsTheLastSeven() {
        let insights = BoardInsights.make(open: [], metrics: nil, series: series(20))
        #expect(insights.closed.count == 14)
        #expect(insights.closed.first?.day == "2026-12-07" && insights.closed.last?.day == "2026-12-20")
        #expect(insights.closedThisWeek == (14...20).reduce(0, +))
    }

    @Test func fewerThanFourteenDaysAreAllKept() {
        let insights = BoardInsights.make(open: [], metrics: nil, series: series(3))
        #expect(insights.closed.map(\.closed) == [1, 2, 3])
        #expect(insights.closedThisWeek == 6)
    }

    @Test func theMetricsFillTheRest() throws {
        let insights = BoardInsights.make(open: [], metrics: try metrics(), series: nil)
        #expect(insights.mergesPerWeek == 2.4)
        #expect(insights.cycleMedianMs == 3_600_000 && insights.cycleP90Ms == 7_200_000)
        #expect(insights.firstPassBuild == 0.5 && insights.firstPassVerify == 0.8)
        #expect(insights.spentTodayUsd == 12.4 && insights.dailyUsd == 40)
        #expect(insights.slotsBusy == 2 && insights.slotsMax == 3)
        #expect(insights.waiting == 3)
    }

    @Test func aMachineWithoutFlowSaysNone() throws {
        let bare = try JSONDecoder().decode(OpsMetrics.self, from: Data(#"{"since":"7d"}"#.utf8))
        let insights = BoardInsights.make(open: [], metrics: bare, series: nil)
        #expect(insights.mergesPerWeek == nil && insights.spentTodayUsd == nil && insights.dailyUsd == nil)
        #expect(insights.slotsMax == nil && insights.slotsBusy == nil)
        #expect(insights.cycleMedianMs == nil && insights.firstPassBuild == nil)
    }

    // MARK: - firstPass

    @Test func verifySumsItsThreeRunStates() throws {
        let board = try scoreboard([row("verifying", passed: 2, failed: 1, aborted: 1), row("e2e", passed: 3, failed: 0, aborted: 0),
                                    row("ci_watch", passed: 1, failed: 1, aborted: 0), row("implementing", passed: 9, failed: 1, aborted: 0)].joined(separator: ","))
        // verifying 2 of 4, e2e 3 of 3, ci_watch 1 of 2: 6 of 9.
        #expect(BoardInsights.firstPass(.verify, scoreboard: board) == 6.0 / 9.0)
        #expect(BoardInsights.firstPass(.build, scoreboard: board) == 0.9)
    }

    @Test func aStageWithNoRunsHasNone() throws {
        let board = try scoreboard(row("implementing", passed: 1, failed: 0, aborted: 0))
        #expect(BoardInsights.firstPass(.evidence, scoreboard: board) == nil)
        #expect(BoardInsights.firstPass(.verify, scoreboard: board) == nil)
        #expect(BoardInsights.firstPass(.intake, scoreboard: board) == nil, "a stage that has no run states")
        #expect(BoardInsights.firstPass(.build, scoreboard: nil) == nil)
    }

    @Test func evidenceAndShipReadTheirOwnRuns() throws {
        let board = try scoreboard([row("evidence", passed: 1, failed: 1, aborted: 0), row("shipping", passed: 3, failed: 1, aborted: 0)].joined(separator: ","))
        #expect(BoardInsights.firstPass(.evidence, scoreboard: board) == 0.5)
        #expect(BoardInsights.firstPass(.ship, scoreboard: board) == 0.75)
    }

    // MARK: - project

    @Test func aProjectKeepsItsRepository() throws {
        let json = #"{"id":"6E4E5E3A-1C5A-4B7B-9C0F-0A1B2C3D4E5F","seq":1,"name":"App","prefix":"APP","repo":"github.com/acme/app","active":true,"archived":false}"#
        let planner = try JSONDecoder().decode(PlannerProject.self, from: Data(json.utf8))
        #expect(MachineBoardMap.project(planner)?.repo == "github.com/acme/app")
    }

    @Test func aProjectWithoutARepositoryDecodesFromOldJSON() throws {
        let project = BoardProject(name: "Old")
        let encoded = try JSONEncoder().encode(project)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object["repo"] = nil
        let old = try JSONSerialization.data(withJSONObject: object)
        #expect(try JSONDecoder().decode(BoardProject.self, from: old).repo == nil)
    }
}
