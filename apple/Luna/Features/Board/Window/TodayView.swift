import SwiftUI
import LunaDesign
import AppKit

/// How Today draws one card.
struct TodayCardLook: Equatable {
    var size: BoardViewOptions.CardSize
    var ghost = false
    var suggested: String? = nil
}

/// The Today mode, as the Luna UI Study's Today page draws it: the day bar, Not planned beside the day,
/// and the day once: the tray of cards with no time over the timeline.
struct TodayView<Timeline: View>: View {
    /// The board as filtered: the filter bar narrows every pane.
    let board: Board
    let today: String
    @Binding var day: String
    let selected: UUID?
    let running: Set<UUID>
    /// The shown day's events.
    let events: [CalendarEventItem]
    /// Each day of the week's events, for its load; nil: not read (outside the calendar's two weeks), so tasks only.
    var weekEvents: (String) -> [CalendarEventItem]? = { _ in nil }
    let calendarOn: Bool
    /// Minutes past midnight now.
    var nowMinute: Int = TodayPlan.minute(of: Date())
    let options: TodayViewOptions
    var inspectorOpen = false
    var reading = false
    /// nav.dragging != nil
    var dragging = false
    var proposal: DayPlanner.Proposal? = nil
    /// Suggest times is at work.
    var suggesting = false
    let card: (BoardTask, TodayCardLook) -> AnyView
    let onSelect: (UUID) -> Void
    /// A card onto a day (nil takes it off its day), before another card on it or at the end.
    let onSchedule: (UUID, String?, UUID?) -> Void
    /// A template onto a day, or into Intake with none.
    var onDropTemplate: (UUID, String?) -> Void = { _, _ in }
    /// A title typed: onto the day, or into Intake with none.
    let onQuickAdd: (String, String?) -> Void
    /// A card picked up: the timeline previews it where it would land.
    var onDragStart: (UUID) -> Void = { _ in }
    var prompt: BoardNavigator.Ritual? = nil
    var onRitual: (BoardNavigator.Ritual) -> Void = { _ in }
    var onNotToday: (BoardNavigator.Ritual) -> Void = { _ in }
    var onFit: () -> Void = {}
    /// nil: Suggestions are off.
    var onSuggest: (() -> Void)? = nil
    var onEstimate: (() -> Void)? = nil
    var onKeepAll: () -> Void = {}
    var onDiscardAll: () -> Void = {}
    var onFold: (Bool) -> Void = { _ in }
    var onAllowCalendar: () -> Void = {}
    @ViewBuilder let timeline: () -> Timeline

    @State private var openedByHand = false
    @State private var draggedId: UUID?

    nonisolated static var notPlannedWidth: CGFloat { TodayNotPlanned.width }

    /// The options fold it, or the inspector does until the user opens it by hand.
    nonisolated static func isFolded(_ options: TodayViewOptions, inspectorOpen: Bool, openedByHand: Bool) -> Bool {
        if openedByHand { return false }
        return options.notPlanned == .fold || inspectorOpen
    }

    private var folded: Bool { Self.isFolded(options, inspectorOpen: inspectorOpen, openedByHand: openedByHand) }

    var body: some View {
        let week = TodayPlan.week(of: day)
        let byDay = TodayPlan.byDay(week, board: board, today: today)
        let tasks = byDay[day] ?? []
        let loads = TodayPlan.weekLoads(week, board: board, today: today,
                                        events: { $0 == day ? events : weekEvents($0) }, calendar: calendarOn)
        VStack(spacing: 0) {
            TodayDayBar(week: week, day: day, today: today, loads: loads, weekends: options.weekends, reading: reading,
                        dragging: dragging, onPick: { day = $0 }, onDrop: { items, d in drop(items, on: d) }, onFit: onFit)
            HStack(spacing: 0) {
                TodayNotPlanned(sections: TodayPlan.sections(board), reading: reading, folded: folded, dragging: dragging,
                                card: { t in card(t, TodayCardLook(size: .compact, ghost: draggedId == t.id)) },
                                onFold: { fold in
                                    openedByHand = !fold
                                    onFold(fold)
                                },
                                onDrop: { drop($0, on: nil) },
                                onDragStart: pickedUp,
                                onQuickAdd: { onQuickAdd($0, nil) })
                dayPane(tasks)
            }
            keys
        }
        .onChange(of: inspectorOpen) { _, open in if !open { openedByHand = false } }
        .onChange(of: dragging) { _, on in if !on { draggedId = nil } }
    }

    // MARK: - The day

    private func dayPane(_ tasks: [BoardTask]) -> some View {
        let loose = TodayPlan.tray(tasks, day: day).filter { options.doneToday || !$0.isDone }
        let open = tasks.filter { !$0.isDone }
        let isToday = day == today
        let allDay = events.filter(\.isAllDay)
        let wanted = Set((proposal?.leftOver ?? []) + (proposal?.blocks.map(\.taskId) ?? []))
        let names = Dictionary(uniqueKeysWithValues: board.tasks.filter { wanted.contains($0.id) }.map { ($0.id, board.displayId(of: $0) ?? $0.title) })
        let words = prompt.map {
            Rituals.promptWords($0, onDay: open.count, untimed: loose.filter { !$0.isDone }.count, open: open.count,
                                shutdownAt: board.settings.shutdownAt)
        } ?? ""
        return VStack(spacing: 0) {
            TodayTray(day: day, today: today, cards: loose, allDay: allDay, calendarOn: calendarOn, reading: reading,
                      ghost: draggedId, prompt: isToday ? prompt : nil, promptWords: words, proposal: proposal, names: names,
                      dayEnd: board.settings.dayEndsAt, suggesting: suggesting, card: card, onSelect: onSelect,
                      onDragStart: pickedUp, onDrop: { drop($0, on: day) }, onQuickAdd: { onQuickAdd($0, day) },
                      onRitual: onRitual, onNotToday: onNotToday, onSuggest: onSuggest, onEstimate: onEstimate,
                      onKeepAll: onKeepAll, onDiscardAll: onDiscardAll, onAllowCalendar: onAllowCalendar)
            timeline().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity)
    }

    private func pickedUp(_ id: UUID) {
        draggedId = id
        onDragStart(id)
    }

    /// A card or a template dropped: onto a day (nil: off its day, into Intake for a template).
    private func drop(_ items: [String], on target: String?) -> Bool {
        guard let s = items.first else { return false }
        if let tpl = BoardColumnView<EmptyView>.template(s) { onDropTemplate(tpl, target); return true }
        guard let id = UUID(uuidString: s) else { return false }
        onSchedule(id, target, nil)
        return true
    }

    // MARK: - Keys

    private var keys: some View {
        HStack(spacing: 14) {
            ForEach([("← →", "day"), ("t", "today"), ("⌘↩", "open"), ("⌘⇧P", "plan the day")], id: \.0) { k, w in
                HStack(spacing: 5) { ListKeycap(k); Text(w) }
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        .padding(.horizontal, 16).frame(height: 28)
        .background(SettingsTheme.page)
        .overlay(alignment: .top) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
    }
}

/// A card's stage, small and grey: Today's rows and the timeline's blocks.
struct StagePill: View {
    let stage: BoardStage
    var body: some View {
        Text(stage.name).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Color.primary.opacity(0.05), in: Capsule())
    }
}
