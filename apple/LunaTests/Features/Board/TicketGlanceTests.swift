import Foundation
import LunaMachine
import Testing
@testable import Luna

/// The ticket sidebar's words: one card, the stage strip, the rows that are true, the properties and the activity.
@Suite struct TicketGlanceTests {
    static let now = TaskTimes.date("2026-12-01T13:00:00Z")!
    static let parent = "0f8c1d1e-0000-4000-8000-0000000000a1"
    static let child = "0f8c1d1e-0000-4000-8000-0000000000c1"

    /// The gate's clock: it began `minutes` before now and lasts one hour.
    static func gateClock(_ minutes: Int) -> WireValue {
        let since = Self.now.addingTimeInterval(-Double(minutes) * 60).formatted(.iso8601)
        return ["gate": ["dueAt": "2026-12-01T14:00:00Z", "overdue": false, "targetSecs": 3600, "since": .string(since)]]
    }

    func glance(_ changes: [String: WireValue] = [:], detail: [String: WireValue]? = nil, journey: TaskTimeline? = nil, pull: GitPull? = nil,
                others: [MachineTicket] = [], offline: String? = nil) throws -> TicketGlance {
        let ticket = TicketJSON.ticket(changes)
        let all = Dictionary(uniqueKeysWithValues: ([ticket] + others).map { ($0.id, $0) })
        let task = try #require(MachineBoardMap.board(.init(tickets: all)).tasks.first { $0.id == UUID(uuidString: ticket.id) })
        let read = try detail.map { extra -> TicketDetail in
            let wire: WireValue = .object(["task": TicketJSON.wire(changes)].merging(extra) { $1 })
            return try JSONDecoder().decode(TicketDetail.self, from: Data(TicketJSON.text(wire).utf8))
        }
        return TicketGlance.make(ticket: ticket, detail: read, task: task, journey: journey, pull: pull, tickets: all, offline: offline, now: Self.now)
    }

    func journey(_ json: String) throws -> TaskTimeline { try JSONDecoder().decode(TaskTimeline.self, from: Data(json.utf8)) }

    func pull(checks: [(String, String)], threads: Int = 0, review: GitHubPullRequest.Review = .none, conflicts: Bool = false) -> GitPull {
        var p = GitHubPullRequest(repository: "acme/app", number: 1010, title: "Audit log export", url: URL(string: "https://github.com/acme/app/pull/1010")!, author: "mkato",
                                  branch: "audit", isDraft: false, updatedAt: Self.now, checks: .running, review: review, hasConflicts: conflicts)
        p.base = "main"
        p.unresolvedThreads = threads
        p.checkList = checks.compactMap { name, state in
            GitHubCheck.parse(["__typename": "CheckRun", "name": name, "status": state == "RUNNING" ? "IN_PROGRESS" : "COMPLETED", "conclusion": state == "RUNNING" ? nil : state])
        }
        return GitPull(pr: p, mine: true, reviewRequested: false, checks: GitChecks.of(p))
    }

    // MARK: - The card

    @Test func aTicketNotStartedIsADraft() throws {
        let g = try glance(["description": "Keep the old hook path working."])
        #expect(g.card.kind == .draft && g.card.eyebrow == "Not started" && g.card.ink == .idle)
        #expect(g.card.headline == "Start it when it is ready" && g.card.body == "Keep the old hook path working." && !g.card.waits)
    }

    @Test func questionsShowTheFirstWithItsSuggestionAndHowManyMore() throws {
        let asked: WireValue = ["questions": [["question": "Count requests per key?", "recommended": "per key and route"], ["question": "Two"], ["question": "Three"]]]
        let g = try glance(["state": "awaiting_answers", "column": "Triage", "waitingOnYou": true, "gate": ["id": "g1", "state": "awaiting_answers", "requested": asked], "sla": Self.gateClock(12)])
        #expect(g.card.kind == .questions && g.card.eyebrow == "Questions" && g.card.ink == .question && g.card.waits)
        #expect(g.card.headline == "Answer 3 questions" && g.card.body == "Count requests per key?" && g.card.second == "+2 more questions")
        #expect(g.card.suggestion == "per key and route" && g.card.opensPage == .question && g.card.linkTitle == "Answer all")
        #expect(g.card.clock?.text == "12m of 1h" && g.card.clock?.tone == .plain)
    }

    @Test func aSingleQuestionOpensNoPage() throws {
        let asked: WireValue = ["questions": [["question": "Which repository?"]]]
        let g = try glance(["state": "awaiting_answers", "column": "Triage", "waitingOnYou": true, "gate": ["id": "g1", "state": "awaiting_answers", "requested": asked]])
        #expect(g.card.kind == .questions && g.card.second == nil && g.card.opensPage == nil && g.card.suggestion == nil)
    }

    @Test func thePlanGateWaitsOnYouWithItsClockAndALinkToReview() throws {
        let asked: WireValue = ["brief": "Retry failed deliveries with backoff.", "risk": ["level": "medium"],
                                "plan": ["steps": [["description": "a"], ["description": "b"]], "acceptance_criteria": [["id": "C1", "text": "It retries"], ["id": "C2", "text": "It stops"]]],
                                "coverageReport": ["gaps": ["C2"]]]
        let g = try glance(["state": "awaiting_approval", "column": "Plan", "waitingOnYou": true, "gate": ["id": "g1", "state": "awaiting_approval", "requested": asked], "sla": Self.gateClock(52)])
        #expect(g.card.kind == .planApproval && g.card.eyebrow == "Plan approval" && g.card.ink == .approval && g.card.waits)
        #expect(g.card.headline == "Approve the plan?" && g.card.body == "Retry failed deliveries with backoff.")
        #expect(g.card.second == "2 steps · risk medium · 1 criterion has no scenario")
        #expect(g.card.opensPage == .review && g.card.linkTitle == "Review the plan" && g.card.clock?.text == "52m of 1h" && g.card.clock?.tone == .warn)
        #expect(g.stageLine?.hasPrefix("Plan · waiting on you since ") == true)
    }

    @Test func aGateThatIsPastItsClockIsRed() throws {
        let g = try glance(["state": "awaiting_test_check", "column": "Plan", "waitingOnYou": true, "gate": ["id": "g1", "state": "awaiting_test_check", "requested": [:]], "sla": Self.gateClock(75)])
        #expect(g.card.kind == .testApproval && g.card.eyebrow == "Test approval" && g.card.clock?.tone == .bad)
    }

    @Test func eachGateHasItsOwnEyebrowAndColour() throws {
        func card(_ changes: [String: WireValue]) throws -> TicketGlance.Card {
            try glance(["waitingOnYou": true, "gate": ["id": "g1", "state": changes["state"] ?? "", "requested": [:]]].merging(changes) { $1 }).card
        }
        let design = try card(["state": "awaiting_design", "column": "Verify"])
        #expect(design.kind == .designSignOff && design.eyebrow == "Design sign-off" && design.ink == .approval)
        let ship = try card(["state": "awaiting_ship", "column": "Ship"])
        #expect(ship.kind == .shipDecision && ship.eyebrow == "Ship decision" && ship.waits)
        let memory = try card(["state": "reviewing_memory", "column": "Done"])
        #expect(memory.kind == .memoryRules && memory.eyebrow == "Memory rules")
        let dedup = try card(["state": "awaiting_setup", "column": "Intake", "gate": ["id": "g1", "state": "awaiting_setup", "requested": ["kind": "dedup"]]])
        #expect(dedup.kind == .duplicate && dedup.eyebrow == "Duplicate?" && dedup.ink == .question)
        let setup = try card(["state": "awaiting_setup", "column": "Intake"])
        #expect(setup.kind == .setup && setup.eyebrow == "Setup" && setup.ink == .question)
    }

    @Test func aReviewToPostIsNotAShipDecision() throws {
        let review: WireValue = ["actions": [["kind": "pr_review_post", "payload": ["event": "COMMENT", "body": "Two small things.", "comments": []]]]]
        let g = try glance(["state": "awaiting_ship", "column": "Ship", "route": "review", "waitingOnYou": true,
                            "gate": ["id": "g1", "state": "awaiting_ship", "requested": review]])
        #expect(g.card.kind == .reviewToPost && g.card.eyebrow == "Review to post" && g.card.opensPage == .result && g.card.linkTitle == "Read the review")
    }

    @Test func aStoppedTicketSaysWhyHowSureAndWhereRetryGoes() throws {
        let asked: WireValue = ["escalationDecision": ["reason": "flaky_tests", "confidence": 0.82, "source": "decision"], "summary": "test_retry_window passed 3 of 5 runs."]
        let g = try glance(["state": "escalated", "column": "Verify", "waitingOnYou": true, "resumeTo": "verifying", "updatedAt": "2026-12-01T11:00:00Z",
                            "gate": ["id": "g1", "state": "escalated", "requested": asked]])
        #expect(g.card.kind == .stopped && g.card.eyebrow == "Stopped" && g.card.ink == .error && g.card.waits)
        #expect(g.card.headline == "The tests are flaky" && g.card.body == "test_retry_window passed 3 of 5 runs.")
        #expect(g.card.second == "82 % sure · judged by the escalation check · Retry goes back to verifying")
        #expect(g.card.since == TaskTimes.date("2026-12-01T11:00:00Z") && g.stageLine == "Verify · stopped 2h ago")
    }

    @Test func aTicketPausedForTheUsageWindowSaysWhereItResumes() throws {
        let g = try glance(["state": "paused_rate_limit", "column": "Build", "waitingOnYou": false, "resumeTo": "implementing"])
        #expect(g.card.kind == .rateLimit && g.card.eyebrow == "Paused" && g.card.ink == .ratelimit && !g.card.waits)
        #expect(g.card.second == "Resumes at building")
    }

    @Test func aBudgetHoldIsSaidInTheMachinesWords() throws {
        let g = try glance(["state": "implementing", "column": "Build", "waitingOnYou": true, "hold": ["kind": "budget", "scope": "project", "spentUsd": 8.4, "limitUsd": 8]])
        #expect(g.card.kind == .hold && g.card.eyebrow == "Budget spent" && g.card.ink == .ratelimit && g.card.waits)
        #expect(g.card.headline == "Paused for its project's month: $8.40 of $8.00")
        let still = try glance(["state": "implementing", "column": "Build", "hold": ["kind": "budget", "scope": "day", "spentUsd": 1, "limitUsd": 1]])
        #expect(still.card.kind == .hold && !still.card.waits)
    }

    @Test func aSessionHoldsItAndOnlyWaitsWhenTheSessionDoes() throws {
        let session: WireValue = ["sessionId": "s1", "agent": "codex", "status": "working", "summary": "Wiring the store", "reportedAt": "2026-12-01T12:55:00Z"]
        let g = try glance(["state": "in_session", "column": "Build", "execution": "session", "running": true, "session": session])
        #expect(g.card.kind == .session && g.card.eyebrow == "In a session" && g.card.ink == .working && !g.card.waits)
        #expect(g.card.headline == "Codex holds it" && g.card.body == "Wiring the store" && g.card.since == TaskTimes.date("2026-12-01T12:55:00Z"))
        let asks = try glance(["state": "in_session", "column": "Build", "execution": "session", "waitingOnYou": true,
                               "session": ["sessionId": "s1", "agent": "claude-code", "status": "waiting"]])
        #expect(asks.card.ink == .approval && asks.card.waits && asks.card.headline == "Claude Code holds it")
    }

    @Test func aWatchedPullRequestIsAChipAndNeverTheRing() throws {
        let checks = (0..<11).map { ("job-\($0)", "SUCCESS") } + [("unit-macos", "FAILURE"), ("lint-and-test", "RUNNING"), ("docs", "RUNNING")]
        let g = try glance(["state": "pr_watch", "column": "Ship", "running": true, "shipWait": ["ready": false, "why": "Waiting for 2 checks", "at": "2026-12-01T12:46:00Z"]],
                           pull: pull(checks: checks, threads: 2, review: .changesRequested))
        #expect(g.card.kind == .watching && g.card.eyebrow == "Watching the PR" && g.card.ink == .working && !g.card.waits)
        #expect(g.card.headline == "Waiting for 2 checks" && g.card.second == "A reviewer asked for changes · 2 threads open")
        #expect(g.card.chips == [.init(text: "Changes asked", tone: .warn), .init(text: "Checks failing", tone: .bad)])
        #expect(g.card.since == TaskTimes.date("2026-12-01T12:46:00Z") && g.stageLine == "Ship · watching the pull request")
    }

    @Test func checksWatchedInVerifyAreNamedForVerify() throws {
        let g = try glance(["state": "ci_watch", "column": "Verify", "running": true])
        #expect(g.card.kind == .watching && g.card.eyebrow == "Watching checks")
        #expect(g.stageLine == "Verify · watching the checks")
    }

    @Test func aWatchThatIsReadyIsFinishedInk() throws {
        let g = try glance(["state": "awaiting_ship", "column": "Ship", "running": true, "shipWait": ["ready": true, "why": "", "at": "2026-12-01T12:46:00Z"]])
        #expect(g.card.kind == .watching && g.card.headline == "Ready to merge" && g.card.ink == .finished && !g.card.waits)
    }

    @Test func aTicketInTheQueueSaysItsPlace() throws {
        let line = try journey(#"{"since":"2026-12-01T10:00:00Z","totals":{"agentsMs":0,"onYouMs":0,"waitingForStartMs":0,"notTriagedMs":0,"wallMs":0},"stages":[{"stage":"Build","start":"2026-12-01T12:30:00Z","durationMs":1,"current":true,"entries":[{"id":"e1","at":"2026-12-01T12:30:00Z","text":"Waits for a free slot","kind":"waiting_for_start","queuePosition":3}]}],"movesBack":0}"#)
        let g = try glance(["state": "implementing", "column": "Build", "queued": true], journey: line)
        #expect(g.card.kind == .queued && g.card.eyebrow == "Queued" && g.card.ink == .idle && !g.card.waits)
        #expect(g.card.headline == "Waits for a free slot" && g.card.second == "3rd in line" && g.card.since == TaskTimes.date("2026-12-01T12:30:00Z"))
    }

    @Test func aRunningStageSaysWhatItDoesAndOnWhat() throws {
        let run: WireValue = [["id": "r1", "stage": "Build", "status": "running", "engine": "claude:opus", "modelId": "claude-opus-5-5", "startedAt": "2026-12-01T12:42:00Z"]]
        let g = try glance(["state": "implementing", "column": "Build", "running": true, "runningSince": "2026-12-01T12:42:00Z",
                            "buildPhase": ["n": 3, "of": 5, "name": "Wire the retry store"], "activity": ["label": "Running the hook tests", "at": "2026-12-01T12:59:20Z"]],
                           detail: ["stageRuns": run])
        #expect(g.card.kind == .working && g.card.eyebrow == "Working · Build" && g.card.ink == .working && !g.card.waits)
        #expect(g.card.headline == "Running the hook tests" && g.card.second == "Claude Code · Opus 5.5" && g.card.since == TaskTimes.date("2026-12-01T12:42:00Z"))
        #expect(g.stageLine == "Build · 3 of 5 · Wire the retry store")
        #expect(g.stages.map(\.state) == [.done, .done, .done, .now, .next, .next, .next, .next])
    }

    @Test func aMergedTicketSaysHowItEndedAndWhatItCost() throws {
        let line = try journey(#"{"since":"2026-11-29T09:00:00Z","totals":{"agentsMs":1000,"onYouMs":93600000,"waitingForStartMs":0,"notTriagedMs":0,"wallMs":187200000},"stages":[],"movesBack":0}"#)
        let pr: WireValue = ["repo": "acme/app", "number": 998, "url": "https://github.com/acme/app/pull/998", "state": "merged", "baseRef": "main"]
        let g = try glance(["state": "closed", "column": "Done", "completedAt": "2026-12-01T10:00:00Z"], detail: ["pr": pr], journey: line)
        #expect(g.card.kind == .done && g.card.eyebrow == "Merged" && g.card.ink == .finished && !g.card.waits)
        #expect(g.card.headline == "Merged as #998 into main" && g.card.second == "Took 2d 4h · 1d 2h of it waiting on you")
        #expect(g.card.since == TaskTimes.date("2026-12-01T10:00:00Z") && g.stageLine == "Done · merged 3h ago")
    }

    @Test func anArchivedTicketGivesItsReason() throws {
        let rejected = try glance(["state": "archived", "column": "Done", "archiveReason": "rejected"])
        #expect(rejected.card.eyebrow == "Archived" && rejected.card.ink == .idle && rejected.card.headline == "Decided against")
        let copy = try glance(["state": "archived", "column": "Done", "archiveReason": "duplicate", "mergedInto": .string(Self.parent)],
                              others: [TicketJSON.ticket(["id": .string(Self.parent), "identifier": "LUNA-40"])])
        #expect(copy.card.headline == "Duplicate of LUNA-40")
        let cancelled = try glance(["state": "archived", "column": "Done", "archiveReason": "cancelled"])
        #expect(cancelled.card.eyebrow == "Cancelled")
    }

    @Test func aSplitTicketSaysWhatItBecame() throws {
        let split = try glance(["state": "archived", "column": "Done", "archiveReason": "split", "splitInto": ["a", "b", "c"], "completedAt": "2026-12-01T10:00:00Z"])
        #expect(split.card.eyebrow == "Split" && split.card.ink == .idle && split.card.headline == "Split into 3 tickets")
        #expect(split.stageLine == "Done · split 3h ago")
        let issues = try glance(["state": "archived", "column": "Done", "archiveReason": "split"])
        #expect(issues.card.headline == "Split into smaller tickets")
    }

    @Test func aTicketTheMachineDidNotMakeSaysWhy() throws {
        var g = try glance()
        let ticket = TicketJSON.ticket()
        var task = MachineBoardMap.board(.init(tickets: [ticket.id: ticket])).tasks[0]
        task.machine?.unmade = "The machine gave no answer."
        g = TicketGlance.make(ticket: ticket, detail: nil, task: task, journey: nil, pull: nil, tickets: [ticket.id: ticket], offline: nil, now: Self.now)
        #expect(g.card.kind == .unmade && g.card.eyebrow == "Not made" && g.card.ink == .error && g.card.body == "The machine gave no answer." && !g.card.waits)
    }

    @Test func offlineKeepsTheCardAndSaysSo() throws {
        let line = "Can't reach the Harness"
        let g = try glance(["state": "implementing", "column": "Build", "running": true, "activity": ["label": "Running the hook tests", "at": "2026-12-01T12:59:20Z"]], offline: line)
        #expect(g.card.kind == .working && g.card.headline == "Running the hook tests" && g.offline == line)
    }

    @Test func noCardMakesTheRingExceptOneThatWaitsOnYou() throws {
        let watching = try glance(["state": "pr_watch", "column": "Ship", "running": true, "waitingOnYou": true, "shipWait": ["ready": false, "why": "x", "at": "2026-12-01T12:46:00Z"]])
        #expect(watching.card.waits, "a watch that asks you is a gate, not a watch")
        let plain = try glance(["state": "pr_watch", "column": "Ship", "running": true, "shipWait": ["ready": false, "why": "x", "at": "2026-12-01T12:46:00Z"]])
        #expect(plain.card.kind == .watching && !plain.card.waits)
    }

    // MARK: - The rows

    private let rich: [String: WireValue] = [
        "state": "implementing", "column": "Build", "running": true, "criteriaDone": 9, "criteriaTotal": 14, "diff": ["added": 412, "removed": 88], "spentUsd": 4.8,
        "budget": ["ceilingUsd": 20], "jira": ["key": "PLAT-214", "status": "In Progress"], "subtaskCount": 3, "subtasksDone": 1,
    ]

    @Test func onlyTheRowsThatAreTrueShowInTheirFixedOrder() throws {
        #expect(try glance().rows.isEmpty)
        let plan: [String: WireValue] = ["plan": ["state": "approved", "version": 2, "steps": [["description": "a"], ["description": "b"], ["description": "c"], ["description": "d"], ["description": "e"]]]]
        let g = try glance(rich, detail: plan)
        #expect(g.rows.map(\.kind) == [.criteria, .changes, .plan, .subtasks, .spent, .jira])
        #expect(g.rows.map(\.kind) == g.rows.map(\.kind).sorted { $0.rawValue < $1.rawValue })
        let by = Dictionary(uniqueKeysWithValues: g.rows.map { ($0.kind, $0) })
        #expect(by[.criteria]?.value == "9 of 14" && by[.criteria]?.meter == 9.0 / 14.0)
        #expect(by[.changes]?.value == "+412 −88" && by[.plan]?.value == "v2 · 5 steps · approved" && by[.plan]?.tone == .good)
        #expect(by[.subtasks]?.value == "1 of 3" && by[.spent]?.value == "$4.80 of $20" && abs((by[.spent]?.meter ?? 0) - 0.24) < 1e-9 && by[.jira]?.value == "PLAT-214 · In Progress")
    }

    @Test func aFailingCriterionAndAnOverBudgetPaintTheirRowsRed() throws {
        let status: [String: WireValue] = ["criteriaStatus": [["text": "a", "verdict": "pass"], ["text": "b", "verdict": "fail"], ["text": "c", "verdict": "pass"]]]
        let g = try glance(["state": "escalated", "column": "Verify", "criteriaDone": 2, "criteriaTotal": 3, "spentUsd": 9.4, "budget": ["ceilingUsd": 10]], detail: status)
        let by = Dictionary(uniqueKeysWithValues: g.rows.map { ($0.kind, $0) })
        #expect(by[.criteria]?.value == "2 of 3 · 1 failing" && by[.criteria]?.tone == .bad && by[.criteria]?.meterTone == .bad)
        #expect(by[.spent]?.tone == .warn, "94 % of the ceiling")
        let held = try glance(["state": "implementing", "spentUsd": 8.4, "budget": ["ceilingUsd": 8], "hold": ["kind": "budget", "scope": "ticket", "spentUsd": 8.4, "limitUsd": 8]])
        #expect(held.rows.first { $0.kind == .spent }?.tone == .bad)
    }

    @Test func theRunsAreCountedInTheSpentRow() throws {
        let runs: [String: WireValue] = ["stageRuns": [["id": "r1", "stage": "Build"], ["id": "r2", "stage": "Verify"]]]
        let g = try glance(["state": "implementing", "spentUsd": 1.1], detail: runs)
        #expect(g.rows.first { $0.kind == .spent }?.value == "$1.10 · 2 runs")
    }

    @Test func thePullRequestRowHoldsChecksThreadsAndTheCheckThatFailed() throws {
        let checks = (0..<11).map { ("job-\($0)", "SUCCESS") } + [("unit-macos", "FAILURE"), ("lint-and-test", "RUNNING"), ("docs", "RUNNING")]
        let red = try glance(["state": "pr_watch", "column": "Ship"], pull: pull(checks: checks, threads: 2))
        let row = try #require(red.rows.first { $0.kind == .pullRequest })
        #expect(row.value == "#1010 · 11 of 14 checks" && row.detail == "2 threads open · unit-macos failed" && row.tone == .bad && row.section == .detail)
        let running = try glance(["state": "pr_watch", "column": "Ship"], pull: pull(checks: [("a", "SUCCESS"), ("lint-and-test", "RUNNING")], threads: 1))
        #expect(running.rows.first?.tone == .warn && running.rows.first?.detail == "1 thread open · lint-and-test is running")
        let green = try glance(["state": "pr_watch", "column": "Ship"], pull: pull(checks: [("a", "SUCCESS"), ("b", "SUCCESS")], review: .approved))
        #expect(green.rows.first?.tone == .good && green.rows.first?.detail == nil)
        let conflict = try glance(["state": "pr_watch", "column": "Ship"], pull: pull(checks: [("a", "SUCCESS")], conflicts: true))
        #expect(conflict.rows.first?.tone == .bad)
    }

    @Test func aMergedPullRequestIsGood() throws {
        let pr: WireValue = ["repo": "acme/app", "number": 998, "url": "https://github.com/acme/app/pull/998", "state": "merged", "baseRef": "main"]
        let g = try glance(["state": "closed", "column": "Done"], detail: ["pr": pr])
        let row = try #require(g.rows.first { $0.kind == .pullRequest })
        #expect(row.value == "#998 · merged" && row.tone == .good && row.section == .pr)
    }

    @Test func theCriteriaRowOfAPlanGateCountsThemAndWarnsOfAGap() throws {
        let asked: WireValue = ["plan": ["steps": [["description": "a"]], "acceptance_criteria": [["id": "C1", "text": "x"], ["id": "C2", "text": "y"]]], "coverageReport": ["gaps": ["C2"]]]
        let g = try glance(["state": "awaiting_approval", "column": "Plan", "waitingOnYou": true, "gate": ["id": "g1", "state": "awaiting_approval", "requested": asked]])
        let row = try #require(g.rows.first { $0.kind == .criteria })
        #expect(row.value == "2 · 1 has no scenario" && row.tone == .warn && row.meter == nil && row.section == .review)
        #expect(!g.rows.contains { $0.kind == .plan }, "the plan is the card's own at its gate")
    }

    @Test func aRowNeverOpensASectionTheRailLacks() throws {
        let evidence: [String: WireValue] = ["state": "awaiting_ship", "column": "Ship", "evidenceSummary": ["count": 6, "seen": false], "tests": ["passed": 85, "total": 85],
                                             "criteriaDone": 3, "criteriaTotal": 3, "spentUsd": 2, "diff": ["added": 1, "removed": 1]]
        let bare = try glance(evidence)
        let tests: [String: WireValue] = ["tests": ["cases": [["title": "It retries", "verdict": "pass"]], "totals": ["passed": 1, "failed": 0, "pending": 0]]]
        let withTests = try glance(evidence, detail: tests)
        let files: [String: WireValue] = ["artifacts": [["id": "a1", "kind": "screenshot", "label": "Home"]], "engines": [["pack": "build", "stage": "Build"]]]
        let withFiles = try glance(evidence, detail: files)
        for (g, ticketChanges, detail) in [(bare, evidence, nil), (withTests, evidence, tests), (withFiles, evidence, files)] as [(TicketGlance, [String: WireValue], [String: WireValue]?)] {
            let ticket = TicketJSON.ticket(ticketChanges)
            let read = try detail.map { try JSONDecoder().decode(TicketDetail.self, from: Data(TicketJSON.text(.object(["task": TicketJSON.wire(ticketChanges)].merging($0) { $1 })).utf8)) }
            let rail = TicketSection.rail(ticket, read)
            for row in g.rows { #expect(row.section.map(rail.contains) ?? true, "\(row.kind) points to \(String(describing: row.section))") }
        }
        func section(_ g: TicketGlance, _ kind: TicketGlance.Row.Kind) -> TicketSection? { g.rows.first { $0.kind == kind }?.section }
        #expect(section(bare, .evidence) == .detail && section(bare, .criteria) == .detail && section(bare, .spent) == .runs)
        #expect(section(withTests, .evidence) == .tests && section(withTests, .criteria) == .tests)
        #expect(section(withFiles, .evidence) == .evidence && section(withFiles, .spent) == .engines && section(bare, .changes) == .diff)
    }

    @Test func theEvidenceRowCountsCasesAndCaptures() throws {
        let failing: [String: WireValue] = ["tests": ["cases": [["title": "a", "verdict": "pass"], ["title": "b", "verdict": "fail"]], "totals": ["passed": 52, "failed": 2, "pending": 0]]]
        let bad = try glance(["state": "escalated", "column": "Verify", "evidenceSummary": ["count": 6, "seen": false]], detail: failing)
        let row = try #require(bad.rows.first { $0.kind == .evidence })
        #expect(row.value == "52 of 54 passed · 6 captures" && row.tone == .bad)
        let good = try glance(["state": "awaiting_ship", "column": "Ship", "tests": ["passed": 40, "total": 40]])
        #expect(good.rows.first { $0.kind == .evidence }?.value == "40 of 40 passed" && good.rows.first { $0.kind == .evidence }?.tone == .good)
    }

    @Test func aClockThatIsLateGetsARowAndTheGatesOwnDoesNot() throws {
        let stage = Self.now.addingTimeInterval(-(5 * 3600 + 10 * 60)).formatted(.iso8601)
        let sla: WireValue = ["stage": ["dueAt": "2026-12-01T14:00:00Z", "overdue": true, "targetSecs": 14_400, "since": .string(stage)],
                              "gate": ["dueAt": "2026-12-01T14:00:00Z", "overdue": false, "targetSecs": 3600, "since": .string(Self.now.addingTimeInterval(-3000).formatted(.iso8601))]]
        let g = try glance(["state": "escalated", "column": "Verify", "waitingOnYou": true, "sla": sla])
        let row = try #require(g.rows.first { $0.kind == .clock })
        #expect(row.value == "In Verify 5h 10m of 4h" && row.tone == .bad && row.section == .timeline)
        let calm = try glance(["state": "implementing", "column": "Build", "sla": Self.gateClock(52)])
        #expect(!calm.rows.contains { $0.kind == .clock })
    }

    @Test func aStackIsInTheHeaderAndInARow() throws {
        let parent = TicketJSON.ticket(["id": .string(Self.parent), "identifier": "LUNA-58"])
        let leaf = TicketJSON.ticket(["id": .string(Self.child), "identifier": "LUNA-63", "base": ["card": TicketJSON.base["id"] ?? "", "branch": "luna/61", "pending": false]])
        let g = try glance(["identifier": "LUNA-61", "base": ["card": .string(Self.parent), "branch": "luna/58", "pending": true]], others: [parent, leaf])
        #expect(g.stack?.place == 2 && g.stack?.count == 3)
        let row = try #require(g.rows.first { $0.kind == .stack })
        #expect(row.value == "LUNA-58 → this → LUNA-63" && row.detail == "rebase pending" && row.tone == .warn && row.section == nil)
        #expect(try glance().stack == nil)
    }

    @Test func theParentOfASplitCountsItsMergedPartsAndAPartSaysWhatItWaitsFor() throws {
        let one = "0f8c1d1e-0000-4000-8000-0000000000b1", two = "0f8c1d1e-0000-4000-8000-0000000000b2"
        let a = TicketJSON.ticket(["id": .string(one), "state": "closed", "column": "Done", "splitFrom": "x", "splitPart": ["n": 1, "of": 2]])
        let b = TicketJSON.ticket(["id": .string(two), "splitFrom": "x", "splitPart": ["n": 2, "of": 2], "dependsOn": [.string(one)]])
        let parent = try glance(["state": "archived", "column": "Done", "splitInto": [.string(one), .string(two)]], others: [a, b])
        #expect(parent.rows.first { $0.kind == .parts }?.value == "2 parts · 1 merged")
        let part = try glance(["id": .string(two), "splitFrom": "x", "splitPart": ["n": 2, "of": 2], "dependsOn": [.string(one)]], others: [a])
        let row = try #require(part.rows.first { $0.kind == .parts })
        #expect(row.value == "Part 2 of 2 · waits for part 1" && row.tone == .warn)
    }

    // MARK: - The strip, the properties and the activity

    @Test func theStripFallsBackToTheColumnAndNamesTheStageOfAStoppedTicket() throws {
        let g = try glance(["state": "implementing", "column": "Verify"])
        #expect(g.stages.map(\.stage) == TaskJourney.stages && g.stages[4].state == .now && g.stageLine == nil)
        let line = try journey(#"{"since":"2026-12-01T10:00:00Z","totals":{"agentsMs":0,"onYouMs":0,"waitingForStartMs":0,"notTriagedMs":0,"wallMs":0},"stages":[{"stage":"Verify","start":"2026-12-01T10:00:00Z","end":"2026-12-01T11:00:00Z","durationMs":3600000},{"stage":"Build","start":"2026-12-01T11:00:00Z","end":"2026-12-01T12:00:00Z","durationMs":3600000},{"stage":"Verify","start":"2026-12-01T12:00:00Z","durationMs":3600000,"current":true}],"movesBack":1}"#)
        let stopped = try glance(["state": "escalated", "column": "Verify", "updatedAt": "2026-12-01T11:00:00Z"], journey: line)
        #expect(stopped.stages.first { $0.stage == "Verify" }?.passes == 2)
        #expect(stopped.stageLine == "Verify · went back once · stopped 2h ago")
    }

    @Test func propertiesShowWhatHasAValueAndTheEmptyEditableOnesFoldIntoAdd() throws {
        let g = try glance(["labelRefs": [["id": "l1", "name": "agents", "hue": 1]]])
        #expect(g.shown == [.priority, .estimate, .planned, .labels] && g.add == [.due])
        let none = try glance(["manualPriority": "none", "estimateMinutes": nil, "day": nil, "startMinute": nil])
        #expect(none.shown == [.priority] && none.add == [.estimate, .due, .planned, .labels])
    }

    @Test func theReadOnlyPropertiesAppearOnlyWithSomethingToSay() throws {
        let g = try glance(["dueAt": "2026-12-05T20:00:00Z", "branch": "luna/45-hook-state", "record": ["kind": "feature", "size": "M"],
                            "stages": ["build": "claude:opus"]], detail: nil)
        #expect(g.shown.contains(.due) && g.shown.contains(.branch) && g.shown.contains(.kindType) && g.shown.contains(.engine))
        #expect(!g.add.contains(.due))
        let bare = try glance()
        #expect(!bare.shown.contains(.kindType) && !bare.shown.contains(.engine) && !bare.shown.contains(.branch))
    }

    @Test func noPropertyRepeatsWhatTheStripTheCardOrTheRowsSay() throws {
        let g = try glance(rich.merging(["dueAt": "2026-12-05T20:00:00Z", "branch": "b"]) { $1 })
        let all: Set<TicketGlance.Property> = Set(g.shown + g.add)
        #expect(all.isSubset(of: [.priority, .estimate, .due, .planned, .labels, .kindType, .engine, .branch]))
    }

    @Test func triagesSuggestedHoursAreReportedWhileTheyWait() throws {
        let record: WireValue = ["kind": "feature", "size": "M", "suggestion": ["estimateMinutes": 180, "labels": ["l1"], "at": "2026-12-01T10:00:00Z", "model": "m", "version": 1, "accepted": []]]
        let g = try glance(["estimateMinutes": nil, "record": record])
        #expect(g.suggestedEstimate == "3h" && g.suggestedLabels == ["l1"] && g.add.contains(.estimate))
        #expect(try glance().suggestedEstimate == nil)
    }

    @Test func activityIsNewestFirstWithoutTheWaitingBandsAndCutAtTheLimit() throws {
        let entry = { (id: String, at: String, kind: String) in #"{"id":"\#(id)","at":"\#(at)","text":"did \#(id)","kind":"\#(kind)"}"# }
        let line = try journey(#"{"since":"2026-12-01T10:00:00Z","totals":{"agentsMs":0,"onYouMs":0,"waitingForStartMs":0,"notTriagedMs":0,"wallMs":0},"stages":[{"stage":"Build","start":"2026-12-01T10:00:00Z","durationMs":1,"entries":[\#(entry("a", "2026-12-01T10:01:00Z", "comment")),\#(entry("b", "2026-12-01T10:05:00Z", "waiting_on_you")),\#(entry("c", "2026-12-01T10:03:00Z", "approved")),\#(entry("d", "2026-12-01T10:04:00Z", "comment"))]}],"movesBack":0}"#)
        #expect(TicketGlance.activity(line).map(\.id) == ["d", "c", "a"])
        #expect(TicketGlance.activity(line, limit: 2).map(\.id) == ["d", "c"])
        #expect(TicketGlance.activity(nil).isEmpty)
    }

    /// The card's time: "for" while it runs, "since" while it stays, "ago" once it happened.
    @Test func theCardsTimeIsSaidByItsKind() {
        func card(_ kind: TicketGlance.Card.Kind, _ minutes: Int?) -> TicketGlance.Card {
            TicketGlance.Card(kind: kind, ink: .idle, symbol: "circle", eyebrow: "", headline: "", since: minutes.map { Self.now.addingTimeInterval(-Double($0) * 60) })
        }
        #expect(TicketGlance.when(card(.working, 18), now: Self.now) == "for 18m")
        #expect(TicketGlance.when(card(.watching, 14), now: Self.now) == "since 14m")
        #expect(TicketGlance.when(card(.done, 180), now: Self.now) == "3h ago")
        #expect(TicketGlance.when(card(.working, nil), now: Self.now) == nil)
    }

    @Test func theOfflineLineSaysWhenItWasLastRead() {
        let read = Self.now.addingTimeInterval(-300)
        #expect(TicketGlance.offlineLine("down", reachable: false, readAt: read, now: Self.now) == "Can't reach the Harness · last read 5 min ago")
        #expect(TicketGlance.offlineLine("down", reachable: false, readAt: nil, now: Self.now) == "Can't reach the Harness")
        #expect(TicketGlance.offlineLine("This Mac is read only", reachable: true, readAt: read, now: Self.now) == "This Mac is read only")
    }

    /// Cases that have not run are not failures: the row says how many ran, and leaves out a count of nothing.
    @Test func evidenceCountsWhatRanAndSaysWhatDidNot() throws {
        func row(_ passed: Int, _ failed: Int, _ pending: Int) throws -> TicketGlance.Row? {
            let cases = Array(repeating: ["title": "a", "verdict": "pending"] as WireValue, count: passed + failed + pending)
            return try glance(["state": "awaiting_ship", "column": "Ship"], detail: ["tests": ["cases": .array(cases), "totals": ["passed": .int(passed), "failed": .int(failed), "pending": .int(pending)]]]).rows.first { $0.kind == .evidence }
        }
        #expect(try row(0, 0, 5) == nil)
        let some = try #require(try row(3, 0, 2))
        #expect(some.value == "3 of 5 passed · 2 not run" && some.tone == .plain)
        let failing = try #require(try row(3, 1, 1))
        #expect(failing.value == "3 of 5 passed · 1 not run" && failing.tone == .bad)
        #expect(try row(4, 0, 0)?.tone == .good)
    }

    @Test func theStoppedHeadlineDoesNotRepeatItsEyebrow() throws {
        #expect(TicketGlance.stoppedHeadline("Stopped · the tests are flaky") == "The tests are flaky")
        #expect(TicketGlance.stoppedHeadline("Stopped: it broke") == "It broke")
        #expect(TicketGlance.stoppedHeadline("Build failed") == "Build failed")
    }

    @Test func aWatchWithNoReasonSaysWhoItWaitsFor() throws {
        #expect(try glance(["state": "pr_watch", "column": "Ship", "running": true]).card.headline == "Waiting on GitHub")
        #expect(try glance(["state": "ci_watch", "column": "Verify", "running": true]).card.headline == "Waiting for the checks")
    }
}
