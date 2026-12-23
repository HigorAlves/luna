import Testing
import SwiftUI
import Foundation
@testable import Luna
import LunaCore
import LunaDesign

/// The decisions Today's views make: when Not planned folds, how many cards the tray shows, which days take a drop,
/// the load's words, the rail's rows, the band's ritual button, the day keys and the Display menu's options.
/// 2026-12-23 is a Wednesday: the 26th and 27th are the weekend.
struct TodayViewTests {
    private static let today = "2026-12-23"

    private func task(_ n: Int, day: String? = nil) -> BoardTask {
        var t = BoardTask(number: n, title: "Task \(n)", columnId: BoardStage.plan.rawValue, order: Double(n))
        t.day = day
        return t
    }

    // MARK: Not planned

    @Test func notPlannedFoldsByTheOptionOrTheInspectorUntilOpenedByHand() {
        func folded(_ o: TodayViewOptions.NotPlanned, inspector: Bool = false, byHand: Bool = false) -> Bool {
            var options = TodayViewOptions()
            options.notPlanned = o
            return TodayView<EmptyView>.isFolded(options, inspectorOpen: inspector, openedByHand: byHand)
        }
        #expect(!folded(.show))
        #expect(folded(.fold), "the option Fold")
        #expect(folded(.show, inspector: true), "the inspector opens beside it")
        #expect(!folded(.fold, byHand: true) && !folded(.show, inspector: true, byHand: true), "opened by hand stays open")
    }

    // MARK: The tray

    @Test func theTrayShowsTwoRowsOfCardsAndShowAllOpensTheRest() {
        // 218 pt cards with a 6 pt gap, in a tray with 16 pt gutters.
        #expect(TodayTray.columns(width: 0) == 1 && TodayTray.columns(width: 100) == 1, "never under one column")
        #expect(TodayTray.columns(width: 32 + 218) == 1)
        #expect(TodayTray.columns(width: 32 + 218 * 2 + 6) == 2)
        #expect(TodayTray.columns(width: 32 + 218 * 3 + 12) == 3)

        let cards = (1...7).map { task($0) }
        #expect(TodayTray.shown(cards, columns: 3, showAll: false).map(\.number) == [1, 2, 3, 4, 5, 6])
        #expect(TodayTray.shown(cards, columns: 3, showAll: true).count == 7)
        #expect(TodayTray.shown(Array(cards.prefix(4)), columns: 3, showAll: false).count == 4)
    }

    @Test func showAllIsOfferedOnlyWhenCardsOverflowTwoRows() {
        #expect(TodayTray.showAllWords(count: 6, columns: 3, showAll: false) == nil, "two full rows need no button")
        #expect(TodayTray.showAllWords(count: 0, columns: 1, showAll: false) == nil)
        #expect(TodayTray.showAllWords(count: 7, columns: 3, showAll: false) == "Show all (7)")
        #expect(TodayTray.showAllWords(count: 7, columns: 3, showAll: true) == "Show fewer")
    }

    // MARK: The day bar

    @Test func onlyDaysAfterTodayThatAreNotWeekendsTakeADragWhileOneIsDragged() {
        let week = TodayPlan.week(of: Self.today)
        let targets = week.filter { TodayDayBar.isTarget($0, today: Self.today, dragging: true) }
        #expect(targets == ["2026-12-24", "2026-12-25"], "Thursday and Friday: not today, not the past, not the weekend")
        #expect(TodayDayBar.isTarget("2026-12-28", today: Self.today, dragging: true), "next Monday")
        #expect(!TodayDayBar.isTarget("2026-12-26", today: Self.today, dragging: true))
        #expect(!TodayDayBar.isTarget("2026-12-27", today: Self.today, dragging: true))
        #expect(!TodayDayBar.isTarget(Self.today, today: Self.today, dragging: true))
        #expect(!TodayDayBar.isTarget("2026-12-22", today: Self.today, dragging: true))
        #expect(week.allSatisfy { !TodayDayBar.isTarget($0, today: Self.today, dragging: false) }, "no card in hand, no target")
    }

    @Test func theLoadBarSaysTheTotalAgainstTheWorkday() {
        #expect(TodayLoadBar.accessibilityWords(.init(meetings: 60, tasks: 120, workday: 360)) == "3h of 6h")
        #expect(TodayLoadBar.accessibilityWords(.init(meetings: 120, tasks: 300, workday: 360)) == "7h of 6h", "over says the total, not the excess")
        #expect(TodayLoadBar.accessibilityWords(.init(meetings: 0, tasks: 45, workday: 90)) == "45m of 1h 30m")
        #expect(TodayLoadBar.accessibilityWords(.init(workday: 360)) == "0m of 6h")
    }

    // MARK: The rail

    @Test func aBlocksHeightDecidesHowManyRowsItShowsUnderItsKeyRow() {
        #expect(TimeboxRail.extraRows(minutes: 15) == 0, "a short block shows its key row alone")
        #expect(TimeboxRail.extraRows(minutes: 20) == 0)
        #expect(TimeboxRail.extraRows(minutes: 30) == 0)
        #expect(TimeboxRail.extraRows(minutes: 45) == 1)
        #expect(TimeboxRail.extraRows(minutes: 60) == 2)
        #expect(TimeboxRail.extraRows(minutes: 90) == 4)
        #expect(TimeboxRail.extraRows(minutes: 60) <= TimeboxRail.extraRows(minutes: 120), "a taller block never shows fewer")
    }

    @Test func theDropPreviewSaysFitsOnlyWhenItLandsClearOfEveryBusySpan() {
        let busy = [TodayPlan.Span(start: 10 * 60, end: 11 * 60)]
        #expect(TimeboxRail.fits(start: 9 * 60, minutes: 60, busy: busy), "ending as the meeting starts is clear")
        #expect(TimeboxRail.fits(start: 11 * 60, minutes: 30, busy: busy), "starting as it ends is clear")
        #expect(!TimeboxRail.fits(start: 9 * 60 + 30, minutes: 60, busy: busy))
        #expect(!TimeboxRail.fits(start: 10 * 60 + 15, minutes: 15, busy: busy), "inside it")
        #expect(TimeboxRail.fits(start: 10 * 60, minutes: 60, busy: []))

        #expect(TimeboxRail.previewWords(start: 14 * 60 + 15, minutes: 45, fits: true) == "14:15 – 15:00 · 45m · fits")
        #expect(TimeboxRail.previewWords(start: 14 * 60 + 15, minutes: 45, fits: false) == "14:15 – 15:00 · 45m")
    }

    // MARK: The band and the keys

    @Test func theBandsHourButtonIsTheBoardTabsAndTodaysPromptCarriesItOnToday() {
        var s = BoardSettings()
        func offered(_ minute: Int, onToday: Bool) -> Rituals.Kind? {
            BoardView.bandRitual(s, onToday: onToday, today: Self.today, minute: minute)
        }
        #expect(offered(8 * 60, onToday: false) == .planning)
        #expect(offered(19 * 60, onToday: false) == .shutdown)
        #expect(offered(13 * 60, onToday: false) == nil, "between noon and the shutdown hour the band keeps the quiet button")
        for minute in [8 * 60, 13 * 60, 19 * 60] { #expect(offered(minute, onToday: true) == nil, "on Today the band's button is the quiet one") }
        s.plannedOn = Self.today
        #expect(offered(8 * 60, onToday: false) == nil, "once planned, none")
        s.plannedOn = nil
        s.rituals = false
        #expect(offered(8 * 60, onToday: false) == nil && offered(19 * 60, onToday: false) == nil)
    }

    @Test func leftRightAndTActOnTodayAndTheOtherCardKeysDoNot() throws {
        #expect(BoardKeys.action(for: .left) == .focusLeft && BoardKeys.action(for: .right) == .focusRight)
        #expect(BoardKeys.action(for: .character("t")) == .moveToToday && BoardKeys.action(for: .character("T")) == .moveToToday)
        for key in [BoardKeys.Key.left, .right, .character("t")] {
            let action = try #require(BoardKeys.action(for: key))
            #expect(BoardKeys.worksInToday(action), "\(key) works with no card focused")
        }
        for key in [BoardKeys.Key.up, .down, .character("a"), .character("x"), .delete, .character("3")] {
            let action = try #require(BoardKeys.action(for: key))
            #expect(!BoardKeys.worksInToday(action), "\(key) would act on a card you cannot see")
        }
    }

    @Test func leftAndRightStepTheShownDayAndLandingOnTodayClearsIt() {
        let today = Self.today
        #expect(BoardView.steppedDay(from: today, today: today, forward: true) == "2026-12-24")
        #expect(BoardView.steppedDay(from: today, today: today, forward: false) == "2026-12-22")
        #expect(BoardView.steppedDay(from: "2026-12-24", today: today, forward: false) == nil, "back onto today is today itself")
        #expect(BoardView.steppedDay(from: "2026-12-22", today: today, forward: true) == nil)
        #expect(BoardView.steppedDay(from: "2026-12-31", today: today, forward: true) == "2027-01-01", "across the year's end")
    }

    // MARK: Display

    @Test func everyDisplayOptionRoundTripsThroughTodayViewOptions() throws {
        func roundTrip(_ o: TodayViewOptions) throws -> TodayViewOptions {
            try JSONDecoder().decode(TodayViewOptions.self, from: JSONEncoder().encode(o))
        }
        for v in TodayViewOptions.NotPlanned.allCases { var o = TodayViewOptions(); o.notPlanned = v; #expect(try roundTrip(o) == o) }
        for v in TodayViewOptions.Hours.allCases { var o = TodayViewOptions(); o.hours = v; #expect(try roundTrip(o) == o) }
        for v in TodayViewOptions.Weekends.allCases { var o = TodayViewOptions(); o.weekends = v; #expect(try roundTrip(o) == o) }
        for v in [true, false] {
            var o = TodayViewOptions(); o.freeTime = v; o.doneToday = !v
            #expect(try roundTrip(o) == o)
        }
        var all = TodayViewOptions()
        all.notPlanned = .fold; all.hours = .all; all.freeTime = false; all.weekends = .hide; all.doneToday = false
        #expect(try roundTrip(all) == all, "every option changed at once")
    }

    @MainActor
    @Test func theMenusChoicesAreKeptByTheStoreAndSurviveTheBoardsEncoding() throws {
        let store = BoardStore(folders: ProjectFolders(defaults: nil))
        var o = store.board.todayView
        o.notPlanned = .fold; o.weekends = .hide; o.hours = .fit
        store.setTodayView(o)
        #expect(store.board.todayView == o)
        let board = try JSONDecoder().decode(Board.self, from: JSONEncoder().encode(store.board))
        #expect(board.todayView == o)
        // TodayView folds from the same value the menu wrote.
        #expect(TodayView<EmptyView>.isFolded(board.todayView, inspectorOpen: false, openedByHand: false))
    }
}
