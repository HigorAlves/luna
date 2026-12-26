import SwiftUI
import LunaDesign

/// The bulk bar (the study's `bulk()`): only the verbs the machine allows for every selected card.
struct BoardBulkBar: View {
    let title: String
    let verbs: [BoardBulk.Verb]
    let count: Int
    let labels: [BoardLabel]
    /// The labels that every selected card has: ticked, and a pick takes them off.
    var common: Set<String> = []
    let onStart: () -> Void
    let onPriority: (BoardPriority) -> Void
    /// The label goes on every selected card, or off when every card has it.
    let onLabel: (String) -> Void
    let onCancel: () -> Void
    let onClear: () -> Void

    private enum Which { case priority, labels }
    @State private var open: Which?

    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold)).padding(.trailing, 6)
            if verbs.contains(.start) {
                Button(action: onStart) {
                    HStack(spacing: 5) {
                        Image(systemName: "play.fill").font(.system(size: 9))
                        Text("Start \(count)")
                        if let key = TicketGateKeys.keycap(.start) { InspectorKeycap(keys: key, onAccent: true) }
                    }
                }
                .buttonStyle(BulkButtonStyle(primary: true))
            }
            if verbs.contains(.priority) { menu("Priority", .priority, priorityList) }
            if verbs.contains(.labels) { menu("Labels", .labels, labelList) }
            if verbs.contains(.cancel) {
                Button("Cancel \(count)…", action: onCancel)
                    .buttonStyle(BulkButtonStyle(primary: false))
            }
            Button(action: onClear) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    .frame(width: 24, height: 24).contentShape(.circle)
            }
            .buttonStyle(.plain).accessibilityLabel("Clear the selection")
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 6)
        .background(.regularMaterial, in: .capsule)
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14)))
        .shadow(color: .black.opacity(0.2), radius: 14, y: 6)
        .fixedSize()
        .help("Only the verbs the machine allows for every selected card")
    }

    private func menu<List: View>(_ name: String, _ which: Which, _ list: List) -> some View {
        Button { open = open == which ? nil : which } label: {
            HStack(spacing: 4) {
                Text(name)
                Image(systemName: ComposerChip<EmptyView>.chevron(open: open == which)).font(.system(size: 8, weight: .bold))
            }
        }
        .buttonStyle(BulkButtonStyle(primary: false))
        .popover(isPresented: Binding(get: { open == which }, set: { if !$0, open == which { open = nil } }), arrowEdge: .top) { list }
    }

    private var priorityList: some View {
        PopoverList(title: "Priority", rows: BoardPriority.menuOrder.map { PopoverListRow(id: $0.rawValue, title: $0.label) }, chosen: nil, width: 200) { id in
            open = nil
            if let p = BoardPriority(rawValue: id) { onPriority(p) }
        }
    }

    private var labelList: some View {
        PopoverList(title: "Labels", rows: labels.map { PopoverListRow(id: $0.name, title: $0.name, ticked: common.contains($0.name)) }, chosen: nil, width: 220) { name in
            open = nil
            onLabel(name)
        }
    }
}

/// A pill of the bar: the accent when it is the primary verb, else grey.
private struct BulkButtonStyle: ButtonStyle {
    let primary: Bool
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: primary ? .semibold : .regular))
            .foregroundStyle(primary ? SettingsTheme.onAccent : Color.primary)
            .padding(.horizontal, 11).frame(height: 24)
            .background(primary ? SettingsTheme.accent : Color.primary.opacity(0.06), in: .capsule)
            .contentShape(.capsule)
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}
