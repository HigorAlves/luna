import Foundation

/// Today's decisions, as the Luna UI Study's Today page draws them: the
/// week strip, what is not planned grouped by stage, the day's rows (now,
/// later, earlier, no time) and the band's lines. Pure: computed when shown.
enum TodayPlan {
    /// The days of `day`'s week, Monday first.
    nonisolated static func week(of day: String, calendar: Calendar = .current) -> [String] {
        guard let date = BoardLogic.date(ofDay: day) else { return [day] }
        let fromMonday = (calendar.component(.weekday, from: date) + 5) % 7
        let monday = BoardLogic.day(day, plus: -fromMonday)
        return (0..<7).map { BoardLogic.day(monday, plus: $0) }
    }

    /// Saturday and Sunday, dimmed on the strip.
    nonisolated static func isWeekend(_ day: String, calendar: Calendar = .current) -> Bool {
        guard let date = BoardLogic.date(ofDay: day) else { return false }
        return calendar.isDateInWeekend(date)
    }

    /// "Mon", or "Today".
    nonisolated static func weekday(_ day: String, today: String) -> String {
        day == today ? "Today" : BoardLogic.date(ofDay: day)?.formatted(.dateTime.weekday(.abbreviated)) ?? day
    }

    nonisolated static func dayNumber(_ day: String) -> String {
        BoardLogic.date(ofDay: day)?.formatted(.dateTime.day()) ?? day
    }

    /// The band's title: "Today · Thursday 30 October", or the day's own name.
    nonisolated static func title(day: String, today: String) -> String {
        guard let date = BoardLogic.date(ofDay: day) else { return day }
        // "Thursday 30 October", as the study writes it: no comma.
        let name = [date.formatted(.dateTime.weekday(.wide)), date.formatted(.dateTime.day()), date.formatted(.dateTime.month(.wide))]
            .joined(separator: " ")
        return day == today ? "Today · \(name)" : name
    }

    /// The band's line: "5 planned · 4h 45m of 6h · 3 meetings".
    nonisolated static func summary(planned: Int, capacity: BoardLogic.Capacity, meetings: Int) -> String {
        var parts = ["\(planned) planned"]
        if capacity.planned > 0 || capacity.limit > 0 { parts.append(capacity.line) }
        if meetings > 0 { parts.append(meetings == 1 ? "1 meeting" : "\(meetings) meetings") }
        return parts.joined(separator: " · ")
    }

    /// Under the capacity: "1h 15m free", "45m over", or nothing without a workday.
    nonisolated static func free(_ c: BoardLogic.Capacity) -> String? {
        guard c.limit > 0 else { return nil }
        return c.planned > c.limit ? "\(BoardLogic.duration(minutes: c.planned - c.limit)) over"
                                   : "\(BoardLogic.duration(minutes: c.limit - c.planned)) free"
    }

    // MARK: - Not planned

    /// What is not on a day yet and not done, in the stages' order.
    nonisolated static func unplanned(_ board: Board) -> [BoardTask] {
        let order = Dictionary(uniqueKeysWithValues: BoardStage.allCases.enumerated().map { ($0.element, $0.offset) })
        return board.tasks.filter { $0.day == nil && !$0.isDone }
            .sorted { (order[BoardLogic.stage(of: $0)] ?? 0, $0.order) < (order[BoardLogic.stage(of: $1)] ?? 0, $1.order) }
    }

    struct Section: Identifiable, Equatable {
        let stage: BoardStage
        let tasks: [BoardTask]
        var id: String { stage.rawValue }
        var title: String { stage.name }
    }

    /// Not planned, by stage: Plan first (ready to plan), then Triage
    /// and Intake, then the rest of the way.
    nonisolated static func sections(_ board: Board) -> [Section] {
        let tasks = unplanned(board)
        let order: [BoardStage] = [.plan, .triage, .intake, .build, .verify, .evidence, .ship]
        return order.compactMap { s in
            let rows = tasks.filter { BoardLogic.stage(of: $0) == s }
            return rows.isEmpty ? nil : Section(stage: s, tasks: rows)
        }
    }

    // MARK: - The day

    struct Rows: Equatable {
        /// The block under way, or a card whose agent works.
        var now: [BoardTask] = []
        var later: [BoardTask] = []
        var earlier: [BoardTask] = []
        /// On the day with no time.
        var untimed: [BoardTask] = []
    }

    nonisolated static func end(_ t: BoardTask, snap: Int = 15) -> Int? {
        t.startMinute.map { $0 + BoardLogic.blockMinutes(t.estimateMinutes, snap: snap) }
    }

    /// Minutes past midnight, read from one clock reading.
    nonisolated static func minute(of date: Date, calendar: Calendar = .current) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// The wall-clock time `minute` minutes past midnight on `date`'s day:
    /// 10:00 is 10:00 on a day the clocks change, never midnight plus 600
    /// minutes. A minute past the day's end is that time the next day.
    nonisolated static func date(minute: Int, of date: Date, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: date)
        let days = minute >= 0 ? minute / (24 * 60) : -((-minute + 24 * 60 - 1) / (24 * 60))
        let m = minute - days * 24 * 60
        let day = calendar.date(byAdding: .day, value: days, to: start) ?? start
        return calendar.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: day)
            ?? calendar.date(byAdding: .minute, value: m, to: day) ?? day
    }

    /// Whether a card has a time on `day`: a card carried over from an
    /// earlier day keeps its old time, which is no time today.
    nonisolated static func isTimed(_ t: BoardTask, on day: String) -> Bool {
        t.startMinute != nil && t.day == day
    }

    /// The day's cards in their places. Only today has a now; another day's
    /// timed cards are all "later". Done cards with no time are earlier.
    nonisolated static func rows(_ tasks: [BoardTask], day: String, isToday: Bool, nowMinute: Int, running: Set<UUID> = [],
                                 snap: Int = 15) -> Rows {
        var r = Rows()
        let timed = tasks.filter { isTimed($0, on: day) }.sorted { ($0.startMinute!, $0.number) < ($1.startMinute!, $1.number) }
        for t in timed {
            let start = t.startMinute!, finish = end(t, snap: snap)!
            if !isToday { r.later.append(t) }
            else if t.isDone || finish <= nowMinute { r.earlier.append(t) }
            else if start <= nowMinute { r.now.append(t) }
            else { r.later.append(t) }
        }
        let untimed = tasks.filter { !isTimed($0, on: day) }
        r.earlier += untimed.filter(\.isDone)
        let loose = untimed.filter { !$0.isDone }
        // An agent at work is now, even with no time on it.
        if isToday, r.now.isEmpty, let working = loose.first(where: { running.contains($0.id) && !$0.isDone }) {
            r.now.append(working)
            r.untimed = loose.filter { $0.id != working.id }
        } else {
            r.untimed = loose
        }
        return r
    }

    /// "10:00 – 11:30", or nil with no time on `day`.
    /// With a `locale` the times follow the Mac's clock; without one they stay 24 h.
    nonisolated static func timeRange(_ t: BoardTask, on day: String? = nil, snap: Int = 15, locale: Locale? = nil) -> String? {
        if let day, !isTimed(t, on: day) { return nil }
        guard let s = t.startMinute, let e = end(t, snap: snap) else { return nil }
        if let locale { return "\(clock(s, locale: locale)) – \(clock(e, locale: locale))" }
        return String(format: "%02d:%02d – %02d:%02d", s / 60, s % 60, e / 60 % 24, e % 60)
    }

    /// The days' cards in one pass over the board, each in the order
    /// `BoardLogic.tasks(onDay:)` gives: today also holds what is left open
    /// from earlier days.
    nonisolated static func byDay(_ days: [String], board: Board, today: String) -> [String: [BoardTask]] {
        let wanted = Set(days)
        var out: [String: [BoardTask]] = Dictionary(uniqueKeysWithValues: days.map { ($0, []) })
        for t in board.tasks {
            guard let d = t.day else { continue }
            if wanted.contains(d) { out[d, default: []].append(t) }
            // Left open on an earlier day: on that day, and carried onto today.
            if d < today, !t.isDone, wanted.contains(today) { out[today, default: []].append(t) }
        }
        return out.mapValues { list in
            list.sorted { a, b in
                if a.isDone != b.isDone { return !a.isDone }
                return (a.dayOrder ?? a.order, a.number) < (b.dayOrder ?? b.order, b.number)
            }
        }
    }

    /// Plan my day's blocks the capacity bar adds, lighter: only those of the
    /// day's cards (`tasks`) with no estimate yet. An estimated card is
    /// already one of the bar's pieces.
    nonisolated static func proposed(_ blocks: [DayPlanner.Block], tasks: [BoardTask]) -> [Int] {
        let unestimated = Set(tasks.filter { $0.estimateMinutes == nil && !$0.isDone }.map(\.id))
        return blocks.filter { unestimated.contains($0.taskId) }.map(\.minutes)
    }

    /// The capacity bar's pieces: each card's minutes, in the day's order.
    nonisolated static func segments(_ tasks: [BoardTask], board: Board) -> [Int] {
        tasks.filter { !$0.isDone }.compactMap { t in
            let excluded = t.labels.contains { n in board.labels.contains { $0.name.caseInsensitiveCompare(n) == .orderedSame && $0.excludedFromCapacity } }
            return excluded ? nil : t.estimateMinutes
        }
    }

    // MARK: - The day's load, gaps and tray

    /// A stretch of a day in minutes past midnight, its end left out.
    struct Span: Equatable, Sendable {
        let start: Int
        let end: Int
        var minutes: Int { end - start }
    }

    /// Spans that touch or overlap become one, so a load counts a minute once.
    nonisolated private static func merged(_ spans: [Span]) -> [Span] {
        var out: [Span] = []
        for s in spans.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) where s.end > s.start {
            if let last = out.last, s.start <= last.end { out[out.count - 1] = Span(start: last.start, end: max(last.end, s.end)) }
            else { out.append(s) }
        }
        return out
    }

    /// The study's `gapsOf`: the free stretches of `least` minutes or more between `from` and `to`, around `busy`
    /// (overlaps merge). With `now` (today), the first gap starts at `now` rounded up to 15 minutes, never before `from`.
    nonisolated static func gaps(from: Int, to: Int, busy: [Span], now: Int?, least: Int = 30) -> [Span] {
        let begin = now.map { max(from, (($0 + 14) / 15) * 15) } ?? from
        let inside = merged(busy.filter { $0.end > begin && $0.start < to })
        return DayPlanner.gaps(from: begin, to: to, busy: inside.map { ($0.start, $0.end) })
            .map { Span(start: $0.0, end: $0.1) }
            .filter { $0.minutes >= least }
    }

    /// An event's minutes on its own day. One that runs past midnight ends at the day's end.
    nonisolated private static func span(of e: CalendarEventItem, calendar: Calendar) -> Span {
        let start = minute(of: e.startDate, calendar: calendar)
        let length = max(0, Int((e.endDate.timeIntervalSince(e.startDate) / 60).rounded()))
        return Span(start: start, end: min(start + length, 24 * 60))
    }

    /// What fills a day on the timeline: its timed events (all-day ones never), the cards timed on it, and focus blocks.
    nonisolated static func busy(events: [CalendarEventItem], tasks: [BoardTask], blocks: [BoardFocusBlock], day: String,
                                 snap: Int, calendar: Calendar = .current) -> [Span] {
        var out: [Span] = []
        if let date = BoardLogic.date(ofDay: day, calendar: calendar) {
            out += events.filter { !$0.isAllDay && calendar.isDate($0.startDate, inSameDayAs: date) }.map { span(of: $0, calendar: calendar) }
        }
        out += tasks.filter { isTimed($0, on: day) }.map { t in
            Span(start: t.startMinute!, end: t.startMinute! + BoardLogic.blockMinutes(t.estimateMinutes, snap: snap))
        }
        out += blocks.filter { $0.day == day }.map { Span(start: $0.startMinute, end: $0.endMinute) }
        return out
    }

    /// The day's load, said once, in the day bar (the study's `load`).
    struct Load: Equatable, Sendable {
        /// Timed events inside your day's hours (dayStartsAt..<dayEndsAt), overlaps counted once. All-day never. 0 with the calendar off.
        var meetings = 0
        /// Every card on the day, done ones too, timed or not: its estimate, else `BoardLogic.blockMinutes(nil, snap:)`.
        /// A card with a label that is `excludedFromCapacity` is left out.
        var tasks = 0
        var workday = 0
        /// False: calendar access is off, so meetings are not counted, and the words say so.
        var calendar = true
        var total: Int { meetings + tasks }
        var over: Int { max(0, total - workday) }
        var free: Int { max(0, workday - total) }
        var fits: Bool { total <= workday }
    }

    /// `tasks` are the day's cards (as `byDay` gives them: today also holds what is carried).
    nonisolated static func load(_ tasks: [BoardTask], events: [CalendarEventItem], calendar: Bool, board: Board,
                                 cal: Calendar = .current) -> Load {
        let s = board.settings
        var l = Load(workday: s.workdayMinutes, calendar: calendar)
        if calendar {
            // The hours of your day are the window: a meeting outside them is not work time.
            let inHours = events.filter { !$0.isAllDay }.compactMap { e -> Span? in
                let m = span(of: e, calendar: cal)
                let clipped = Span(start: max(m.start, s.dayStartsAt), end: min(m.end, s.dayEndsAt))
                return clipped.end > clipped.start ? clipped : nil
            }
            l.meetings = merged(inHours).reduce(0) { $0 + $1.minutes }
        }
        let excluded = Set(board.labels.filter(\.excludedFromCapacity).map { $0.name.lowercased() })
        l.tasks = tasks.filter { t in !t.labels.contains { excluded.contains($0.lowercased()) } }
            .reduce(0) { $0 + ($1.estimateMinutes ?? BoardLogic.blockMinutes(nil, snap: s.snapMinutes)) }
        return l
    }

    /// The study's `capWords`: first "6h 20m of 6h · 20m over" or "… · 1h free" (`over` true when over);
    /// second "Fit the day" (only when over and `fitLink`), "1h 15m meetings · 5h 05m tasks", or "Tasks only: the calendar is off".
    /// `total` is the bold part ("6h 20m"); `rest` follows it ("of 6h · 20m over").
    struct LoadWords: Equatable, Sendable { let total: String; let rest: String; let over: Bool; let second: String; let fitLink: Bool }
    nonisolated static func loadWords(_ l: Load, fitLink: Bool) -> LoadWords {
        let d = BoardLogic.duration(minutes:)
        let over = l.over > 0
        let rest = "of \(d(l.workday)) · " + (over ? "\(d(l.over)) over" : "\(d(l.free)) free")
        let link = over && fitLink && l.calendar
        let second = !l.calendar ? "Tasks only: the calendar is off"
            : link ? "Fit the day" : "\(d(l.meetings)) meetings · \(d(l.tasks)) tasks"
        return LoadWords(total: d(l.total), rest: rest, over: over, second: second, fitLink: link)
    }

    /// The tray: the day's cards with no time on that day (a carried card's old time is no time), open first, then done.
    nonisolated static func tray(_ tasks: [BoardTask], day: String) -> [BoardTask] {
        let loose = tasks.filter { !isTimed($0, on: day) }
        return loose.filter { !$0.isDone } + loose.filter(\.isDone)
    }

    /// The timeline's cards: those with a time on that day.
    nonisolated static func timed(_ tasks: [BoardTask], day: String) -> [BoardTask] {
        tasks.filter { isTimed($0, on: day) }
    }

    /// The hours the timeline shows (Display's Hours), whole hours:
    /// .day → dayStartsAt..<dayEndsAt; .fit → that, widened to every busy span; .all → 0..<1440.
    nonisolated static func hours(_ option: TodayViewOptions.Hours, settings: BoardSettings, busy: [Span]) -> Span {
        switch option {
        case .all: return Span(start: 0, end: 24 * 60)
        case .day, .fit:
            var lo = settings.dayStartsAt, hi = settings.dayEndsAt
            if option == .fit {
                for b in busy where b.end > b.start { lo = min(lo, b.start); hi = max(hi, b.end) }
            }
            return Span(start: max(0, lo / 60 * 60), end: min(24 * 60, (hi + 59) / 60 * 60))
        }
    }

    /// The band's line, counts only: "6 tasks · 3 meetings", "1 task · calendar off", "Reading the board…".
    nonisolated static func bandLine(tasks: Int, meetings: Int, calendar: Bool, reading: Bool) -> String {
        if reading { return "Reading the board…" }
        var parts = [tasks == 1 ? "1 task" : "\(tasks) tasks"]
        if !calendar { parts.append("calendar off") }
        else if meetings > 0 { parts.append(meetings == 1 ? "1 meeting" : "\(meetings) meetings") }
        return parts.joined(separator: " · ")
    }

    /// Each day's load on the week strip. `events` nil for a day: not read (outside the calendar's two weeks), so tasks only.
    nonisolated static func weekLoads(_ days: [String], board: Board, today: String,
                                      events: (String) -> [CalendarEventItem]?, calendar: Bool) -> [String: Load] {
        let cards = byDay(days, board: board, today: today)
        var out: [String: Load] = [:]
        for d in days { out[d] = load(cards[d] ?? [], events: events(d) ?? [], calendar: calendar, board: board) }
        return out
    }

    /// The Undo toast's words: "ATL-38 moved to tomorrow", "3 moved to Fri 25", "ATL-38 taken off its day",
    /// "ATL-38 at 14:00", "3 moved to next week". `names` are the cards' display ids (else titles), in order.
    nonisolated static func movedWords(_ names: [String], to day: String?, start: Int?, today: String) -> String {
        let who = names.count == 1 ? names[0] : "\(names.count)"
        guard let day else { return "\(who) taken off its day" }
        if let start { return "\(who) at \(clock(start))" }
        if day == today { return "\(who) moved to today" }
        if day == BoardLogic.day(today, plus: 1) { return "\(who) moved to tomorrow" }
        if let first = week(of: today).first, week(of: day).first == BoardLogic.day(first, plus: 7) { return "\(who) moved to next week" }
        return "\(who) moved to \(weekday(day, today: today)) \(dayNumber(day))"
    }

    /// One clock, as the Mac sets it: "14:00", or "2:00 PM". It formats a fixed reference day in UTC, so no zone or
    /// daylight change moves the hour.
    nonisolated static func clock(_ minute: Int, locale: Locale = .current) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let m = ((minute % (24 * 60)) + 24 * 60) % (24 * 60)
        let date = Date(timeIntervalSince1970: TimeInterval(m * 60))
        return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: gregorian, timeZone: gregorian.timeZone))
    }
}
