import Foundation
import Testing
@testable import Luna

/// What a card says, each fact once: the foot, the one line and the chips.
struct BoardCardStateTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func task(_ state: String = "implementing", stage: BoardStage = .build, _ edit: (inout BoardMachineFacts) -> Void = { _ in }) -> BoardTask {
        var t = BoardTask(number: 1, title: "A ticket", columnId: stage.rawValue, order: 0)
        var m = BoardMachineFacts(ticketId: "t", state: state, words: "building")
        edit(&m)
        t.machine = m
        return t
    }

    private func gateClock(minutes: Double, limit: TimeInterval = 3600) -> BoardMachineFacts.Clock {
        .init(kind: .gate, since: now.addingTimeInterval(-minutes * 60), limit: limit, warn: false, overdue: false)
    }

    private func pullRequest(_ checks: BoardPullRequest.Checks, failed: Int? = nil) -> BoardPullRequest {
        BoardPullRequest(number: 9, url: URL(string: "https://example.com/pull/9")!, state: .open, checks: checks, additions: 0, deletions: 0, failed: failed)
    }

    // MARK: needs

    @Test func eachRowOfTheTableHasItsWords() throws {
        let unmade = try #require(BoardCardState.needs(task("draft") { $0.unmade = "no answer" }, now: now))
        #expect((unmade.tone, unmade.symbol, unmade.text, unmade.verb, unmade.mini, unmade.opens)
                == (.bad, "exclamationmark.triangle", "Not made: the Harness didn't answer", "Open", "Not made", .edit))

        let conflict = try #require(BoardCardState.needs(task("draft") { $0.conflicts = [.init(id: "c", field: "title", text: "x")] }, now: now))
        #expect((conflict.text, conflict.mini, conflict.opens) == ("Not saved: your text is kept", "Not saved", .edit))

        let hold = try #require(BoardCardState.needs(task { $0.hold = "Paused: $8.40 of its $8.00" }, now: now))
        #expect((hold.tone, hold.symbol, hold.text, hold.verb, hold.mini, hold.opens) == (.bad, "pause.circle", "Paused: $8.40 of its $8.00", "Raise", "Held", .ticket))

        let stopped = try #require(BoardCardState.needs(task("failed") { $0.reason = "tests red" }, now: now))
        #expect((stopped.tone, stopped.symbol, stopped.text, stopped.verb, stopped.mini) == (.bad, "stop.circle", "Stopped · tests red", "Open", "Stopped"))

        let plan = try #require(BoardCardState.needs(task("awaiting_approval") { $0.waitingOnYou = true }, now: now))
        #expect((plan.tone, plan.symbol, plan.text, plan.verb, plan.mini) == (.warn, "doc.text", "Plan ready for your review", "Review", "Review"))

        var failing = task("pr_watch", stage: .ship)
        failing.pullRequest = pullRequest(.failing, failed: 2)
        let checks = try #require(BoardCardState.needs(failing, now: now))
        #expect((checks.tone, checks.symbol, checks.text, checks.verb, checks.mini, checks.opens)
                == (.bad, "xmark.circle", "2 checks failing", "Fix", "Checks", .pullRequest))

        var ready = task("awaiting_ship", stage: .ship)
        ready.pullRequest = pullRequest(.passing)
        let merge = try #require(BoardCardState.needs(ready, now: now))
        #expect((merge.tone, merge.symbol, merge.text, merge.verb, merge.mini, merge.opens)
                == (.good, "arrow.triangle.merge", "Ready to merge", "Release", "Merge", .pullRequest))

        let question = try #require(BoardCardState.needs(task("awaiting_answers") { $0.waitingOnYou = true; $0.question = "Which branch?" }, now: now))
        #expect((question.tone, question.symbol, question.text, question.verb, question.mini) == (.warn, "questionmark.bubble", "“Which branch?”", "Answer", "Answer"))

        let evidence = try #require(BoardCardState.needs(task("awaiting_review") { $0.waitingOnYou = true; $0.evidence = .init(count: 3, seen: false) }, now: now))
        #expect((evidence.symbol, evidence.text, evidence.verb, evidence.mini) == ("eye", "Look at the evidence", "Review", "Review"))

        let asks = try #require(BoardCardState.needs(task("awaiting_review") { $0.waitingOnYou = true; $0.question = "Merge it?" }, now: now))
        #expect((asks.symbol, asks.text, asks.verb, asks.mini) == ("questionmark.circle", "Merge it?", "Open", "Open"))
        let bare = try #require(BoardCardState.needs(task("awaiting_review") { $0.waitingOnYou = true }, now: now))
        #expect(bare.text == "Waits on you")
    }

    @Test func aFailingOrReadyPullRequestOpensTheTicketWhenThereIsNone() throws {
        let failing = task("pr_watch", stage: .ship) { $0.failedCheck = "unit" }
        #expect(BoardCardState.needs(failing, now: now)?.opens == .ticket)
        #expect(BoardCardState.needs(failing, now: now)?.text == "unit failing")
        let ready = task("awaiting_ship", stage: .ship) { $0.waitingOnYou = false; $0.running = true; $0.shipWait = .init(ready: true, why: "") }
        let need = try #require(BoardCardState.needs(ready, now: now))
        #expect(need.text == "Ready to merge" && need.opens == .ticket)
    }

    @Test func aHoldWinsOverAStopWhichWinsOverThePlanGate() throws {
        let all = task("escalated") { $0.hold = "Held"; $0.reason = "r"; $0.waitingOnYou = true }
        #expect(BoardCardState.needs(all, now: now)?.text == "Held")
        let stopAndPlan = task("failed") { $0.reason = "r"; $0.waitingOnYou = true }
        #expect(BoardCardState.needs(stopAndPlan, now: now)?.text == "Stopped · r")
        let unmade = task("draft") { $0.unmade = "x"; $0.hold = "Held" }
        #expect(BoardCardState.needs(unmade, now: now)?.opens == .edit)
        var checksOverQuestion = task("awaiting_answers") { $0.waitingOnYou = true; $0.question = "q" }
        checksOverQuestion.pullRequest = pullRequest(.failing)
        #expect(BoardCardState.needs(checksOverQuestion, now: now)?.verb == "Fix")
    }

    @Test func nothingIsAskedOfYouForDoneRunningOrQueued() {
        var done = task("closed") { $0.hold = "Held" }
        done.completedAt = now
        #expect(BoardCardState.needs(done, now: now) == nil)
        #expect(BoardCardState.needs(task { $0.running = true }, now: now) == nil)
        #expect(BoardCardState.needs(task("queued") { $0.queued = true }, now: now) == nil)
        var failingWhileRunning = task { $0.running = true }
        failingWhileRunning.pullRequest = pullRequest(.failing)
        #expect(BoardCardState.needs(failingWhileRunning, now: now) == nil, "a stage at work is not a ask")
        var plain = BoardTask(number: 2, title: "x", columnId: "intake", order: 0)
        plain.machine = nil
        #expect(BoardCardState.needs(plain, now: now) == nil)
    }

    @Test func aStopOrHoldAsksEvenWhileTheStageRuns() {
        #expect(BoardCardState.needs(task { $0.running = true; $0.hold = "Held" }, now: now)?.mini == "Held")
    }

    @Test func aGateSaysItsClockAndItsMiniIsTheTimeSoFar() throws {
        let plan = try #require(BoardCardState.needs(task("awaiting_approval") { $0.waitingOnYou = true; $0.clocks = [gateClock(minutes: 52)] }, now: now))
        #expect(plan.clock == "52m of 1h" && plan.mini == "52m")
        let question = try #require(BoardCardState.needs(task("awaiting_answers") { $0.waitingOnYou = true; $0.question = "q"; $0.clocks = [gateClock(minutes: 10)] }, now: now))
        #expect(question.clock == "10m of 1h" && question.mini == "Answer")
    }

    @Test func aStoppedTicketSaysItsStageClockOnlyWhenOver() throws {
        let over = BoardMachineFacts.Clock(kind: .stage, since: now.addingTimeInterval(-3600 - 7200), limit: 3600, warn: true, overdue: true)
        let stopped = try #require(BoardCardState.needs(task("failed") { $0.reason = "r"; $0.clocks = [over] }, now: now))
        #expect(stopped.clock == "over by 2h")
        let within = BoardMachineFacts.Clock(kind: .stage, since: now.addingTimeInterval(-600), limit: 3600, warn: false, overdue: false)
        #expect(BoardCardState.needs(task("failed") { $0.reason = "r"; $0.clocks = [within] }, now: now)?.clock == nil)
    }

    // MARK: line

    @Test func theLineSaysEachKindOnce() throws {
        let working = try #require(BoardCardState.line(task { $0.running = true; $0.activity = .init(label: "Rebasing onto main", at: nil); $0.phase = .init(n: 3, of: 7, name: "x") }))
        #expect(working.kind == .working && working.text == "Rebasing onto main" && working.short == "Building" && working.phase == .init(n: 3, of: 7))

        let plainWork = try #require(BoardCardState.line(task { $0.running = true; $0.phase = .init(n: 3, of: 7, name: "x") }))
        #expect(plainWork.text == "Building · 3/7" && plainWork.phase?.of == 7)
        #expect(BoardCardState.line(task { $0.running = true })?.text == "Building")
        #expect(BoardCardState.line(task { $0.running = true; $0.phase = .init(n: 0, of: 0, name: "") })?.phase == nil)

        let queued = try #require(BoardCardState.line(task("queued") { $0.queued = true }))
        #expect(queued.kind == .queued && queued.text == "Waits for a free slot" && queued.short == "Waits for a free slot")

        let watching = try #require(BoardCardState.line(task("awaiting_ship", stage: .ship) { $0.running = true; $0.shipWait = .init(ready: false, why: "CI running") }))
        #expect(watching.kind == .watching && watching.text == "Watching · CI running" && watching.short == "Watching CI")
        #expect(BoardCardState.line(task("awaiting_ship", stage: .ship) { $0.running = true })?.text == "Watching · the pull request")

        let session = try #require(BoardCardState.line(task { $0.session = .init(id: "s", agent: "Claude Code", status: "working", summary: "Editing") }))
        #expect(session.kind == .session && session.text == "Claude Code · Editing" && session.short == "Claude Code")
        #expect(BoardCardState.line(task { $0.session = .init(id: "s", agent: "Codex", status: "idle") })?.text == "Codex · idle")

        let saving = try #require(BoardCardState.line(task("draft") { $0.isPending = true }))
        #expect(saving.kind == .saving && saving.text == "Being saved")
    }

    @Test func theLineIsNilWhenDoneAskingOrIdle() {
        var done = task { $0.running = true }
        done.completedAt = now
        #expect(BoardCardState.line(done) == nil)
        #expect(BoardCardState.line(task { $0.running = true; $0.hold = "Held" }) == nil)
        #expect(BoardCardState.line(task("draft")) == nil)
    }

    @Test func theMovedHelpersKeepTheirBodies() {
        #expect(BoardCardState.phase(task { $0.phase = .init(n: 2, of: 4, name: "Merge") })?.name == "Merge")
        #expect(BoardCardState.activityLine(task { $0.activity = .init(label: "Rebasing", at: nil) }) == "Rebasing")
        #expect(BoardCardState.isWatching(task("awaiting_ship") { $0.running = true }))
        #expect(!BoardCardState.isWatching(task("awaiting_ship") { $0.running = true; $0.activity = .init(label: "x", at: nil) }))
        #expect(BoardCardState.criteriaChip(task { $0.criteriaDone = 4; $0.criteriaTotal = 4 }.machine!) == "4/4 criteria")
        #expect(BoardCardState.checksChip(failed: 2, first: "unit") == "unit + 1 failing")
    }

    // MARK: chips

    private let all: Set<String> = ["labels", "size", "estimate", "due", "day", "criteria", "subtasks", "comments", "parts", "waits", "jira", "source", "changes", "tests", "spend", "worked", "engine", "retries"]

    private func texts(_ t: BoardTask, _ properties: Set<String>? = nil, size: BoardViewOptions.CardSize = .standard, waitsFor: [String] = [], dueDates: Bool = true) -> [String] {
        BoardCardState.chips(t, properties: properties ?? all, size: size, waitsFor: waitsFor, dueDates: dueDates, now: now).map(\.text)
    }

    @Test func chipsComeInTheStudysOrder() {
        var t = task("verifying", stage: .verify) {
            $0.labels = [.init(name: "api", hue: 1)]; $0.size = "M"; $0.criteriaDone = 2; $0.criteriaTotal = 4
            $0.subtasks = 3; $0.subtasksDone = 1; $0.comments = 2; $0.part = .init(n: 2, of: 3)
            $0.diff = .init(added: 212, removed: 38); $0.tests = .init(passed: 41, total: 44)
            $0.spentUsd = 2.1; $0.workedMs = 3_600_000; $0.engines = ["Claude Code", "Codex"]; $0.retries = 2; $0.suggestion = "Try 2h"
        }
        t.estimateMinutes = 45
        t.jira = JiraLink(key: "ORB-1", url: "https://x")
        t.source = .github
        t.rolledCount = 1
        #expect(texts(t, waitsFor: ["ORB-79", "ORB-80"]) == ["api", "M", "45m", "2/4", "1/3 subtasks", "2", "part 2 of 3", "after ORB-79 +1", "ORB-1", "GitHub",
                                                            "+212 −38", "41/44", "$2.10", "1h worked", "Claude Code + Codex", "2 retries", "Try 2h", "Rolled over"])
    }

    @Test func compactHasNoChips() {
        #expect(texts(task { $0.size = "M" }, size: .compact).isEmpty)
    }

    @Test func labelsAreTwoOnStandardAndAllOnDetailedWithAPlusForTheRest() {
        let t = task { $0.labels = (1...4).map { .init(name: "l\($0)", hue: $0) } }
        #expect(texts(t, ["labels"]) == ["l1", "l2", "+2"])
        #expect(BoardCardState.chips(t, properties: ["labels"], size: .standard, now: now).last?.property == "labels+")
        #expect(texts(t, ["labels"], size: .detailed) == ["l1", "l2", "l3", "l4"])
        #expect(BoardCardState.chips(t, properties: ["labels"], size: .standard, now: now).first?.hue == 1)
    }

    @Test func aLabelTheMachineDoesNotKnowComesFromTheTicketWithItsHue() {
        var t = task()
        t.labels = ["ui"]
        let chips = BoardCardState.chips(t, properties: ["labels"], size: .standard, labelHues: ["ui": 5], now: now)
        #expect(chips.map(\.text) == ["ui"] && chips.first?.hue == 5)
    }

    @Test func spendIsNotSaidInIntakeOrAtZero() {
        #expect(texts(task("draft", stage: .intake) { $0.spentUsd = 1 }, ["spend"]).isEmpty)
        #expect(texts(task { $0.spentUsd = 0 }, ["spend"]).isEmpty)
        #expect(texts(task { $0.spentUsd = 1 }, ["spend"]) == ["$1.00"])
    }

    @Test func testsFailWhenNotAllPassedAndChangesCarryTheirCounts() {
        let t = task { $0.tests = .init(passed: 41, total: 44); $0.diff = .init(added: 2, removed: 1) }
        let chips = BoardCardState.chips(t, properties: ["tests", "changes"], size: .standard, now: now)
        #expect(chips.map(\.look) == [.changes(added: 2, removed: 1), .failing])
        #expect(BoardCardState.chips(task { $0.tests = .init(passed: 3, total: 3) }, properties: ["tests"], size: .standard, now: now).first?.look == .plain)
    }

    @Test func aPropertyThatIsOffMakesNoChip() {
        let t = task { $0.size = "M"; $0.comments = 4 }
        #expect(texts(t, ["comments"]) == ["4"])
        #expect(texts(t, []).isEmpty)
    }

    @Test func theTwoChipsThatAreNotPropertiesShowWithNoneOn() {
        var t = task { $0.suggestion = "Try 2h" }
        t.rolledCount = 2
        #expect(texts(t, []) == ["Try 2h", "Rolled 2×"])
        t.completedAt = now
        #expect(texts(t, []) == ["Try 2h"])
    }

    @Test func criteriaShowOnlyOnceSomePassed() {
        #expect(texts(task { $0.criteriaDone = 0; $0.criteriaTotal = 5 }, ["criteria"]).isEmpty)
        #expect(texts(task { $0.criteriaDone = 5; $0.criteriaTotal = 5 }, ["criteria"]) == ["5/5"])
    }

    @Test func noDueChipWhenDueDatesAreOff() {
        var t = task()
        t.dueAt = now
        #expect(texts(t, ["due"]) == ["Due today"])
        #expect(texts(t, ["due"], dueDates: false).isEmpty)
    }

    @Test func aPlannedDayIsSaidShort() {
        let cal = Calendar.current
        let today = BoardLogic.dayKey(now)
        #expect(BoardCardState.plannedText(day: today, startMinute: 840, today: today) == "Today 14:00")
        #expect(BoardCardState.plannedText(day: today, startMinute: nil, today: today) == "Today")
        let later = BoardLogic.dayKey(cal.date(byAdding: .day, value: 3, to: now)!)
        let weekday = { () -> String in let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EEE"; return f.string(from: cal.date(byAdding: .day, value: 3, to: self.now)!) }()
        #expect(BoardCardState.plannedText(day: later, startMinute: 840, today: today) == "\(weekday) 14:00")
        #expect(BoardCardState.plannedText(day: later, startMinute: nil, today: today) == weekday)
        var t = task()
        t.day = today
        t.startMinute = 840
        #expect(texts(t, ["day"]) == ["Today 14:00"])
    }

    @Test func aTicketWithNoEngineChosenHasNoEngineChip() {
        #expect(texts(task { $0.engines = [] }, ["engine"]).isEmpty)
        #expect(texts(task { $0.engines = nil }, ["engine"]).isEmpty)
        #expect(texts(task { $0.retries = 1 }, ["retries"]) == ["1 retry"])
    }
}
