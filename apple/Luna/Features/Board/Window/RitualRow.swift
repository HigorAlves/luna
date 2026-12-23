import SwiftUI
import LunaDesign
import LunaMachine
import BuddyEngine

/// What opens a ritual row: its priority, or a mark (done green, merged in StateInk.thinking, cancelled faint).
enum RitualLead: Equatable { case priority, done, merged, cancelled }

/// One ritual row (the study's `rrow`): the priority (or a lead mark), the id, the title, what needs you or the agent's
/// line, a middle piece, the meta, and one control. Draggable when it has a card.
struct RitualRow<Middle: View, Control: View>: View {
    let row: RitualDays.Row
    var lead: RitualLead = .priority
    var wraps = false
    var moved = false                                    // faint: it was moved
    var meta: String = ""
    var onSelect: (UUID) -> Void = { _ in }
    @ViewBuilder var middle: () -> Middle
    @ViewBuilder var control: () -> Control

    @Environment(BoardNavigator.self) private var nav

    private var needs: BoardCardState.Needs? { row.task.flatMap { BoardCardState.needs($0) } }

    var body: some View {
        HStack(spacing: 8) {
            leadMark
            if let id = row.displayId {
                Text(id).font(.system(size: 10.5, weight: .semibold, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            }
            Text(row.title).font(.system(size: 12.5, weight: .medium)).lineLimit(wraps ? 3 : 1)
                .fixedSize(horizontal: false, vertical: wraps)
            mini
            Spacer(minLength: 4)
            middle()
            if !meta.isEmpty {
                Text(meta).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).fixedSize()
            }
            HStack(spacing: 6) { control() }.fixedSize()
        }
        .padding(.leading, 10).padding(.trailing, 8).padding(.vertical, 6)
        .frame(minHeight: 36)
        .background(WindowChrome.raised, in: .rect(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(WindowChrome.hairline))
        .overlay(alignment: .leading) {
            if let tone = needs?.tone {
                UnevenRoundedRectangle(bottomTrailingRadius: 2, topTrailingRadius: 2).fill(tone.base)
                    .frame(width: 3).padding(.vertical, 6).offset(x: -1)
            }
        }
        .opacity(moved ? 0.55 : 1)
        .contentShape(.rect)
        .onTapGesture { if let id = row.task?.id { onSelect(id) } }
        .modifier(RowDrag(id: row.task?.id, nav: nav))
    }

    @ViewBuilder private var leadMark: some View {
        switch lead {
        case .priority: PriorityGlyph(priority: row.task?.priority ?? .none)
        case .done: Image(systemName: "checkmark.circle.fill").font(.system(size: 13)).foregroundStyle(InspectorInk.added)
        case .merged: Image(systemName: "arrow.triangle.merge").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(hex: StateInk.thinking))
        case .cancelled: Image(systemName: "xmark.circle").font(.system(size: 13)).foregroundStyle(.tertiary)
        }
    }

    /// What needs you, else what the agent does now.
    @ViewBuilder private var mini: some View {
        if let needs {
            Text(needs.mini).font(.system(size: 11, weight: .semibold)).foregroundStyle(needs.tone.ink).lineLimit(1).fixedSize()
        } else if let line = row.task.flatMap({ BoardCardState.line($0) }) {
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini).frame(width: 12, height: 12)
                Text(line.short).font(.system(size: 11)).foregroundStyle(InspectorInk.working).lineLimit(1)
            }
            .fixedSize()
        }
    }
}

/// A row with a card is a drag source; the navigator knows what is dragged, so the timeline previews it.
private struct RowDrag: ViewModifier {
    let id: UUID?
    let nav: BoardNavigator

    func body(content: Content) -> some View {
        if let id {
            content.onDrag {
                nav.dragging = .task(id)
                return NSItemProvider(object: id.uuidString as NSString)
            }
        } else {
            content
        }
    }
}

private extension BoardCardState.Needs.Tone {
    var base: Color {
        switch self {
        case .warn: Color(hex: BotState.approval.hex)
        case .bad: Color(hex: BotState.error.hex)
        case .good: Color(hex: BotState.finished.hex)
        }
    }

    @MainActor var ink: Color {
        switch self {
        case .warn: InspectorInk.approval
        case .bad: InspectorInk.removed
        case .good: InspectorInk.added
        }
    }
}

/// One Move control (the study's `mv`): the default as a button, the rest in its PopoverList, each day with its free time.
/// `verbs` adds the machine's own (Cancel…) when BoardBulk allows it for the card.
struct MoveControl: View {
    let title: String                                    // "Tomorrow", "On today", "Move"
    let targets: [RitualDays.MoveTarget]
    var verbs: [BoardBulk.Verb] = []
    let onDefault: () -> Void
    let onPick: (String?) -> Void                        // a day, or nil for Not planned
    var onCancel: () -> Void = {}
    /// Held by the step when the m key opens the menu; nil keeps it here.
    var opened: Binding<Bool>? = nil

    @State private var own = false

    private var open: Binding<Bool> { opened ?? $own }
    nonisolated private static let cancelId = "cancel"
    nonisolated private static let noneId = "none"

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onDefault) {
                HStack(spacing: 4) {
                    if title == "On today" { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)) }
                    Text(title).lineLimit(1)
                }
                .padding(.horizontal, 8).frame(maxHeight: .infinity)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Rectangle().fill(WindowChrome.hairline).frame(width: 1)
            Button { open.wrappedValue.toggle() } label: {
                Image(systemName: ComposerChip<EmptyView>.chevron(open: open.wrappedValue)).font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5).frame(maxHeight: .infinity)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .popover(isPresented: open, arrowEdge: .bottom) { menu }
            .help("Move to another day")
        }
        .font(.system(size: 11.5))
        .frame(height: 24)
        .background(WindowChrome.raised, in: .rect(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .strokeBorder(open.wrappedValue ? SettingsTheme.accent.opacity(0.5) : Color.primary.opacity(0.14)))
        .fixedSize()
    }

    enum Pick: Equatable { case cancel, notPlanned, day(String) }

    /// The menu's rows: each target, then Cancel… only when the machine's verbs allow it. Never Done.
    nonisolated static func menuRows(targets: [RitualDays.MoveTarget], verbs: [BoardBulk.Verb]) -> [PopoverListRow] {
        var rows = targets.map { PopoverListRow(id: $0.day ?? noneId, title: $0.title, detail: $0.detail) }
        if verbs.contains(.cancel) { rows.append(PopoverListRow(id: cancelId, title: "Cancel…", caution: true)) }
        return rows
    }

    nonisolated static func pick(_ id: String) -> Pick {
        switch id {
        case cancelId: .cancel
        case noneId: .notPlanned
        default: .day(id)
        }
    }

    private var menu: some View {
        let rows = Self.menuRows(targets: targets, verbs: verbs)
        return PopoverList(title: nil, rows: rows, chosen: rows.first?.id, width: 232) { id in
            open.wrappedValue = false
            switch Self.pick(id) {
            case .cancel: onCancel()
            case .notPlanned: onPick(nil)
            case .day(let d): onPick(d)
            }
        }
    }
}

/// What every step reads, worked out once per draw (the old `Facts`).
struct RitualContext {
    let board: Board
    let today: String                                    // the ritual's day (nav.day(of:today:))
    let minute: Int
    let running: Set<UUID>
    let selected: UUID?
    let events: (String) -> [CalendarEventItem]
    let calendarOn: Bool
    let summary: (String) -> PlannerDaySummary?
    let spentLast24h: Double?
    let card: (BoardTask, TodayCardLook) -> AnyView
    let timeline: (String) -> AnyView
    let onSelect: (UUID) -> Void
}

/// A row key that RitualView hands to the shown step while the ritual has the keys (↩, m, t, ⌫, 1–4).
enum RitualRowKey: Equatable { case primary, move, today, off, estimate(Int) }
/// One press: `n` grows with each press, so the same key twice is two changes.
struct RitualKeyPress: Equatable { let key: RitualRowKey; let n: Int }
