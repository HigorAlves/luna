import LunaMachine
import Testing
import Foundation
@testable import Luna

/// What each ritual step shows: the day summary's facts, or the Mac's own when there is none.
struct RitualDaysTests {
    let today = "2026-10-30"
    let yesterday = "2026-10-29"
    let cal = Calendar.current

    private func task(_ n: Int, day: String? = nil, estimate: Int? = nil) -> BoardTask {
        var t = BoardTask(number: n, title: "Task \(n)", columnId: BoardStage.plan.rawValue, order: Double(n))
        t.day = day; t.estimateMinutes = estimate
        return t
    }

    private func at(_ day: String, hour: Int, minute: Int = 0) -> Date {
        let p = day.split(separator: "-").compactMap { Int($0) }
        return cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: hour, minute: minute))!
    }

    private func ticket(_ t: BoardTask?, id: String? = nil, state: String? = nil, reason: String? = nil, focus: Int = 0,
                        rolledFrom: String? = nil) -> PlannerDaySummary.Ticket {
        PlannerDaySummary.Ticket(taskId: id ?? t!.id.uuidString, title: t?.title ?? "Gone",
                                 ended: state.map { .init(state: $0, at: "2026-10-29T10:05:00Z", archiveReason: reason) }, focusSeconds: focus,
                                 rolledIn: rolledFrom.map { .init(from: $0, at: "2026-10-30T06:00:00Z") })
    }

    // MARK: - Look back

    @Test func lookBackReadsTheSummariesAndTheEstimateError() {
        var a = task(1, estimate: 60), b = task(2, estimate: 49), c = task(3)
        a.rolledCount = 2; c.rolledCount = 1
        var board = Board(); board.tasks = [a, b, c]
        let todays = PlannerDaySummary(day: today, tickets: [ticket(c, rolledFrom: yesterday), ticket(a, rolledFrom: "2026-10-28")])
        let ys = PlannerDaySummary(day: yesterday, tickets: [ticket(a, state: "closed", focus: 4200), ticket(b, state: "closed", focus: 3300),
                                                             ticket(c, state: "archived", reason: "duplicate")])
        let l = RitualDays.lookBack(board, today: today, todaySummary: todays, yesterday: ys)
        #expect(l.carried.map(\.title) == ["Task 3"] && l.carried.first?.rolledCount == 1, "carried from yesterday only")
        #expect(l.done.count == 2, "closed only: an archived ticket is not done")
        #expect(l.focusSeconds == 7500 && l.estimateError == 15, "2h 05m against 1h 49m")
        #expect(RitualDays.doneWords(l) == "2h 05m focused · estimates were 15% low")
    }

    @Test func lookBackWithoutSummariesUsesTheRollAndTheCompletion() {
        var carried = task(1, day: today), done = task(2, estimate: 30), cancelled = task(3), shut = task(4, day: today)
        carried.lastRoll = BoardRoll(from: yesterday, onto: today)
        shut.lastRoll = BoardRoll(from: yesterday, onto: today); shut.completedAt = at(today, hour: 8)
        done.completedAt = at(yesterday, hour: 10); done.focusLog[yesterday] = 1200
        cancelled.completedAt = at(yesterday, hour: 11)
        cancelled.machine = BoardMachineFacts(ticketId: "t", state: "archived", words: "")
        cancelled.machine?.archiveReason = "cancelled"
        var board = Board(); board.tasks = [carried, done, cancelled, shut]
        let l = RitualDays.lookBack(board, today: today, todaySummary: nil, yesterday: nil)
        #expect(l.carried.map(\.title) == ["Task 1"], "open and rolled onto today")
        #expect(l.done.map(\.title) == ["Task 2"] && l.focusSeconds == 1200)
        #expect(l.estimateError == -33, "20m against 30m")
    }

    @Test func theDoneWordsSayOnTheMarkWithinFivePercent() {
        #expect(RitualDays.doneWords(.init(focusSeconds: 3600, estimateError: 3)) == "1h focused · estimates were on the mark")
        #expect(RitualDays.doneWords(.init(focusSeconds: 3600, estimateError: -10)) == "1h focused · estimates were 10% high")
        #expect(RitualDays.doneWords(.init(focusSeconds: 3600)) == "1h focused")
    }

    // MARK: - What you did

    @Test func didSeparatesFinishedShippedAndCancelled() {
        let day = today
        let mine = task(1, day: day), machines = task(2), dropped = task(3)
        var board = Board(); board.tasks = [mine, machines, dropped]
        let s = PlannerDaySummary(day: day, tickets: [ticket(mine, state: "closed", focus: 600), ticket(machines, state: "closed"),
                                                      ticket(dropped, state: "archived", reason: "duplicate")],
                                  totals: .init(closed: 2, archived: 1, focusSeconds: 9900, agentMs: 0, agentUsd: 4.12))
        let d = RitualDays.did(board, day: day, summary: s, spentLast24h: 9)
        #expect(d.finished.map(\.title) == ["Task 1"] && d.shipped.map(\.title) == ["Task 2"] && d.cancelled.map(\.title) == ["Task 3"])
        #expect(d.cancelled.first?.archiveReason == "duplicate")
        #expect(d.focusSeconds == 9900 && d.spentUsd == 4.12 && d.spentIsDay)
    }

    @Test func didWithoutASummaryUsesTheDaysFocusNotTheLifetimeTotal() {
        var a = task(1), b = task(2)
        a.completedAt = at(today, hour: 9); a.actualSeconds = 99_999; a.focusLog[today] = 1500
        b.completedAt = at(today, hour: 10); b.focusLog[today] = 300
        b.machine = BoardMachineFacts(ticketId: "t", state: "archived", words: "")
        b.machine?.archiveReason = "duplicate"
        var board = Board(); board.tasks = [a, b]
        let d = RitualDays.did(board, day: today, summary: nil, spentLast24h: 3.5)
        #expect(d.finished.map(\.title) == ["Task 1"] && d.cancelled.map(\.title) == ["Task 2"] && d.shipped.isEmpty)
        #expect(d.focusSeconds == 1800 && d.spentUsd == 3.5 && !d.spentIsDay)
    }

    // MARK: - What's left, move, fit, tomorrow

    @Test func aRunningCardIsWorkingNotLeft() {
        let a = task(1, day: today), b = task(2, day: today)
        var done = task(3, day: today); done.completedAt = Date()
        var board = Board(); board.tasks = [a, b, done]
        let l = RitualDays.left(board, day: today, running: [b.id])
        #expect(l.left.map(\.title) == ["Task 1"] && l.working.map(\.title) == ["Task 2"])
    }

    @Test func moveTargetsListWorkdaysThenNextWeekThenNotPlanned() {
        let wed = "2026-10-28"
        var board = Board(); board.settings.workdayMinutes = 360
        board.tasks = [task(1, day: "2026-10-29", estimate: 90), task(2, day: "2026-10-30", estimate: 420)]
        let t = RitualDays.moveTargets(from: wed, today: wed, board: board, events: { _ in nil }, calendar: false)
        // From a Wednesday the third workday is next Monday: its own row says it, so Next week is not offered twice.
        #expect(t.map(\.day) == ["2026-10-29", "2026-10-30", "2026-11-02", nil], "Saturday and Sunday are skipped")
        #expect(Set(t.map(\.id)).count == t.count, "every row has its own id")
        #expect(t[0].title.hasPrefix("Tomorrow · ") && t[0].detail == "4h 30m free" && !t[0].over)
        #expect(t[1].detail == "1h over" && t[1].over)
        #expect(t[3].title == "Not planned")
    }

    @Test func nextWeekIsOfferedWhenNoWorkdayRowReachesIt() {
        let mon = "2026-10-26"
        let t = RitualDays.moveTargets(from: mon, today: mon, board: Board(), events: { _ in nil }, calendar: false)
        #expect(t.map(\.day) == ["2026-10-27", "2026-10-28", "2026-10-29", "2026-11-02", nil])
        #expect(t[3].title == "Next week" && t[3].detail == nil)
    }

    @Test func fitRowsAreTheOpenCardsLargestFirst() {
        var done = task(4); done.completedAt = Date()
        let rows = RitualDays.fitRows([task(1, estimate: 15), task(2, estimate: 120), task(3), done], snap: 15)
        #expect(rows.map(\.number) == [2, 3, 1], "no estimate counts 30m; done is left out")
    }

    @Test func raisedWorkdayIsTheWorkdayThatFits() {
        #expect(RitualDays.raisedWorkday(.init(meetings: 75, tasks: 305, workday: 360), snap: 15) == 380)
        #expect(RitualDays.raisedWorkday(.init(meetings: 0, tasks: 361, workday: 360), snap: 15) == 365)
    }

    @Test func tomorrowHoldsItsFirstEventLoadCardsAndWhatIsDueSoon() {
        let tomorrow = "2026-10-31"
        let onIt = task(1, day: tomorrow, estimate: 60)
        var soon = task(2); soon.dueAt = at("2026-11-02", hour: 12)
        var far = task(3); far.dueAt = at("2026-11-20", hour: 12)
        var planned = task(4, day: tomorrow); planned.dueAt = at("2026-11-01", hour: 12)
        var board = Board(); board.settings.workdayMinutes = 360; board.tasks = [onIt, soon, far, planned]
        let late = CalendarEventItem(id: "b", title: "Retro", startDate: at(tomorrow, hour: 15), endDate: at(tomorrow, hour: 16), isAllDay: false, colorHex: nil)
        let first = CalendarEventItem(id: "a", title: "Planning", startDate: at(tomorrow, hour: 10), endDate: at(tomorrow, hour: 11), isAllDay: false, colorHex: nil)
        let allDay = CalendarEventItem(id: "c", title: "Away", startDate: at(tomorrow, hour: 0), endDate: at(tomorrow, hour: 23), isAllDay: true, colorHex: nil)
        let t = RitualDays.tomorrow(board, today: today, events: [late, allDay, first], calendar: true)
        #expect(t.day == tomorrow && t.firstEvent?.title == "Planning" && t.meetingCount == 2)
        #expect(t.tasks.count == 2 && t.load.meetings == 120)
        #expect(t.dueSoon.map(\.title) == ["Task 2"], "due within 3 days and not on tomorrow")
        #expect(RitualDays.tomorrowLine(t).question == "Tomorrow starts with Planning at \(TodayPlan.clock(10 * 60)).")
        #expect(RitualDays.tomorrowLine(t).detail.hasPrefix("2 meetings take 2h. 2 tasks wait, and"))
        let quiet = RitualDays.tomorrow(Board(), today: today, events: [], calendar: true)
        #expect(RitualDays.tomorrowLine(quiet).question == "Tomorrow has no meetings.")
    }

    // MARK: - The buddy's lines and the words

    @Test func eachStepSaysItsLine() {
        let one = RitualDays.Row(id: "1", task: nil, title: "A")
        let looked = RitualDays.lookBackLine(.init(carried: [one, one], done: [one, one, one]))
        #expect(looked.question == "Good morning. Yesterday you finished 3 tasks.")
        #expect(looked.detail == "2 were left. Rollover put them on today. Keep them there, or move them.")
        #expect(RitualDays.lookBackLine(.init()).question == "Good morning. Yesterday was quiet.")
        let over = TodayPlan.Load(meetings: 75, tasks: 305, workday: 360)
        #expect(RitualDays.chooseLine(over).detail == "Your day has 6h. Meetings take 1h 15m of it.")
        #expect(RitualDays.fitLine(over).question == "Today is 20m over. What can wait?")
        let did = RitualDays.Did(finished: [one, one, one], focusSeconds: 9900)
        #expect(RitualDays.didLine(did).question == "A good day: 3 done and 2h 45m focused.")
        #expect(RitualDays.didLine(.init()).question == "A quiet day.")
        let left = RitualDays.Left(left: [BoardTask(number: 1, title: "", columnId: "", order: 0)])
        #expect(RitualDays.leftLine(.init(), tomorrowFree: 165).question == "Nothing is left. A clean day.")
        #expect(RitualDays.leftLine(left, tomorrowFree: 165).detail == "Tomorrow has 2h 45m free. Nothing moves until you say.")
    }

    @Test func rowFactsAreSaidInTheStudysWords() {
        #expect(RitualDays.focusWords(seconds: 4200, estimate: 60) == "1h 10m of 1h")
        #expect(RitualDays.focusWords(seconds: 2400, estimate: nil) == "40m")
        #expect(RitualDays.focusWords(seconds: 0, estimate: 30) == "No focus")
        #expect(RitualDays.goalWords(focusSeconds: 9900, goalMinutes: 120) == "Daily goal met · 2h")
        #expect(RitualDays.goalWords(focusSeconds: 2700, goalMinutes: 120) == "1h 15m to the goal")
        let cancelled = RitualDays.Row(id: "1", task: nil, title: "A", endedAt: at(today, hour: 10, minute: 5), archiveReason: "cancelled")
        let duplicate = RitualDays.Row(id: "2", task: nil, title: "B", endedAt: at(today, hour: 10, minute: 5), archiveReason: "duplicate")
        let clock = TodayPlan.clock(10 * 60 + 5)
        #expect(RitualDays.endedWords(cancelled) == "cancelled, \(clock)" && RitualDays.endedWords(duplicate) == "duplicate, \(clock)")
    }
}
