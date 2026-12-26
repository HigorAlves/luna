import Testing
import Foundation
@testable import Luna

/// The Today study's day: its load, its free gaps, its tray and its words.
struct TodayDayTests {
    let today = "2026-12-23"

    private func at(_ h: Int, _ m: Int = 0) -> Int { h * 60 + m }
    private func span(_ a: Int, _ b: Int) -> TodayPlan.Span { .init(start: a, end: b) }

    private func event(_ a: Int, _ b: Int, allDay: Bool = false, day: String? = nil) -> CalendarEventItem {
        let d = BoardLogic.date(ofDay: day ?? today)!
        return CalendarEventItem(id: "\(a)-\(b)", title: "Meeting", startDate: TodayPlan.date(minute: a, of: d),
                                 endDate: TodayPlan.date(minute: b, of: d), isAllDay: allDay, colorHex: nil)
    }

    private func card(_ n: Int, est: Int? = nil, day: String? = nil, start: Int? = nil, done: Bool = false, labels: [String] = []) -> BoardTask {
        var t = BoardTask(number: n, title: "Task \(n)", columnId: BoardStage.build.rawValue, labels: labels, order: Double(n))
        t.estimateMinutes = est; t.day = day ?? today; t.startMinute = start
        if done { t.completedAt = Date() }
        return t
    }

    private var board: Board {
        var b = Board()
        b.settings.workdayMinutes = 360
        b.settings.dayStartsAt = at(8)
        b.settings.dayEndsAt = at(19)
        return b
    }

    // MARK: gaps

    @Test func middayGapsStartAtNowRoundedUpAndKeepOnlyLongOnes() {
        let busy = [span(at(9, 30), at(9, 45)), span(at(10), at(10, 45)), span(at(12), at(12, 30)), span(at(12, 30), at(14)),
                    span(at(14, 30), at(15, 30)), span(at(16), at(16, 30)), span(at(16, 30), at(17))]
        let g = TodayPlan.gaps(from: at(8), to: at(19), busy: busy, now: at(12, 40))
        #expect(g == [span(at(14), at(14, 30)), span(at(15, 30), at(16)), span(at(17), at(19))])
    }

    @Test func aShortGapIsLeftOutAndOverlapsMerge() {
        let g = TodayPlan.gaps(from: at(9), to: at(12), busy: [span(at(9), at(10)), span(at(9, 30), at(11)), span(at(11, 20), at(12))], now: nil)
        #expect(g.isEmpty, "the only gap is 20 minutes")
        let h = TodayPlan.gaps(from: at(9), to: at(12), busy: [span(at(9), at(10)), span(at(9, 30), at(11))], now: nil)
        #expect(h == [span(at(11), at(12))])
    }

    @Test func anotherDayStartsAtFrom() {
        #expect(TodayPlan.gaps(from: at(8), to: at(19), busy: [span(at(9), at(10))], now: nil) == [span(at(8), at(9)), span(at(10), at(19))])
        #expect(TodayPlan.gaps(from: at(8), to: at(19), busy: [], now: at(6)) == [span(at(8), at(19))], "never before from")
        #expect(TodayPlan.gaps(from: at(8), to: at(19), busy: [], now: at(10, 1)) == [span(at(10, 15), at(19))])
    }

    @Test func busyHoldsTimedEventsTimedCardsAndFocusBlocks() {
        let tasks = [card(1, est: 60, start: at(11)), card(2, est: 60), card(3, est: nil, day: "2026-12-22", start: at(15))]
        let blocks = [BoardFocusBlock(day: today, startMinute: at(13), minutes: 45), BoardFocusBlock(day: "2026-12-24", startMinute: at(9), minutes: 30)]
        let evs = [event(at(9), at(10)), event(0, 1440, allDay: true), event(at(9), at(10), day: "2026-12-24")]
        let b = TodayPlan.busy(events: evs, tasks: tasks, blocks: blocks, day: today, snap: 15)
        #expect(Set(b.map(\.start)) == [at(9), at(11), at(13)])
        #expect(b.contains(span(at(11), at(12))) && b.contains(span(at(13), at(13, 45))))
    }

    // MARK: load

    @Test func threeMeetingsAndTasksAgainstTheWorkdayAreOver() {
        let meetings = [event(at(9), at(10)), event(at(13), at(13, 15))]
        let tasks = [card(1, est: 300), card(2, est: 5)]
        let l = TodayPlan.load(tasks, events: meetings, calendar: true, board: board)
        #expect(l.meetings == 75 && l.tasks == 305 && l.total == 380 && l.over == 20 && l.free == 0 && !l.fits)
        #expect(l.workday == 360 && l.calendar)
    }

    @Test func anAllDayEventNeverCountsAndOverlapsCountOnce() {
        let l = TodayPlan.load([], events: [event(0, 1440, allDay: true), event(at(9), at(10)), event(at(9, 30), at(10, 30))], calendar: true, board: board)
        #expect(l.meetings == 90)
    }

    @Test func aMeetingBeforeYourDayIsClipped() {
        let l = TodayPlan.load([], events: [event(at(7), at(9)), event(at(18), at(20))], calendar: true, board: board)
        #expect(l.meetings == 60 + 60)
    }

    @Test func calendarOffGivesNoMeetings() {
        let l = TodayPlan.load([card(1, est: 60)], events: [event(at(9), at(10))], calendar: false, board: board)
        #expect(l.meetings == 0 && !l.calendar && l.tasks == 60)
    }

    @Test func aCardWithNoEstimateCountsHalfAnHourAndADoneCardCounts() {
        let l = TodayPlan.load([card(1), card(2, est: 45, done: true)], events: [], calendar: true, board: board)
        #expect(l.tasks == 75)
    }

    @Test func aLabelLeftOutOfCapacityIsLeftOut() {
        var b = board
        b.labels = [BoardLabel(name: "Personal", excludedFromCapacity: true)]
        let l = TodayPlan.load([card(1, est: 60, labels: ["personal"]), card(2, est: 30)], events: [], calendar: true, board: b)
        #expect(l.tasks == 30)
    }

    // MARK: words

    @Test func overTheWorkdayOffersToFitTheDay() {
        let w = TodayPlan.loadWords(.init(meetings: 75, tasks: 305, workday: 360), fitLink: true)
        #expect(w.total == "6h 20m" && w.rest == "of 6h · 20m over" && w.over && w.fitLink && w.second == "Fit the day")
        let quiet = TodayPlan.loadWords(.init(meetings: 75, tasks: 305, workday: 360), fitLink: false)
        #expect(!quiet.fitLink && quiet.second == "1h 15m meetings · 5h 05m tasks")
    }

    @Test func underTheWorkdaySaysWhatIsFree() {
        let w = TodayPlan.loadWords(.init(meetings: 75, tasks: 225, workday: 360), fitLink: true)
        #expect(w.total == "5h" && w.rest == "of 6h · 1h free" && !w.over && !w.fitLink && w.second == "1h 15m meetings · 3h 45m tasks")
    }

    @Test func calendarOffSaysTasksOnly() {
        let w = TodayPlan.loadWords(.init(meetings: 0, tasks: 400, workday: 360, calendar: false), fitLink: true)
        #expect(w.second == "Tasks only: the calendar is off" && !w.fitLink)
    }

    // MARK: tray and timed

    @Test func aCarriedCardIsInTheTrayAndADoneUntimedCardIsLast() {
        let carried = card(1, day: "2026-12-22", start: at(10))
        let doneLoose = card(2, done: true)
        let loose = card(3)
        let timed = card(4, start: at(11))
        let all = [doneLoose, carried, timed, loose]
        #expect(TodayPlan.tray(all, day: today).map(\.number) == [1, 3, 2])
        #expect(TodayPlan.timed(all, day: today).map(\.number) == [4])
    }

    // MARK: hours

    @Test func hoursFollowTheOption() {
        let s = board.settings
        #expect(TodayPlan.hours(.day, settings: s, busy: [span(at(7, 30), at(8))]) == span(at(8), at(19)))
        #expect(TodayPlan.hours(.fit, settings: s, busy: [span(at(7, 30), at(8)), span(at(18), at(19, 20))]) == span(at(7), at(20)))
        #expect(TodayPlan.hours(.fit, settings: s, busy: []) == span(at(8), at(19)))
        #expect(TodayPlan.hours(.all, settings: s, busy: []) == span(0, 1440))
    }

    // MARK: words of the band and the toast

    @Test func theBandLineSaysCountsOnly() {
        #expect(TodayPlan.bandLine(tasks: 6, meetings: 3, calendar: true, reading: false) == "6 tasks · 3 meetings")
        #expect(TodayPlan.bandLine(tasks: 1, meetings: 0, calendar: false, reading: false) == "1 task · calendar off")
        #expect(TodayPlan.bandLine(tasks: 0, meetings: 0, calendar: true, reading: true) == "Reading the board…")
    }

    @Test func theUndoToastNamesWhatMoved() {
        #expect(TodayPlan.movedWords(["ATL-38"], to: "2026-12-24", start: nil, today: today) == "ATL-38 moved to tomorrow")
        #expect(TodayPlan.movedWords(["a", "b", "c"], to: "2026-12-25", start: nil, today: today) == "3 moved to Fri 25")
        #expect(TodayPlan.movedWords(["ATL-38"], to: nil, start: nil, today: today) == "ATL-38 taken off its day")
        #expect(TodayPlan.movedWords(["ATL-38"], to: today, start: at(14), today: today) == "ATL-38 at \(TodayPlan.clock(at(14)))")
        #expect(TodayPlan.movedWords(["a", "b", "c"], to: "2026-12-28", start: nil, today: today) == "3 moved to next week")
    }

    @Test func weekLoadsReadEachDayAndLeaveUnreadDaysToTasks() {
        var b = board
        b.tasks = [card(1, est: 60, day: "2026-12-24"), card(2, est: 30, day: "2026-12-25")]
        let days = ["2026-12-24", "2026-12-25"]
        let loads = TodayPlan.weekLoads(days, board: b, today: today,
                                        events: { $0 == "2026-12-24" ? [self.event(self.at(9), self.at(10), day: $0)] : nil }, calendar: true)
        #expect(loads["2026-12-24"]?.meetings == 60 && loads["2026-12-24"]?.tasks == 60)
        #expect(loads["2026-12-25"]?.meetings == 0 && loads["2026-12-25"]?.tasks == 30)
    }

    // MARK: clock

    @Test func aTimeRangeFollowsTheLocaleWhenGivenOne() {
        var t = card(1, est: 90, start: at(10))
        t.day = today
        #expect(TodayPlan.timeRange(t) == "10:00 – 11:30")
        #expect(TodayPlan.timeRange(t, locale: Locale(identifier: "en_GB")) == "10:00 – 11:30")
    }

    @Test func theClockFollowsTheLocale() {
        let us = TodayPlan.clock(14 * 60, locale: Locale(identifier: "en_US")).replacingOccurrences(of: "\u{202F}", with: " ")
        #expect(us == "2:00 PM")
        #expect(TodayPlan.clock(14 * 60, locale: Locale(identifier: "en_GB")) == "14:00")
        // The locale decides the leading zero; what matters is a 24-hour clock with no AM or PM.
        #expect(["9:05", "09:05"].contains(TodayPlan.clock(9 * 60 + 5, locale: Locale(identifier: "en_GB"))))
    }
}
