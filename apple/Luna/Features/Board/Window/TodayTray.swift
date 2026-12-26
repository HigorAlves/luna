import SwiftUI
import LunaDesign
import AppKit
import BuddyEngine

/// The study's `tray()`: what sits over the day's timeline: the all-day events, the calendar notice,
/// the hour's ritual, the suggestion banner, then the cards with no time yet.
struct TodayTray: View {
    @Environment(IslandState.self) private var island
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let day: String
    let today: String
    /// The day's cards with no time (`TodayPlan.tray`), done ones last, already filtered by Display.
    let cards: [BoardTask]
    let allDay: [CalendarEventItem]
    let calendarOn: Bool
    let reading: Bool
    let ghost: UUID?
    let prompt: BoardNavigator.Ritual?
    let promptWords: String
    let proposal: DayPlanner.Proposal?
    let names: [UUID: String]
    let dayEnd: Int
    let suggesting: Bool
    let card: (BoardTask, TodayCardLook) -> AnyView
    let onSelect: (UUID) -> Void
    let onDragStart: (UUID) -> Void
    let onDrop: ([String]) -> Bool
    let onQuickAdd: (String) -> Void
    let onRitual: (BoardNavigator.Ritual) -> Void
    let onNotToday: (BoardNavigator.Ritual) -> Void
    let onSuggest: (() -> Void)?
    let onEstimate: (() -> Void)?
    let onKeepAll: () -> Void
    let onDiscardAll: () -> Void
    let onAllowCalendar: () -> Void

    @State private var showAll = false
    @State private var width: CGFloat = 0
    @State private var adding = false
    @State private var text = ""
    @State private var targeted = false
    @FocusState private var addFocused: Bool

    nonisolated private static let cell: CGFloat = 218
    nonisolated private static let gap: CGFloat = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !allDay.isEmpty, calendarOn { allDayRow }
            if !calendarOn { notice }
            if let prompt { promptRow(prompt) }
            if let proposal { banner(proposal) }
            head
            grid
        }
        .padding(.top, 8).padding(.horizontal, 16).padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsTheme.page)
        .overlay(alignment: .bottom) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
        .overlay {
            if targeted { Rectangle().strokeBorder(SettingsTheme.accent, lineWidth: 1.5).allowsHitTesting(false) }
        }
        .dropDestination(for: String.self) { items, _ in onDrop(items) } isTargeted: { targeted = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: day) { _, _ in showAll = false }
    }

    // MARK: - Above the head

    private var allDayRow: some View {
        HStack(spacing: 6) {
            label("All day")
            ForEach(allDay) { e in
                let ink = e.colorHex.map { Color(hex: $0) } ?? SettingsTheme.accent
                Text(e.title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                    .foregroundStyle(ink.mix(with: .primary, by: 0.25))
                    .padding(.leading, 6).padding(.trailing, 8).frame(height: 20)
                    .background(ink.opacity(0.14), in: .rect(cornerRadius: 5, style: .continuous))
                    .overlay(alignment: .leading) { Rectangle().fill(ink).frame(width: 3).clipShape(.rect(cornerRadii: .init(topLeading: 5, bottomLeading: 5))) }
            }
            Spacer(minLength: 0)
        }
    }

    private var notice: some View {
        HStack(spacing: 8) {
            Image(systemName: "calendar").font(.system(size: 12)).foregroundStyle(InspectorInk.approval)
            Text("Calendar access is off, so meetings don't show and don't count against your day.")
                .font(.system(size: 12)).lineLimit(2)
            Spacer(minLength: 8)
            Button("Allow in System Settings", action: onAllowCalendar)
                .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(SettingsTheme.accent)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(InspectorInk.approval.opacity(0.09), in: .rect(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(InspectorInk.approval.opacity(0.3)))
    }

    private func promptRow(_ r: BoardNavigator.Ritual) -> some View {
        HStack(spacing: 10) {
            BuddyPreviewView(buddy: island.buddySettings.buddy, state: .idle).frame(width: 22, height: 22)
            Text(promptWords).font(.system(size: 12)).lineLimit(2)
            Spacer(minLength: 8)
            Button { onRitual(r) } label: {
                HStack(spacing: 5) {
                    Image(systemName: r == .planning ? "sun.max" : "moon").font(.system(size: 11))
                    Text(r == .planning ? "Plan the day" : "Shut down")
                    if r == .planning { ListKeycap("⌘⇧P") }
                }
            }
            .buttonStyle(InspectorButtonStyle(tone: .tinted, height: 24, size: 11.5))
            Button("Not today") { onNotToday(r) }.buttonStyle(InspectorButtonStyle(tone: .grey, height: 24, size: 11.5))
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(WindowChrome.raised, in: .rect(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(WindowChrome.hairline))
    }

    private func banner(_ p: DayPlanner.Proposal) -> some View {
        let b = DayPlanner.banner(p, names: names, dayEnd: dayEnd)
        return HStack(spacing: 8) {
            Image(systemName: "sparkles").font(.system(size: 12)).foregroundStyle(SettingsTheme.accent)
            Text("\(b.lead) \(b.fits)").font(.system(size: 12)).lineLimit(2)
            Spacer(minLength: 8)
            Button(action: onKeepAll) {
                HStack(spacing: 5) { Text("Keep all"); ListKeycap("⏎") }
            }
            .buttonStyle(InspectorButtonStyle(tone: .primary, height: 24, size: 11.5))
            .keyboardShortcut(.defaultAction)
            Button(action: onDiscardAll) {
                HStack(spacing: 5) { Text("Discard"); ListKeycap("esc") }
            }
            .buttonStyle(InspectorButtonStyle(tone: .grey, height: 24, size: 11.5))
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(SettingsTheme.accent.opacity(0.08), in: .rect(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(SettingsTheme.accent.opacity(0.3)))
    }

    // MARK: - The head and the cards

    private func label(_ s: String) -> some View {
        Text(s.uppercased()).font(.system(size: 10, weight: .bold)).tracking(0.7).foregroundStyle(.tertiary)
    }

    private var head: some View {
        let minutes = cards.reduce(0) { $0 + ($1.estimateMinutes ?? BoardLogic.blockMinutes(nil)) }
        return HStack(spacing: 8) {
            label("No time yet")
            Text(reading ? "" : "\(cards.count) · \(BoardLogic.duration(minutes: minutes))")
                .font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if !reading, let onSuggest { suggestButton(onSuggest) }
        }
        .frame(minHeight: 26)
    }

    private func suggestButton(_ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            Label(suggesting ? "Suggesting…" : "Suggest times", systemImage: "sparkles")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .padding(.horizontal, 8).frame(height: 26).contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(suggesting)
        .help("Suggest times (right-click: Estimate)")
        .contextMenu {
            if let onEstimate { Button("Estimate today's tasks", systemImage: "hourglass", action: onEstimate) }
        }
    }

    nonisolated static func columns(width: CGFloat) -> Int { max(1, Int((width - 32 + gap) / (cell + gap))) }

    /// Two rows of cards, until Show all.
    nonisolated static func shown(_ cards: [BoardTask], columns: Int, showAll: Bool) -> [BoardTask] {
        showAll ? cards : Array(cards.prefix(columns * 2))
    }

    /// The tray's toggle: nil when every card already fits in two rows.
    nonisolated static func showAllWords(count: Int, columns: Int, showAll: Bool) -> String? {
        guard count > columns * 2 else { return nil }
        return showAll ? "Show fewer" : "Show all (\(count))"
    }

    private var columns: Int { Self.columns(width: width) }

    private var grid: some View {
        let shown = Self.shown(cards, columns: columns, showAll: showAll)
        let cells = LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.cell), spacing: Self.gap, alignment: .top)], alignment: .leading, spacing: Self.gap) {
            if reading {
                skeleton
                skeleton
            } else {
                ForEach(shown) { t in cardCell(t) }
                addRow
            }
        }
        return VStack(alignment: .leading, spacing: 6) {
            // Every card at once scrolls inside the tray, so a long list never pushes the timeline off the window.
            if showAll {
                ScrollView { cells }.frame(maxHeight: Self.expandedHeight).scrollBounceBehavior(.basedOnSize)
            } else {
                cells
            }
            if !reading, let words = Self.showAllWords(count: cards.count, columns: columns, showAll: showAll) {
                Button { withAnimation(Motion.select(reduceMotion)) { showAll.toggle() } } label: {
                    Text(words).font(.system(size: 11.5)).foregroundStyle(SettingsTheme.accent)
                        .padding(.vertical, 2).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// About three rows of cards.
    private static let expandedHeight: CGFloat = 300

    private func cardCell(_ t: BoardTask) -> some View {
        let start = DayPlanner.suggestedStart(t.id, in: proposal)
        let look = TodayCardLook(size: .standard, ghost: ghost == t.id, suggested: start.map { TodayPlan.clock($0) })
        return card(t, look)
            .opacity(look.ghost ? 0.4 : 1)
            .contentShape(.rect)
            .onTapGesture { onSelect(t.id) }
            .onDrag { onDragStart(t.id); return NSItemProvider(object: t.id.uuidString as NSString) }
    }

    private var skeleton: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.06)).frame(height: 78)
    }

    @ViewBuilder private var addRow: some View {
        if adding {
            TextField(day == today ? "Add to today  #label =30m" : "Add to this day  #label =30m", text: $text)
                .textFieldStyle(.plain).font(.system(size: 12)).focused($addFocused)
                .padding(.horizontal, 10).frame(height: 32)
                .background(WindowChrome.raised, in: .rect(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SettingsTheme.accent))
                .onSubmit {
                    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { onQuickAdd(t) }
                    text = ""
                }
                .onKeyPress(.escape) { adding = false; text = ""; return .handled }
                .onAppear { addFocused = true }
        } else {
            Button { adding = true } label: {
                Label(day == today ? "Add to today" : "Add to this day", systemImage: "plus")
                    .font(.system(size: 12)).foregroundStyle(.tertiary)
                    .padding(6).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}
