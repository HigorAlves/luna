import SwiftUI
import BuddyEngine
import LunaDesign

/// The study's strip under the band: "Needs a look" with a chip for each kind that has a count,
/// then the filter's tokens. On you opens the Inbox; the other chips pick the look.
struct BoardStrip: View {
    @Binding var filter: BoardLogic.Filter
    let board: Board
    /// Of the shown open tickets, before the look.
    let counts: [BoardAttention.Count]
    let reading: Bool
    var waiting: Set<UUID> = []
    var running: Set<UUID> = []
    var headerOpen = false
    /// On you opens the Inbox, as I does.
    let onInbox: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            Text("NEEDS A LOOK")
                .font(.system(size: 10.5, weight: .bold)).tracking(0.63)
                .foregroundStyle(.tertiary).padding(.trailing, 2)
            if counts.isEmpty {
                Text(reading ? "…" : "Nothing needs a look")
                    .font(.system(size: reading ? 12 : 11.5)).foregroundStyle(.tertiary)
            } else {
                ForEach(counts) { chip($0) }
            }
            Rectangle().fill(WindowChrome.hairline).frame(width: 1, height: 18).padding(.horizontal, 6)
            BoardFilterBar(filter: $filter, board: board, waiting: waiting, running: running,
                           headerOpen: headerOpen, embedded: true)
        }
        .animation(Motion.select(reduceMotion), value: filter.look)
        .padding(.horizontal, 16).padding(.vertical, 6)
        .frame(minHeight: 36)
        .background(WindowChrome.raised)
        .overlay(alignment: .bottom) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
    }

    private func chip(_ c: BoardAttention.Count) -> some View {
        let ink = Self.ink(c.kind.tone)
        let on = filter.look == c.kind
        let isInbox = c.kind == .onYou
        return Button {
            if isInbox { onInbox() } else { filter.look = on ? nil : c.kind }
        } label: {
            HStack(spacing: 6) {
                Circle().fill(ink).frame(width: 7, height: 7)
                Text("\(c.count)").monospacedDigit()
                Text(c.kind.title)
                if isInbox { Image(systemName: "arrow.right").font(.system(size: 9, weight: .semibold)).opacity(0.7) }
            }
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(ink)
            .padding(.leading, 8).padding(.trailing, 9)
            .frame(height: 24)
            .background(Self.wash(c.kind.tone), in: .capsule)
            .overlay(Capsule().strokeBorder(on ? ink : .clear, lineWidth: 1))
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .help(isInbox ? "Opens the Inbox (\(BoardViewKeys.keycap(.inbox) ?? ""))" : "Show only these")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @MainActor private static func ink(_ tone: BoardAttention.Kind.Tone) -> Color {
        switch tone {
        case .warn: InspectorInk.approval
        case .bad: InspectorInk.removed
        case .good: InspectorInk.added
        }
    }

    @MainActor private static func wash(_ tone: BoardAttention.Kind.Tone) -> Color {
        switch tone {
        case .warn: InspectorInk.state(.approval).opacity(0.13)
        case .bad: InspectorInk.state(.error).opacity(0.12)
        case .good: InspectorInk.state(.finished).opacity(0.13)
        }
    }
}
