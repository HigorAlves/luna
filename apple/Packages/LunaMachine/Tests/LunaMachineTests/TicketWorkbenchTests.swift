import Foundation
import Testing
@testable import LunaMachine

/// The ticket page's workbench, built from invented tickets, details and timelines.
struct TicketWorkbenchTests {
    typealias Bench = TicketWorkbench

    private func ticket(_ state: String, _ more: [String: WireValue] = [:]) -> MachineTicket { TicketFixture.ticket(["state": .string(state)].merging(more) { $1 }) }
    private func detail(_ state: String, _ more: [String: WireValue] = [:], _ parts: [String: WireValue] = [:]) -> TicketDetail { TicketSectionTests.detail(["state": .string(state)].merging(more) { $1 }, parts) }

    private func timeline(_ stages: [(String, Int, Int, Bool)], totals: [String: Int] = ["agentsMs": 0, "onYouMs": 0, "waitingForStartMs": 0, "notTriagedMs": 0, "wallMs": 0]) throws -> TaskTimeline {
        let rows: [[String: Any]] = stages.enumerated().map { i, s in
            var row: [String: Any] = ["stage": s.0, "start": "2026-10-01T0\(i):00:00Z", "durationMs": s.1, "waitingOnYouMs": s.2, "current": s.3, "entries": [],
                                      "by": ["kind": "agent", "name": "Claude Code"]]
            if s.0 == "Verify" { row["limitMs"] = 600_000 }
            return row
        }
        let json: [String: Any] = ["since": "2026-10-01T00:00:00Z", "stages": rows, "movesBack": 0, "totals": totals]
        return try JSONDecoder().decode(TaskTimeline.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func tabs(_ ticket: MachineTicket, _ detail: TicketDetail? = nil, files: Int? = nil) -> [Bench.Tab] { Bench(ticket, detail, diffFiles: files).tabs.map(\.tab) }

    // MARK: Tabs

    @Test func overviewIsAlwaysThereAndTheRestNeedData() {
        #expect(tabs(ticket("implementing")) == [.overview])
        let full = detail("implementing", ["branch": "luna/x"], [
            "plan": ["steps": [], "state": "waiting"], "stageRuns": [["id": "r1", "stage": "Build"]], "artifacts": [["id": "a", "kind": "screenshot", "label": "x"]],
            "tests": ["cases": [["title": "t", "verdict": "pass"]]], "pr": ["repo": "a/b", "number": 7, "url": "u"],
        ])
        #expect(tabs(full.task, full, files: 3) == [.overview, .plan, .changes, .tests, .evidence, .pr, .runs])
    }

    @Test func eachTabAppearsOnItsOwnData() {
        #expect(tabs(ticket("awaiting_approval")) == [.overview, .plan])
        #expect(tabs(ticket("implementing", ["branch": "luna/x"])) == [.overview, .changes])
        #expect(tabs(ticket("implementing"), files: 2) == [.overview, .changes])
        let session = ticket("in_session", ["execution": "session", "session": ["sessionId": "s", "agent": "codex", "pr": ["repo": "a/b", "number": 4]]])
        #expect(tabs(session) == [.overview, .pr])
        #expect(tabs(ticket("implementing"), detail("implementing", [:], ["ship": ["pr": ["number": 4, "url": "u"], "ready": false]])).contains(.pr))
        #expect(tabs(ticket("implementing"), detail("implementing", [:], ["stageRuns": [["id": "r", "stage": "Build"]]])) == [.overview, .runs])
    }

    @Test func aDetailOfAnotherTicketAddsNothing() {
        let other = TicketSectionTests.detail(["id": "other"], ["stageRuns": [["id": "r", "stage": "Build"]]])
        #expect(tabs(ticket("implementing"), other) == [.overview])
    }

    @Test func countsComeFromTheData() {
        let d = detail("implementing", [:], [
            "stageRuns": [["id": "r1", "stage": "Build"], ["id": "r2", "stage": "Verify"]],
            "artifacts": [["id": "a", "kind": "screenshot", "label": "x"], ["id": "b", "kind": "video", "label": "y"], ["id": "c", "kind": "log", "label": "z"]],
            "tests": ["cases": [["title": "t1", "verdict": "pass"], ["title": "t2", "verdict": "fail"]]],
        ])
        let items = Bench(d.task, d, diffFiles: 4).tabs
        #expect(items.map(\.count) == [nil, 4, 2, 3, 2])
    }

    @Test func specialViewsLiveInsideATab() {
        let asking = Bench(ticket("awaiting_answers", ["waitingOnYou": true]), nil)
        #expect(asking.special == .question && asking.specialTab == .overview && asking.tabs.map(\.tab) == [.overview])
        let design = Bench(ticket("awaiting_design", ["waitingOnYou": true]), nil)
        #expect(design.special == .design && design.tabs.map(\.tab) == [.overview, .evidence] && design.specialTab == .evidence)
        let stopped = Bench(ticket("escalated"), nil)
        #expect(stopped.special == .stopped && stopped.tabs.map(\.tab) == [.overview, .runs] && stopped.specialTab == .runs)
        let shipped = detail("awaiting_ship", ["waitingOnYou": true], ["pr": ["repo": "a/b", "number": 7, "url": "u"]])
        let result = Bench(shipped.task, shipped)
        #expect(result.special == .result && result.tabs.map(\.tab) == [.overview, .pr] && result.specialTab == .pr)
        let bare = Bench(ticket("closed"), nil)
        #expect(bare.special == .result && bare.tabs.map(\.tab) == [.overview] && bare.specialTab == .overview, "no pull request: the result stays in Overview")
        #expect(Bench(ticket("implementing"), nil).special == nil)
    }

    // MARK: Opening

    @Test func theTabItOpensOn() {
        func open(_ t: MachineTicket, _ d: TicketDetail? = nil) -> Bench.Tab { Bench.opening(t, d) }
        let plan = detail("awaiting_approval")
        #expect(open(plan.task, plan) == .plan && open(ticket("awaiting_approval")) == .plan)
        #expect(open(ticket("implementing", ["running": true])) == .overview)
        #expect(open(ticket("escalated")) == .runs)
        #expect(open(ticket("awaiting_answers", ["waitingOnYou": true])) == .overview)
        for state in ["awaiting_ship", "pr_watch", "ci_watch"] {
            let shipping = detail(state, [:], ["pr": ["repo": "a/b", "number": 7, "url": "u"]])
            #expect(open(shipping.task, shipping) == .pr)
        }
        #expect(open(ticket("pr_watch")) == .overview, "no pull request yet: it falls back")
        #expect(open(ticket("closed")) == .overview && open(ticket("done")) == .overview)
        #expect(open(ticket("in_session", ["execution": "session"])) == .overview)
        #expect(open(ticket("awaiting_test_check")) == .overview, "no test data yet: it falls back")
        let tests = detail("awaiting_test_check", [:], ["tests": ["cases": [["title": "t"]]]])
        #expect(open(tests.task, tests) == .tests)
        #expect(open(ticket("awaiting_design")) == .evidence)
    }

    // MARK: Overview

    @Test func timeTileKeepsTheTotalsAndTheShareOnYou() throws {
        let line = try timeline([("Build", 1000, 0, true)], totals: ["agentsMs": 6000, "onYouMs": 2000, "waitingForStartMs": 1000, "notTriagedMs": 1000, "wallMs": 10_000])
        let time = try #require(Bench(ticket("implementing"), nil, timeline: line).overview.time)
        #expect((time.agentsMs, time.onYouMs, time.waitingForStartMs, time.wallMs) == (6000, 2000, 1000, 10_000) && time.onYouShare == 0.2)
        #expect(Bench(ticket("implementing"), nil).overview.time == nil)
        let still = try timeline([], totals: ["agentsMs": 0, "onYouMs": 0, "waitingForStartMs": 0, "notTriagedMs": 0, "wallMs": 0])
        #expect(try #require(Bench(ticket("draft"), nil, timeline: still).overview.time).onYouShare == nil)
    }

    @Test func spendIsCumulativeInStartOrder() throws {
        let runs: WireValue = [
            ["id": "r2", "stage": "Verify", "costUsd": 0.5, "startedAt": "2026-10-01T11:00:00Z"],
            ["id": "r1", "stage": "Build", "costUsd": 1.0, "startedAt": "2026-10-01T10:00:00Z"],
            ["id": "r0", "stage": "Plan", "startedAt": "2026-10-01T09:00:00Z"],
            ["id": "r3", "stage": "Build", "costUsd": 0.25, "startedAt": "2026-10-01T12:00:00Z"],
        ]
        let d = detail("implementing", ["budget": ["ceilingUsd": 3.5]], ["stageRuns": runs])
        let spend = try #require(Bench(d.task, d).overview.spend)
        #expect(spend.cumulative == [1.0, 1.5, 1.75] && spend.totalUsd == 1.75 && spend.ceilingUsd == 3.5 && spend.share == 0.5)
        let free = detail("implementing", [:], ["stageRuns": [["id": "r", "stage": "Build", "costUsd": 2.0]]])
        let noCeiling = try #require(Bench(free.task, free).overview.spend)
        #expect(noCeiling.ceilingUsd == nil && noCeiling.share == nil)
        let none = detail("implementing", [:], ["stageRuns": [["id": "r", "stage": "Build"]]])
        #expect(Bench(none.task, none).overview.spend == nil)
    }

    @Test func qualityTileReadsTheTestTotalsCoverageAndMutation() throws {
        let d = detail("verifying", [:], ["tests": ["cases": [["title": "a", "verdict": "pass"], ["title": "b", "verdict": "fail"], ["title": "c"]],
                                                    "totals": ["passed": 1, "failed": 1, "pending": 1], "coverage": ["added": 40, "covered": 30, "files": []],
                                                    "mutation": ["score": 71.5, "min": 60]]])
        let quality = try #require(Bench(d.task, d).overview.quality)
        #expect((quality.passed, quality.failed, quality.pending) == (1, 1, 1) && quality.coveragePercent == 75 && quality.mutationScore == 71.5 && quality.mutationMin == 60)
        let bare = detail("verifying", [:], ["tests": ["cases": [["title": "a", "verdict": "pass"]]]])
        let q = try #require(Bench(bare.task, bare).overview.quality)
        #expect(q.passed == 1 && q.coveragePercent == nil && q.mutationScore == nil && q.mutationMin == nil)
        #expect(Bench(ticket("verifying"), nil).overview.quality == nil)
        let zero = detail("verifying", [:], ["tests": ["cases": [], "coverage": ["added": 0, "covered": 0, "files": []]]])
        #expect(Bench(zero.task, zero).overview.quality?.coveragePercent == nil)
    }

    @Test func atShipTheStateTileHoldsThePullRequestChecks() throws {
        let pr: WireValue = ["repo": "a/b", "number": 7, "url": "u", "checks": ["state": "failing", "passed": 3, "total": 5, "failed": ["lint", "e2e"]]]
        let d = detail("pr_watch", [:], ["pr": pr])
        #expect(Bench(d.task, d).overview.state == .checks(passed: 3, total: 5, failed: ["lint", "e2e"]))
        let noChecks = detail("pr_watch", [:], ["pr": ["repo": "a/b", "number": 7, "url": "u"]])
        #expect(Bench(noChecks.task, noChecks).overview.state == nil)
    }

    @Test func whileWorkingTheStateTileHoldsTheGauges() throws {
        let progress: WireValue = ["scenarios": [], "budget": ["iterations": 4, "tokens": 90_000, "minutes": 12.5, "limits": ["max_iterations": 10, "max_minutes": 60]]]
        let d = detail("implementing", ["running": true], ["buildProgress": progress])
        let expected = Bench.Gauge.self
        #expect(Bench(d.task, d).overview.state == .gauges([expected.init(name: "Iterations", used: 4, limit: 10), expected.init(name: "Tokens", used: 90_000, limit: nil),
                                                           expected.init(name: "Minutes", used: 12.5, limit: 60)]))
        let none = detail("implementing", ["running": true])
        #expect(Bench(none.task, none).overview.state == nil)
    }

    @Test func atThePlanGateTheStateTileCountsCriteriaWithAScenario() throws {
        let plan: WireValue = [
            "plan": ["acceptance_criteria": [["id": "C1", "text": "One"], ["id": "C2", "text": "Two"], ["id": "C3", "text": "Three"]]],
            "cases": [["id": "S1", "title": "a", "criterion_ref": "C1", "type": "happy"], ["id": "S2", "title": "b", "criterion_ref": "C1", "type": "edge"], ["id": "S3", "title": "c", "criterion_ref": "C3", "type": "happy"]],
        ]
        let t: [String: WireValue] = ["gate": ["id": "g", "state": "awaiting_approval", "requested": plan]]
        let d = detail("awaiting_approval", t, ["approvals": [["id": "g", "kind": "awaiting_approval", "requested": plan]]])
        #expect(Bench(d.task, d).overview.state == .criteria(covered: 2, total: 3))
        #expect(Bench(ticket("awaiting_approval"), nil).overview.state == nil)
    }

    @Test func whileStoppedTheStateTileCountsTheRetriesOfTheStage() throws {
        let runs: WireValue = [
            ["id": "r1", "stage": "Build", "status": "passed", "startedAt": "2026-10-01T09:00:00Z"],
            ["id": "r2", "stage": "Verify", "status": "failed", "startedAt": "2026-10-01T10:00:00Z"],
            ["id": "r3", "stage": "Verify", "status": "failed", "startedAt": "2026-10-01T11:00:00Z"],
            ["id": "r4", "stage": "Verify", "status": "running", "outcome": "failed", "startedAt": "2026-10-01T12:00:00Z"],
        ]
        let d = detail("escalated", [:], ["stageRuns": runs])
        #expect(Bench(d.task, d).overview.state == .retries(stage: "Verify", runs: 3, failed: 3))
        #expect(Bench(ticket("escalated"), nil).overview.state == nil)
    }

    @Test func theGanttHasABarPerStageWithItsPass() throws {
        let line = try timeline([("Plan", 60_000, 5000, false), ("Build", 120_000, 0, false), ("Verify", 90_000, 1000, false), ("Build", 30_000, 0, true)])
        let gantt = Bench(ticket("implementing"), nil, timeline: line).overview.gantt
        #expect(gantt.map(\.stage) == ["Plan", "Build", "Verify", "Build"] && gantt.map(\.pass) == [nil, 1, nil, 2])
        #expect(gantt.map(\.durationMs) == [60_000, 120_000, 90_000, 30_000] && gantt.map(\.waitingOnYouMs) == [5000, 0, 1000, 0])
        #expect(gantt.map(\.limitMs) == [nil, nil, 600_000, nil] && gantt.map(\.current) == [false, false, false, true])
        #expect(Bench(ticket("implementing"), nil).overview.gantt.isEmpty)
    }

    /// One row a stage in the journey's order: its passes summed, waiting on you summed, now if a pass runs, over if a pass went past
    /// its limit; a stage that took no time and isn't running is left out.
    @Test func theTimeGoesStageByStageInTheJourneysOrder() throws {
        let line = try timeline([("Build", 120_000, 0, false), ("Plan", 60_000, 5000, false), ("Verify", 700_000, 1000, false), ("Evidence", 0, 0, false), ("Build", 30_000, 2000, true)])
        let stages = Bench(ticket("implementing"), nil, timeline: line).overview.byStage
        #expect(stages.map(\.stage) == ["Plan", "Build", "Verify"])
        #expect(stages.map(\.passes) == [1, 2, 1] && stages.map(\.totalMs) == [60_000, 150_000, 700_000] && stages.map(\.onYouMs) == [5000, 2000, 1000])
        #expect(stages.map(\.current) == [false, true, false] && stages.map(\.over) == [false, false, true], "Verify's limit is 10 minutes")
        #expect(Bench(ticket("implementing"), nil).overview.byStage.isEmpty)
    }

    @Test func aTabAndASectionPointAtEachOther() {
        for tab in [Bench.Tab.overview, .plan, .changes, .tests, .evidence, .pr, .runs] {
            #expect(Bench.tab(for: tab.section(atPlanGate: false)) == tab)
            #expect(Bench.tab(for: tab.section(atPlanGate: true)) == tab)
        }
        #expect(Bench.Tab.plan.section(atPlanGate: true) == .review && Bench.Tab.plan.section(atPlanGate: false) == .plan)
        #expect([TicketSection.result, .stopped, .design, .question, .engines, .activity].map(Bench.tab(for:)) == [.pr, .runs, .evidence, .overview, .overview, .overview])
    }
}
