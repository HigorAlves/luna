import SwiftUI
import LunaDesign
import AppKit
import BuddyEngine

/// One card, as the Luna UI Study draws it, in three sizes. Each fact is said once: the key row, the title, one
/// line about what the machine does, the phase as segments, chips for the properties Display switches on. What the
/// ticket asks of you is the footer band at the foot (`BoardCardState.needs`); a live permission request is the same
/// band with Allow and Deny. While its agent works the border is the live band. Nothing else on a card moves by itself.
struct BoardCardView: View {
    @Environment(IslandState.self) private var island
    @Environment(RunController.self) private var runs
    let task: BoardTask
    let context: Context
    let view: BoardViewOptions
    /// The card's newest session, when it still exists.
    let session: AgentSession?
    let runState: RunState?
    let focused: Bool
    var selected = false
    /// Its ticket is open beside the board.
    var open = false
    /// It is being dragged: it stays where it came from, faint and dashed.
    var ghost = false
    /// Display's preview: no hover actions and no clicks.
    var preview = false
    /// The project has a folder on this Mac and this is the direct build.
    var canStart = false
    /// Its stage, said on the card where cards are laid out by day.
    var statusColumn: BoardStage? = nil
    /// Suggest times' start for it ("✦ 14:00"): a dashed accent chip first in the chips row.
    var suggested: String? = nil
    let onToggleDone: () -> Void
    let onStart: () -> Void
    var onApprove: () -> Void = {}
    /// Opens the ticket in the inspector: a ticket that was not made or not saved.
    var onEdit: () -> Void = {}
    let onOpenSession: () -> Void
    let onOpenPullRequest: () -> Void
    /// ⋯ on hover: the x menu on this ticket.
    var onActions: () -> Void = {}

    /// What a card reads from its board, and nothing more: SwiftUI compares a card's inputs on every update, so a
    /// card that held the board had every ticket compared again for each card on screen.
    struct Context: Equatable {
        struct Dot: Equatable { let name: String; let hue: Int }
        var displayId: String?
        /// The project's dot: the machine's, else this board's.
        var project: Dot?
        var readOnly = false
        var dueDates = false
        /// The hue of each of the card's labels the board knows, by the label as the card writes it.
        var labelHues: [String: Int] = [:]
        /// The tickets it waits for, by their ids on the board ("ORB-79"). A ticket that the board does not have is left out.
        var waitsFor: [String] = []

        init(_ task: BoardTask, in board: Board) {
            displayId = board.displayId(of: task)
            project = task.machine?.project.map { Dot(name: $0.name, hue: $0.hue) } ?? board.project(task.projectId).map { Dot(name: $0.name, hue: $0.hue) }
            readOnly = board.machine?.readOnly != nil
            dueDates = board.settings.dueDates
            for name in task.labels { labelHues[name] = board.labels.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.hue }
            // Only a ticket with dependencies searches the board, so most cards cost nothing here.
            if let deps = task.machine?.dependsOn {
                waitsFor = deps.compactMap { wire in board.tasks.first { MachineBoardMap.wire($0.id) == wire }.flatMap { board.displayId(of: $0) } }
            }
        }

        /// Display's sample card.
        init(displayId: String?, project: Dot?, labelHues: [String: Int] = [:]) {
            self.displayId = displayId
            self.project = project
            self.labelHues = labelHues
            dueDates = true
        }
    }

    static let corner: CGFloat = 8
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The run row's text: the harness's reason while it waits on you, else the session's state.
    nonisolated static func runLine(task: BoardTask, session: AgentSession?, state: RunState? = nil, now: Date = Date()) -> String {
        guard let run = task.runs.last else { return "" }
        let name = run.harnessId.flatMap { id in HarnessRecipe.builtIns.first { $0.id == id }?.name } ?? task.agent.displayName
        if BoardLogic.isWaitingOnYou(state), let why = run.waitingReason { return "\(name) · \(why)" }
        if session == nil, let state, !BoardLogic.isOpen(state) { return "\(name) · \(state.label.lowercased())" }
        let step = session?.messages.last(where: { $0.role == .tool })?.tool?.label
        let reply = session?.messages.last(where: { $0.role == .assistant })?.text
        var line = BoardLogic.runLine(kind: task.agent, status: session?.status, lastStep: step,
                                      approval: session?.pendingApproval?.detail, idleSince: session?.lastActivity, reply: reply, now: now)
        if let i = run.phaseIndex, let n = run.totalPhases { line += " · \(i)/\(n)" }
        else if let phase = run.phase { line += " · \(phase)" }
        return line
    }

    /// The hover actions a card offers: start when it can and nothing runs, the session when one does, the PR when there is one.
    nonisolated static func actions(task: BoardTask, session: AgentSession?, canStart: Bool = true) -> [String] {
        var out: [String] = []
        if canStart, session == nil || session?.status == .ended { out.append("start") }
        if session != nil { out.append("session") }
        if task.pullRequest != nil { out.append("pr") }
        return out
    }

    /// The time chip: "14:00 · 45m" for a timeboxed card, "45m" for an estimate.
    nonisolated static func timeChip(_ task: BoardTask) -> String? {
        let estimate = task.estimateMinutes.map { BoardLogic.duration(minutes: $0) }
        guard let start = task.startMinute else { return estimate }
        let clock = String(format: "%02d:%02d", start / 60, start % 60)
        return estimate.map { "\(clock) · \($0)" } ?? clock
    }

    /// The card's one line about now: the run, else what it waits for.
    nonisolated static func nowLine(task: BoardTask, session: AgentSession?, state: RunState?, showsPR: Bool = true) -> String? {
        if let machine = task.machine {
            let line = machineLine(machine, isDone: task.isDone)
            // The pull request is what a card in Ship says about now, unless something asks you or stopped it.
            guard showsPR, let pr = task.pullRequest, !task.isDone, !machine.waitingOnYou, machine.hold == nil, !machine.isStopped, machine.unmade == nil else { return line }
            return "PR #\(pr.number)" + (pr.checks == .running ? " · CI running" : "")
        }
        let run = runLine(task: task, session: session, state: state)
        if !run.isEmpty { return run }
        let stage = BoardLogic.stage(of: task)
        if BoardLogic.readyForApproval(task) { return "Ready for your approval" }
        if showsPR, let pr = task.pullRequest, !task.isDone {
            return "PR #\(pr.number)" + (pr.checks == .running && stage == .verify ? " · CI running" : "")
        }
        return nil
    }

    nonisolated static func phase(_ task: BoardTask) -> (n: Int, of: Int, name: String?)? { BoardCardState.phase(task) }
    nonisolated static func activityLine(_ task: BoardTask) -> String? { BoardCardState.activityLine(task) }
    nonisolated static func isWatching(_ task: BoardTask) -> Bool { BoardCardState.isWatching(task) }
    nonisolated static func criteriaChip(_ m: BoardMachineFacts) -> String? { BoardCardState.criteriaChip(m) }
    nonisolated static func checksChip(failed: Int?, first: String?) -> String { BoardCardState.checksChip(failed: failed, first: first) }

    /// A machine's ticket, in its words: what it asks, why it stopped, who has it, what it does.
    nonisolated static func machineLine(_ m: BoardMachineFacts, isDone: Bool) -> String? {
        guard !isDone else { return nil }
        if m.unmade != nil { return "Not made: no answer" }
        if let hold = m.hold { return hold }
        if m.isStopped { return ["Stopped", m.reason].compactMap { $0 }.joined(separator: " · ") }
        if m.atPlanGate { return "Ready for your approval" }
        if m.waitingOnYou { return m.question ?? "Waits on you" }
        if let session = m.session { return [session.agent, session.summary ?? session.status].compactMap { $0 }.joined(separator: " · ") }
        if m.queued { return "Waits for a free slot" }
        if m.running, m.state == "awaiting_ship", m.activity == nil { return "Watching · " + (m.shipWait.map { $0.ready ? "ready to merge" : $0.why } ?? "the pull request") }
        if m.running { return [m.words.sentence, m.phase.map { "\($0.n)/\($0.of)" }].compactMap { $0 }.joined(separator: " · ") }
        return m.isPending ? "Being saved" : nil
    }

    private var atPlan: Bool { !task.isDone && task.machine?.atPlanGate == true }
    private var waiting: Bool { !task.isDone && !atPlan && (task.machine?.waitingOnYou ?? BoardLogic.isWaitingOnYou(runState)) }

    /// The tool request this Mac's live session of the ticket holds, while the ticket waits on you.
    private var permission: ApprovalInfo? {
        guard waiting, let live = session, case .claudeApproval(let a) = AgentCards.pending(for: live, approval: island.pendingApproval, question: island.pendingQuestion) else { return nil }
        return a
    }

    nonisolated private static func hint(_ words: String, _ key: String?) -> String { key.map { "\(words) (\($0))" } ?? words }

    var body: some View {
        let needs = BoardCardState.needs(task)
        let line = BoardCardState.line(task)
        let turning = line?.kind == .working && needs == nil && !waiting
        let shape = RoundedRectangle(cornerRadius: Self.corner)
        Group {
            if view.cardSize == .compact { compactBody(needs, line) } else { fullBody(needs, line) }
        }
        // The card is its column's width, whatever its content asks: wider content is clipped inside, the card never grows.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .background {
            shape.fill(WindowChrome.raised)
            if selected { shape.fill(SettingsTheme.accent.opacity(0.09)) }
        }
        .clipShape(shape)
        .overlay { border(needs: needs, turning: turning, shape: shape) }
        // Inside the card's frame: the drag source (`onDrag`) clips a card to its own bounds, so a ring or badge drawn outside is cut.
        .overlay { if focused { shape.strokeBorder(SettingsTheme.accent, lineWidth: 2) } }
        .opacity(ghost ? 0.35 : task.isDone ? 0.62 : 1)
        .onHover { if !preview { hovering = $0 } }
        .contentShape(shape)
        .allowsHitTesting(!preview)
        // Transitions answer the user; nothing on a card moves by itself but the band.
        .animation(Motion.press(reduceMotion), value: hovering)
        .animation(Motion.press(reduceMotion), value: focused)
        .animation(Motion.press(reduceMotion), value: selected)
        .animation(Motion.fade(reduceMotion), value: turning)
    }

    /// Dragged, picked, open, asking, working, or at rest: the first that holds draws the border.
    @ViewBuilder private func border(needs: BoardCardState.Needs?, turning: Bool, shape: RoundedRectangle) -> some View {
        if ghost {
            shape.strokeBorder(Color.primary.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        } else if selected {
            shape.strokeBorder(SettingsTheme.accent.opacity(0.45))
        } else if open && !focused {
            shape.strokeBorder(SettingsTheme.accent, lineWidth: 1)
        } else if let needs {
            shape.strokeBorder(needs.tone.base.opacity(needs.tone.ring))
        } else if turning {
            LiveBand(corner: Self.corner)
        } else {
            shape.strokeBorder(WindowChrome.hairline)
        }
    }

    /// A selected card's check takes the priority glyph's place, inside the key row.
    @ViewBuilder private var leadGlyph: some View {
        if selected {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(SettingsTheme.accent)
                .frame(width: 11, height: 11).accessibilityLabel("Selected")
        } else {
            PriorityGlyph(priority: task.effectivePriority).opacity(task.priorityFromTriage == nil ? 1 : 0.55)
        }
    }

    // MARK: Standard and Detailed

    private func fullBody(_ needs: BoardCardState.Needs?, _ line: BoardCardState.Line?) -> some View {
        let detailed = view.cardSize == .detailed
        let hasFooter = permission != nil || needs != nil
        var chips = BoardCardState.chips(task, properties: view.properties, size: view.cardSize, labelHues: context.labelHues,
                                         waitsFor: context.waitsFor, dueDates: context.dueDates)
        if let statusColumn { chips.insert(BoardCardState.Chip(property: "stage", text: statusColumn.name), at: 0) }
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                keyRow
                Text(task.title).font(.system(size: 12.5, weight: .medium))
                    .strikethrough(task.isDone)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                if let line {
                    stateLine(line)
                    if let phase = line.phase { phaseBar(phase) }
                }
                if detailed, !task.brief.isEmpty {
                    Text(task.brief).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                if detailed, view.thumbs, !task.isDone, let evidence = task.machine?.evidence, evidence.count > 0 {
                    evidenceRow(evidence, thumbs: task.machine?.thumbs ?? [])
                }
                if !chips.isEmpty || suggested != nil { chipsRow(chips) }
            }
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, hasFooter ? 8 : 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            footer(needs)
        }
    }

    private var keyRow: some View {
        HStack(spacing: 6) {
            leadGlyph
            if view.properties.contains("id"), let id = context.displayId { idText(id) }
            if view.properties.contains("project"), view.rows != .project, let p = context.project {
                HStack(spacing: 4) {
                    Circle().fill(Color(hex: BoardPalette.hex(p.hue))).frame(width: 6, height: 6)
                    Text(p.name).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                }
            }
            Spacer(minLength: 0)
            if hovering && !preview { hoverActions.transition(.opacity) } else if task.isDone { doneMark }
        }
        // Fixed, so the 20 pt hover buttons never grow the card under the pointer.
        .frame(height: 16)
    }

    private func idText(_ id: String) -> some View {
        // Never fixed: at the least column width, with the sidebar open, the hover buttons and a fixed id grew the card past its column.
        // The project's name gives way first, then the id truncates in the middle.
        Text(id).font(.system(size: 10.5, weight: .semibold, design: .monospaced)).foregroundStyle(.secondary)
            .lineLimit(1).truncationMode(.middle).layoutPriority(1)
    }

    @ViewBuilder private var doneMark: some View {
        if task.machine?.archiveReason == "cancelled" {
            Text("Cancelled").font(.system(size: 11)).foregroundStyle(.secondary)
        } else {
            Image(systemName: "checkmark.circle").font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    private func stateLine(_ line: BoardCardState.Line) -> some View {
        let working = line.kind == .working
        let words = view.activity ? line.text : line.short
        return HStack(spacing: 6) {
            if working {
                ProgressView().controlSize(.mini).frame(width: 12, height: 12)
            } else {
                Image(systemName: Self.symbol(line.kind)).font(.system(size: 11)).frame(width: 12)
            }
            Text(words).font(.system(size: 11)).lineLimit(1).truncationMode(.tail)
            if session?.unread == true { Circle().fill(SettingsTheme.accent).frame(width: 5, height: 5) }
        }
        .foregroundStyle(working ? InspectorInk.working : Color.secondary)
        .contentShape(Rectangle())
        .onTapGesture { if session != nil { onOpenSession() } }
        .help(session == nil ? words : Self.hint("Open the session", TicketGateKeys.keycap(.run)))
    }

    nonisolated private static func symbol(_ kind: BoardCardState.Line.Kind) -> String {
        switch kind {
        case .working: "circle"
        case .queued: "clock"
        case .watching: "eye"
        case .session: "person"
        case .saving: "arrow.up.circle"
        }
    }

    /// One segment per step; past twelve the segments would be slivers, so the one bar.
    @ViewBuilder private func phaseBar(_ phase: BoardCardState.Line.Phase) -> some View {
        if phase.of > 12 {
            PhaseBar(fraction: Double(phase.n) / Double(phase.of)).help("Step \(phase.n) of \(phase.of)")
        } else {
            HStack(spacing: 2) {
                ForEach(0..<phase.of, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1.5).fill(i < phase.n ? Color(hex: BotState.working.hex) : Color.primary.opacity(0.08)).frame(height: 3)
                }
            }
            .help("Step \(phase.n) of \(phase.of)")
        }
    }

    private func chipsRow(_ chips: [BoardCardState.Chip]) -> some View {
        WrapLayout(spacing: 4) {
            if let suggested { suggestedChip(suggested) }
            ForEach(chips) { chip in chipView(chip) }
        }
    }

    private func suggestedChip(_ text: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5)
        return HStack(spacing: 4) {
            Image(systemName: "sparkles").font(.system(size: 9, weight: .semibold))
            Text(text).font(.system(size: 10.5))
        }
        .monospacedDigit().lineLimit(1)
        .foregroundStyle(SettingsTheme.accent)
        .padding(.horizontal, 6).frame(height: 18)
        .overlay(shape.strokeBorder(SettingsTheme.accent, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
        .help("Suggested time")
    }

    private func chipView(_ chip: BoardCardState.Chip) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5)
        let ink: Color = switch chip.look {
        case .late, .failing: InspectorInk.removed
        default: Color.secondary
        }
        return HStack(spacing: 4) {
            if let hue = chip.hue { Circle().fill(Color(hex: BoardPalette.hex(hue))).frame(width: 6, height: 6) }
            if let symbol = chip.symbol { Image(systemName: symbol).font(.system(size: 9, weight: .semibold)) }
            if case .changes(let added, let removed) = chip.look {
                Text("+\(added)").foregroundStyle(InspectorInk.added)
                Text("−\(removed)").foregroundStyle(InspectorInk.removed)
            } else {
                Text(chip.text).font(.system(size: 10.5, design: chip.look == .mono ? .monospaced : .default))
            }
        }
        .font(.system(size: 10.5)).monospacedDigit().lineLimit(1)
        .foregroundStyle(ink)
        .padding(.horizontal, 6).frame(height: 18)
        .background(Color.primary.opacity(0.04), in: shape)
        .overlay(shape.strokeBorder(WindowChrome.hairline))
    }

    /// The pack's thumbnails, as many as it holds up to three; the tick says you rated it.
    private func evidenceRow(_ evidence: BoardMachineFacts.Evidence, thumbs: [BoardMachineFacts.Thumb]) -> some View {
        HStack(spacing: 4) {
            ForEach(0..<min(3, evidence.count), id: \.self) { i in
                CardThumb(thumb: thumbs.indices.contains(i) ? thumbs[i] : nil, ticket: task.machine?.ticketId)
            }
            Spacer(minLength: 0)
            if evidence.seen { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(InspectorInk.added).help("You rated it") }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Evidence: \(evidence.count) item\(evidence.count == 1 ? "" : "s")\(evidence.seen ? ", rated" : "")")
    }

    // MARK: The footer

    /// What the card asks of you, at its foot: Allow or Deny while this Mac's live session of the ticket waits on a tool,
    /// else the ticket's ask in words with its verb. A card never answers a gate: the band opens what does.
    @ViewBuilder private func footer(_ needs: BoardCardState.Needs?) -> some View {
        if let a = permission {
            band(.warn) {
                HStack(spacing: 6) {
                    Text("Allow \(a.command.isEmpty ? a.tool : a.command)?").font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.78)
                        .foregroundStyle(BoardCardState.Needs.Tone.warn.ink)
                    Spacer(minLength: 4)
                    decision("checkmark", .good, "Allow, as the notch would") { runs.decide(.allow, for: a.id) }
                    decision("xmark", .bad, "Deny") { runs.decide(.deny, for: a.id) }
                }
            }
        } else if let needs {
            Button { go(needs.opens) } label: {
                band(needs.tone) { needsRow(needs) }
            }
            .buttonStyle(.plain)
            .help(needsHelp(needs))
        }
    }

    /// The footer's frame: a band bleeding to the card's edges, in the tone's wash, with a hairline above.
    private func band<Content: View>(_ tone: BoardCardState.Needs.Tone, @ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tone.base.opacity(tone.wash))
            .overlay(alignment: .top) { Rectangle().fill(tone.base.opacity(tone.rule)).frame(height: 1) }
            .contentShape(Rectangle())
    }

    /// One line when the words fit on it; else the words over the clock and the verb.
    private func needsRow(_ needs: BoardCardState.Needs) -> some View {
        let icon = Image(systemName: needs.symbol).font(.system(size: 12, weight: .semibold)).frame(width: 14)
        let text = Text(needs.text).font(.system(size: 11, weight: .semibold))
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                icon
                text.lineLimit(1).fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 6)
                needsTail(needs)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 6) {
                    icon.padding(.top, 1)
                    text.lineLimit(2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    needsTail(needs)
                }
            }
        }
        .foregroundStyle(needs.tone.ink)
    }

    private func needsTail(_ needs: BoardCardState.Needs) -> some View {
        HStack(spacing: 6) {
            if let clock = needs.clock { Text(clock).font(.system(size: 11, weight: .semibold)).monospacedDigit().opacity(0.85).lineLimit(1) }
            HStack(spacing: 3) {
                Text(needs.verb).font(.system(size: 11, weight: .semibold))
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .heavy))
            }
            .padding(.leading, 8).padding(.trailing, 7).padding(.vertical, 1)
            .background(needs.tone.ink.opacity(0.14), in: Capsule())
        }
        .fixedSize()
    }

    private func needsHelp(_ needs: BoardCardState.Needs) -> String {
        switch needs.opens {
        case .pullRequest: Self.hint("Open the pull request", TicketGateKeys.keycap(.pull))
        case .edit: "Open the ticket"
        case .ticket: "Open the ticket to answer it: \(task.machine?.question ?? task.machine?.reason ?? "it needs you")"
        }
    }

    private func decision(_ symbol: String, _ tone: BoardCardState.Needs.Tone, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(tone.ink)
                .frame(width: 20, height: 20).background(tone.base.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }

    private func go(_ target: BoardCardState.Needs.Opens) {
        switch target {
        case .ticket: onApprove()
        case .edit: onEdit()
        case .pullRequest: if task.pullRequest != nil { onOpenPullRequest() } else { onApprove() }
        }
    }

    // MARK: Compact

    private func compactBody(_ needs: BoardCardState.Needs?, _ line: BoardCardState.Line?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                leadGlyph
                if view.properties.contains("id"), let id = context.displayId { idText(id) }
                Spacer(minLength: 0)
                // Hover swaps the word for the buttons: at 168 pt both do not fit.
                if hovering && !preview { hoverActions.transition(.opacity) } else { compactMini(needs, line) }
            }
            .frame(height: 16)
            Text(task.title).font(.system(size: 12, weight: .medium)).strikethrough(task.isDone)
                .lineLimit(1).truncationMode(.tail).help(task.title)
        }
        .padding(EdgeInsets(top: 6, leading: 11, bottom: 7, trailing: 9))
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .leading) {
            if let needs {
                UnevenRoundedRectangle(cornerRadii: .init(topLeading: 0, bottomLeading: 0, bottomTrailing: 2, topTrailing: 2))
                    .fill(needs.tone.base).frame(width: 3).padding(.vertical, 5)
            }
        }
    }

    @ViewBuilder private func compactMini(_ needs: BoardCardState.Needs?, _ line: BoardCardState.Line?) -> some View {
        if let needs {
            Text(needs.mini).font(.system(size: 10.5, weight: .semibold)).monospacedDigit().foregroundStyle(needs.tone.ink).lineLimit(1)
        } else if let line {
            if line.kind == .working {
                ProgressView().controlSize(.mini).frame(width: 12, height: 12)
            } else {
                Image(systemName: Self.symbol(line.kind)).font(.system(size: 11)).foregroundStyle(.tertiary).help(view.activity ? line.text : line.short)
            }
        } else if task.isDone {
            doneMark
        }
    }

    // MARK: Hover

    /// Start when it can and nothing runs, the session when one does, the PR when there is one, then ⋯.
    private var hoverActions: some View {
        HStack(spacing: 2) {
            if canStart, !context.readOnly, task.machine?.action("start")?.allowed == true {
                iconButton("play.fill", size: 8.5, accent: true, help: Self.hint("Start it", TicketGateKeys.keycap(.start)), onStart)
            }
            ForEach(Self.actions(task: task, session: session, canStart: false), id: \.self) { a in
                if a == "session" {
                    iconButton("bubble.left", size: 10, help: Self.hint("Open the session", TicketGateKeys.keycap(.run)), onOpenSession)
                } else {
                    iconButton("arrow.up.right.square", size: 10, help: Self.hint("Open the pull request", TicketGateKeys.keycap(.pull)), onOpenPullRequest)
                }
            }
            iconButton("ellipsis", size: 11, help: Self.hint("Actions", KeyShell.keycap(.menu)), onActions)
        }
        // The buttons sit flush with the card's edge, as the study draws them.
        .padding(.trailing, -4)
    }

    private func iconButton(_ symbol: String, size: CGFloat, accent: Bool = false, help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold))
                .foregroundStyle(accent ? SettingsTheme.accent : Color.secondary)
                .frame(width: 20, height: 20)
                .background(accent ? SettingsTheme.accent.opacity(0.13) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                .contentShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
}

private extension BoardCardState.Needs.Tone {
    /// The state's own colour, for washes and borders.
    var base: Color {
        switch self {
        case .warn: Color(hex: BotState.approval.hex)
        case .bad: Color(hex: BotState.error.hex)
        case .good: Color(hex: BotState.finished.hex)
        }
    }

    /// Text and symbols: dark enough on a light page, light on a dark one.
    @MainActor var ink: Color {
        switch self {
        case .warn: InspectorInk.approval
        case .bad: InspectorInk.removed
        case .good: InspectorInk.added
        }
    }

    var wash: Double { self == .bad ? 0.08 : 0.09 }
    /// The card's border while it asks.
    var ring: Double { self == .warn ? 0.45 : 0.40 }
    /// The band's hairline.
    var rule: Double { self == .warn ? 0.30 : 0.28 }
}

/// One of the pack's thumbnails, 44 × 28: the machine's image once read, the plain tile until then or without one.
struct CardThumb: View {
    let thumb: BoardMachineFacts.Thumb?
    let ticket: String?
    @Environment(CardThumbs.self) private var thumbs

    var body: some View {
        RoundedRectangle(cornerRadius: 4).fill(SettingsTheme.accent.opacity(0.14)).frame(width: 44, height: 28)
            .overlay {
                if let thumb, let image = thumbs.images[thumb.href] {
                    Image(nsImage: image).resizable().scaledToFill().frame(width: 44, height: 28).clipShape(RoundedRectangle(cornerRadius: 4))
                } else {
                    Image(systemName: thumb?.kind == "video" ? "play.fill" : "photo").font(.system(size: 10)).foregroundStyle(SettingsTheme.accent.opacity(0.7))
                }
            }
            .help(thumb?.label ?? "")
            // Read when the card shows, once; nothing reads them again by itself.
            .task(id: thumb?.href) { if let thumb { await thumbs.load(thumb) } }
    }
}

/// Priority as SF Symbols: bars for low to high, a red square for urgent, a dash for none.
struct PriorityGlyph: View {
    let priority: BoardPriority

    var body: some View {
        let s = priority.symbol
        Image(systemName: s.name, variableValue: s.value)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(priority == .urgent ? Color(hex: BotState.error.hex) : priority == .none ? Color.secondary.opacity(0.6) : Color.primary.opacity(0.75))
            .frame(width: 12, height: 12)
            .help(priority.label)
            .accessibilityLabel(priority.label)
    }
}

/// A run's phase: a 3 pt bar in the working colour.
struct PhaseBar: View {
    let fraction: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.07))
                Capsule().fill(Color(hex: BotState.working.hex)).frame(width: g.size.width * min(1, max(0, fraction)))
            }
        }
        .frame(height: 3)
    }
}

/// The small ring on the run row, in the session's state colour.
struct RunRing: View {
    let status: AgentStatus?
    var body: some View {
        Circle()
            .strokeBorder(status.map { Color(hex: $0.hex) } ?? Color.secondary.opacity(0.4), lineWidth: 1.5)
            .frame(width: 10, height: 10)
    }
}
