import AppKit
import BuddyEngine
import LunaDesign
import LunaMachine
import SwiftUI

/// The sidebar's widths: the strip names every stage from 440 pt, and the rows shrink under 360.
enum TicketGlanceWidth {
    nonisolated static func namesEveryStage(_ width: CGFloat) -> Bool { width >= 440 }
    nonisolated static func isTight(_ width: CGFloat) -> Bool { width < 360 }
}

/// The eight stages in three groups, 4 pt high: done in grey, now in the card's ink, next dashed, skipped as a hairline.
struct TicketStageStrip: View {
    let steps: [TaskJourney.Step]
    let line: String?
    let ink: TicketGlance.Ink
    let width: CGFloat
    let onOpen: () -> Void
    /// The page's feed: each stage is its own button, and the one in view is underlined.
    var onPick: ((TaskJourney.Step) -> Void)? = nil
    var inView: String? = nil

    var body: some View {
        if onPick != nil { strip } else {
            Button(action: onOpen) { strip }
                .buttonStyle(.plain)
                .help("Opens the Timeline on the page")
        }
    }

    private var strip: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 3) {
                ForEach(Array(steps.enumerated()), id: \.element.id) { i, step in
                    Group {
                        if let onPick { Button { onPick(step) } label: { segment(step).contentShape(.rect) }.buttonStyle(.plain) } else { segment(step) }
                    }
                    .padding(.leading, i == 3 || i == 6 ? 3 : 0)
                }
            }
            if let line { Self.said(line, now: steps.first { $0.state == .now }?.stage).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1) }
        }
        .contentShape(.rect)
        .accessibilityLabel("Stages")
        .accessibilityValue(line ?? steps.first { $0.state == .now }?.stage ?? "")
    }

    private func segment(_ step: TaskJourney.Step) -> some View {
        let now = step.state == .now
        return VStack(alignment: .leading, spacing: 4) {
            bar(step)
            if now || TicketGlanceWidth.namesEveryStage(width) {
                HStack(spacing: 2) {
                    Text(step.stage).lineLimit(1).minimumScaleFactor(0.8)
                    if step.passes > 1 {
                        Image(systemName: "arrow.uturn.backward").font(.system(size: 8, weight: .semibold))
                        Text("\(step.passes - 1)").font(.system(size: 9))
                    }
                }
                .font(.system(size: 9.5, weight: now ? .bold : .regular))
                .foregroundStyle(now ? TicketStatusCard.text(ink) : Color.primary.opacity(0.4))
                .fixedSize(horizontal: now, vertical: false)
                .overlay(alignment: .bottom) { if inView == step.stage { Rectangle().fill(Color.primary.opacity(0.6)).frame(height: 1.5).offset(y: 3) } }
            } else {
                Text(" ").font(.system(size: 9.5))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(Self.help(step))
    }

    @ViewBuilder private func bar(_ step: TaskJourney.Step) -> some View {
        let shape = RoundedRectangle(cornerRadius: 2, style: .continuous)
        switch Self.look(step) {
        case .done: shape.fill(Color.primary.opacity(0.38)).frame(height: 4)
        case .now: shape.fill(TicketStatusCard.ink(ink)).frame(height: 4)
        case .next: shape.strokeBorder(Color.primary.opacity(0.14), style: StrokeStyle(lineWidth: 1, dash: [2, 2])).frame(height: 4)
        case .skipped: Rectangle().fill(Color.primary.opacity(0.14)).frame(height: 1).frame(height: 4)
        }
    }

    enum Look { case done, now, next, skipped }

    /// A stage the journey went past with no time of its own is skipped.
    nonisolated static func look(_ step: TaskJourney.Step) -> Look {
        switch step.state {
        case .now: .now
        case .next: .next
        case .done: step.passes == 0 && step.time == nil ? .skipped : .done
        }
    }

    nonisolated static func help(_ step: TaskJourney.Step) -> String {
        switch look(step) {
        case .skipped: "\(step.stage): skipped"
        case .next: "\(step.stage): next"
        case .now: "\(step.stage): \(step.time ?? "now")"
        case .done: "\(step.stage): " + (step.time.map { "done · \($0)" } ?? "done") + (step.passes > 1 ? " · went back \(step.passes - 1) time\(step.passes == 2 ? "" : "s")" : "")
        }
    }

    /// The line under the strip, the current stage in bold.
    static func said(_ line: String, now stage: String?) -> Text {
        guard let stage, line.hasPrefix(stage) else { return Text(line) }
        return Text("\(Text(stage).fontWeight(.semibold).foregroundStyle(.primary))\(Text(line.dropFirst(stage.count)))")
    }
}

/// One thing true of the ticket: its label, its value with a tone, a line under it, a meter, and where its chevron opens.
struct TicketStatusRowView: View {
    let row: TicketGlance.Row
    let width: CGFloat
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        let tight = TicketGlanceWidth.isTight(width)
        Button(action: action) {
            HStack(spacing: 8) {
                if !tight { Image(systemName: Self.symbol(row.kind)).font(.system(size: 11.5)).foregroundStyle(.secondary).frame(width: 16).accessibilityHidden(true) }
                Text(row.label).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).frame(width: tight ? 64 : 76, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.value).font(.system(size: 12.5)).foregroundStyle(row.tone == .plain ? Color.primary : TicketStatusCard.tone(row.tone))
                        .lineLimit(tight ? 2 : 1).truncationMode(.tail).fixedSize(horizontal: false, vertical: tight)
                    if let detail = row.detail { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let meter = row.meter { Self.meter(meter, tone: row.meterTone ?? .plain, width: tight ? 28 : 46) }
                if row.section != nil || row.kind == .stack || row.kind == .jira {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary).frame(width: tight ? 10 : 12).accessibilityHidden(true)
                } else { Color.clear.frame(width: tight ? 10 : 12, height: 1) }
            }
            .padding(.horizontal, 8).padding(.vertical, 4).frame(minHeight: 30)
            .background(hovered ? Color.primary.opacity(0.04) : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(row.label), \(row.value)")
        .help(row.kind == .jira ? "Opens it in Jira" : row.section == nil ? "Opens the ticket below it in the stack" : "Opens the page on its tab")
    }

    static func meter(_ fraction: Double, tone: TicketGlance.Tone, width: CGFloat) -> some View {
        let fill: Color = switch tone {
        case .plain: Color.primary.opacity(0.45)
        case .good: Color(hex: BotState.finished.hex)
        case .warn: Color(hex: BotState.approval.hex)
        case .bad: Color(hex: BotState.error.hex)
        }
        return ZStack(alignment: .leading) {
            Capsule().fill(Color.primary.opacity(0.08))
            Capsule().fill(fill).frame(width: max(fraction > 0 ? 3 : 0, width * min(1, fraction)))
        }
        .frame(width: width, height: 4).accessibilityHidden(true)
    }

    nonisolated static func symbol(_ kind: TicketGlance.Row.Kind) -> String {
        switch kind {
        case .pullRequest: "arrow.triangle.pull"
        case .criteria: "checklist"
        case .evidence: "photo.on.rectangle"
        case .changes: "plus.forwardslash.minus"
        case .plan: "doc.text"
        case .subtasks: "checkmark.square"
        case .stack: "square.stack.3d.up"
        case .parts: "square.split.2x1"
        case .spent: "dollarsign.circle"
        case .clock: "clock"
        case .jira: "diamond"
        }
    }
}

/// A heading and its link: "Activity  All ›".
struct TicketGlanceHeading<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing
    var body: some View { TaskHeading(title: title, trailing: trailing).padding(.horizontal, 8).padding(.top, 6).padding(.bottom, 4) }
}

/// What a person sets: priority, estimate, due, planned, labels, kind and type, and what is read: the engine and the branch.
/// An empty one folds into the line "Add Due · Planned"; triage's suggestion is inline.
struct TicketGlanceProperties: View {
    let glance: TicketGlance
    let task: BoardTask
    let ticket: MachineTicket
    let workspace: TicketWorkspace
    let store: BoardStore
    let offline: String?
    var now = Date()

    var body: some View {
        let pickers = TaskPickers(taskId: task.id, store: store)
        let names = MachineBoardMap.labelNames(workspace.source.planner)
        let suggested = glance.suggestedLabels.compactMap { names[$0] }
        let takesHours = glance.suggestedEstimate != nil && task.estimateMinutes == nil
        VStack(alignment: .leading, spacing: 0) {
            TicketGlanceHeading(title: "Properties") { EmptyView() }
            ForEach(glance.shown, id: \.self) { property in
                switch property {
                case .priority:
                    row("Priority") { RailValue { PriorityGlyph(priority: task.effectivePriority); Text(TaskWords.priorityLine(task)).foregroundStyle(task.effectivePriority == .urgent ? InspectorInk.removed : Color.primary) } editor: { pickers.priority(current: task.priority, close: $0) }.disabled(offline != nil) }
                case .estimate:
                    row("Estimate") { RailValue { Text(TaskWords.estimateLine(estimate: task.estimateMinutes, actualSeconds: task.actualSeconds) ?? "None") } editor: { pickers.estimate(current: task.estimateMinutes, actualSeconds: task.actualSeconds, close: $0) }.disabled(offline != nil) }
                case .due:
                    row("Due") { RailValue {
                        let chip = task.dueAt.flatMap { BoardLogic.dueChip($0, now: now) }
                        Text(task.dueAt.map { TaskPropertiesRail.due($0, now: now) } ?? "None").foregroundStyle(chip?.late == true ? InspectorInk.removed : Color.primary)
                    } editor: { pickers.due(task, close: $0) }.disabled(offline != nil) }
                case .planned:
                    row("Planned") { RailValue { Text(TaskWords.plannedLine(day: task.day, start: task.startMinute, estimate: nil, today: store.today) ?? "Not planned") } editor: { pickers.planned(task, close: $0) }.disabled(offline != nil) }
                case .labels:
                    row("Labels") { RailValue {
                        ForEach(ticket.labelRefs.isEmpty ? task.labels : ticket.labelRefs.map(\.name), id: \.self) { TaskTag(text: $0) }
                    } editor: { TaskLabelsEditor(task: task, store: store, close: $0) }.disabled(offline != nil) }
                case .kindType:
                    row("Kind · Type") { RailValue { Text([TaskChipsRow.kind(task, ticket), TaskChipsRow.type(ticket)].compactMap { $0 }.joined(separator: " · ")) } editor: { pickers.kind(current: task.kind, close: $0) }.disabled(offline != nil) }
                case .engine:
                    row("Engine") {
                        HStack(spacing: 6) {
                            if let mark = TaskPropertiesRail.engine(ticket, workspace.detail, stage: BoardLogic.stage(of: task).name) { HarnessMark(engine: mark, size: 12) }
                            Text(TaskPropertiesRail.runsOn(ticket, workspace.detail, stage: BoardLogic.stage(of: task).name) ?? "Not yet").foregroundStyle(.secondary)
                        }.font(.system(size: 12.5)).lineLimit(1)
                    }
                case .branch:
                    row("Branch") { Button { copy(task.branch) } label: { Text(task.branch ?? "").font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }.buttonStyle(.plain).help("Copy the branch") }
                }
            }
            if takesHours, let hours = glance.suggestedEstimate {
                row("Estimate") {
                    HStack(spacing: 8) {
                        Text("Suggested \(hours)").font(.system(size: 11)).foregroundStyle(InspectorInk.working)
                        Button("Take") { TicketSuggestionCard.take(ticket, verbs: workspace.verbs, estimate: true, labels: false) }.buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(SettingsTheme.accent).disabled(offline != nil)
                    }
                }
            }
            if !suggested.isEmpty {
                row("Labels") {
                    WrapLayout(spacing: 4) {
                        ForEach(suggested, id: \.self) { name in
                            Button { TicketSuggestionCard.take(ticket, verbs: workspace.verbs, estimate: false, labels: true) } label: {
                                Text("+ \(name)").font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 7).padding(.vertical, 1)
                                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [2, 2])))
                            }
                            .buttonStyle(.plain).disabled(offline != nil).help("Suggested by triage: click to take")
                        }
                    }
                }
            }
            let add = glance.add.filter { !($0 == .estimate && takesHours) && !($0 == .labels && !suggested.isEmpty) }
            if !add.isEmpty {
                HStack(spacing: 8) {
                    Text("Add")
                    ForEach(Array(add.enumerated()), id: \.element) { i, property in
                        if i > 0 { Text("·").foregroundStyle(.tertiary) }
                        TicketAddWord(title: Self.word(property)) { close in editor(property, pickers, close) }.disabled(offline != nil)
                    }
                }
                .font(.system(size: 12)).foregroundStyle(.tertiary).padding(.horizontal, 8).padding(.top, 6).padding(.bottom, 2)
            }
        }
        .padding(.horizontal, 8).padding(.top, 4)
    }

    @ViewBuilder private func editor(_ property: TicketGlance.Property, _ pickers: TaskPickers, _ close: @escaping () -> Void) -> some View {
        switch property {
        case .estimate: pickers.estimate(current: task.estimateMinutes, actualSeconds: task.actualSeconds, close: close)
        case .due: pickers.due(task, close: close)
        case .planned: pickers.planned(task, close: close)
        case .labels: TaskLabelsEditor(task: task, store: store, close: close)
        default: EmptyView()
        }
    }

    nonisolated static func word(_ property: TicketGlance.Property) -> String {
        switch property {
        case .priority: "Priority"
        case .estimate: "Estimate"
        case .due: "Due"
        case .planned: "Planned"
        case .labels: "Labels"
        case .kindType: "Kind"
        case .engine: "Engine"
        case .branch: "Branch"
        }
    }

    private func row<V: View>(_ key: String, @ViewBuilder _ value: () -> V) -> some View {
        HStack(spacing: 8) {
            Text(key).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).frame(width: 84, alignment: .leading)
            value().font(.system(size: 12.5)).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8).padding(.vertical, 3).frame(minHeight: 28)
    }

    private func copy(_ text: String?) {
        guard let text else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// A word of the Add line, which opens its picker.
struct TicketAddWord<Editor: View>: View {
    let title: String
    @ViewBuilder let editor: (_ close: @escaping () -> Void) -> Editor
    @State private var open = false
    @State private var hovered = false

    var body: some View {
        Button { open.toggle() } label: { Text(title).foregroundStyle(hovered || open ? SettingsTheme.accent : Color.secondary) }
            .buttonStyle(.plain).onHover { hovered = $0 }
            .popover(isPresented: $open, arrowEdge: .bottom) { editor { open = false } }
    }
}

/// The last entries of what happened, one line each, and the way to all of them.
struct TicketRecentActivity: View {
    let journey: TaskTimeline?
    let onOpenAll: () -> Void

    var body: some View {
        let entries = TicketGlance.activity(journey)
        VStack(alignment: .leading, spacing: 0) {
            TicketGlanceHeading(title: "Activity") {
                Button(action: onOpenAll) {
                    HStack(spacing: 3) { Text("All"); Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)) }.font(.system(size: 11.5)).foregroundStyle(SettingsTheme.accent)
                }
                .buttonStyle(.plain).help("Opens Activity on the page")
            }
            if entries.isEmpty {
                Text("Nothing yet.").font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.vertical, 5)
            } else {
                VStack(alignment: .leading, spacing: 8) { ForEach(entries) { TaskActivityRow(entry: $0) } }.padding(.horizontal, 8).padding(.vertical, 4)
            }
        }
        .padding(.horizontal, 8)
    }
}
