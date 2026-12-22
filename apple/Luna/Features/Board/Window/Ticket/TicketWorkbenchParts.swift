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
                ScrollView(.horizontal, showsIndicators: false) { chips.padding(.leading, 20) }
                if !open { found }
                Button {
                    withAnimation(Motion.select(reduceMotion)) { open.toggle() }
                } label: {
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                        .frame(width: 24, height: 24).contentShape(.rect)
                }
                .buttonStyle(.plain).help(open ? "Fold the properties" : "All the properties").padding(.trailing, 14)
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

    private var chips: some View {
        HStack(spacing: 14) {
            HStack(spacing: 5) { PriorityGlyph(priority: task.effectivePriority); Text(TaskWords.priorityLine(task)) }
            if let estimate = TaskWords.estimateLine(estimate: task.estimateMinutes, actualSeconds: task.actualSeconds) {
                HStack(spacing: 5) { Image(systemName: "clock").font(.system(size: 11)).foregroundStyle(.secondary); Text(estimate) }
            }
            let labels = ticket.labelRefs.isEmpty ? task.labels : ticket.labelRefs.map(\.name)
            if !labels.isEmpty {
                HStack(spacing: 5) { Image(systemName: "tag").font(.system(size: 11)).foregroundStyle(.secondary); ForEach(labels, id: \.self) { TaskTag(text: $0) } }
            }
            if let runsOn = TaskPropertiesRail.runsOn(ticket, workspace.detail, stage: BoardLogic.stage(of: task).name) {
                HStack(spacing: 5) {
                    if let mark = TaskPropertiesRail.engine(ticket, workspace.detail, stage: BoardLogic.stage(of: task).name) { HarnessMark(engine: mark, size: 12) }
                    Text(runsOn).foregroundStyle(.secondary)
                }
            }
            if let branch = task.branch {
                HStack(spacing: 5) { Image(systemName: "arrow.triangle.branch").font(.system(size: 11)).foregroundStyle(.secondary); Text(branch).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary) }
            }
        }
        .font(.system(size: 12)).lineLimit(1).fixedSize()
    }
}

// MARK: - Runs

/// Spend by run: a bar each, coloured by stage, a failed one dimmed with a red dot; the running total as a line, the ceiling as a rule.
struct TicketRunsChart: View {
    let runs: [TicketRun]
    let ceiling: Double?

    var body: some View {
        let points = Self.points(runs)
        if points.contains(where: { $0.cost > 0 }) {
            let stages = Self.stages(points)
            VStack(alignment: .leading, spacing: 8) {
                Text("Spend by run").font(.system(size: 13, weight: .semibold))
                Chart {
                    ForEach(points, id: \.id) { p in
                        BarMark(x: .value("Run", p.label), y: .value("Cost", p.cost)).foregroundStyle(by: .value("Stage", p.stage)).opacity(p.failed ? 0.4 : 1)
                        if p.failed { PointMark(x: .value("Run", p.label), y: .value("Cost", p.cost)).foregroundStyle(Color(hex: BotState.error.hex)).symbolSize(30) }
                        LineMark(x: .value("Run", p.label), y: .value("Total", p.total)).foregroundStyle(Color.primary.opacity(0.6)).interpolationMethod(.linear)
                    }
                    if let ceiling { RuleMark(y: .value("Ceiling", ceiling)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3])).foregroundStyle(Color(hex: BotState.approval.hex)) }
                }
                .chartForegroundStyleScale(domain: stages, range: stages.indices.map { ChartPalette.series[$0 % ChartPalette.series.count] })
                .chartYScale(domain: 0...max(ceiling ?? 0, points.last?.total ?? 0) * 1.1)
                .chartXAxis { AxisMarks { _ in AxisValueLabel().font(.system(size: 10)) } }
                .chartYAxis { AxisMarks(position: .leading) { value in
                    AxisGridLine().foregroundStyle(WindowChrome.hairline)
                    AxisValueLabel { if let v = value.as(Double.self) { Text(TicketSpendTile.money(v)).font(.system(size: 10)) } }
                } }
                .frame(height: 150)
            }
            .padding(14)
            .background(WindowChrome.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(WindowChrome.hairline))
        }
    }

    struct Point { let id: String; let label: String; let stage: String; let cost: Double; let total: Double; let failed: Bool }

    /// The runs in start order, each with the total so far; a run with no cost counts as nothing.
    nonisolated static func points(_ runs: [TicketRun]) -> [Point] {
        let ordered = runs.enumerated().sorted { a, b in
            let (x, y) = (MachineDate.read(a.element.startedAt) ?? .distantFuture, MachineDate.read(b.element.startedAt) ?? .distantFuture)
            return x != y ? x < y : a.offset < b.offset
        }.map(\.element)
        var total = 0.0
        return ordered.enumerated().map { i, run in
            let cost = run.costUsd ?? 0
            total += cost
            return Point(id: run.id, label: "#\(i + 1)", stage: TicketWords.state(run.stage).sentence, cost: cost, total: total, failed: run.status == "failed" || run.outcome == "failed")
        }
    }

    nonisolated static func stages(_ points: [Point]) -> [String] {
        var out: [String] = []
        for p in points where !out.contains(p.stage) { out.append(p.stage) }
        return out
    }
}

// MARK: - The pull request

/// The checks as one bar, and the review threads, each folding open to its comments.
struct TicketPullThreads: View {
    let detail: PrDetail
    @State private var flipped: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            let checks = detail.facts.checks
            if checks.total > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Checks").font(.system(size: 13, weight: .semibold))
                    TicketSegments(segments: TicketStateTile.checks(passed: checks.passed, total: checks.total, failed: checks.failed.count))
                }
            }
            if !detail.threads.isEmpty {
                let open = detail.threads.filter { !$0.resolved }.count
                TicketBlock(title: "Review threads", count: open == 0 ? "all resolved" : "\(open) open") {
                    VStack(alignment: .leading, spacing: 8) { ForEach(detail.threads, id: \.id) { thread in row(thread) } }
                }
            }
        }
    }

    /// An open thread shows its comments; a resolved one folds. A click turns it over.
    nonisolated static func shows(_ thread: PrDetail.Thread, flipped: Bool) -> Bool { thread.resolved == flipped }

    @ViewBuilder private func row(_ thread: PrDetail.Thread) -> some View {
        let shown = Self.shows(thread, flipped: flipped.contains(thread.id))
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(Motion.select(reduceMotion)) { if flipped.contains(thread.id) { flipped.remove(thread.id) } else { flipped.insert(thread.id) } }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: shown ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                    Text(thread.path.map { path in thread.line.map { "\(path):\($0)" } ?? path } ?? "General").font(.system(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                    if thread.resolved { InspectorPill(text: "Resolved", fill: InspectorInk.added.opacity(0.15), ink: InspectorInk.added, size: 10, vertical: 1, horizontal: 7, radius: 9) }
                    if thread.outdated { InspectorPill(text: "Outdated", fill: Color.primary.opacity(0.07), ink: .secondary, size: 10, vertical: 1, horizontal: 7, radius: 9) }
                    Spacer(minLength: 6)
                    Text("\(thread.comments.count) \(thread.comments.count == 1 ? "comment" : "comments")").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12).padding(.vertical, 9).contentShape(.rect)
            }
            .buttonStyle(.plain)
            if shown {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(thread.comments.enumerated()), id: \.offset) { _, comment in
                        VStack(alignment: .leading, spacing: 2) {
                            (Text(comment.author).fontWeight(.semibold) + Text("  " + (TaskTimes.hour(comment.at) ?? "")).foregroundColor(.secondary)).font(.system(size: 11.5))
                            TicketText(comment.body)
                        }
                    }
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
            }
        }
        .background(WindowChrome.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(WindowChrome.hairline))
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
