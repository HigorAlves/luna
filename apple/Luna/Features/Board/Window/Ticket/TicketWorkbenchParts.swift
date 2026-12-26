import BuddyEngine
import Charts
import LunaDesign
import LunaMachine
import SwiftUI

/// The workbench's top row: priority, estimate, labels, engine and branch as chips in one line. The chevron folds open the editable list.
struct TicketPropertiesRow: View {
    let glance: TicketGlance
    let task: BoardTask
    let ticket: MachineTicket
    let workspace: TicketWorkspace
    let store: BoardStore
    let offline: String?
    let onOpen: (TicketReference) -> Void
    var startsOpen = false
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) { chips.padding(.leading, 14) }
                if !open { found }
                Button {
                    withAnimation(Motion.select(reduceMotion)) { open.toggle() }
                } label: {
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                        .frame(width: 24, height: 24).contentShape(.rect)
                }
                .buttonStyle(.plain).help(open ? "Fold the properties" : "All the properties").padding(.trailing, 10)
            }
            .frame(height: 40)
            if open {
                VStack(alignment: .leading, spacing: 12) {
                    TicketGlanceProperties(glance: glance, task: task, ticket: ticket, workspace: workspace, store: store, offline: offline)
                    Group {
                        if !workspace.references.isEmpty { TicketLinksBlock(references: workspace.references, current: workspace.reference?.id, onOpen: onOpen) }
                        if !workspace.parts.isEmpty { TicketPartsBlock(parts: workspace.parts, onOpen: onOpen) }
                    }
                    .padding(.horizontal, 14)
                }
                .padding(.horizontal, 12).padding(.bottom, 8)
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
        .onAppear { if startsOpen { open = true } }
    }

    /// Links and parts, counted, so they are found without opening the list.
    @ViewBuilder private var found: some View {
        let links = workspace.references.count, parts = workspace.parts.count
        if links + parts > 0 {
            HStack(spacing: 8) {
                if links > 0 { HStack(spacing: 3) { Image(systemName: "link"); Text("\(links)").monospacedDigit() }.help("\(links) links") }
                if parts > 0 { HStack(spacing: 3) { Image(systemName: "square.split.2x1"); Text("\(parts)").monospacedDigit() }.help("\(parts) parts") }
            }
            .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize()
            .contentShape(.rect).onTapGesture { withAnimation(Motion.select(reduceMotion)) { open = true } }
        }
    }

    /// The values in one line, a hairline between each (the study's `.props .pv`).
    private var chips: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) { PriorityGlyph(priority: task.effectivePriority); Text(TaskWords.priorityLine(task)) }.padding(.leading, 4).padding(.trailing, 12)
            if let estimate = TaskWords.estimateLine(estimate: task.estimateMinutes, actualSeconds: task.actualSeconds) {
                value { Image(systemName: "clock").foregroundStyle(.secondary); Text(estimate) }
            }
            let labels = ticket.labelRefs.isEmpty ? task.labels : ticket.labelRefs.map(\.name)
            if !labels.isEmpty {
                value { Image(systemName: "tag").foregroundStyle(.secondary); ForEach(labels, id: \.self) { TaskTag(text: $0) } }
            }
            if let runsOn = TaskPropertiesRail.runsOn(ticket, workspace.detail, stage: BoardLogic.stage(of: task).name) {
                value {
                    if let mark = TaskPropertiesRail.engine(ticket, workspace.detail, stage: BoardLogic.stage(of: task).name) { HarnessMark(engine: mark, size: 12) }
                    Text(runsOn)
                }
            }
            if let branch = task.branch {
                value { Image(systemName: "arrow.triangle.branch").foregroundStyle(.secondary); Text(branch).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary) }
            }
        }
        .font(.system(size: TicketPageMetrics.propsRow)).lineLimit(1).fixedSize()
    }

    private func value<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 6) { content() }
            .padding(.horizontal, 12)
            .overlay(alignment: .leading) { Rectangle().fill(WindowChrome.hairline).frame(width: 1, height: 18) }
    }
}

// MARK: - Links and parts

/// What the ticket points to: where it came from, its own links, the tickets it is tied to. One opens a page or a ticket.
struct TicketLinksBlock: View {
    let references: [TicketReference]
    let current: String?
    let onOpen: (TicketReference) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text("Links").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Text("\(references.count)").font(.system(size: 11)).foregroundStyle(.tertiary).monospacedDigit()
            }
            .padding(.bottom, 4)
            ForEach(references) { r in
                Button { onOpen(r) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(r.label).font(.system(size: 11.5)).foregroundStyle(.secondary).frame(width: 78, alignment: .leading).lineLimit(1)
                        Text(verbatim: r.title).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        if r.url != nil { Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary).accessibilityHidden(true) }
                    }
                    .padding(.horizontal, 6).frame(height: 26)
                    .background(current == r.id ? SettingsTheme.accentWash : .clear, in: .rect(cornerRadius: 6, style: .continuous))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain).disabled(r.url == nil && r.ticket == nil)
                .help(r.url?.absoluteString ?? (r.ticket == nil ? "The Harness no longer lists it" : "Open the ticket"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The parts of a split ticket (`TicketParts`): a click opens a part's ticket, its PR opens in the browser.
struct TicketPartsBlock: View {
    let parts: [TicketPart]
    let onOpen: (TicketReference) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text("Parts").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Text("\(parts.count)").font(.system(size: 11)).foregroundStyle(.tertiary).monospacedDigit()
            }
            .padding(.bottom, 4)
            ForEach(parts) { part in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Button { onOpen(part.reference) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text("\(part.n)").font(.system(size: 11)).foregroundStyle(.tertiary).monospacedDigit()
                                if let repo = part.repo { Text(verbatim: repo).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary) }
                                Text(verbatim: part.title).font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
                            }
                            Text([part.state, part.waitsLine].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                    }
                    .buttonStyle(.plain).disabled(!part.known).help(part.known ? "Open the ticket" : "This Mac doesn't hold this part")
                    if let pr = part.prReference {
                        Button { onOpen(pr) } label: { Text(part.prLine).font(.system(size: 11.5)).foregroundStyle(SettingsTheme.accent) }
                            .buttonStyle(.plain).help(pr.url?.absoluteString ?? "")
                    } else {
                        Text(part.prLine).font(.system(size: 11)).foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 6).padding(.vertical, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - The workbench's pieces

/// The study's shared pieces of the workbench (`docs/design/plan/ticket-page.html`): a section's head, the chips, a meter, a legend, the
/// small button. State colours go on glyphs, pills and marks only.
enum Bench {
    static let ring = Color.primary.opacity(0.10)
    static let hover = Color.primary.opacity(0.04)
    static let track = Color.primary.opacity(0.08)
    /// A bar that means no state: time in a stage, a stage of runs.
    static let neutral = Color.primary.opacity(0.32)
    static func state(_ s: BotState) -> Color { Color(hex: s.hex) }

    /// "$6.35": two decimals, as the study says money.
    nonisolated static func money(_ usd: Double) -> String { "$" + String(format: "%.2f", usd) }

    /// "100k", "1.2M": tokens and other big counts.
    nonisolated static func count(_ n: Double) -> String { TicketStateTile.number(n) }
}

/// A section: its head (13 semibold, a count, a quiet line at the right), then what is under it, and 22 below.
struct BenchSection<Trailing: View, Content: View>: View {
    let title: String
    var count: String? = nil
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.system(size: TicketPageMetrics.sectionTitle, weight: .semibold))
                if let count { Text(count).font(.system(size: TicketPageMetrics.sectionCount)).foregroundStyle(.tertiary).monospacedDigit() }
                Spacer(minLength: 8)
                trailing().font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }
            .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 22)
    }
}

extension BenchSection where Trailing == EmptyView {
    init(title: String, count: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, count: count, trailing: { EmptyView() }, content: content)
    }
}

/// The study's `.chip`: a capsule with a state's wash and its ink; plain is a hairlined grey one.
struct BenchChip: View {
    enum Tone { case good, warn, bad, plain, working }
    let text: String
    var tone: Tone = .plain
    var size: CGFloat = 11

    var body: some View {
        Text(text).font(.system(size: size, weight: .semibold)).foregroundStyle(ink).lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(fill, in: Capsule())
            .overlay { if tone == .plain || tone == .working { Capsule().strokeBorder(WindowChrome.hairline) } }
            .fixedSize()
    }

    private var ink: Color {
        switch tone {
        case .good: InspectorInk.added
        case .warn: InspectorInk.approval
        case .bad: InspectorInk.removed
        case .working: InspectorInk.working
        case .plain: .secondary
        }
    }

    private var fill: Color {
        switch tone {
        case .good: Bench.state(.finished).opacity(0.14)
        case .warn: Bench.state(.approval).opacity(0.15)
        case .bad: Bench.state(.error).opacity(0.14)
        case .plain, .working: Bench.hover
        }
    }
}

/// The study's `.scp`: a quiet capsule, "happy · unit", "integration".
struct BenchTag: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            .padding(.horizontal, 7).padding(.vertical, 1)
            .background(Bench.hover, in: Capsule())
            .overlay(Capsule().strokeBorder(WindowChrome.hairline))
            .fixedSize()
    }
}

/// A part of a whole on a faint track.
struct BenchMeter: View {
    let fraction: Double
    var color: Color = Bench.neutral
    var height: CGFloat = 5

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Bench.track)
                Capsule().fill(color).frame(width: g.size.width * max(0, min(1, fraction)))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Parts side by side in one bar, 2 pt apart: the study's `stackBar` and `ckmini`.
struct BenchStack: View {
    struct Part { let value: Double; let color: Color }
    let parts: [Part]
    var height: CGFloat = 8
    var radius: CGFloat = 2

    var body: some View {
        let shown = parts.filter { $0.value > 0 }
        let total = max(shown.reduce(0) { $0 + $1.value }, .ulpOfOne)
        GeometryReader { g in
            let room = g.size.width - CGFloat(max(0, shown.count - 1)) * 2
            HStack(spacing: 2) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, part in
                    RoundedRectangle(cornerRadius: radius, style: .continuous).fill(part.color).frame(width: max(2, room * part.value / total))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// One key of a legend: a small square in the mark's colour, its words, and a value in bold.
struct BenchKey: View {
    let color: Color
    let label: String
    var value: String? = nil
    /// A line, not a square: a LineMark's key.
    var line = false

    var body: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: line ? 1 : 2).fill(color).frame(width: 8, height: line ? 2 : 8)
            Text(label).foregroundStyle(.secondary)
            if let value { Text(value).fontWeight(.semibold).monospacedDigit() }
        }
        .font(.system(size: 11.5)).lineLimit(1).fixedSize()
    }
}

/// The study's `.eyebrow`: 10.5, bold, tracked, upper case.
struct BenchEyebrow: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased()).font(.system(size: 10.5, weight: .bold)).tracking(0.63).foregroundStyle(.tertiary)
    }
}

/// The study's `.b.sm`: 24 high, a hairline ring on the raised ground.
struct BenchButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium)).foregroundStyle(.primary)
            .padding(.horizontal, 8).frame(height: 24)
            .background(configuration.isPressed ? Bench.hover : WindowChrome.raised, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Bench.ring))
            .contentShape(.rect)
            .opacity(enabled ? 1 : 0.45)
    }
}

/// A rounded, hairlined box: the study's `.risk`, `.esum`, `.facts`, `.proof`, `.trow2`.
struct BenchBox: ViewModifier {
    var padding = EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)
    func body(content: Content) -> some View {
        content.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Bench.ring))
    }
}

extension View {
    func benchBox(_ padding: EdgeInsets = EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)) -> some View { modifier(BenchBox(padding: padding)) }
}

/// Two columns when the pane is wide (the study's `.cols2`, from 880 pt of content), one under the other when not.
struct BenchColumns<Left: View, Right: View>: View {
    let two: Bool
    @ViewBuilder let left: () -> Left
    @ViewBuilder let right: () -> Right

    var body: some View {
        if two {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 0) { left() }.frame(maxWidth: .infinity, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 0) { right() }.frame(maxWidth: .infinity, alignment: .topLeading)
            }
        } else {
            left()
            right()
        }
    }
}

/// A ring of parts with a word in its middle (SectorMark), and its legend beside it.
struct BenchDonut: View {
    struct Part { let label: String; let value: Int; let color: Color }
    let parts: [Part]
    var size: CGFloat = 92
    var thickness: CGFloat = 11
    let center: String

    var body: some View {
        let shown = parts.filter { $0.value > 0 }
        HStack(spacing: 12) {
            Chart(Array(shown.enumerated()), id: \.offset) { _, part in
                SectorMark(angle: .value("Cases", part.value), innerRadius: .fixed(size / 2 - thickness), angularInset: 1).foregroundStyle(part.color)
            }
            .chartBackground { _ in Text(center).font(.system(size: 15, weight: .semibold)).monospacedDigit() }
            .frame(width: size, height: size)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, part in BenchKey(color: part.color, label: part.label, value: "\(part.value)") }
            }
        }
    }
}
