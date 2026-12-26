import Testing
import SwiftUI
import Foundation
@testable import Luna
import LunaCore
import LunaDesign

/// The decisions the rituals' views make: each step's rows, the Move menu, what the keys do to the focused row,
/// the band's pills, Next's words and what Finish writes. 2026-12-23 is a Wednesday.
@MainActor
struct RitualViewTests {
    private static let today = "2026-12-23"
    /// A Monday: its three workdays stop before next Monday, so Next week has its own row.
    private static let monday = "2026-12-21"

    private func task(_ n: Int, day: String? = nil, stage: BoardStage = .plan, estimate: Int? = nil, done: Bool = false) -> BoardTask {
        var t = BoardTask(number: n, title: "Task \(n)", columnId: stage.rawValue, order: Double(n))
        t.day = day
        t.estimateMinutes = estimate
        if done { t.completedAt = Date() }
        return t
    }

    private func wire(_ t: BoardTask) -> String { t.id.uuidString.lowercased() }

    private func board(_ tasks: [BoardTask]) -> Board {
        var b = Board()
        b.tasks = tasks
        return b
    }

    private func context(_ b: Board, running: Set<UUID> = []) -> RitualContext {
        RitualContext(board: b, today: Self.today, minute: 9 * 60, running: running, selected: nil, events: { _ in [] },
                      calendarOn: false, summary: { _ in nil }, spentLast24h: nil,
                      card: { _, _ in AnyView(EmptyView()) }, timeline: { _ in AnyView(EmptyView()) }, onSelect: { _ in })
    }

    /// A card rollover put on today from yesterday: Look back's carried row.
    private func carried(_ n: Int, onToday: Bool = false) -> BoardTask {
        var t = task(n, day: onToday ? Self.today : "2026-12-22")
        t.lastRoll = BoardRoll(from: "2026-12-22", onto: Self.today)
        return t
    }

    // MARK: Each step's rows

    @Test func planningStepsWalkTheirOwnRows() {
        let carriedCard = carried(1)
        #expect(RitualPlanStep.rowIds(step: 0, ctx: context(board([carriedCard, task(9, day: Self.today)]))) == [wire(carriedCard)],
                "Look back: what rollover carried")

        let notPlannedPlan = task(2)
        let notPlannedIntake = task(3, stage: .intake)
        let small = task(4, day: Self.today, estimate: 30)
        let big = task(5, day: Self.today, estimate: 90)
        let finished = task(6, day: Self.today, estimate: 120, done: true)
        let ctx = context(board([notPlannedIntake, notPlannedPlan, small, big, finished]))
        #expect(RitualPlanStep.rowIds(step: 1, ctx: ctx).prefix(2) == [wire(notPlannedPlan), wire(notPlannedIntake)],
                "Choose today: Not planned by stage, Plan first")
        #expect(RitualPlanStep.rowIds(step: 1, ctx: ctx).suffix(from: 2).contains(wire(small)), "then the day's own cards")
        #expect(RitualPlanStep.rowIds(step: 2, ctx: ctx).prefix(2) == [wire(big), wire(small)], "Fit the day: largest first")
        #expect(!RitualPlanStep.rowIds(step: 2, ctx: ctx).contains(wire(finished)), "a done card is not on the list to fit")
        #expect(RitualPlanStep.rowIds(step: 3, ctx: ctx).isEmpty, "Timebox has no rows to walk")
    }

    @Test func shutdownWalksOnlyWhatIsLeftAndNotRunning() {
        let here = task(1, day: Self.today)
        let working = task(2, day: Self.today)
        let finished = task(3, day: Self.today, done: true)
        let ctx = context(board([here, working, finished]), running: [working.id])
        #expect(RitualShutStep.rowIds(step: 1, ctx: ctx) == [wire(here)])
        #expect(RitualShutStep.rowIds(step: 0, ctx: ctx).isEmpty && RitualShutStep.rowIds(step: 2, ctx: ctx).isEmpty)
    }

    // MARK: The Move menu

    private func targets(_ b: Board = Board()) -> [RitualDays.MoveTarget] {
        RitualDays.moveTargets(from: Self.monday, today: Self.monday, board: b, events: { _ in nil }, calendar: false)
    }

    @Test func theMoveMenuListsDaysWithFreeTimeThenNextWeekAndNotPlanned() {
        let rows = MoveControl.menuRows(targets: targets(), verbs: [])
        #expect(rows.count == 5, "three workdays, Next week, Not planned")
        #expect(rows.first?.title.hasPrefix("Tomorrow") == true)
        #expect(rows.prefix(3).allSatisfy { $0.detail == "6h free" }, "each day says its free time")
        #expect(rows.suffix(2).map(\.title) == ["Next week", "Not planned"])
        #expect(rows.suffix(2).allSatisfy { $0.detail == nil })
        #expect(rows.last?.id == "none")
        #expect(!rows.contains { $0.title == "Done" || $0.title.hasPrefix("Cancel") }, "never Done; no Cancel without the machine's say")
    }

    @Test func aDayAlreadyOverSaysHowMuchOver() {
        let tomorrow = BoardLogic.day(Self.monday, plus: 1)
        let full = board([task(1, day: tomorrow, estimate: 420)])
        #expect(MoveControl.menuRows(targets: targets(full), verbs: []).first?.detail == "1h over")
    }

    @Test func cancelIsInTheMenuOnlyWhenTheMachinesVerbsAllowIt() {
        let withCancel = MoveControl.menuRows(targets: targets(), verbs: [.cancel])
        #expect(withCancel.last?.id == "cancel" && withCancel.last?.title == "Cancel…" && withCancel.last?.caution == true)
        #expect(withCancel.count == 6)
        for verbs in [[], [BoardBulk.Verb.start, .priority, .labels]] {
            #expect(!MoveControl.menuRows(targets: targets(), verbs: verbs).contains { $0.id == "cancel" })
        }
        let done = task(1, day: Self.today, done: true)
        #expect(!BoardBulk.verbs([done], board: board([done])).contains(.cancel), "a done card is not cancelled")
        let plain = task(2, day: Self.today)
        #expect(!BoardBulk.verbs([plain], board: board([plain])).contains(.cancel), "no verb the machine did not say")
    }

    @Test func aMenuRowsIdSaysWhatPickingItDoes() {
        #expect(MoveControl.pick("cancel") == .cancel)
        #expect(MoveControl.pick("none") == .notPlanned)
        #expect(MoveControl.pick("2026-12-24") == .day("2026-12-24"))
    }

    // MARK: The keys on the focused row

    @Test func mOpensTheMoveMenuOfTheFocusedRowOnEveryStepWithAMenu() {
        let a = task(1, day: Self.today)
        let ctx = context(board([carried(2), a]))
        for step in 0...2 {
            #expect(RitualPlanStep.effect(of: .move, on: wire(a), step: step, ctx: ctx) == .openMenu(wire(a)))
        }
        #expect(RitualShutStep.effect(of: .move, on: wire(a), step: 1, ctx: ctx) == .openMenu(wire(a)))
        #expect(RitualShutStep.effect(of: .move, on: wire(a), step: 0, ctx: ctx) == nil, "What you did has no menu")
    }

    @Test func returnTakesTheFocusedRowsDefaultOnEachStep() {
        let rolled = carried(1)
        let onToday = carried(2, onToday: true)
        let mine = task(3, day: Self.today, estimate: 30)
        let ctx = context(board([rolled, onToday, mine]))
        #expect(RitualPlanStep.effect(of: .primary, on: wire(rolled), step: 0, ctx: ctx) == .moveToDay(rolled), "Look back: On today")
        #expect(RitualPlanStep.effect(of: .primary, on: wire(onToday), step: 0, ctx: ctx) == nil, "already there")
        #expect(RitualPlanStep.effect(of: .primary, on: wire(mine), step: 2, ctx: ctx) == .moveToFirstTarget(mine), "Fit the day: Move")
        #expect(RitualPlanStep.effect(of: .primary, on: wire(mine), step: 1, ctx: ctx) == nil, "Choose today has no default")
        #expect(RitualPlanStep.effect(of: .primary, on: "unknown", step: 2, ctx: ctx) == nil)
    }

    @Test func chooseTodaysKeysAddTakeOffAndEstimate() {
        let pool = task(1)
        let open = task(2, day: Self.today)
        let finished = task(3, day: Self.today, done: true)
        let ctx = context(board([pool, open, finished]))
        #expect(RitualPlanStep.effect(of: .today, on: wire(pool), step: 1, ctx: ctx) == .add(pool))
        #expect(RitualPlanStep.effect(of: .today, on: wire(open), step: 1, ctx: ctx) == nil, "t adds from Not planned only")
        #expect(RitualPlanStep.effect(of: .off, on: wire(open), step: 1, ctx: ctx) == .moveOff(open))
        #expect(RitualPlanStep.effect(of: .off, on: wire(pool), step: 1, ctx: ctx) == nil)
        #expect(RitualPlanStep.effect(of: .estimate(60), on: wire(open), step: 1, ctx: ctx) == .estimate(open, 60))
        #expect(RitualPlanStep.effect(of: .estimate(60), on: wire(finished), step: 1, ctx: ctx) == nil, "a done card is not estimated")
        #expect(RitualPlanStep.effect(of: .today, on: wire(pool), step: 3, ctx: ctx) == nil, "Timebox takes no row keys")
    }

    @Test func shutdownReturnSendsTheFocusedRowToTomorrowAndNothingElseActs() {
        let here = task(1, day: Self.today)
        let working = task(2, day: Self.today)
        let ctx = context(board([here, working]), running: [working.id])
        #expect(RitualShutStep.effect(of: .primary, on: wire(here), step: 1, ctx: ctx) == .sendTomorrow(here))
        #expect(RitualShutStep.effect(of: .primary, on: wire(working), step: 1, ctx: ctx) == nil, "the machine keeps going")
        #expect(RitualShutStep.effect(of: .primary, on: wire(here), step: 0, ctx: ctx) == nil)
        for key in [RitualRowKey.today, .off, .estimate(30)] {
            #expect(RitualShutStep.effect(of: key, on: wire(here), step: 1, ctx: ctx) == nil, "m and return are the only row keys here")
        }
    }

    // MARK: The band's pills

    @Test func aSkippedFitTheDayReadsAsPassedAndSaysItFit() {
        let fits = TodayPlan.Load(tasks: 60, workday: 360)
        func pill(_ i: Int, step: Int, skips: Bool, _ ritual: BoardNavigator.Ritual = .planning) -> RitualView<EmptyView>.Pill {
            RitualView<EmptyView>.pill(i, named: Rituals.steps(ritual)[i], step: step, ritual: ritual, skipsFit: skips, load: fits)
        }
        let skipped = pill(2, step: 3, skips: true)
        #expect(skipped.passed && skipped.skipped)
        #expect(skipped.title == "Fit the day · Fits · 5h free")
        #expect(pill(2, step: 3, skips: false) == .init(passed: true, skipped: false, title: "Fit the day"), "done, not skipped")
        #expect(pill(2, step: 1, skips: true) == .init(passed: false, skipped: false, title: "Fit the day"), "not reached yet")
        #expect(pill(3, step: 3, skips: true) == .init(passed: false, skipped: false, title: "Timebox"), "the shown step is not passed")
        #expect(pill(0, step: 3, skips: true).skipped == false)
        #expect(pill(2, step: 2, skips: false, .shutdown).skipped == false && pill(1, step: 2, skips: true, .shutdown).title == "What's left")
    }

    @Test func nextSaysTheNextStepsNameAndTheLastOneFinishes() {
        func title(_ step: Int, _ ritual: BoardNavigator.Ritual, skips: Bool = false) -> String {
            Rituals.nextTitle(after: step, of: ritual, skipsFit: skips)
        }
        #expect([0, 1, 2, 3].map { title($0, .planning) } == ["Choose today", "Fit the day", "Timebox", "Start the day"])
        #expect(title(1, .planning, skips: true) == "Timebox", "past a skipped Fit the day")
        #expect([0, 1, 2].map { title($0, .shutdown) } == ["What's left", "Tomorrow", "Shut down"])
        #expect(title(1, .shutdown, skips: true) == "Tomorrow", "the skip is planning's alone")
    }

    // MARK: Finish and Not today

    private func opened(_ ritual: BoardNavigator.Ritual, step: Int) -> (BoardStore, BoardNavigator) {
        let store = BoardStore(folders: ProjectFolders(defaults: nil))
        let nav = BoardNavigator()
        nav.open(ritual, today: store.today)
        nav.ritualStep[ritual] = step
        return (store, nav)
    }

    @Test func finishingPlanningMarksTheDayPlannedAndLeaves() {
        let (store, nav) = opened(.planning, step: 3)
        RitualView<EmptyView>.finish(.planning, board: store.board, today: store.today, minute: 9 * 60, store: store, nav: nav)
        let s = store.board.settings
        #expect(s.plannedOn == store.today && s.shutDownOn == nil)
        #expect(nav.ritual == nil && nav.ritualStep[.planning] == nil, "the step is forgotten: opening again starts over")
        #expect(Rituals.prompt(s, today: store.today, minute: 9 * 60) == nil && Rituals.offered(s, today: store.today, minute: 9 * 60) == nil)
    }

    @Test func finishingShutdownMarksTheDayShutDownAndLeaves() {
        let (store, nav) = opened(.shutdown, step: 2)
        RitualView<EmptyView>.finish(.shutdown, board: store.board, today: store.today, minute: 18 * 60, store: store, nav: nav)
        let s = store.board.settings
        #expect(s.shutDownOn == store.today && s.plannedOn == nil)
        #expect(nav.ritual == nil && nav.ritualStep[.shutdown] == nil)
        #expect(Rituals.prompt(s, today: store.today, minute: 18 * 60) == nil)
    }

    @Test func notTodayOnlyPutsThePromptAwayAndMarksNothingDone() {
        let store = BoardStore(folders: ProjectFolders(defaults: nil))
        for ritual in [BoardNavigator.Ritual.planning, .shutdown] {
            store.putOff(ritual, on: store.today)
        }
        let s = store.board.settings
        #expect(s.plannedOn == nil && s.shutDownOn == nil, "the day is neither planned nor shut down")
        #expect(s.planSkippedOn == store.today && s.shutDownSkippedOn == store.today)
        #expect(Rituals.prompt(s, today: store.today, minute: 9 * 60) == nil && Rituals.prompt(s, today: store.today, minute: 19 * 60) == nil)
        #expect(Rituals.prompt(s, today: BoardLogic.day(store.today, plus: 1), minute: 9 * 60) == .planning, "tomorrow asks again")
    }
}
