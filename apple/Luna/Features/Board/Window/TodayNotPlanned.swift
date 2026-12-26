import SwiftUI
import LunaDesign

/// Not planned beside the day (the study's `notPlanned`): by stage, Plan first, in Compact cards. It folds to a 32 pt rail,
/// drawn as `BoardRail` draws one.
struct TodayNotPlanned: View {
    let sections: [TodayPlan.Section]
    let reading: Bool
    let folded: Bool
    var dragging = false
    let card: (BoardTask) -> AnyView
    let onFold: (Bool) -> Void
    let onDrop: ([String]) -> Bool
    let onDragStart: (UUID) -> Void
    let onQuickAdd: (String) -> Void
    static let width: CGFloat = 264

    @State private var targeted = false
    @State private var hover = false
    @State private var adding = false
    @State private var text = ""
    @FocusState private var addFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var count: Int { sections.reduce(0) { $0 + $1.tasks.count } }

    var body: some View {
        Group {
            if folded { rail } else { pane }
        }
        .overlay(alignment: .trailing) { Rectangle().fill(WindowChrome.hairline).frame(width: 1) }
        .animation(Motion.fade(reduceMotion), value: dragging)
        .animation(Motion.fade(reduceMotion), value: targeted)
    }

    // MARK: Folded

    private var rail: some View {
        VStack(spacing: 8) {
            Image(systemName: "sidebar.left").font(.system(size: 13)).foregroundStyle(.secondary)
            Text(reading ? "" : "\(count)").font(.system(size: 11)).monospacedDigit().foregroundStyle(.tertiary)
            Text("Not planned").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                .fixedSize().rotationEffect(.degrees(90)).frame(width: 14, height: CGFloat("Not planned".count) * 7 + 6)
        }
        .padding(.vertical, 10)
        .frame(width: BoardColumns.rail)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.04)))
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(hover ? SettingsTheme.accent.opacity(0.08) : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(WindowChrome.hairline))
        .overlay {
            if dragging {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(SettingsTheme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onHover { hover = $0 }
        .onTapGesture { onFold(false) }
        .dropDestination(for: String.self) { items, _ in onDrop(items) }
        .animation(Motion.fade(reduceMotion), value: hover)
        .help("Not planned: opens when the inspector closes, or on a click")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Not planned, \(count)")
        .accessibilityAddTraits(.isButton)
    }

    // MARK: Open

    private var pane: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if dragging {
                Text("Drop here to take it off today").font(.system(size: 11, weight: .semibold)).foregroundStyle(SettingsTheme.accent)
                    .padding(.horizontal, 14).padding(.top, 4)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    if reading {
                        ForEach(0..<3, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.04))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(WindowChrome.hairline))
                                .frame(height: 34)
                        }
                    } else {
                        ForEach(sections) { section in
                            groupHead(section)
                            ForEach(section.tasks) { t in
                                card(t).onDrag { onDragStart(t.id); return NSItemProvider(object: t.id.uuidString as NSString) }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10).padding(.bottom, 10)
            }
            .scrollIndicators(.never)
            foot
        }
        .frame(width: Self.width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.background)
        .background { if dragging { SettingsTheme.accent.opacity(targeted ? 0.12 : 0.06) } }
        .overlay {
            if dragging {
                RoundedRectangle(cornerRadius: 4, style: .continuous).inset(by: 4)
                    .strokeBorder(SettingsTheme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: String.self) { items, _ in onDrop(items) } isTargeted: { targeted = $0 }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("Not planned").font(.system(size: 12.5, weight: .semibold))
            Text(reading ? "" : "\(count)").font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button { onFold(true) } label: {
                Image(systemName: "sidebar.left").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    .frame(width: 22, height: 22).contentShape(.rect)
            }
            .buttonStyle(.plain).help("Fold").accessibilityLabel("Fold Not planned")
        }
        .padding(.leading, 14).padding(.trailing, 10).padding(.top, 10).padding(.bottom, 6)
    }

    private func groupHead(_ s: TodayPlan.Section) -> some View {
        HStack(spacing: 5) {
            Text(s.title).font(.system(size: 10, weight: .bold)).tracking(0.7).textCase(.uppercase)
            Text("\(s.tasks.count)").font(.system(size: 10)).monospacedDigit()
        }
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 2).padding(.top, 8).padding(.bottom, 2)
    }

    private var foot: some View {
        Group {
            if adding {
                TextField("Add to Intake  #label =30m", text: $text)
                    .textFieldStyle(.plain).font(.system(size: 12)).focused($addFocused)
                    .padding(.horizontal, 10).frame(height: 30)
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
                    Label("Add to Intake", systemImage: "plus").font(.system(size: 12)).foregroundStyle(.tertiary)
                        .padding(.horizontal, 6).padding(.vertical, 4).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 10)
        .overlay(alignment: .top) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
    }
}
