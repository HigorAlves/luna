import Testing
import LunaDesign
import SwiftUI
import AppKit
@testable import Luna
import LunaCore
@testable import BuddyEngine

/// Renders the Today tab and its two rituals to PNGs for a person to compare with
/// docs/design/plan/today.html, light and dark. Opt-in:
/// `TEST_RUNNER_LUNA_SNAPSHOT_DIR=/some/dir xcodebuild test -only-testing:LunaTests/TodaySnapshot`.
/// Every name here is made up (projects atlas, orbit, relay).
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["LUNA_SNAPSHOT_DIR"] != nil), .tags(.snapshot))
struct TodaySnapshot {
    private enum Shape { case morning, midday, over, evening, suggest }

    @MainActor private struct Fixture {
        let store: BoardStore
        let today: String
        var running: Set<UUID> = []
        var ids: [String: UUID] = [:]
        var board: Board { store.board }
    }

    private func minute(_ h: Int, _ m: Int = 0) -> Int { h * 60 + m }

    /// A day's meetings: the standup, lunch and a 1:1, and an all-day window on today.
    private func events(_ day: String, today: String) -> [CalendarEventItem] {
        guard let start = BoardLogic.date(ofDay: day) else { return [] }
        func at(_ min: Int) -> Date { Calendar.current.date(byAdding: .minute, value: min, to: start)! }
        var out = [CalendarEventItem(id: "standup-\(day)", title: "Standup", startDate: at(minute(9, 30)), endDate: at(minute(9, 45)), isAllDay: false, colorHex: "#3B82F6")]
        guard day == today else { return out }
        out += [CalendarEventItem(id: "lunch", title: "Lunch", startDate: at(minute(12)), endDate: at(minute(13)), isAllDay: false, colorHex: "#22AA5A"),
                CalendarEventItem(id: "design", title: "1:1 with design", startDate: at(minute(16)), endDate: at(minute(16, 30)), isAllDay: false, colorHex: "#3B82F6"),
                CalendarEventItem(id: "beta", title: "Beta release window", startDate: start, endDate: at(24 * 60), isAllDay: true, colorHex: "#3B82F6")]
        return out
    }

    /// A Tuesday like the study's: three made-up projects, tickets with the machine's facts, a timed day.
    private func seed(_ shape: Shape) -> Fixture {
        let store = BoardStore.shared
        store.update { $0 = Board(); $0.machine = BoardMachineState(readAt: Date()) }
        var f = Fixture(store: store, today: store.today)
        let yesterday = BoardLogic.day(f.today, plus: -1)
        var projects: [String: (id: UUID, name: String, hue: Int)] = [:]
        for (i, (prefix, name)) in [("ATL", "atlas"), ("ORB", "orbit"), ("REL", "relay")].enumerated() {
            let p = store.addProject(named: name, folder: URL(fileURLWithPath: "/Users/me/Developer/\(name)"))
            projects[prefix] = (p.id, name, i + 1)
        }

        func ticket(_ title: String, _ key: String, day: String? = nil, start: Int? = nil, estimate: Int? = nil, stage: BoardStage = .plan,
                    state: String? = nil, waiting: Bool = false, working: Bool = false, question: String? = nil,
                    failing: Bool = false, ready: Bool = false, done: Bool = false) {
            let p = projects[String(key.prefix(3))]
            let t = store.addTask(title: title, column: stage.rawValue, project: p?.id, day: day, startMinute: start, estimate: estimate)
            let machine = state != nil || waiting || working || failing || ready
            store.edit(t.id) { x in
                guard machine else { return }
                var m = BoardMachineFacts(ticketId: x.id.uuidString.lowercased(), state: state ?? "implementing", words: working ? "building" : "waiting")
                m.identifier = key
                m.waitingOnYou = waiting
                m.running = working
                m.question = question
                m.project = p.map { .init(name: $0.name, prefix: String(key.prefix(3)), hue: $0.hue) }
                if failing {
                    m.failedCheck = "unit"
                    x.pullRequest = BoardPullRequest(number: 28, url: URL(string: "https://github.com/acme/orbit/pull/28")!, state: .open, checks: .failing,
                                                     additions: 120, deletions: 18, failed: 2)
                }
                if ready {
                    m.state = "awaiting_ship"
                    x.pullRequest = BoardPullRequest(number: 31, url: URL(string: "https://github.com/acme/relay/pull/31")!, state: .open, checks: .passing,
                                                     additions: 64, deletions: 9)
                }
                x.machine = m
            }
            if !machine { store.edit(t.id) { $0.machine = BoardMachineFacts(ticketId: $0.id.uuidString.lowercased(), state: "draft", words: "draft", identifier: key) } }
            if done { store.setDone(t.id, true) }
            f.ids[key] = t.id
            if working { f.running.insert(t.id) }
        }

        // Not planned: by stage, no day.
        ticket("Sort the relay retries", "REL-7", estimate: 30)
        ticket("Draft the orbit changelog", "ORB-9", estimate: 30)
        ticket("Look into importing reminders", "ATL-36", estimate: 60, stage: .intake)
        ticket("Merge the relay timeout fix", "REL-8", stage: .ship, ready: true)
        ticket("Resume a session by its id", "ORB-10", stage: .build, waiting: true, question: "Keep the old id?")

        // Tomorrow, for the week and the shutdown.
        ticket("Promote the relay beta to stable", "REL-12", day: BoardLogic.day(f.today, plus: 1), estimate: 30)
        ticket("Capture the atlas view", "ATL-47", day: BoardLogic.day(f.today, plus: 2), estimate: 90)

        // The tray: cards with no time, each with a needs band.
        ticket("Answer the export question", "ATL-44", day: f.today, estimate: 20, stage: .build, state: "awaiting_answers", waiting: true, question: "Keep the old export format?")
        ticket("Fix the orbit sync check", "ORB-15", day: f.today, estimate: 45, stage: .ship, state: "pr_watch", failing: true)
        ticket("Merge the relay retry fix", "REL-11", day: f.today, estimate: 15, stage: .ship, ready: true)
        ticket("Cache the atlas export", "ATL-45", day: f.today, estimate: 60, stage: .build, working: true)
        ticket("Renew the developer membership", "ORB-16", day: f.today, estimate: 15)
        ticket("Reply to the accountant", "REL-13", day: f.today, estimate: 10, done: true)
        if let id = f.ids["ORB-16"] { store.edit(id) { $0.rolledCount = 1 } }

        // Done yesterday, for Look back.
        ticket("Review the relay config", "REL-6", day: yesterday, estimate: 40, done: true)
        if let id = f.ids["REL-6"], let at = BoardLogic.date(ofDay: yesterday).flatMap({ Calendar.current.date(byAdding: .minute, value: minute(16), to: $0) }) {
            store.edit(id) { $0.completedAt = at; $0.focusLog[yesterday] = 40 * 60 }
        }

        switch shape {
        case .morning, .suggest:
            break
        case .midday, .evening:
            ticket("Triage the orbit backlog", "ORB-12", day: f.today, start: minute(8, 30), estimate: 45, done: true)
            ticket("Write the atlas export spec", "ATL-38", day: f.today, start: minute(10), estimate: 90, done: true)
            ticket("Stream the atlas export", "ATL-40", day: f.today, start: minute(13), estimate: 60, stage: .build, working: true)
            ticket("Release notes for the relay beta", "REL-9", day: f.today, start: minute(14, 30), estimate: 45)
            ticket("Review the orbit pull request", "ORB-14", day: f.today, start: minute(15, 30), estimate: 30)
        case .over:
            ticket("Write the atlas export spec", "ATL-38", day: f.today, start: minute(10), estimate: 90)
            ticket("Release notes for the relay beta", "REL-9", day: f.today, start: minute(14), estimate: 60)
            ticket("Migrate the orbit store", "ORB-17", day: f.today, estimate: 240, stage: .build)
            ticket("Write the relay docs", "REL-14", day: f.today, estimate: 180)
        }
        if shape == .evening {
            for key in ["ATL-44", "REL-11"] { if let id = f.ids[key] { store.setDone(id, true) } }
        }
        return f
    }

    private func proposal(_ f: Fixture) -> DayPlanner.Proposal {
        func block(_ key: String, _ title: String, _ start: Int, _ minutes: Int) -> DayPlanner.Block {
            DayPlanner.Block(taskId: f.ids[key]!, title: title, start: start, minutes: minutes)
        }
        return DayPlanner.Proposal(blocks: [block("ATL-44", "Answer the export question", minute(9, 45), 20),
                                            block("ATL-45", "Cache the atlas export", minute(10), 60),
                                            block("ORB-15", "Fix the orbit sync check", minute(11), 45)],
                                   leftOver: [f.ids["ORB-16"]!], focus: [])
    }

    // MARK: - Drawing

    private func card(_ t: BoardTask, _ b: Board, _ look: TodayCardLook) -> AnyView {
        var view = b.view
        view.cardSize = look.size
        return AnyView(BoardCardView(task: t, context: .init(t, in: b), view: view, session: nil, runState: nil, focused: false,
                                     ghost: look.ghost, canStart: false, statusColumn: BoardLogic.stage(of: t), suggested: look.suggested,
                                     onToggleDone: {}, onStart: {}, onOpenSession: {}, onOpenPullRequest: {}))
    }

    /// A day's timeline: Today's own (fills its pane, its Display options) or a ritual's.
    private func rail(_ f: Fixture, board b: Board, day d: String, now: Int, events list: [CalendarEventItem], options: TodayViewOptions? = nil,
                      proposal: DayPlanner.Proposal? = nil, dragging: (title: String, estimate: Int?)? = nil, previewMinute: Int? = nil) -> some View {
        let busy = TodayPlan.busy(events: list, tasks: BoardLogic.tasks(onDay: d, of: b, today: f.today), blocks: b.focusBlocks,
                                  day: d, snap: b.settings.snapMinutes)
        return TimeboxRail(board: b, day: d, isToday: d == f.today, events: list, selected: nil, running: f.running,
                           dragging: dragging, previewMinute: previewMinute, line: { _ in nil },
                           onSelect: { _ in }, onDropTask: { _, _ in }, onRetime: { _, _, _ in }, onClear: { _ in }, onAddEventAsTask: { _ in },
                           proposal: d == f.today ? proposal : nil,
                           fills: options != nil,
                           hours: options.map { TodayPlan.hours($0.hours, settings: b.settings, busy: busy) },
                           showsFree: options?.freeTime ?? false,
                           nowMinute: d == f.today ? now : nil,
                           showsDone: options?.doneToday ?? true)
    }

    private func today(_ f: Fixture, board: Board? = nil, now: Int, prompt: BoardNavigator.Ritual? = nil, options: TodayViewOptions = TodayViewOptions(),
                       calendarOn: Bool = true, reading: Bool = false, inspectorOpen: Bool = false, dragging: Bool = false,
                       proposal: DayPlanner.Proposal? = nil, suggesting: Bool = false,
                       dragged: (title: String, estimate: Int?)? = nil, previewMinute: Int? = nil) -> some View {
        let b = board ?? f.board
        let list = calendarOn ? events(f.today, today: f.today) : []
        return TodayView(board: b, today: f.today, day: .constant(f.today), selected: nil, running: f.running, events: list,
                         calendarOn: calendarOn, nowMinute: now, options: options, inspectorOpen: inspectorOpen, reading: reading,
                         dragging: dragging, proposal: proposal, suggesting: suggesting,
                         card: { t, look in card(t, b, look) }, onSelect: { _ in }, onSchedule: { _, _, _ in }, onQuickAdd: { _, _ in },
                         prompt: prompt, onSuggest: {}, onEstimate: {}) {
            rail(f, board: b, day: f.today, now: now, events: list, options: options, proposal: proposal, dragging: dragged, previewMinute: previewMinute)
        }
        .background(SettingsTheme.page)
    }

    /// Made again for each appearance: a view keeps state of its own.
    private func shoot<V: View>(_ name: String, width: CGFloat, height: CGFloat, _ view: () -> V) throws {
        for dark in [false, true] {
            NSAppearance.current = NSAppearance(named: dark ? .darkAqua : .aqua)
            try write(view(), name, width: width, height: height, dark: dark)
        }
    }

    private func write(_ view: some View, _ name: String, width: CGFloat, height: CGFloat, dark: Bool) throws {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LUNA_SNAPSHOT_DIR"]!)
        // A hosting view, not ImageRenderer: that one draws no scroll view and no menu.
        let host = NSHostingView(rootView: view.frame(width: width, height: height).environment(\.colorScheme, dark ? .dark : .light).lunaEnvironment())
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = CGRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }

    // MARK: - Today

    /// The study's scenarios that a fixture can show: Morning, Midday, Over, Suggest times, Dragging, Evening, Calendar off,
    /// Reading, Not planned folded, and the 1180 width with the inspector open.
    @Test func renderToday() throws {
        let island = IslandState.shared
        let was = island.calendarAccess
        island.calendarAccess = .authorized
        defer { island.calendarAccess = was }

        let morning = seed(.morning)
        try shoot("today-morning", width: 1440, height: 900) { today(morning, now: minute(8, 40), prompt: .planning) }

        let midday = seed(.midday)
        try shoot("today-midday", width: 1440, height: 900) { today(midday, now: minute(13, 20)) }
        try shoot("today-dragging", width: 1440, height: 900) { today(midday, now: minute(13, 20), dragging: true, dragged: ("Look into importing reminders", 60), previewMinute: minute(15)) }
        var folded = TodayViewOptions()
        folded.notPlanned = .fold
        try shoot("today-not-planned-folded", width: 1440, height: 900) { today(midday, now: minute(13, 20), options: folded) }
        try shoot("today-inspector-open", width: 1180, height: 900) { today(midday, now: minute(13, 20), inspectorOpen: true) }
        var all = TodayViewOptions()
        all.hours = .all; all.freeTime = false; all.weekends = .hide; all.doneToday = false
        try shoot("today-display-all-hours", width: 1440, height: 900) { today(midday, now: minute(13, 20), options: all) }

        let over = seed(.over)
        try shoot("today-over", width: 1440, height: 900) { today(over, now: minute(10, 30)) }

        let suggest = seed(.suggest)
        let plan = proposal(suggest)
        try shoot("today-suggest", width: 1440, height: 900) { today(suggest, now: minute(8, 50), proposal: plan) }
        try shoot("today-suggesting", width: 1440, height: 900) { today(suggest, now: minute(8, 50), suggesting: true) }

        let evening = seed(.evening)
        try shoot("today-evening", width: 1440, height: 900) { today(evening, now: minute(18, 20), prompt: .shutdown) }

        let off = seed(.midday)
        island.calendarAccess = .denied
        try shoot("today-calendar-off", width: 1440, height: 900) { today(off, now: minute(13, 20), calendarOn: false) }
        island.calendarAccess = .authorized

        let store = BoardStore.shared
        store.update { $0 = Board(); $0.machine = BoardMachineState(setUp: true, readAt: nil) }
        let reading = Fixture(store: store, today: store.today)
        try shoot("today-reading", width: 1440, height: 900) { today(reading, now: minute(9), calendarOn: true, reading: true) }
    }

    @Test func renderTheDisplayMenu() throws {
        var options = TodayViewOptions()
        options.notPlanned = .fold
        options.weekends = .dim
        try shoot("today-display-menu", width: 360, height: 280) {
            TodayDisplayMenu(options: .constant(options)).background(WindowChrome.raised).background(SettingsTheme.page)
        }
    }

    // MARK: - The rituals

    /// Plan the day: Look back, Choose today, Fit the day, Timebox. Shut down: What you did, What's left, Tomorrow.
    @Test func renderTheRituals() throws {
        let island = IslandState.shared
        let was = island.calendarAccess
        island.calendarAccess = .authorized
        let nav = BoardNavigator.shared
        defer { island.calendarAccess = was; nav.ritual = nil; nav.ritualStep = [:] }

        let f = seed(.midday)
        let plan = proposal(f)
        let steps: [(BoardNavigator.Ritual, Int, String)] = [
            (.planning, 0, "today-ritual-plan-look-back"), (.planning, 1, "today-ritual-plan-choose-today"),
            (.planning, 2, "today-ritual-plan-fit-the-day"), (.planning, 3, "today-ritual-plan-timebox"),
            (.shutdown, 0, "today-ritual-shut-what-you-did"), (.shutdown, 1, "today-ritual-shut-whats-left"),
            (.shutdown, 2, "today-ritual-shut-tomorrow"),
        ]
        for (r, step, name) in steps {
            nav.ritual = r
            nav.ritualStep = [r: step]
            let now = r == .planning ? minute(8, 40) : minute(18, 20)
            try shoot(name, width: 1440, height: 900) {
                RitualView(ritual: r, board: f.board, today: f.today, events: { events($0, today: f.today) }, calendarOn: true,
                           running: f.running, selected: nil, proposal: r == .planning && step == 3 ? plan : nil,
                           onSelect: { _ in }, card: { t, look in card(t, f.board, look) }) { d in
                    rail(f, board: f.board, day: d, now: now, events: events(d, today: f.today))
                }
                .background(SettingsTheme.page)
            }
        }
    }

    /// A ritual row with its Move control open. The menu is a popover (a window of its own, never in the PNG),
    /// so its list is drawn under the row from the same targets.
    @Test func renderARitualRowWithItsMoveMenuOpen() throws {
        let f = seed(.midday)
        let t = f.board.tasks.first { $0.id == f.ids["ATL-44"] }!
        let targets = RitualDays.moveTargets(from: f.today, today: f.today, board: f.board, events: { events($0, today: f.today) }, calendar: true)
        let row = RitualDays.Row(id: t.id.uuidString.lowercased(), task: t, title: t.title, displayId: "ATL-44", estimate: 20)
        let rows = targets.map { PopoverListRow(id: $0.day ?? "none", title: $0.title, detail: $0.detail) }
        try shoot("today-ritual-row-move", width: 640, height: 260) {
            VStack(alignment: .leading, spacing: 10) {
                RitualRow(row: row, meta: "20m", middle: { EmptyView() }, control: {
                    MoveControl(title: "Move", targets: targets, onDefault: {}, onPick: { _ in }, opened: .constant(true))
                })
                PopoverList(title: nil, rows: rows, chosen: rows.first?.id, width: 232) { _ in }
                    .background(WindowChrome.raised, in: .rect(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(WindowChrome.hairline))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                Spacer(minLength: 0)
            }
            .padding(16).background(SettingsTheme.page)
        }
    }
}
