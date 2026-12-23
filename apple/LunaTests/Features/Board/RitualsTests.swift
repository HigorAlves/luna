import Testing
import Foundation
import SwiftData
@testable import Luna
import LunaCore
import LunaDesign
@testable import BuddyEngine

/// The Luna UI Study's Rituals: which ritual the hour offers, when Today
/// prompts, the buddy's question at each step, where a card moves on, and the
/// notch going quiet once the day is shut down.
struct RitualsTests {
    /// Thursday 30 October 2026.
    let today = "2026-10-30"

    private func task(_ n: Int, _ column: String = BoardStage.intake.rawValue) -> BoardTask {
        BoardTask(number: n, title: "Task \(n)", columnId: column, order: Double(n))
    }

    @Test func theBandOffersTheRitualThatFitsTheHourOnce() {
        var s = BoardSettings()
        s.shutdownAt = 18 * 60
        #expect(Rituals.offered(s, today: today, minute: 8 * 60) == .planning, "the morning, until noon")
        #expect(Rituals.offered(s, today: today, minute: 14 * 60) == nil, "nothing between")
        #expect(Rituals.offered(s, today: today, minute: 18 * 60 + 30) == .shutdown)
        s.plannedOn = today
        #expect(Rituals.offered(s, today: today, minute: 8 * 60) == nil, "planned today: not offered again")
        s.shutDownOn = today
        #expect(Rituals.offered(s, today: today, minute: 19 * 60) == nil)
        s.rituals = false; s.plannedOn = nil; s.shutDownOn = nil
        #expect(Rituals.offered(s, today: today, minute: 8 * 60) == nil, "rituals off")
    }

    @Test func todayPromptsFromTheRitualHourUntilItIsDoneOrPutOff() {
        var s = BoardSettings()
        s.planningAt = 9 * 60; s.shutdownAt = 18 * 60
        #expect(Rituals.prompt(s, today: today, minute: 8 * 60 + 59) == nil, "not before the planning hour")
        #expect(Rituals.prompt(s, today: today, minute: 9 * 60) == .planning)
        #expect(Rituals.prompt(s, today: today, minute: 12 * 60) == nil, "the morning's ends at noon")
        #expect(Rituals.prompt(s, today: today, minute: 18 * 60) == .shutdown)
        s.plannedOn = today; s.shutDownOn = today
        #expect(Rituals.prompt(s, today: today, minute: 10 * 60) == nil && Rituals.prompt(s, today: today, minute: 19 * 60) == nil)
        s.plannedOn = "2026-10-29"
        #expect(Rituals.prompt(s, today: today, minute: 10 * 60) == .planning, "yesterday's doesn't count")
    }

    @Test func aCardMovesOnToAWorkdayAndTheWeekIsTheNextSeven() {
        #expect(Rituals.nextWorkday(after: "2026-10-30") == "2026-11-02", "Friday's next is Monday")
        #expect(Rituals.nextWorkday(after: "2026-10-27") == "2026-10-28")
        #expect(Rituals.dayName(today, today: today) == "Today" && Rituals.dayName("2026-10-31", today: today) == "Tomorrow")
        #expect(Rituals.week(from: "2026-11-01").first == "2026-11-01" && Rituals.week(from: "2026-11-01").count == 7)
        var b = Board()
        b.settings.workdayMinutes = 60
        var a = task(1); a.day = "2026-11-02"; a.estimateMinutes = 90
        var c = task(2); c.day = today; c.estimateMinutes = 30
        b.tasks = [a, c]
        #expect(Rituals.overThisWeek(b, today: today)?.day == "2026-11-02", "Monday is over, today fits")
    }

    @Test func whatTheAgentsDidIsTheDaysRunsAndSpend() {
        let cal = Calendar.current
        let day = cal.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 11))!
        var t = task(1)
        var r = BoardRun(id: UUID(), agentSessionId: nil, kind: .claudeCode, startedAt: day)
        r.spend = [BoardSpend(at: day, usd: 1.5), BoardSpend(at: day.addingTimeInterval(-86400), usd: 9)]
        t.runs = [r, BoardRun(id: UUID(), agentSessionId: nil, kind: .codex, startedAt: day.addingTimeInterval(-86400))]
        var b = Board(); b.tasks = [t]
        let a = Rituals.agents(b, day: today)
        #expect(a.runs == 1 && a.usd == 1.5)
    }

    @Test func startTheDayOffersTheFirstBlockNotOverYet() {
        var b = Board()
        var early = task(1); early.day = today; early.startMinute = 9 * 60; early.estimateMinutes = 30
        var next = task(2); next.day = today; next.startMinute = 11 * 60
        var later = task(3); later.day = today; later.startMinute = 14 * 60
        b.tasks = [later, early, next]
        #expect(Rituals.firstBlock(b, today: today, minute: 10 * 60)?.number == 2, "the 9:00 block is over")
        #expect(Rituals.firstBlock(b, today: today, minute: 8 * 60)?.number == 1)
        #expect(Rituals.firstBlock(b, today: today, minute: 20 * 60) == nil)
    }

    @Test func theBuddyAsksEachStepsQuestion() {
        var done = task(1); done.completedAt = Date(); done.actualSeconds = 90 * 60
        let review = Rituals.Review(done: [done], missed: [task(2), task(3)], actualMinutes: 90, byLabel: [])
        let busy = Rituals.reviewLine(review)
        #expect(busy.question.contains("1 done") && busy.question.contains("1h 30m"))
        #expect(busy.detail.contains("2"), "it counts what was missed")
        #expect(Rituals.reviewLine(Rituals.Review(done: [], missed: [], actualMinutes: 0, byLabel: [])).question != busy.question, "a quiet day reads differently")
        #expect(Rituals.chooseLine(limit: 360, meetings: 3, meetingMinutes: 105).detail.contains("1h 45m"))
        let full = Rituals.fitLine(over: ("2026-10-31", 435, 360), today: today, limit: 360)
        #expect(Rituals.fitLine(over: nil, today: today, limit: 360).question != full.question)
        #expect(full.question.contains("Tomorrow"), "it names the day that is over")
        #expect(Rituals.didLine(review).question.contains("1 done") && Rituals.didLine(review).question.contains("1h 30m"))
        #expect(Rituals.timeboxLine(untimed: 2).question.contains("2"))
        #expect(Rituals.leftLine(left: 2, tomorrow: .init(planned: 220, limit: 360)).question.contains("2"))
        #expect(!Rituals.leftLine(left: 1, tomorrow: .init(planned: 220, limit: 360)).question.contains("1"), "one is said in words, in the singular")
        let tomorrow = Rituals.tomorrowLine(day: "2026-10-31", today: today, capacity: .init(planned: 220, limit: 360), meetings: 1, planningAt: 9 * 60)
        #expect(tomorrow.question.contains("3h 40m") && tomorrow.detail.contains("9:00"))
    }

    @Test func aDoneOrPutOffRitualIsNotSaidAgainAndShutdownQuietsThePlan() {
        let cal = Calendar.current
        let at = cal.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 9))!
        var b = Board()
        var t = task(1); t.day = today; t.startMinute = 10 * 60
        b.tasks = [t]
        #expect(PlanClock.nudge(for: .init(at: at, kind: .planning), board: b, now: at)?.kind == .planning)
        b.settings.plannedOn = today
        #expect(PlanClock.nudge(for: .init(at: at, kind: .planning), board: b, now: at) == nil, "planned today")
        let ten = at.addingTimeInterval(3600)
        #expect(PlanClock.nudge(for: .init(at: ten, kind: .timeboxStarts(t.id)), board: b, now: ten)?.kind == .timebox)
        b.settings.shutDownOn = today
        #expect(PlanClock.nudge(for: .init(at: ten, kind: .timeboxStarts(t.id)), board: b, now: ten) == nil, "shut down: quiet")
        #expect(PlanClock.nudge(for: .init(at: ten, kind: .shutdown), board: b, now: ten) == nil)
    }

    @Test func aPutOffShutdownIsNotAskedAgainButTheDayStillSpeaks() {
        let cal = Calendar.current
        let at = cal.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 18))!
        var b = Board()
        var t = task(1); t.day = today; t.startMinute = 18 * 60 + 30
        b.tasks = [t]
        #expect(PlanClock.nudge(for: .init(at: at, kind: .shutdown), board: b, now: at)?.kind == .shutdown)
        b.settings.shutDownSkippedOn = today
        #expect(PlanClock.nudge(for: .init(at: at, kind: .shutdown), board: b, now: at) == nil, "put off: not asked again today")
        #expect(PlanClock.nudge(for: .init(at: at, kind: .timeboxStarts(t.id)), board: b, now: at)?.kind == .timebox, "put off is not shut down")
    }

    @Test func aPutOffDayHidesThePromptAndTheOfferButIsNotPlanned() {
        var s = BoardSettings()
        s.planningAt = 9 * 60; s.shutdownAt = 18 * 60
        s.planSkippedOn = today
        #expect(Rituals.offered(s, today: today, minute: 10 * 60) == nil && Rituals.prompt(s, today: today, minute: 10 * 60) == nil)
        #expect(s.plannedOn == nil, "put off is not done")
        s.shutDownSkippedOn = today
        #expect(Rituals.offered(s, today: today, minute: 19 * 60) == nil && Rituals.prompt(s, today: today, minute: 19 * 60) == nil)
        s.planSkippedOn = "2026-10-29"
        #expect(Rituals.prompt(s, today: today, minute: 10 * 60) == .planning, "yesterday's put-off does not count")
    }

    @Test func aPutOffPlanningDropsItsLineAndAPutOffShutdownKeepsTheTimebox() {
        let now = Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 10))!
        var b = Board()
        var t = task(1); t.day = today; t.startMinute = 11 * 60
        b.tasks = [t]
        let planning = PlanNudge(kind: .planning, text: "", day: today)
        let timebox = PlanNudge(kind: .timebox, text: "", taskId: t.id, day: today)
        b.settings.planSkippedOn = today
        #expect(!PlanSay.matters(planning, board: b, today: today, now: now))
        b.settings.shutDownSkippedOn = today
        #expect(!PlanSay.matters(PlanNudge(kind: .shutdown, text: "", day: today), board: b, today: today, now: now))
        #expect(PlanSay.matters(timebox, board: b, today: today, now: now), "a put-off shutdown does not quiet the plan")
        b.settings.shutDownOn = today
        #expect(!PlanSay.matters(timebox, board: b, today: today, now: now))
    }

    @Test func theStepsSkipFitTheDayWhenTheDayFits() {
        #expect(Rituals.steps(.planning) == ["Look back", "Choose today", "Fit the day", "Timebox"])
        #expect(Rituals.next(after: 1, of: .planning, skipsFit: true) == 3, "Choose today to Timebox")
        #expect(Rituals.next(after: 1, of: .planning, skipsFit: false) == 2)
        #expect(Rituals.back(before: 3, of: .planning, skipsFit: true) == 1)
        #expect(Rituals.back(before: 3, of: .planning, skipsFit: false) == 2)
        #expect(Rituals.next(after: 3, of: .planning, skipsFit: true) == nil && Rituals.back(before: 0, of: .planning, skipsFit: false) == nil)
        #expect(Rituals.nextTitle(after: 1, of: .planning, skipsFit: true) == "Timebox")
        #expect(Rituals.nextTitle(after: 3, of: .planning, skipsFit: true) == "Start the day")
        #expect(Rituals.nextTitle(after: 2, of: .shutdown, skipsFit: false) == "Shut down")
        #expect(Rituals.nextTitle(after: 0, of: .shutdown, skipsFit: false) == "What's left")
        #expect(Rituals.next(after: 1, of: .shutdown, skipsFit: true) == 2, "Shut down has no Fit the day")
        #expect(Rituals.skipsFit(.init(tasks: 300, workday: 360)) && !Rituals.skipsFit(.init(tasks: 380, workday: 360)))
        #expect(Rituals.fitsWords(.init(tasks: 315, workday: 360)) == "Fits · 45m free")
    }

    @Test func theFootersHintAndTheTraysPromptUseTheStudysWords() {
        var b = Board()
        var t = task(1); t.day = today; t.startMinute = 10 * 60
        b.tasks = [t]
        #expect(Rituals.hint(.planning, step: 3, board: b, today: today, minute: 9 * 60)
                == "Start the day offers Focus on Task 1 at \(TodayPlan.clock(10 * 60)), in the notch.")
        #expect(Rituals.hint(.planning, step: 3, board: Board(), today: today, minute: 9 * 60) == "Changes are saved as you go.")
        #expect(Rituals.promptWords(.planning, onDay: 5, untimed: 5, open: 5, shutdownAt: 18 * 60) == "Good morning. 5 tasks are on today, and none has a time yet.")
        #expect(Rituals.promptWords(.planning, onDay: 5, untimed: 2, open: 5, shutdownAt: 18 * 60) == "Good morning. 5 tasks are on today, 2 with no time yet.")
        #expect(Rituals.promptWords(.shutdown, onDay: 5, untimed: 0, open: 2, shutdownAt: 18 * 60) == "Your day ended at \(TodayPlan.clock(18 * 60)). 2 tasks are left.")
    }

    @Test func settingsReadOldBoardsWithoutTheRitualDays() throws {
        let s = try JSONDecoder().decode(BoardSettings.self, from: Data("{}".utf8))
        #expect(s.plannedOn == nil && s.shutDownOn == nil)
    }
}

/// Moving on from a ritual: a card leaves its time, and a later day counts as rolled.
@MainActor
struct RitualsStoreTests {
    private func make() -> BoardStore {
        BoardStore(folders: ProjectFolders(defaults: nil), now: { Date() })
    }

    @Test func movingOnClearsTheTimeAndCountsARoll() {
        let store = make()
        let t = store.addTask(title: "Left", day: "2026-10-30", startMinute: 600)
        store.moveOn(t.id, to: "2026-10-31")
        #expect(store.task(t.id)?.day == "2026-10-31" && store.task(t.id)?.startMinute == nil && store.task(t.id)?.rolledCount == 1)
        store.moveOn(t.id, to: nil)
        #expect(store.task(t.id)?.day == nil && store.task(t.id)?.rolledCount == 1, "off its day is no roll")
        store.markPlanned(on: "2026-10-30"); store.markShutDown(on: "2026-10-30")
        #expect(store.board.settings.plannedOn == "2026-10-30" && store.board.settings.shutDownOn == "2026-10-30")
    }
}
