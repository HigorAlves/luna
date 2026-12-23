import Foundation
import LunaMachine

/// What each ritual step shows, pure: from the board, and from the machine's day summary when it has one
/// (`PlannerDaySummary`). Without one, each fact is worked out on the Mac (the study's fallbacks).
enum RitualDays {
    /// A ticket as a ritual row shows it. `task` is nil when the board does not have it (another project, gone).
    struct Row: Equatable, Identifiable {
        let id: String
        var task: BoardTask?
        let title: String
        var displayId: String? = nil
        var focusSeconds = 0
        var estimate: Int? = nil
        var endedAt: Date? = nil
        var archiveReason: String? = nil
        var rolledCount = 0
    }

    /// Look back: what rollover carried onto `today` from the day before, then the day before's done.
    struct LookBack: Equatable {
        var carried: [Row] = []
        var done: [Row] = []
        /// The done rows' focus that day.
        var focusSeconds = 0
        /// How far the done rows' focus is from their estimates, in percent; + took longer. Nil with no row that has both.
        var estimateError: Int? = nil
    }

    nonisolated static func lookBack(_ board: Board, today: String, todaySummary: PlannerDaySummary?,
                                     yesterday: PlannerDaySummary?, calendar: Calendar = .current) -> LookBack {
        let yday = BoardLogic.day(today, plus: -1, calendar: calendar)
        var out = LookBack()
        if let todaySummary {
            out.carried = todaySummary.tickets.filter { $0.rolledIn?.from == yday }.map { row($0, board) }
        } else {
            out.carried = board.tasks.filter { t in
                guard !t.isDone, let roll = t.lastRoll else { return false }
                return roll.onto == today && roll.from <= yday
            }.map { row($0, board, day: yday) }
        }
        if let yesterday {
            out.done = yesterday.tickets.filter { $0.ended?.state == "closed" }.map { row($0, board) }
        } else {
            let span = Rituals.span(of: yday, calendar: calendar)
            out.done = board.tasks.filter { t in
                t.machine?.archiveReason == nil && (t.completedAt.map { span.contains($0) } ?? false)
            }.map { row($0, board, day: yday) }
        }
        out.focusSeconds = out.done.reduce(0) { $0 + $1.focusSeconds }
        let measured = out.done.filter { $0.focusSeconds > 0 && ($0.estimate ?? 0) > 0 }
        let estimated = measured.reduce(0) { $0 + ($1.estimate ?? 0) }
        if estimated > 0 {
            let took = Double(measured.reduce(0) { $0 + $1.focusSeconds }) / 60
            out.estimateError = Int(((took - Double(estimated)) / Double(estimated) * 100).rounded())
        }
        return out
    }

    /// What you did on `day`.
    struct Did: Equatable {
        /// Closed that day, and on the day's plan or focused that day.
        var finished: [Row] = []
        /// Closed that day, and the rest: the machine's.
        var shipped: [Row] = []
        /// Archived that day, each with its reason.
        var cancelled: [Row] = []
        var focusSeconds = 0
        var spentUsd: Double? = nil
        /// True: the planner day's runs (the summary). False: /metrics' last 24 h (the fallback).
        var spentIsDay = false
    }

    nonisolated static func did(_ board: Board, day: String, summary: PlannerDaySummary?, spentLast24h: Double?,
                                calendar: Calendar = .current) -> Did {
        var out = Did()
        if let summary {
            for ticket in summary.tickets {
                guard let ended = ticket.ended else { continue }
                let r = row(ticket, board)
                if ended.state != "closed" { out.cancelled.append(r) }
                else if r.task?.day == day || ticket.focusSeconds > 0 { out.finished.append(r) }
                else { out.shipped.append(r) }
            }
            out.focusSeconds = summary.totals.focusSeconds
            out.spentUsd = summary.totals.agentUsd
            out.spentIsDay = true
            return out
        }
        let span = Rituals.span(of: day, calendar: calendar)
        for t in board.tasks where t.completedAt.map({ span.contains($0) }) ?? false {
            var r = row(t, board, day: day)
            r.endedAt = t.completedAt
            if r.archiveReason != nil { out.cancelled.append(r) } else { out.finished.append(r) }
        }
        out.focusSeconds = board.tasks.reduce(0) { $0 + ($1.focusLog[day] ?? 0) }
        out.spentUsd = spentLast24h
        return out
    }

    /// What's left on `day`: open cards the machine is not working on (Tomorrow or Move each), and the ones it is (no control).
    struct Left: Equatable { var left: [BoardTask] = []; var working: [BoardTask] = [] }

    nonisolated static func left(_ board: Board, day: String, running: Set<UUID>) -> Left {
        let open = BoardLogic.tasks(onDay: day, of: board, today: day).filter { !$0.isDone }
        return Left(left: open.filter { !running.contains($0.id) }, working: open.filter { running.contains($0.id) })
    }

    /// A Move menu's row (the study's `moveMenu`).
    struct MoveTarget: Equatable, Identifiable {
        /// nil: Not planned.
        let day: String?
        /// "Tomorrow · Thu 24", "Fri 25", "Next week", "Not planned".
        let title: String
        /// "4h free", "20m over"; nil for Next week and Not planned.
        let detail: String?
        let over: Bool
        var id: String { day ?? "none" }
    }

    nonisolated static func moveTargets(from day: String, today: String, board: Board,
                                        events: (String) -> [CalendarEventItem]?, calendar: Bool, count: Int = 3) -> [MoveTarget] {
        var out: [MoveTarget] = []
        var d = day
        for _ in 0..<count {
            d = Rituals.nextWorkday(after: d)
            let load = TodayPlan.load(TodayPlan.byDay([d], board: board, today: today)[d] ?? [], events: events(d) ?? [],
                                      calendar: calendar, board: board)
            let name = "\(TodayPlan.weekday(d, today: today)) \(TodayPlan.dayNumber(d))"
            out.append(MoveTarget(day: d, title: d == BoardLogic.day(today, plus: 1) ? "Tomorrow · \(name)" : name,
                                  detail: load.over > 0 ? "\(BoardLogic.duration(minutes: load.over)) over" : "\(BoardLogic.duration(minutes: load.free)) free",
                                  over: load.over > 0))
        }
        // From late in the week a workday row already is next Monday: that row says it, with its free time.
        if let monday = TodayPlan.week(of: day).first, case let next = BoardLogic.day(monday, plus: 7), !out.contains(where: { $0.day == next }) {
            out.append(MoveTarget(day: next, title: "Next week", detail: nil, over: false))
        }
        out.append(MoveTarget(day: nil, title: "Not planned", detail: nil, over: false))
        return out
    }

    /// Fit the day's rows: the day's open cards, largest first (estimate, else blockMinutes(nil)).
    nonisolated static func fitRows(_ tasks: [BoardTask], snap: Int) -> [BoardTask] {
        func size(_ t: BoardTask) -> Int { t.estimateMinutes ?? BoardLogic.blockMinutes(nil, snap: snap) }
        return tasks.filter { !$0.isDone }.sorted { (size($1), $0.number) < (size($0), $1.number) }
    }

    /// "Or keep it all: raise your workday to 6h 20m": the workday that would fit.
    /// It rounds up to 5 minutes, not to `snap`: the study's 6h 20m is not a multiple of 15.
    nonisolated static func raisedWorkday(_ load: TodayPlan.Load, snap: Int) -> Int {
        let step = max(1, min(snap, 5))
        return (load.total + step - 1) / step * step
    }

    /// Tomorrow: its first event, its load, its cards and what is due soon (due in 3 days, not on it).
    struct Tomorrow: Equatable {
        var day: String
        var firstEvent: CalendarEventItem? = nil
        var load: TodayPlan.Load
        var tasks: [BoardTask] = []
        var dueSoon: [BoardTask] = []
        /// Timed events, all-day ones left out.
        var meetingCount = 0
    }

    nonisolated static func tomorrow(_ board: Board, today: String, events: [CalendarEventItem], calendar: Bool,
                                     cal: Calendar = .current) -> Tomorrow {
        let day = BoardLogic.day(today, plus: 1, calendar: cal)
        let tasks = TodayPlan.byDay([day], board: board, today: today)[day] ?? []
        let timed = calendar ? events.filter { !$0.isAllDay }.sorted { $0.startDate < $1.startDate } : []
        let soonest = BoardLogic.day(day, plus: 3, calendar: cal)
        let dueSoon = board.tasks.filter { t in
            guard !t.isDone, t.day != day, let due = t.dueAt else { return false }
            let key = BoardLogic.dayKey(due, calendar: cal)
            return key >= day && key <= soonest
        }.sorted { ($0.dueAt ?? .distantFuture, $0.number) < ($1.dueAt ?? .distantFuture, $1.number) }
        return Tomorrow(day: day, firstEvent: timed.first,
                        load: TodayPlan.load(tasks, events: events, calendar: calendar, board: board, cal: cal),
                        tasks: tasks, dueSoon: dueSoon, meetingCount: timed.count)
    }

    // MARK: - The buddy's question and its line (`rq`)

    nonisolated static func lookBackLine(_ l: LookBack) -> Rituals.Line {
        let n = l.done.count
        let question = n == 0 ? "Good morning. Yesterday was quiet." : "Good morning. Yesterday you finished \(n == 1 ? "1 task" : "\(n) tasks")."
        let c = l.carried.count
        let detail = c == 0 ? "Nothing was left over."
            : c == 1 ? "1 was left. Rollover put it on today. Keep it there, or move it."
            : "\(c) were left. Rollover put them on today. Keep them there, or move them."
        return Rituals.Line(question: question, detail: detail)
    }

    nonisolated static func chooseLine(_ load: TodayPlan.Load) -> Rituals.Line {
        var detail = load.workday > 0 ? "Your day has \(BoardLogic.duration(minutes: load.workday))." : "No workday is set."
        if load.workday > 0 {
            if !load.calendar { detail += " The calendar is off." }
            else if load.meetings > 0 { detail += " Meetings take \(BoardLogic.duration(minutes: load.meetings)) of it." }
        }
        return Rituals.Line(question: "What do you want to get done today?", detail: detail)
    }

    nonisolated static func fitLine(_ load: TodayPlan.Load) -> Rituals.Line {
        Rituals.Line(question: load.over > 0 ? "Today is \(BoardLogic.duration(minutes: load.over)) over. What can wait?" : "Today fits. Nothing has to move.",
                     detail: "Largest first. Move one, and the line updates.")
    }

    nonisolated static func didLine(_ d: Did) -> Rituals.Line {
        let question = d.finished.isEmpty ? "A quiet day."
            : "A good day: \(d.finished.count) done and \(BoardLogic.duration(minutes: d.focusSeconds / 60)) focused."
        return Rituals.Line(question: question, detail: "What each task took against its estimate, and what the machine shipped.")
    }

    nonisolated static func leftLine(_ l: Left, tomorrowFree: Int) -> Rituals.Line {
        let n = l.left.count
        let question = n == 0 ? "Nothing is left. A clean day." : n == 1 ? "1 thing is left. Where does it go?" : "\(n) things are left. Where do they go?"
        return Rituals.Line(question: question, detail: "Tomorrow has \(BoardLogic.duration(minutes: tomorrowFree)) free. Nothing moves until you say.")
    }

    nonisolated static func tomorrowLine(_ t: Tomorrow) -> Rituals.Line {
        let question: String
        if let e = t.firstEvent {
            question = "Tomorrow starts with \(e.title) at \(TodayPlan.clock(TodayPlan.minute(of: e.startDate)))."
        } else {
            question = t.load.calendar ? "Tomorrow has no meetings." : "Tomorrow's calendar is off."
        }
        let d = BoardLogic.duration(minutes:)
        let meetings = !t.load.calendar ? "Meetings are not counted."
            : t.meetingCount == 0 ? "No meetings."
            : "\(t.meetingCount == 1 ? "1 meeting takes" : "\(t.meetingCount) meetings take") \(d(t.load.meetings))."
        let tasks = t.tasks.isEmpty ? "No tasks wait" : t.tasks.count == 1 ? "1 task waits" : "\(t.tasks.count) tasks wait"
        return Rituals.Line(question: question, detail: "\(meetings) \(tasks), and \(d(t.load.free)) stays free.")
    }

    /// "2h 05m focused · estimates were 15% low" ("… 10% high", "… on the mark" within 5 %).
    nonisolated static func doneWords(_ l: LookBack) -> String {
        let focused = "\(BoardLogic.duration(minutes: l.focusSeconds / 60)) focused"
        guard let e = l.estimateError else { return focused }
        if abs(e) <= 5 { return "\(focused) · estimates were on the mark" }
        return "\(focused) · estimates were \(abs(e))% \(e > 0 ? "low" : "high")"
    }

    /// A row's meta: "1h 10m of 1h", "40m", "No focus".
    nonisolated static func focusWords(seconds: Int, estimate: Int?) -> String {
        let minutes = (seconds + 30) / 60
        guard minutes > 0 else { return "No focus" }
        let took = BoardLogic.duration(minutes: minutes)
        return estimate.map { "\(took) of \(BoardLogic.duration(minutes: $0))" } ?? took
    }

    /// The Focused stat's line: "Daily goal met · 2h", or "1h 15m to the goal".
    nonisolated static func goalWords(focusSeconds: Int, goalMinutes: Int) -> String {
        guard goalMinutes > 0 else { return "No daily goal" }
        let minutes = focusSeconds / 60
        if minutes >= goalMinutes { return "Daily goal met · \(BoardLogic.duration(minutes: goalMinutes))" }
        return "\(BoardLogic.duration(minutes: goalMinutes - minutes)) to the goal"
    }

    /// A cancelled row's meta: "cancelled, 10:05", "duplicate, 10:05" (`archiveReason` in words, then the time).
    nonisolated static func endedWords(_ row: Row) -> String {
        let reason = row.archiveReason?.replacingOccurrences(of: "_", with: " ") ?? "archived"
        guard let at = row.endedAt else { return reason }
        return "\(reason), \(TodayPlan.clock(TodayPlan.minute(of: at)))"
    }

    // MARK: - Rows

    nonisolated private static func row(_ ticket: PlannerDaySummary.Ticket, _ board: Board) -> Row {
        let task = UUID(uuidString: ticket.taskId).flatMap { id in board.tasks.first { $0.id == id } }
        return Row(id: ticket.taskId, task: task, title: task?.title ?? ticket.title, displayId: task.flatMap { board.displayId(of: $0) },
                   focusSeconds: ticket.focusSeconds, estimate: task?.estimateMinutes, endedAt: ticket.ended.flatMap { date($0.at) },
                   archiveReason: ticket.ended?.archiveReason, rolledCount: task?.rolledCount ?? 0)
    }

    nonisolated private static func row(_ task: BoardTask, _ board: Board, day: String) -> Row {
        Row(id: task.id.uuidString.lowercased(), task: task, title: task.title, displayId: board.displayId(of: task),
            focusSeconds: task.focusLog[day] ?? 0, estimate: task.estimateMinutes, endedAt: task.completedAt,
            archiveReason: task.machine?.archiveReason, rolledCount: task.rolledCount)
    }

    /// The machine writes ISO 8601, with or without fractions of a second.
    nonisolated private static func date(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}
