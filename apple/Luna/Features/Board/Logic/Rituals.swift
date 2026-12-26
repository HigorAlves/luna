import Foundation

/// What the rituals decide, pure, as the Luna UI Study's Rituals draw them:
/// the steps, the buddy's question at each, which ritual the hour offers and
/// when Today prompts for one, a day's work and the week's load.
enum Rituals {
    typealias Kind = BoardNavigator.Ritual

    struct Review: Equatable {
        var done: [BoardTask]
        var missed: [BoardTask]
        var actualMinutes: Int
        /// Minutes by label, biggest first: "Deep work 1h 42m".
        var byLabel: [(label: String, minutes: Int)]

        static func == (a: Review, b: Review) -> Bool {
            a.done == b.done && a.missed == b.missed && a.actualMinutes == b.actualMinutes
                && a.byLabel.map(\.label) == b.byLabel.map(\.label) && a.byLabel.map(\.minutes) == b.byLabel.map(\.minutes)
        }
    }

    /// A day's work: what was done on it (or finished that day), and what was
    /// on it and left undone: still open on it, or rolled from it onto a later
    /// day (rollover has moved yesterday's open cards to today by morning).
    nonisolated static func review(_ board: Board, day: String, calendar: Calendar = .current) -> Review {
        let span = Self.span(of: day, calendar: calendar)
        let done = board.tasks.filter { t in t.completedAt.map { span.contains($0) } ?? false }
        let missed = board.tasks.filter { t in
            if t.day == day { return !t.isDone }
            guard let roll = t.lastRoll, roll.from <= day, day < roll.onto else { return false }
            // Rolled past this day: undone on it, unless it was finished by its end.
            return !(t.completedAt.map { $0 < span.upperBound } ?? false)
        }
        let actual = done.reduce(0) { $0 + $1.actualSeconds / 60 }
        var byLabel: [String: Int] = [:]
        for t in done { byLabel[t.labels.first ?? "No label", default: 0] += t.actualSeconds / 60 }
        return Review(done: done, missed: missed, actualMinutes: actual,
                      byLabel: byLabel.filter { $0.value > 0 }.sorted { $0.value > $1.value }.map { ($0.key, $0.value) })
    }

    /// A day's span, midnight to midnight: dates compare faster than day keys.
    nonisolated static func span(of day: String, calendar: Calendar = .current) -> Range<Date> {
        guard let start = BoardLogic.date(ofDay: day, calendar: calendar),
              let end = calendar.date(byAdding: .day, value: 1, to: start) else { return Date.distantPast..<Date.distantPast }
        return start..<end
    }

    /// The days over the workday, from today on. A day's cards are the ones
    /// the week strip shows: today also holds what is carried from earlier.
    nonisolated static func overloaded(_ board: Board, today: String, days: Int = 7) -> [(day: String, planned: Int, limit: Int)] {
        let limit = board.settings.workdayMinutes
        guard limit > 0 else { return [] }
        let week = (0..<days).map { BoardLogic.day(today, plus: $0) }
        let byDay = TodayPlan.byDay(week, board: board, today: today)
        return week.compactMap { d in
            let planned = BoardLogic.plannedMinutes((byDay[d] ?? []).filter { !$0.isDone }, labels: board.labels)
            return planned > limit ? (d, planned, limit) : nil
        }
    }

    // MARK: - Steps and when

    /// Planning is the morning's: offered and prompted until noon (a `PlanClock` boundary).
    nonisolated static let noon = 12 * 60

    nonisolated static func steps(_ r: Kind) -> [String] {
        switch r {
        case .planning: ["Look back", "Choose today", "Fit the day", "Timebox"]
        case .shutdown: ["What you did", "What's left", "Tomorrow"]
        }
    }

    /// The band's one ritual button, the one that fits the hour: Plan the day
    /// until noon, Shut down from the shutdown hour, nothing between; none
    /// once that ritual is done (or put off) today.
    nonisolated static func offered(_ s: BoardSettings, today: String, minute: Int) -> Kind? {
        guard s.rituals else { return nil }
        if minute < noon { return s.planningPutAway(on: today) ? nil : .planning }
        if minute >= s.shutdownAt { return s.shutdownPutAway(on: today) ? nil : .shutdown }
        return nil
    }

    /// The prompt over Today's day: from the planning hour to noon, and from
    /// the shutdown hour on, once a day; "Not today" or doing it puts it away.
    nonisolated static func prompt(_ s: BoardSettings, today: String, minute: Int) -> Kind? {
        guard s.rituals else { return nil }
        if minute >= s.planningAt, minute < noon, !s.planningPutAway(on: today) { return .planning }
        if minute >= s.shutdownAt, !s.shutdownPutAway(on: today) { return .shutdown }
        return nil
    }

    // MARK: - Moving between steps

    /// Fit the day is the third planning step (index 2).
    nonisolated private static let fitStep = 2

    /// Fit the day shows only when the day is over.
    nonisolated static func skipsFit(_ load: TodayPlan.Load) -> Bool { load.fits }

    /// The skipped step's pill: "Fits · 45m free".
    nonisolated static func fitsWords(_ load: TodayPlan.Load) -> String { "Fits · \(BoardLogic.duration(minutes: load.free)) free" }

    /// The step after `step` (Next, ⌘↩), past a skipped Fit the day. Nil after the last.
    nonisolated static func next(after step: Int, of ritual: Kind, skipsFit: Bool) -> Int? {
        guard step + 1 < steps(ritual).count else { return nil }
        let n = step + 1
        return ritual == .planning && skipsFit && n == fitStep ? n + 1 : n
    }

    /// The step before `step` (Back), past a skipped Fit the day. Nil on the first.
    nonisolated static func back(before step: Int, of ritual: Kind, skipsFit: Bool) -> Int? {
        guard step > 0 else { return nil }
        let n = step - 1
        return ritual == .planning && skipsFit && n == fitStep ? n - 1 : n
    }

    /// Next's words: the next step's name, else "Start the day" (planning) or "Shut down".
    nonisolated static func nextTitle(after step: Int, of ritual: Kind, skipsFit: Bool) -> String {
        if let n = next(after: step, of: ritual, skipsFit: skipsFit) { return steps(ritual)[n] }
        return ritual == .planning ? "Start the day" : "Shut down"
    }

    /// The footer's hint, in the study's words.
    nonisolated static func hint(_ ritual: Kind, step: Int, board: Board, today: String, minute: Int) -> String {
        switch (ritual, step) {
        case (.planning, 1): return "Changes are saved as you go. ⌘⇧P comes back to this step."
        case (.planning, 2): return "A day that fits skips this step."
        case (.planning, 3):
            guard let block = firstBlock(board, today: today, minute: minute), let start = block.startMinute else { return "Changes are saved as you go." }
            let name = board.displayId(of: block) ?? block.title
            return "Start the day offers Focus on \(name) at \(TodayPlan.clock(start)), in the notch."
        case (.planning, _): return "Changes are saved as you go."
        case (.shutdown, 2): return "Luna stays quiet until tomorrow. Agents still ask."
        case (.shutdown, _): return "Nothing moves until you say."
        }
    }

    /// The tray's prompt (the study's `tray()`).
    nonisolated static func promptWords(_ ritual: Kind, onDay: Int, untimed: Int, open: Int, shutdownAt: Int) -> String {
        func tasks(_ n: Int) -> String { n == 1 ? "1 task" : "\(n) tasks" }
        switch ritual {
        case .planning:
            if onDay == 0 { return "Good morning. Nothing is on today yet." }
            let are = onDay == 1 ? "is" : "are"
            let time = untimed == 0 ? "all have a time"
                : untimed >= onDay ? (onDay == 1 ? "it has no time yet" : "none has a time yet") : "\(untimed) with no time yet"
            let joiner = untimed == 0 || untimed >= onDay ? ", and " : ", "
            return "Good morning. \(tasks(onDay)) \(are) on today\(joiner)\(time)."
        case .shutdown:
            let ended = "Your day ended at \(TodayPlan.clock(shutdownAt))."
            return open == 0 ? "\(ended) Nothing is left." : "\(ended) \(tasks(open)) \(open == 1 ? "is" : "are") left."
        }
    }

    // MARK: - The week

    /// The first day after `day` that is not a weekend: where a card moves "on".
    nonisolated static func nextWorkday(after day: String, calendar: Calendar = .current) -> String {
        var d = BoardLogic.day(day, plus: 1)
        while TodayPlan.isWeekend(d, calendar: calendar) { d = BoardLogic.day(d, plus: 1) }
        return d
    }

    /// "Monday", or "Tomorrow" when it is the day after today.
    nonisolated static func dayName(_ day: String, today: String) -> String {
        if day == today { return "Today" }
        if day == BoardLogic.day(today, plus: 1) { return "Tomorrow" }
        return BoardLogic.date(ofDay: day)?.formatted(.dateTime.weekday(.wide)) ?? day
    }

    /// The seven days from today: what Fit the week looks at, whatever day it is.
    nonisolated static func week(from today: String) -> [String] { (0..<7).map { BoardLogic.day(today, plus: $0) } }

    /// The first of the seven days from today planned past the workday.
    nonisolated static func overThisWeek(_ board: Board, today: String) -> (day: String, planned: Int, limit: Int)? {
        overloaded(board, today: today, days: 7).first
    }

    /// What the agents did on a day: the runs started, what they cost.
    nonisolated static func agents(_ board: Board, day: String, calendar: Calendar = .current) -> (runs: Int, usd: Double) {
        let span = Self.span(of: day, calendar: calendar)
        var runs = 0, usd = 0.0
        for t in board.tasks {
            for r in t.runs {
                if span.contains(r.startedAt) { runs += 1 }
                // A run started after the day's end spent nothing on it.
                guard r.startedAt < span.upperBound else { continue }
                for s in r.spend where span.contains(s.at) { usd += s.usd }
            }
        }
        return (runs, usd)
    }

    /// Start the day's first block: today's earliest open timed card not over yet.
    nonisolated static func firstBlock(_ board: Board, today: String, minute: Int) -> BoardTask? {
        board.tasks.filter { TodayPlan.isTimed($0, on: today) && !$0.isDone && (TodayPlan.end($0, snap: board.settings.snapMinutes) ?? 0) > minute }
            .min { ($0.startMinute ?? 0, $0.number) < ($1.startMinute ?? 0, $1.number) }
    }

    // MARK: - The buddy's question at each step

    struct Line: Equatable { let question: String; let detail: String }

    nonisolated static func reviewLine(_ r: Review) -> Line {
        let done = r.done.isEmpty ? "Good morning. Yesterday was quiet."
            : "Good morning. Yesterday: \(r.done.count) done, \(BoardLogic.duration(minutes: r.actualMinutes)) of work."
        let missed = r.missed.isEmpty ? "Everything on it was done." : r.missed.count == 1 ? "One wasn't done." : "\(r.missed.count) weren't done."
        return Line(question: done, detail: "Estimates against what it took. \(missed)")
    }

    nonisolated static func chooseLine(limit: Int, meetings: Int, meetingMinutes: Int) -> Line {
        var detail = "Pick from Not planned."
        if limit > 0 { detail += " Your workday is \(BoardLogic.duration(minutes: limit))" + (meetings > 0 ? "; \(meetings == 1 ? "a meeting takes" : "\(meetings) meetings take") \(BoardLogic.duration(minutes: meetingMinutes)) of it." : ".") }
        return Line(question: "What do you want to get done today?", detail: detail)
    }

    nonisolated static func fitLine(over: (day: String, planned: Int, limit: Int)?, today: String, limit: Int) -> Line {
        guard let o = over else {
            return Line(question: "Your week fits.", detail: limit > 0 ? "Every day of the next seven fits in \(BoardLogic.duration(minutes: limit))." : "No workday is set: Settings → Harness → Tickets & Planner.")
        }
        let name = dayName(o.day, today: today)
        return Line(question: "\(name) looks full. Can anything wait?",
                    detail: "\(name) has \(BoardLogic.duration(minutes: o.planned)) against \(BoardLogic.duration(minutes: o.limit)).")
    }

    nonisolated static func timeboxLine(untimed: Int) -> Line {
        Line(question: untimed == 0 ? "Everything has its time." : untimed == 1 ? "One has no time yet. Put it on the day?" : "\(untimed) have no time yet. Put them on the day?",
             detail: "Plan my day lays them into your free time; drag to change. Or keep them as a list.")
    }

    nonisolated static func didLine(_ r: Review) -> Line {
        Line(question: r.done.isEmpty ? "A quiet day." : "Nice day. \(r.done.count) done, \(BoardLogic.duration(minutes: r.actualMinutes)) of work.",
             detail: "What it took against what you planned, and what the agents did.")
    }

    nonisolated static func leftLine(left: Int, tomorrow: BoardLogic.Capacity) -> Line {
        let q = left == 0 ? "Nothing is left. A clean day." : left == 1 ? "One thing is left. Where does it go?" : "\(left) things are left. Where do they go?"
        return Line(question: q, detail: "Nothing moves until you say. Tomorrow already has \(tomorrow.line).")
    }

    nonisolated static func tomorrowLine(day: String, today: String, capacity: BoardLogic.Capacity, meetings: Int, planningAt: Int) -> Line {
        let m = meetings == 0 ? "no meetings" : meetings == 1 ? "one meeting" : "\(meetings) meetings"
        let quiet = String(format: "%d:%02d", planningAt / 60, planningAt % 60)
        return Line(question: "\(dayName(day, today: today)): \(BoardLogic.duration(minutes: capacity.planned)) planned, \(m).",
                    detail: "Change it now or in the morning. Then the notch goes quiet until \(quiet).")
    }
}
