import SwiftUI
import LunaDesign
import BuddyEngine
import UniformTypeIdentifiers

/// One stage's cards in one place: a column, or a cell of a lane. The header and the rail
/// are `BoardStageHeader` and `BoardRail`; `BoardGrid` lays the three out.
struct BoardColumnView<Card: View>: View {
    let stage: BoardStage
    let tasks: [BoardTask]
    /// What a drop of the dragged card here does; nil when no card is dragged, or it is its own stage.
    var drop: BoardColumns.Drop? = nil
    /// Three static skeleton cards in place of the cards.
    var reading = false
    /// A cell of a lane: no scroll of its own, no empty box and no quick add.
    var inLane = false
    var editable = true
    let canReorder: Bool
    @Binding var quickAdd: String?
    let onQuickAdd: (String, Bool) -> Void
    let onDragStart: (UUID) -> Void
    /// A card dropped, before a card (nil: at the end); false when the machine's `moves` refused it.
    let onDrop: (UUID, UUID?) -> Bool
    /// A template dragged from the sidebar, dropped here.
    var onDropTemplate: ((UUID) -> Void)? = nil

    @ViewBuilder let card: (BoardTask) -> Card

    /// A dragged template's id: the sidebar drags "template:<uuid>".
    nonisolated static func template(_ payload: String) -> UUID? {
        payload.hasPrefix("template:") ? UUID(uuidString: String(payload.dropFirst("template:".count))) : nil
    }

    /// Where a card dropped on a card goes: before it when the order is yours
    /// (or priority's, inside its level), else into the column, its order the view's.
    nonisolated static func before(_ target: UUID, canReorder: Bool) -> UUID? { canReorder ? target : nil }

    @State private var quickText = ""
    @State private var insertBefore: UUID?
    @State private var cellTargeted = false
    @State private var addHover = false
    @FocusState private var quickFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var quickId: String { stage.rawValue }
    private var takesQuickAdd: Bool { editable && !inLane && stage == .intake }
    private var showsLine: Bool { editable && drop?.kind != BoardColumns.Drop.Kind.refuses && (drop != nil || canReorder) }

    var body: some View {
        Group {
            if inLane {
                stack
            } else {
                // The scroll view clips at its edge: the inset keeps the insertion line above the first card whole.
                ScrollView { stack.padding(.horizontal, 4).padding(.top, 4).padding(.bottom, 20) }.scrollIndicators(.never)
            }
        }
        .padding(2)
        .frame(maxWidth: .infinity, maxHeight: inLane ? nil : .infinity, alignment: .top)
        .dropLook(drop, radius: 10)
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { items, _ in
            guard let s = items.first else { return false }
            if let tpl = Self.template(s) { onDropTemplate?(tpl); return onDropTemplate != nil }
            guard editable, let id = UUID(uuidString: s) else { return false }
            return onDrop(id, nil)
        } isTargeted: { cellTargeted = $0 }
        .animation(Motion.fade(reduceMotion), value: drop)
    }

    private var stack: some View {
        LazyVStack(spacing: 6) {
            if reading {
                ForEach([64, 84, 52] as [CGFloat], id: \.self) { h in
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(WindowChrome.hairline))
                        .frame(height: h)
                }
            } else {
                ForEach(tasks) { t in cardRow(t) }
                if tasks.isEmpty && !inLane { emptyBox }
                VStack(spacing: 0) { quickAddRow }.animation(Motion.pop(reduceMotion), value: quickAdd)
            }
        }
        .overlay(alignment: .bottom) {
            if showsLine && cellTargeted && (insertBefore == nil || !canReorder) { insertionLine }
        }
        .animation(Motion.fade(reduceMotion), value: insertBefore)
    }

    private func cardRow(_ t: BoardTask) -> some View {
        card(t)
            .onDrag { onDragStart(t.id); return NSItemProvider(object: t.id.uuidString as NSString) }
            // After onDrag: the drag source clips the card to its bounds, and the line sits above it.
            .overlay(alignment: .top) {
                if showsLine && canReorder && insertBefore == t.id { insertionLine.offset(y: -4) }
            }
            .dropDestination(for: String.self) { items, _ in
                guard let s = items.first else { return false }
                if let tpl = Self.template(s) { onDropTemplate?(tpl); return onDropTemplate != nil }
                guard editable, let id = UUID(uuidString: s) else { return false }
                return onDrop(id, Self.before(t.id, canReorder: canReorder))
            } isTargeted: { on in
                if on { insertBefore = t.id } else if insertBefore == t.id { insertBefore = nil }
            }
    }

    private var insertionLine: some View {
        RoundedRectangle(cornerRadius: 2).fill(SettingsTheme.accent).frame(height: 2).padding(.horizontal, 4)
    }

    private var emptyBox: some View {
        VStack(spacing: 3) {
            Text("Nothing in \(stage.name).")
            Text(stage.purpose)
        }
        .font(.system(size: 11.5)).foregroundStyle(.tertiary).multilineTextAlignment(.center)
        .frame(maxWidth: .infinity).padding(.vertical, 14).padding(.horizontal, 10)
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }

    @ViewBuilder private var quickAddRow: some View {
        if !takesQuickAdd {
            EmptyView()
        } else if quickAdd == quickId {
            VStack(alignment: .leading, spacing: 4) {
                TextField("Task title", text: $quickText)
                    .textFieldStyle(.plain).font(.system(size: 12))
                    .focused($quickFocused)
                    .onSubmit { submit(openSheet: false) }
                    .onKeyPress(.return, phases: .down) { press in
                        guard press.modifiers.contains(.shift) else { return .ignored }
                        submit(openSheet: true); return .handled
                    }
                    .onKeyPress(.escape) { quickAdd = nil; quickText = ""; return .handled }
                Text("↩ create · ⇧↩ open the sheet · esc").font(.system(size: 9.5)).foregroundStyle(.tertiary)
            }
            .padding(8)
            .background(WindowChrome.raised, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(SettingsTheme.accent))
            .onAppear { quickFocused = true }
        } else {
            Button { quickAdd = quickId } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus").font(.system(size: 11))
                    Text("Add to Intake").font(.system(size: 12))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(addHover ? Color.secondary : Color.secondary.opacity(0.7))
                .padding(6)
                .background(addHover ? Color.primary.opacity(0.05) : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { addHover = $0 }
        }
    }

    private func submit(openSheet: Bool) {
        let title = quickText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { quickAdd = nil; return }
        quickText = ""
        onQuickAdd(title, openSheet)
        if openSheet { quickAdd = nil }
    }
}

/// A stage's header, 24 pt: symbol, name, count, the live count; on hover + (Intake) and ⋯.
/// While a card is dragged it says what a drop here does.
struct BoardStageHeader: View {
    let stage: BoardStage
    let count: Int
    var working = 0
    var drop: BoardColumns.Drop? = nil
    var firstPass: Double? = nil
    let onNew: () -> Void
    let onFold: () -> Void
    let onSelectAll: () -> Void
    let onShowOnly: () -> Void
    var onInsights: (() -> Void)? = nil

    @State private var hovering = false
    @State private var menuOpen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var actsShown: Bool { hovering || menuOpen }

    var body: some View {
        HStack(spacing: 6) {
            if let drop { dropLine(drop) } else { plain }
        }
        .padding(.horizontal, 4)
        .frame(height: 24)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(stage.purpose)
        .animation(Motion.fade(reduceMotion), value: drop)
        .animation(Motion.fade(reduceMotion), value: actsShown)
    }

    @ViewBuilder private var plain: some View {
        Image(systemName: stage.symbol).font(.system(size: 12)).foregroundStyle(.secondary)
        Text(stage.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
        Text("\(count)").font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary)
        if working > 0 {
            HStack(spacing: 4) {
                Circle().fill(Color(hex: BotState.working.hex)).frame(width: 6, height: 6)
                Text("\(working)").font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
            }
            .foregroundStyle(InspectorInk.working)
            .help("\(working) working")
        }
        Spacer(minLength: 0)
        HStack(spacing: 0) {
            if stage == .intake {
                StageIconButton(symbol: "plus", help: newHelp, action: onNew)
            }
            StageIconButton(symbol: "ellipsis", help: "Stage menu") { menuOpen = true }
                .popover(isPresented: $menuOpen, arrowEdge: .bottom) {
                    BoardStageMenu(stage: stage, count: count, firstPass: firstPass,
                                   onFold: { menuOpen = false; onFold() },
                                   onSelectAll: { menuOpen = false; onSelectAll() },
                                   onShowOnly: { menuOpen = false; onShowOnly() },
                                   onInsights: onInsights.map { go in { menuOpen = false; go() } })
                }
        }
        .opacity(actsShown ? 1 : 0)
        .allowsHitTesting(actsShown)
    }

    @ViewBuilder private func dropLine(_ drop: BoardColumns.Drop) -> some View {
        let ink: Color = switch drop.kind {
        case .takes: SettingsTheme.accent
        case .asks: InspectorInk.approval
        case .refuses: Color.secondary.opacity(0.7)
        }
        HStack(spacing: 6) {
            Image(systemName: drop.kind == .refuses ? "xmark" : "arrow.right").font(.system(size: 12, weight: .semibold))
            Text(stage.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Text(drop.words).font(.system(size: 10.5, weight: .semibold)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .foregroundStyle(ink)
    }

    private var newHelp: String {
        BoardKeySurface.keycap(.new).map { "New ticket (\($0))" } ?? "New ticket"
    }
}

private struct StageIconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(hover ? Color.primary.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// A folded stage: 32 pt wide, the symbol, the count and the name on its side. A click opens it.
/// It takes a drop as the stage does. `mini` is a lane's: the count only.
struct BoardRail: View {
    let stage: BoardStage
    let count: Int
    var mini = false
    var drop: BoardColumns.Drop? = nil
    let onUnfold: () -> Void
    /// A card dropped on the rail; false when the machine refused it.
    let onDrop: (UUID) -> Bool

    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: mini ? 4 : 8) {
            if !mini {
                Image(systemName: stage.symbol).font(.system(size: 13))
                    .foregroundStyle(stage == .done ? InspectorInk.added : Color.secondary)
            }
            Text("\(count)").font(.system(size: 11)).monospacedDigit().foregroundStyle(.tertiary)
            if !mini {
                Text(stage.name).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                    .fixedSize().rotationEffect(.degrees(90))
                    .frame(width: 14, height: CGFloat(stage.name.count) * 7 + 6)
            }
        }
        .padding(.vertical, mini ? 6 : 10)
        .frame(width: BoardColumns.rail, alignment: .top)
        .frame(minHeight: mini ? 28 : 0)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.04)))
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(hover ? SettingsTheme.accent.opacity(0.08) : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(WindowChrome.hairline))
        .dropLook(drop, radius: 9)
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onHover { hover = $0 }
        .onTapGesture(perform: onUnfold)
        .dropDestination(for: String.self) { items, _ in
            guard let s = items.first, let id = UUID(uuidString: s) else { return false }
            return onDrop(id)
        }
        .animation(Motion.fade(reduceMotion), value: hover)
        .animation(Motion.fade(reduceMotion), value: drop)
        .help("Open \(stage.name) · \(stage.purpose)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(stage.name), \(count)")
        .accessibilityAddTraits(.isButton)
    }
}

/// The drop look of a cell or a rail: takes is a dashed accent outline on a 6 % wash, asks the same in
/// the approval colour, refuses is faint.
private struct DropLook: ViewModifier {
    let drop: BoardColumns.Drop?
    let radius: CGFloat

    private var tint: Color? {
        guard let kind = drop?.kind else { return nil }
        switch kind {
        case .takes: return SettingsTheme.accent
        case .asks: return Color(hex: BotState.approval.hex)
        case .refuses: return nil
        }
    }

    func body(content: Content) -> some View {
        content
            .background {
                if let tint { RoundedRectangle(cornerRadius: radius, style: .continuous).fill(tint.opacity(0.06)) }
            }
            .overlay {
                if let tint {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(tint, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                }
            }
            .opacity(drop?.kind == BoardColumns.Drop.Kind.refuses ? 0.42 : 1)
    }
}

private extension View {
    func dropLook(_ drop: BoardColumns.Drop?, radius: CGFloat) -> some View {
        modifier(DropLook(drop: drop, radius: radius))
    }
}
