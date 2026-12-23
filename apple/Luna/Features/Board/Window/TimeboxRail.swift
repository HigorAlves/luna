import SwiftUI
import LunaDesign
import AppKit
import UniformTypeIdentifiers
import BuddyEngine

/// Today's timeline, as the Luna UI Study's Today page draws it: the Mac's
/// calendars (read only, as `CalendarService` has them, drawn as Calendar
/// draws them) under the day's timeboxed cards (white, in Luna's own look)
/// and Suggest times' blocks (dashed, until kept). A card dropped here
/// takes the time under the pointer, snapped to the board's grid; a block
/// drags to a new time and its bottom edge to a new length.
struct TimeboxRail: View {
    let board: Board
    /// The day shown.
    let day: String
    /// The real today: only it has a now line.
    var isToday = true
    let events: [CalendarEventItem]
    let selected: UUID?
    var running: Set<UUID> = []
    /// What is being dragged, when it is known (a card or a template): the
    /// drop's preview takes its title and length.
    var dragging: (title: String, estimate: Int?)? = nil
    /// Snapshots only: a drop's preview drawn as if a card were over this minute.
    var previewMinute: Int? = nil
    /// A card's one line about now.
    var line: (BoardTask) -> String? = { _ in nil }
    let onSelect: (UUID) -> Void
    let onDropTask: (UUID, Int) -> Void
    var onDropTemplate: ((UUID, Int) -> Void)? = nil
    /// A block moved (minutes nil: its estimate stays) or stretched (its new length).
    let onRetime: (UUID, _ start: Int, _ minutes: Int?) -> Void
    let onClear: (UUID) -> Void
    let onAddEventAsTask: (CalendarEventItem) -> Void
    /// Suggest times' blocks, shown dashed until kept.
    var proposal: DayPlanner.Proposal? = nil
    /// Apple's estimates, shown until kept.
    var estimates: [PlanSuggestions.Suggestion] = []
    /// Focus done on the clock (`FocusHistory.spans`) and the focus under way, a pause a gap (`PomodoroEngine.focusSpans`): focus red, hatched.
    var focusSpans: [FocusBlocks.Span] = []
    var focusRunning: [FocusBlocks.Span] = []
    /// A kept focus block's Remove.
    var onRemoveFocus: ((UUID) -> Void)? = nil
    /// Today: the rail fills its pane; else it is `width` wide.
    var fills = false
    /// Display's Hours; nil: the day's hours, widened to what is on it.
    var hours: TodayPlan.Span? = nil
    /// Display's Free time: "1h free" in each gap.
    var showsFree = false
    /// Today's now, for the gaps and the Now block; nil: another day.
    var nowMinute: Int? = nil
    /// Display's Done today: false hides done blocks.
    var showsDone = true
    /// ✓ and ✕ on a suggested block.
    var onKeepOne: ((UUID) -> Void)? = nil
    var onDiscardOne: ((UUID) -> Void)? = nil
    /// ✓ and ✕ on a suggested focus block, by its start minute.
    var onKeepFocus: ((Int) -> Void)? = nil
    var onDiscardFocus: ((Int) -> Void)? = nil
    /// The Now block's Focus.
    var onFocus: ((UUID) -> Void)? = nil
    /// The tray's cards fly to their blocks (by task id).
    var cards: Namespace.ID? = nil

    nonisolated static let width: CGFloat = 330
    nonisolated static let hourHeight: CGFloat = 76
    /// Where blocks start: the hour's number sits left of it.
    nonisolated static let gutter: CGFloat = 36
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var dropMinute: Int?
    /// A block being moved or stretched: its id, the minutes it would take, and whether its length changes.
    @State private var live: (id: UUID, start: Int, minutes: Int, stretched: Bool)?

    /// The minute under a point `y` down the rail, snapped.
    nonisolated static func minute(atY y: CGFloat, dayStart: Int, snap: Int, hourHeight: CGFloat = hourHeight) -> Int {
        let raw = Double(dayStart) + Double(y / hourHeight) * 60
        let s = Double(max(1, snap))
        return max(0, min(24 * 60 - snap, Int((raw / s).rounded(.down) * s)))
    }

    nonisolated static func y(ofMinute m: Int, dayStart: Int, hourHeight: CGFloat = hourHeight) -> CGFloat {
        CGFloat(m - dayStart) / 60 * hourHeight
    }

    /// The banner's words: "3 blocks · 2h · focus 1h · 1 doesn't fit"; focus alone when it is all there is.
    nonisolated static func bannerWords(_ p: DayPlanner.Proposal) -> String {
        var parts: [String] = []
        if !p.blocks.isEmpty || p.focus.isEmpty {
            parts.append("\(p.blocks.count) block\(p.blocks.count == 1 ? "" : "s") · \(BoardLogic.duration(minutes: p.minutes))")
        }
        if !p.focus.isEmpty { parts.append("focus \(BoardLogic.duration(minutes: p.focusMinutes))") }
        if !p.leftOver.isEmpty { parts.append("\(p.leftOver.count) don't fit") }
        return parts.joined(separator: " · ")
    }

    /// The preview's words: "14:15 – 15:00 · 45m".
    nonisolated static func previewLabel(start: Int, minutes: Int) -> String {
        let end = start + minutes
        return String(format: "%02d:%02d – %02d:%02d · ", start / 60, start % 60, end / 60 % 24, end % 60) + BoardLogic.duration(minutes: minutes)
    }

    /// A block's new length as its bottom edge is dragged `dy` points: on the
    /// grid, never under one step, never past midnight.
    nonisolated static func stretched(minutes: Int, by dy: CGFloat, start: Int, snap: Int, hourHeight: CGFloat = hourHeight) -> Int {
        let step = max(1, snap)
        let m = max(step, Int((Double(minutes) + Double(dy / hourHeight) * 60) / Double(step)) * step)
        return min(m, max(step, 24 * 60 - start))
    }

    /// Where a dropped card starts: the minute under the pointer, held back
    /// so its block ends by midnight.
    nonisolated static func dropStart(atY y: CGFloat, dayStart: Int, snap: Int, minutes: Int) -> Int {
        let latest = (24 * 60 - minutes) / max(1, snap) * max(1, snap)
        return max(0, min(minute(atY: y, dayStart: dayStart, snap: snap), latest))
    }

    /// Blocks that overlap sit side by side: each gets a lane and the lane count of its cluster.
    nonisolated static func lanes(_ spans: [(id: String, start: Int, end: Int)]) -> [String: (lane: Int, of: Int)] {
        let sorted = spans.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
        var out: [String: (Int, Int)] = [:]
        var cluster: [(id: String, start: Int, end: Int, lane: Int)] = []
        var clusterEnd = Int.min
        func close() {
            let n = (cluster.map(\.lane).max() ?? 0) + 1
            for c in cluster { out[c.id] = (c.lane, n) }
            cluster = []
        }
        for s in sorted {
            if s.start >= clusterEnd { close(); clusterEnd = Int.min }
            var lane = 0
            while cluster.contains(where: { $0.lane == lane && $0.end > s.start }) { lane += 1 }
            cluster.append((s.id, s.start, s.end, lane))
            clusterEnd = max(clusterEnd, s.end)
        }
        close()
        return out
    }

    /// The day's blocks and hours, worked out once a draw: the timed cards
    /// (with a time on this day), the calendar's events, the first and last hour.
    private struct Span {
        let tasks: [BoardTask]
        let timed: [CalendarEventItem]
        let allDay: [CalendarEventItem]
        let start: Int
        let end: Int
    }

    private var span: Span {
        let snap = board.settings.snapMinutes
        let tasks = board.tasks.filter { TodayPlan.isTimed($0, on: day) }
        let timed = events.filter { !$0.isAllDay && BoardLogic.dayKey($0.startDate) == day }
        let allDay = events.filter { $0.isAllDay && BoardLogic.dayKey($0.startDate) <= day && BoardLogic.dayKey($0.endDate.addingTimeInterval(-1)) >= day }
        let first = (tasks.compactMap(\.startMinute) + timed.map { minuteOfDay($0.startDate) }).min()
        let last = (tasks.compactMap { TodayPlan.end($0, snap: snap) } + timed.map { minuteOfDay($0.endDate) }).max()
        let s = board.settings
        if let hours { return Span(tasks: tasks, timed: timed, allDay: allDay, start: hours.start, end: hours.end) }
        return Span(tasks: tasks, timed: timed, allDay: allDay,
                    start: min(s.dayStartsAt, first ?? s.dayStartsAt) / 60 * 60,
                    end: min(24 * 60, max(s.dayEndsAt, last ?? s.dayEndsAt)))
    }

    private func minuteOfDay(_ d: Date) -> Int { TodayPlan.minute(of: d) }

    /// The minute the now line and the gaps start from: only the real today has one.
    private var nowM: Int? { nowMinute ?? (isToday ? minuteOfDay(Date()) : nil) }

    /// How long the dragged thing's block will be.
    private var dropLength: Int { BoardLogic.blockMinutes(dragging?.estimate, snap: board.settings.snapMinutes) }

    var body: some View {
        let d = span
        let allDay = d.allDay
        VStack(alignment: .leading, spacing: 0) {
            // On Today the tray above says the all-day events, and the blocks say what they are: no second row, no legend.
            if !fills {
            VStack(alignment: .leading, spacing: 6) {
                if !allDay.isEmpty {
                    HStack(spacing: 6) {
                        Text("All day").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary).frame(width: 36, alignment: .leading)
                        ForEach(allDay) { e in
                            let tint = Color(hex: e.colorHex ?? "#3B82F6")
                            Text(e.title).font(.system(size: 10.5)).lineLimit(1).foregroundStyle(ink(tint))
                                .padding(.leading, 9).padding(.trailing, 7).padding(.vertical, 1)
                                .background(tint.opacity(0.16), in: .rect(cornerRadius: 4))
                                .overlay(alignment: .leading) { Rectangle().fill(tint).frame(width: 3) }
                                .clipShape(.rect(cornerRadius: 4))
                        }
                    }
                }
                legend
            }
            .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 6)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    timeline(d).id("timeline")
                }
                .scrollIndicators(.never)
                .onAppear { proxy.scrollTo(isToday ? "now" : "start", anchor: isToday ? .center : .top) }
                // Another day opens at its own start, today at now.
                .onChange(of: day) { _, _ in proxy.scrollTo(isToday ? "now" : "start", anchor: isToday ? .center : .top) }
            }
        }
        .frame(minWidth: fills ? nil : Self.width, maxWidth: fills ? .infinity : Self.width)
        .background(WindowChrome.raised.opacity(0.5))
    }

    /// Calendar event, Task, Suggested: what each look means.
    private var legend: some View {
        HStack(spacing: 14) {
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2).fill(Color(hex: "#3B82F6").opacity(0.16)).frame(width: 14, height: 10)
                    .overlay(alignment: .leading) { Rectangle().fill(Color(hex: "#3B82F6")).frame(width: 2) }
                    .clipShape(.rect(cornerRadius: 2))
                Text("Calendar event")
            }
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 3).fill(WindowChrome.raised).frame(width: 14, height: 10)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(SettingsTheme.accent.opacity(0.55), lineWidth: 1.5))
                Text("Task")
            }
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 3).strokeBorder(SettingsTheme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2])).frame(width: 14, height: 10)
                Text("Suggested")
            }
            HStack(spacing: 5) {
                FocusHatch(corner: 3).frame(width: 14, height: 10)
                Text("Focus")
            }
        }
        .font(.system(size: 10.5)).foregroundStyle(.secondary)
    }

    /// A calendar's text on its wash: darker on a light page, lighter on a dark one.
    private func ink(_ tint: Color) -> Color {
        colorScheme == .dark ? tint.mix(with: .white, by: 0.35) : tint.mix(with: .black, by: 0.4)
    }

    private func timeline(_ d: Span) -> some View {
        let dayStart = d.start, dayEnd = d.end, timed = d.timed
        let tasks = showsDone ? d.tasks : d.tasks.filter { !$0.isDone }
        let snap = board.settings.snapMinutes
        let hours = Array(stride(from: dayStart, through: dayEnd, by: 60))
        let height = Self.y(ofMinute: dayEnd, dayStart: dayStart) + 12
        let suggested = proposal?.blocks ?? []
        let focus = FocusBlocks.items(day: day, board: board, spans: focusSpans, running: isToday ? focusRunning : [],
                                      suggestions: isToday ? proposal?.focus ?? [] : [])
        // Suggestions take lanes too, so one never covers a card or an event.
        let spans: [(id: String, start: Int, end: Int)] =
            tasks.map { t in
                let s = live?.id == t.id ? live!.start : t.startMinute!
                let m = live?.id == t.id ? live!.minutes : BoardLogic.blockMinutes(t.estimateMinutes, snap: snap)
                return (t.id.uuidString, s, s + m)
            } + timed.map { ($0.id, minuteOfDay($0.startDate), max(minuteOfDay($0.endDate), minuteOfDay($0.startDate) + 15)) }
            + suggested.map { ("suggested-\($0.taskId)", $0.start, $0.start + $0.minutes) }
            + focus.map { ($0.id, $0.start, $0.end) }
        let lanes = Self.lanes(spans)
        // Meetings, cards, focus and suggestions fill the day; what is left between them is a gap.
        let busy = TodayPlan.busy(events: timed, tasks: tasks, blocks: [], day: day, snap: snap)
            + suggested.map { TodayPlan.Span(start: $0.start, end: $0.start + $0.minutes) }
            + focus.map { TodayPlan.Span(start: $0.start, end: $0.end) }
        let gaps = showsFree ? TodayPlan.gaps(from: dayStart, to: dayEnd, busy: busy, now: nowM) : []
        let previewAt = dropMinute ?? previewMinute
        return GeometryReader { g in
            let width = g.size.width - Self.gutter - 6
            ZStack(alignment: .topLeading) {
                ForEach(hours, id: \.self) { h in
                    // The study's hour: a hairline, its number just under it at the left.
                    VStack(alignment: .leading, spacing: 1) {
                        Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1)
                        Text(TodayPlan.clock(h)).font(.system(size: 10)).monospacedDigit().foregroundStyle(.tertiary).padding(.leading, 2)
                    }
                    .frame(width: g.size.width)
                    .offset(y: Self.y(ofMinute: h, dayStart: dayStart))
                    .id(h == hours.first ? "start" : "hour-\(h)")
                }
                ForEach(gaps, id: \.start) { gap in
                    gapBox(gap, dropHere: previewAt.map { $0 >= gap.start && $0 < gap.end } ?? false)
                        .frame(width: width - 4, height: max(10, CGFloat(gap.minutes) / 60 * Self.hourHeight - 5))
                        .offset(x: Self.gutter, y: Self.y(ofMinute: gap.start, dayStart: dayStart) + 2)
                }
                ForEach(timed) { e in
                    let s = minuteOfDay(e.startDate), end = max(minuteOfDay(e.endDate), s + 15)
                    let lane = lanes[e.id] ?? (0, 1)
                    eventBlock(e, start: s, end: end)
                        .frame(width: width / CGFloat(lane.of) - 2, height: max(14, Self.y(ofMinute: end, dayStart: dayStart) - Self.y(ofMinute: s, dayStart: dayStart) - 2))
                        .offset(x: Self.gutter + width / CGFloat(lane.of) * CGFloat(lane.lane), y: Self.y(ofMinute: s, dayStart: dayStart) + 1)
                }
                ForEach(tasks) { t in
                    let s = live?.id == t.id ? live!.start : t.startMinute!
                    let m = live?.id == t.id ? live!.minutes : BoardLogic.blockMinutes(t.estimateMinutes, snap: snap)
                    let lane = lanes[t.id.uuidString] ?? (0, 1)
                    // Tasks sit a little in from the calendar's events, as the study draws them.
                    taskBlock(t, start: s, minutes: m)
                        .frame(width: (width - 6) / CGFloat(lane.of) - 2, height: max(20, CGFloat(m) / 60 * Self.hourHeight - 2))
                        .offset(x: Self.gutter + 6 + (width - 6) / CGFloat(lane.of) * CGFloat(lane.lane), y: Self.y(ofMinute: s, dayStart: dayStart) + 1)
                        .flies(t.id, in: cards)
                }
                if !suggested.isEmpty {
                    ForEach(suggested) { block in
                        let lane = lanes["suggested-\(block.taskId)"] ?? (0, 1)
                        suggestedBlock(block)
                            .frame(width: (width - 6) / CGFloat(lane.of) - 2, height: max(20, CGFloat(block.minutes) / 60 * Self.hourHeight - 2), alignment: .topLeading)
                            .offset(x: Self.gutter + 6 + (width - 6) / CGFloat(lane.of) * CGFloat(lane.lane), y: Self.y(ofMinute: block.start, dayStart: dayStart) + 1)
                    }
                }
                ForEach(focus) { item in
                    let lane = lanes[item.id] ?? (0, 1)
                    focusBlock(item)
                        .frame(width: (width - 6) / CGFloat(lane.of) - 2,
                               height: max(14, CGFloat(item.end - item.start) / 60 * Self.hourHeight - 2))
                        .offset(x: Self.gutter + 6 + (width - 6) / CGFloat(lane.of) * CGFloat(lane.lane), y: Self.y(ofMinute: item.start, dayStart: dayStart) + 1)
                }
                if let at = previewAt {
                    dropPreview(at: at, width: width, dayStart: dayStart, busy: busy)
                }
                if let live {
                    // A block moved or stretched in place says where it will land.
                    timeFlag(live.start)
                        .offset(y: Self.y(ofMinute: live.start, dayStart: dayStart) - 8)
                        .allowsHitTesting(false)
                }
                nowLine(width: width, dayStart: dayStart, dayEnd: dayEnd)
            }
            .frame(width: g.size.width, height: height, alignment: .topLeading)
            .contentShape(Rectangle())
            // A drop delegate, not hover: while a card is dragged, the window
            // sends no hover, only the drag's own updates, so the preview follows them.
            .onDrop(of: [.text], delegate: RailDrop(
                minute: { y in Self.dropStart(atY: y, dayStart: dayStart, snap: snap, minutes: dropLength) },
                dropMinute: $dropMinute,
                perform: { raw, minute in
                    if let tpl = BoardColumnView<EmptyView>.template(raw) { onDropTemplate?(tpl, minute); return }
                    if let id = UUID(uuidString: raw) { onDropTask(id, minute) }
                }))
        }
        .frame(height: height)
        .padding(.leading, 8).padding(.trailing, 4).padding(.bottom, 12)
    }

    /// Focus in its own red, hatched so it reads as neither a meeting nor a
    /// task; a suggested block dashed until kept (docs/design/island/island-redesign.html, "Focus" · on the day).
    @ViewBuilder private func focusBlock(_ item: FocusBlocks.Item) -> some View {
        let red = Color(hex: BotState.error.hex)
        let ticket = item.taskId.flatMap { id in board.tasks.first { $0.id == id } }
        let label = HStack(spacing: 5) {
            Image(systemName: "timer").font(.system(size: 9.5, weight: .semibold))
            Text(item.kind == .done ? "Focus" : ticket.map { board.displayId(of: $0) ?? $0.title } ?? "Focus")
                .font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
        }
        .foregroundStyle(ink(red))
        .padding(.horizontal, 6).padding(.vertical, 3)
        switch item.kind {
        case .suggested:
            HStack(spacing: 4) {
                label
                Spacer(minLength: 0)
                keepButtons(keep: onKeepFocus.map { f in { f(item.start) } }, discard: onDiscardFocus.map { f in { f(item.start) } })
                    .padding(.trailing, 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(WindowChrome.raised.opacity(0.6), in: .rect(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(red, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
            .help("A suggested focus block: kept only when you keep it")
        case .done, .kept:
            label.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background { FocusHatch(corner: 6) }
                .contextMenu {
                    if item.kind == .kept, let id = UUID(uuidString: item.id.replacingOccurrences(of: "kept-", with: "")), let onRemoveFocus {
                        Button("Remove focus block", systemImage: "trash") { onRemoveFocus(id) }
                    }
                }
                .help(item.kind == .kept ? "A focus block: the notch offers to start focus as it begins" : "Focus done")
        }
    }

    /// Where the card will land: its length at the snapped time, its title,
    /// the times it will take, and the start in the gutter.
    private func dropPreview(at start: Int, width: CGFloat, dayStart: Int, busy: [TodayPlan.Span]) -> some View {
        let minutes = dropLength
        let fits = !busy.contains { $0.start < start + minutes && $0.end > start }
        let height = max(22, CGFloat(minutes) / 60 * Self.hourHeight - 2)
        return ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.previewLabel(start: start, minutes: minutes) + (fits ? " · fits" : ""))
                    .font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(SettingsTheme.accent).lineLimit(1)
                if let t = dragging, height >= 36 {
                    Text(t.title).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(height >= 56 ? 2 : 1)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .frame(width: width - 8, height: height, alignment: .topLeading)
            // Solid under the wash: over a block it would land beside, it still reads.
            .background(SettingsTheme.accent.opacity(0.10), in: .rect(cornerRadius: 8, style: .continuous))
            .background(SettingsTheme.page, in: .rect(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SettingsTheme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
            .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
            .offset(x: Self.gutter + 6, y: Self.y(ofMinute: start, dayStart: dayStart) + 1)
            timeFlag(start)
                .offset(y: Self.y(ofMinute: start, dayStart: dayStart) - 8)
        }
        .allowsHitTesting(false)
        .animation(Motion.press(reduceMotion), value: start)
    }

    /// The start, on the accent, over the gutter's hours: "14:15".
    private func timeFlag(_ start: Int) -> some View {
        Text(TodayPlan.clock(start))
            .font(.system(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(SettingsTheme.onAccent)
            .padding(.horizontal, 4).frame(height: 16)
            .background(SettingsTheme.accent, in: .rect(cornerRadius: 4, style: .continuous))
            .frame(width: Self.gutter + 4, alignment: .leading)
    }

    @ViewBuilder private func nowLine(width: CGFloat, dayStart: Int, dayEnd: Int) -> some View {
        // The line moves when the board redraws (a minute's change is not
        // worth a frame a second): a TimelineView per minute would wake
        // the window for nothing between changes.
        if let m = nowM, m >= dayStart, m <= dayEnd {
            let red = Color(hex: BotState.error.hex)
            HStack(spacing: 0) {
                Circle().fill(red).frame(width: 8, height: 8)
                Rectangle().fill(red).frame(height: 2).padding(.leading, -2)
            }
            .frame(width: width + 10)
            .offset(x: Self.gutter - 6, y: Self.y(ofMinute: m, dayStart: dayStart) - 4)
            .id("now")
            .allowsHitTesting(false)
        }
    }

    /// A free stretch of the day, as the study draws it: a dashed box that says its length.
    private func gapBox(_ gap: TodayPlan.Span, dropHere: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return HStack {
            if !dropHere { Text("\(BoardLogic.duration(minutes: gap.minutes)) free").font(.system(size: 11)).foregroundStyle(.tertiary) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background(dropHere ? SettingsTheme.accent.opacity(0.04) : Color.clear, in: shape)
        .overlay(shape.strokeBorder(dropHere ? SettingsTheme.accent : Color.primary.opacity(0.13), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// ✓ keeps and ✕ discards a suggestion.
    @ViewBuilder private func keepButtons(keep: (() -> Void)?, discard: (() -> Void)?) -> some View {
        if keep != nil || discard != nil {
            HStack(spacing: 2) {
                if let keep { keepButton("checkmark", "Keep this time", keep) }
                if let discard { keepButton("xmark", "Discard", discard) }
            }
        }
    }

    private func keepButton(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
                .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 5, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    /// Suggest times' block: dashed in the accent until kept.
    private func suggestedBlock(_ block: DayPlanner.Block) -> some View {
        let task = board.tasks.first { $0.id == block.taskId }
        let range = "\(TodayPlan.clock(block.start)) – \(TodayPlan.clock(block.start + block.minutes))"
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").font(.system(size: 11)).foregroundStyle(SettingsTheme.accent)
                if let task, let id = board.displayId(of: task) { Text(id).font(.system(size: 10.5, weight: .semibold, design: .monospaced)) }
                Text(block.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Spacer(minLength: 0)
                Text(range).font(.system(size: 11)).monospacedDigit().lineLimit(1).fixedSize()
                keepButtons(keep: onKeepOne.map { f in { f(block.taskId) } }, discard: onDiscardOne.map { f in { f(block.taskId) } })
            }
            .foregroundStyle(SettingsTheme.accent)
            .frame(height: 17)
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(SettingsTheme.accent.opacity(0.06), in: .rect(cornerRadius: 8, style: .continuous))
        .background(SettingsTheme.page, in: .rect(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SettingsTheme.accent.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
        .clipShape(.rect(cornerRadius: 8, style: .continuous))
        .help("Suggested time: kept only when you keep it")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggested: \(block.title), \(range)")
    }

    /// As Calendar draws an event: its colour's wash, a bar of it, no border.
    private func eventBlock(_ e: CalendarEventItem, start: Int, end: Int) -> some View {
        let tint = Color(hex: e.colorHex ?? "#3B82F6")
        let past = nowM.map { end <= $0 } ?? false
        return HStack(spacing: 0) {
            Rectangle().fill(tint).frame(width: 3)
            Group {
                if end - start >= 45 {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(e.title).fontWeight(.bold).lineLimit(1)
                        Text("\(TodayPlan.clock(start)) – \(TodayPlan.clock(end))").monospacedDigit().lineLimit(1)
                    }
                } else {
                    Text("\(Text(e.title).fontWeight(.bold)) · \(TodayPlan.clock(start))").monospacedDigit().lineLimit(1)
                }
            }
            .font(.system(size: 11)).foregroundStyle(ink(tint))
            .padding(.horizontal, 8).padding(.vertical, 4)
            Spacer(minLength: 0)
            if e.joinURL != nil, !past {
                Button { CalendarService.join(e) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "video").font(.system(size: 10, weight: .semibold))
                        Text("Join").font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(.white).padding(.horizontal, 8).frame(height: 20)
                    .background(tint, in: .capsule).contentShape(.capsule)
                }
                .buttonStyle(.plain).padding(.trailing, 6).padding(.top, 3).help("Join, and pause focus")
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(tint.opacity(0.16))
        .clipShape(.rect(cornerRadius: 4))
        .opacity(past ? 0.55 : 1)
        .contextMenu {
            Button("Add as task", systemImage: "plus.rectangle.on.rectangle") { onAddEventAsTask(e) }
            if e.joinURL != nil { Button("Join, and pause focus", systemImage: "video") { CalendarService.join(e) } }
        }
        .help("\(e.title): from your calendar, shown here only")
    }

    /// The colour of what a block asks of you.
    private func toneColor(_ tone: BoardCardState.Needs.Tone) -> Color {
        switch tone {
        case .warn: Color(hex: BotState.approval.hex)
        case .bad: Color(hex: BotState.error.hex)
        case .good: Color(hex: BotState.finished.hex)
        }
    }

    /// Text and symbols of that colour: dark enough on a light page, light on a dark one.
    private func toneInk(_ tone: BoardCardState.Needs.Tone) -> Color {
        switch tone {
        case .warn: InspectorInk.approval
        case .bad: InspectorInk.removed
        case .good: InspectorInk.added
        }
    }

    /// Luna's own look: a white card with a left edge in the colour of what it asks of you, and as many
    /// rows as its height allows: the key row, now, focus, what the machine does, what needs you.
    private func taskBlock(_ t: BoardTask, start: Int, minutes: Int) -> some View {
        let working = running.contains(t.id)
        let needs = BoardCardState.needs(t)
        let end = start + minutes
        let height = max(20, CGFloat(minutes) / 60 * Self.hourHeight - 2)
        let short = height < 28
        // The key row is 17 pt; each extra row is 19 pt with its gap.
        let room = short ? 0 : max(0, Int((height - 22) / 19))
        let isNow = isToday && !t.isDone && (nowM.map { $0 >= start && $0 < end } ?? false)
        let focused = (t.focusLog[day] ?? 0) / 60
        let range = "\(TodayPlan.clock(start)) – \(TodayPlan.clock(end))"
        let ring: Color? = selected == t.id ? SettingsTheme.accent : working ? Color(hex: BotState.working.hex) : nil
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        var extra: [AnyView] = []
        if isNow, let now = nowM {
            extra.append(AnyView(HStack(spacing: 6) {
                Text("Now · \(BoardLogic.duration(minutes: end - now)) left").font(.system(size: 10.5, weight: .bold)).lineLimit(1)
                    .padding(.horizontal, 7).background(Color.primary.opacity(0.07), in: .capsule)
                if focused > 0 { Text("Focused \(BoardLogic.duration(minutes: focused))").font(.system(size: 11)).foregroundStyle(.tertiary).lineLimit(1) }
                Spacer(minLength: 0)
                if let onFocus {
                    Button { onFocus(t.id) } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "play.fill").font(.system(size: 8.5))
                            Text("Focus").font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(Color(hex: BotState.error.hex)).padding(.horizontal, 8).frame(height: 20)
                        .background(Color(hex: BotState.error.hex).opacity(0.12), in: .rect(cornerRadius: 6, style: .continuous))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }.frame(height: 20)))
        } else if focused > 0 {
            let of = t.estimateMinutes.map { " of \(BoardLogic.duration(minutes: $0))" } ?? ""
            extra.append(AnyView(Text("Focused \(BoardLogic.duration(minutes: focused))\(of)").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)))
        }
        if !t.isDone, let line = BoardCardState.line(t) {
            extra.append(AnyView(HStack(spacing: 6) {
                Image(systemName: "circle.dotted").font(.system(size: 10)).foregroundStyle(InspectorInk.working)
                Text(line.text).font(.system(size: 11)).foregroundStyle(InspectorInk.working).lineLimit(1)
            }))
        }
        if let needs {
            extra.append(AnyView(HStack(spacing: 5) {
                Image(systemName: needs.symbol).font(.system(size: 11))
                Text(needs.text).lineLimit(1)
                Spacer(minLength: 0)
                Text(needs.verb).padding(.horizontal, 7).background(toneInk(needs.tone).opacity(0.14), in: .capsule)
            }.font(.system(size: 11, weight: .semibold)).foregroundStyle(toneInk(needs.tone))))
        }

        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if t.isDone {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(InspectorInk.added)
                } else {
                    PriorityGlyph(priority: t.effectivePriority)
                }
                if let id = board.displayId(of: t) { Text(id).font(.system(size: 10.5, weight: .semibold, design: .monospaced)).foregroundStyle(.secondary).fixedSize() }
                Text(t.title).font(.system(size: 12, weight: .medium)).strikethrough(t.isDone).lineLimit(1)
                Spacer(minLength: 0)
                // No room for the needs line: its verb says it.
                if room < 1, let needs {
                    Text(needs.verb).font(.system(size: 11, weight: .semibold)).foregroundStyle(toneInk(needs.tone)).lineLimit(1)
                        .padding(.horizontal, 7).background(toneInk(needs.tone).opacity(0.14), in: .capsule).fixedSize()
                }
                Text(range).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).fixedSize()
            }
            .frame(height: 17)
            ForEach(Array(extra.prefix(room).enumerated()), id: \.offset) { item in item.element }
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, short ? 0 : 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: short ? .leading : .topLeading)
        .background(selected == t.id ? SettingsTheme.accent.opacity(0.07) : Color.clear, in: shape)
        .background(WindowChrome.raised, in: shape)
        .overlay(alignment: .leading) {
            Rectangle().fill(needs.map { toneColor($0.tone) } ?? Color.clear).frame(width: 3)
        }
        .overlay(alignment: .topLeading) {
            // How long you focused, not when: a stripe as tall as the focus.
            if focused > 0, !t.isDone {
                FocusHatch(corner: 1).frame(width: 7, height: min(height, CGFloat(focused) / 60 * Self.hourHeight)).padding(.leading, 3)
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(ring ?? WindowChrome.hairline, lineWidth: ring == nil ? 1 : 1.5))
        .overlay { if isNow, ring == nil { shape.strokeBorder(Color.primary.opacity(0.55), lineWidth: 1.5) } }
        .shadow(color: .black.opacity(isNow ? 0.08 : 0.05), radius: isNow ? 6 : 1, y: isNow ? 3 : 1)
        .overlay(alignment: .bottom) {
            // The bottom edge stretches it: a new estimate.
            Rectangle().fill(Color.clear).frame(height: 6).contentShape(Rectangle())
                .onHover { on in if on { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
                .gesture(DragGesture(minimumDistance: 2).onChanged { v in
                    live = (t.id, start, Self.stretched(minutes: minutes, by: v.translation.height, start: start, snap: board.settings.snapMinutes), true)
                }.onEnded { _ in commitLive() })
        }
        .opacity(t.isDone ? 0.6 : 1)
        .contentShape(.rect(cornerRadius: 8))
        .onTapGesture { onSelect(t.id) }
        .gesture(DragGesture(minimumDistance: 4).onChanged { v in
            let snap = board.settings.snapMinutes
            let moved = (t.startMinute ?? start) + Int((Double(v.translation.height / Self.hourHeight) * 60 / Double(snap)).rounded()) * snap
            // Moved, it keeps its length: the block's, not a new estimate.
            live = (t.id, max(0, min(24 * 60 - minutes, moved)), minutes, false)
        }.onEnded { _ in commitLive() })
        .contextMenu {
            Button("Open", systemImage: "sidebar.trailing") { onSelect(t.id) }
            Button("Clear its time", systemImage: "calendar.badge.minus") { onClear(t.id) }
        }
        .animation(Motion.select(reduceMotion), value: start)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(t.title), \(range)")
        .accessibilityAddTraits(.isButton)
    }

    private func commitLive() {
        if let live { onRetime(live.id, live.start, live.stretched ? live.minutes : nil) }
        live = nil
    }
}

private extension View {
    /// A tray card and its block are one thing to the eye: the card flies to the block.
    @ViewBuilder func flies(_ id: UUID, in namespace: Namespace.ID?) -> some View {
        if let namespace { matchedGeometryEffect(id: id, in: namespace) } else { self }
    }
}

/// The timeline's drop: the pointer's time as the drag moves (what draws the
/// preview), the card or template given that time when it lands.
private struct RailDrop: DropDelegate {
    let minute: (CGFloat) -> Int
    @Binding var dropMinute: Int?
    let perform: @MainActor (String, Int) -> Void

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.text]) }

    func dropEntered(info: DropInfo) { dropMinute = minute(info.location.y) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let m = minute(info.location.y)
        if m != dropMinute { dropMinute = m }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) { dropMinute = nil }

    func performDrop(info: DropInfo) -> Bool {
        let at = minute(info.location.y)
        dropMinute = nil
        guard let provider = info.itemProviders(for: [.text]).first else { return false }
        let perform = perform
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let raw = object as? NSString else { return }
            let text = raw as String
            Task { @MainActor in perform(text, at) }
        }
        return true
    }
}

/// Focus's look on a timeline: its red, hatched at 135°, rimmed in the red.
/// Drawn once per layout in a Canvas: nothing in it moves.
struct FocusHatch: View {
    var corner: CGFloat = 4

    var body: some View {
        let red = Color(hex: BotState.error.hex)
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(red.opacity(0.14)))
            var stripes = Path()
            var x: CGFloat = -size.height
            while x < size.width {
                stripes.move(to: CGPoint(x: x, y: size.height))
                stripes.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 10
            }
            ctx.stroke(stripes, with: .color(red.opacity(0.16)), lineWidth: 5)
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(red, lineWidth: 1.5))
        .accessibilityHidden(true)
    }
}
