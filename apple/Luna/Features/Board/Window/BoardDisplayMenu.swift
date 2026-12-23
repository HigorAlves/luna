import AppKit
import SwiftUI
import LunaDesign

/// The header's Display, as the study's Proposed version draws it: a preview card that changes as you pick, then
/// Layout, Rows (board) or Group by (list), Order, Empty stages and Done; the card size; what cards show, by group;
/// and a foot that says whether the view differs from its saved options. Ours throughout, in the accent, so it keeps
/// its colour when the window isn't key.
struct BoardDisplayMenu: View {
    /// What the board shows (the draft).
    @Binding var view: BoardViewOptions
    /// The view's saved options; nil: no Reset or Save row.
    var saved: BoardViewOptions? = nil
    var viewName = "Everything"
    /// nil: `sampleCard`.
    var sample: (task: BoardTask, context: BoardCardView.Context)? = nil
    var onReset: () -> Void = {}
    var onSave: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A ticket at work in Build with each property set: phase 3 of 7, activity, spend, worked, changes, tests, criteria, a label.
    static let sampleCard: (task: BoardTask, context: BoardCardView.Context) = {
        var task = BoardTask(number: 35, title: "Retry failed webhook deliveries with backoff", columnId: BoardStage.build.rawValue,
                             priority: .high, labels: ["backend"], order: 0)
        task.estimateMinutes = 90
        task.dueAt = Date().addingTimeInterval(2 * 86_400)
        task.machine = BoardMachineFacts(
            ticketId: "sample", state: "implementing", words: "building", running: true, spentUsd: 3.4,
            identifier: "ATL-35", project: .init(name: "Atlas", prefix: "ATL", hue: 210), labels: [.init(name: "backend", hue: 150)],
            comments: 2, criteriaDone: 2, criteriaTotal: 4,
            phase: .init(n: 3, of: 7, name: "Retry queue"), activity: .init(label: "Writing the retry queue", at: nil),
            workedMs: 1_380_000, diff: .init(added: 142, removed: 18), tests: .init(passed: 18, total: 21),
            engines: ["Claude Code"], size: "M")
        var context = BoardCardView.Context(displayId: "ATL-35", project: .init(name: "Atlas", hue: 210), labelHues: ["backend": 150])
        context.dueDates = true
        return (task, context)
    }()

    private var changed: Bool { saved.map { $0 != view } ?? false }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    section("Preview", first: true) { preview }
                    section("") { options }
                    section("Card size") { sizes }
                    section("On cards", note: "Standard and Detailed") { onCards }
                }
            }
            .scrollIndicators(.never)
            if saved != nil { foot }
        }
        .font(.system(size: 12.5))
        .frame(width: 336)
        .frame(maxHeight: Self.maxHeight)
    }

    /// The window's height less the band and a margin: the study's `max-height`.
    private static var maxHeight: CGFloat {
        let window = NSApp.keyWindow?.contentLayoutRect.height ?? 820
        return max(360, min(820, window - 70))
    }

    // MARK: Sections

    private func section<Content: View>(_ title: String, note: String? = nil, first: Bool = false, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if !title.isEmpty {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 10, weight: .bold)).tracking(0.7).textCase(.uppercase).foregroundStyle(.tertiary)
                    if let note {
                        Spacer(minLength: 6)
                        Text(note).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.tertiary)
                    }
                }
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .overlay(alignment: .top) { if !first { Rectangle().fill(WindowChrome.hairline).frame(height: 1) } }
    }

    private var preview: some View {
        let card = sample ?? Self.sampleCard
        return BoardCardView(task: card.task, context: card.context, view: view, session: nil, runState: .working, focused: false,
                             preview: true, onToggleDone: {}, onStart: {}, onOpenSession: {}, onOpenPullRequest: {})
            .frame(maxWidth: .infinity)
            .padding(10)
            .background(SettingsTheme.page, in: .rect(cornerRadius: 9, style: .continuous))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // MARK: Rows

    private var options: some View {
        VStack(alignment: .leading, spacing: 2) {
            row("Layout") {
                segments([ThemedSegment(id: BoardViewOptions.Layout.board, label: "Board", symbol: "rectangle.split.3x1"),
                          ThemedSegment(id: BoardViewOptions.Layout.list, label: "List", symbol: "list.bullet")],
                         $view.layout)
            }
            if view.layout == .board {
                row("Rows") { segments(BoardViewOptions.Rows.allCases.map { ThemedSegment(id: $0, label: $0.label) }, $view.rows) }
            } else {
                row("Group by") { segments(BoardViewOptions.GroupBy.allCases.map { ThemedSegment(id: $0, label: $0.label) }, $view.groupBy) }
            }
            // Four long labels do not fit one line at this width, so two segments share the one choice.
            row("Order") {
                VStack(spacing: 3) {
                    segments([BoardViewOptions.Order.priorityFirst, .manual].map { ThemedSegment(id: $0, label: $0.label) }, $view.order)
                    segments([BoardViewOptions.Order.updated, .created].map { ThemedSegment(id: $0, label: $0.label) }, $view.order)
                }
            }
            if view.layout == .board {
                row("Empty stages") { segments(BoardViewOptions.EmptyStages.allCases.map { ThemedSegment(id: $0, label: $0.label) }, $view.emptyStages) }
            }
            row("Done") {
                segments([ThemedSegment(id: BoardViewOptions.DoneWindow.week, label: "This week"),
                          ThemedSegment(id: .all, label: "All"), ThemedSegment(id: .none, label: "None")],
                         $view.doneWindow)
            }
        }
    }

    private func row<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title).foregroundStyle(.secondary).frame(width: 92, alignment: .leading)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 30)
    }

    private func segments<T: Hashable>(_ list: [ThemedSegment<T>], _ selection: Binding<T>) -> some View {
        ThemedSegments(segments: list, selection: selection, labelPadding: 4, labelSize: 11.5)
    }

    // MARK: Card size

    private var sizes: some View {
        HStack(spacing: 6) {
            ForEach(BoardViewOptions.CardSize.allCases, id: \.self) { size in
                let on = view.cardSize == size
                Button { view.cardSize = size } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        sizePreview(size)
                        Text(size.label).font(.system(size: 11, weight: on ? .semibold : .regular))
                            .foregroundStyle(on ? Color.primary : Color.secondary)
                    }
                    .padding(.horizontal, 6).padding(.top, 6).padding(.bottom, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(on ? SettingsTheme.accentWash : SettingsTheme.tile, in: .rect(cornerRadius: 8, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(on ? SettingsTheme.accent : WindowChrome.hairline, lineWidth: 1) }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .animation(Motion.press(reduceMotion), value: on)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    /// The study's `.pv`: the lines a card of this size draws.
    private func sizePreview(_ size: BoardViewOptions.CardSize) -> some View {
        let title = Color.primary.opacity(0.35), state = SettingsTheme.accent.opacity(0.6), rest = Color.primary.opacity(0.14)
        let lines: [(Color, CGFloat)] = switch size {
        case .compact: [(title, 1)]
        case .standard: [(title, 1), (state, 0.7), (rest, 0.55)]
        case .detailed: [(title, 1), (rest, 0.85), (state, 0.7), (rest, 0.6)]
        }
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(lines.indices, id: \.self) { i in
                GeometryReader { g in Capsule().fill(lines[i].0).frame(width: g.size.width * lines[i].1, height: 3) }.frame(height: 3)
            }
            Spacer(minLength: 0)
        }
        .padding(5).frame(height: 40)
        .background(WindowChrome.raised, in: .rect(cornerRadius: 5, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(WindowChrome.hairline) }
    }

    // MARK: On cards

    private var onCards: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(BoardViewOptions.propertyGroups, id: \.name) { group in
                HStack(alignment: .top, spacing: 6) {
                    Text(group.name).font(.system(size: 11)).foregroundStyle(.tertiary).frame(width: 68, alignment: .leading).padding(.top, 3)
                    WrapLayout(spacing: 4) {
                        ForEach(group.keys, id: \.self) { key in chip(key) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack(alignment: .top, spacing: 6) {
                Text("Needs API").font(.system(size: 11)).foregroundStyle(.tertiary).frame(width: 68, alignment: .leading).padding(.top, 3)
                WrapLayout(spacing: 4) {
                    ForEach(BoardViewOptions.needsAPI, id: \.key) { apiChip($0.title) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 2) {
                Toggle(isOn: $view.activity) { switchLabel("Activity", "The agent's words in the state line. A stop or a question always shows.") }
                Toggle(isOn: $view.thumbs) { switchLabel("Evidence pictures", "On Detailed cards") }
            }
            .toggleStyle(AccentSwitchStyle())
            .padding(.top, 3)
        }
    }

    private func switchLabel(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
            Text(detail).font(.system(size: 10.5)).foregroundStyle(.tertiary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 3)
    }

    private func chip(_ key: String) -> some View {
        let on = view.properties.contains(key)
        return Button {
            if on { view.properties.remove(key) } else { view.properties.insert(key) }
        } label: {
            Text(BoardViewOptions.title(key))
                .font(.system(size: 11, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? AnyShapeStyle(SettingsTheme.accent) : AnyShapeStyle(.secondary))
                .padding(.horizontal, 8).frame(height: 22)
                .background(on ? SettingsTheme.accentWash : .clear, in: .capsule)
                .overlay { if !on { Capsule().strokeBorder(Color.primary.opacity(0.18)) } }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .animation(Motion.press(reduceMotion), value: on)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// A property the machine does not send yet: shown so it is known, never on.
    private func apiChip(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11)).foregroundStyle(.tertiary)
            .padding(.horizontal, 8).frame(height: 22)
            .overlay { Capsule().strokeBorder(Color.primary.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [3, 2])) }
            .help("Needs the API")
            .accessibilityLabel("\(title), needs the API")
    }

    // MARK: Foot

    private var foot: some View {
        HStack(spacing: 8) {
            Button("Reset", action: onReset).buttonStyle(FootButtonStyle(primary: false)).disabled(!changed)
            Spacer(minLength: 8)
            if changed {
                Text("Changed from \u{201C}\(viewName)\u{201D}").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                Button("Save to view", action: onSave).buttonStyle(FootButtonStyle(primary: true))
            } else {
                Text("As saved in \u{201C}\(viewName)\u{201D}").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(WindowChrome.raised)
        .overlay(alignment: .top) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
    }
}

/// The foot's small buttons: the study's `.b.sm`, the primary one in the accent.
private struct FootButtonStyle: ButtonStyle {
    let primary: Bool
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(primary ? AnyShapeStyle(SettingsTheme.onAccent) : AnyShapeStyle(.primary))
            .padding(.horizontal, 10).frame(height: 24)
            .background(primary ? SettingsTheme.accent : SettingsTheme.tile, in: .rect(cornerRadius: 7, style: .continuous))
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
            .contentShape(.rect)
    }
}
