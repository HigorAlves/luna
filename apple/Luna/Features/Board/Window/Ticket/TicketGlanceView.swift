import BuddyEngine
import LunaDesign
import LunaMachine
import SwiftUI

/// A ticket of the machine's beside the board, to glance at and act on: one scroll, the comment box alone pinned below it. The card
/// says what happens and holds the buttons of the page's decision bar; each row opens the full page on its section. What it says is
/// `TicketGlance`'s, and its keys are `TicketGlanceKeys` over the page's gate.
struct TicketGlanceView: View {
    let workspace: TicketWorkspace
    let task: BoardTask
    let onOpenSession: (UUID) -> Void
    let onBack: () -> Void
    var onOpenPage: ((TicketSection?) -> Void)? = nil
    @Environment(BoardStore.self) private var store
    @Environment(RunController.self) private var runs
    @Environment(GitStore.self) private var git
    @Environment(BoardNavigator.self) private var nav
    @Environment(\.openURL) private var openURL
    @State private var desk = KeyDesk()
    @FocusState private var commenting: Bool

    private var board: Board { store.board }
    private var ticket: MachineTicket? { workspace.ticket }
    private var offline: String? { workspace.source.refusal }

    var body: some View {
        GeometryReader { g in
            VStack(spacing: 0) {
                ScrollView { content(width: g.size.width).frame(maxWidth: .infinity, alignment: .leading) }.clipped()
                if let ticket {
                    TaskCommentBox(text: Bindable(workspace).comment, canComment: offline == nil, toAgent: ticket.execution == .session, onSend: comment, focus: $commenting)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .overlay(alignment: .top) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
                }
            }
        }
        .surfaceKeys(desk, source)
        .onAppear { workspace.load() }
        .onDisappear { workspace.close() }
        .onChange(of: ticket?.seq) { _, _ in workspace.load() }
        // Back from being away: what it shows is read again.
        .onChange(of: offline) { _, _ in workspace.load() }
    }

    // MARK: - The scroll

    @ViewBuilder private func content(width: CGFloat) -> some View {
        let now = Date()
        VStack(alignment: .leading, spacing: 0) {
            head
            title.padding(.horizontal, 16).padding(.top, 6)
            if let ticket {
                let glance = glance(ticket, now: now)
                VStack(alignment: .leading, spacing: 12) {
                    TicketUnmade(task: task, store: store, offline: offline, desk: desk, onBack: onBack)
                    TicketConflicts(workspace: workspace, task: task)
                }
                .padding(.horizontal, 12).padding(.top, 12)
                TicketStatusCard(glance: glance, ticket: ticket, desk: desk, offlineLine: offline.map { line($0, now: now) }, alsoOff: offline == nil ? [] : TicketGlanceKeys.wanted(facts(online: true)),
                                 live: runs.liveSession(for: task).map { live in { onOpenSession(live.id) } }, onOpenPage: open, now: now)
                    .padding(.horizontal, TicketGlanceWidth.isTight(width) ? 10 : 12).padding(.top, 12)
                TicketStageStrip(steps: glance.stages, line: glance.stageLine, ink: glance.card.ink, width: width) { open(.timeline) }
                    .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 4)
                VStack(spacing: 0) {
                    ForEach(glance.rows) { row in TicketStatusRowView(row: row, width: width) { open(row, ticket) } }
                }
                .padding(.horizontal, 8).padding(.top, 10)
                TicketGlanceProperties(glance: glance, task: task, ticket: ticket, workspace: workspace, store: store, offline: offline, now: now).padding(.top, 2)
                Rectangle().fill(WindowChrome.hairline).frame(height: 1).padding(.horizontal, 16).padding(.top, 10)
                TicketRecentActivity(journey: workspace.journey) { open(.activity) }.padding(.top, 6)
                Color.clear.frame(height: 14)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    TicketUnmade(task: task, store: store, offline: offline, desk: desk, onBack: onBack)
                    TicketOfflineBody(task: task, why: offline)
                }
                .padding(16)
            }
        }
    }

    private var head: some View {
        HStack(spacing: 7) {
            Text(board.displayId(of: task) ?? "Ticket").font(.system(size: 11, weight: .semibold, design: .monospaced)).lineLimit(1)
            if let p = ticket?.projectRef.map({ ($0.name, $0.hue) }) ?? board.project(task.projectId).map({ ($0.name, $0.hue) }) {
                Circle().fill(Color(hex: BoardPalette.hex(p.1))).frame(width: 6, height: 6)
                Text(p.0).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            if let ticket, let stack = TicketStack.of(ticket, in: workspace.source.tickets) {
                Text("\(stack.place) of \(stack.count) in stack").font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1).padding(.horizontal, 7).padding(.vertical, 1)
                    .background(WindowChrome.raised, in: Capsule()).overlay(Capsule().strokeBorder(WindowChrome.hairline)).fixedSize()
                    .help("Stacked on \(stack.parent?.identifier ?? "its parent")")
            }
            Spacer(minLength: 4)
            if nav.canDiscuss() { InspectorIconButton(symbol: TicketTalk.symbol, help: "Discuss in a session") { nav.discuss(task: task.id) } }
            if onOpenPage != nil { InspectorIconButton(symbol: "arrow.up.left.and.arrow.down.right", help: "Open the full page (↩)") { open(nil) } }
            InspectorIconButton(symbol: "xmark", help: "Close (esc)", action: onBack)
        }
        .frame(height: 22).padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 4)
    }

    private var title: some View {
        Group {
            if offline == nil {
                TextField("Title", text: Binding(get: { task.title }, set: { v in store.edit(task.id) { $0.title = v } }), axis: .vertical).textFieldStyle(.plain)
            } else {
                Text(task.title)
            }
        }
        .font(.system(size: 16, weight: .bold)).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - What it says

    private func glance(_ ticket: MachineTicket, now: Date) -> TicketGlance {
        TicketGlance.make(ticket: ticket, detail: workspace.detail, task: task, journey: workspace.journey, pull: pull, tickets: workspace.source.tickets, offline: offline, now: now)
    }

    /// The pull request, as GitHub's read has it, when the git store holds it.
    private var pull: GitPull? { workspace.detail?.pr.flatMap { git.pull("\($0.repo)#\($0.number)") } }

    private func line(_ why: String, now: Date) -> String {
        TicketGlance.offlineLine(why, reachable: workspace.source.failure == nil, readAt: workspace.source.readAt, now: now)
    }

    // MARK: - What it opens

    private func open(_ section: TicketSection?) { onOpenPage?(section) }

    private func open(_ row: TicketGlance.Row, _ ticket: MachineTicket) {
        switch row.kind {
        case .stack: if let parent = (ticket.card.base?.card).flatMap({ UUID(uuidString: $0) }) { nav.openPage(parent) }
        case .jira: if let key = ticket.card.jira?.key { nav.showJira(issue: key) }
        default: open(row.section)
        }
    }

    private func comment() {
        let text = workspace.comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        store.comment(on: task.id, BoardComment(author: .you, body: text))
        workspace.comment = ""
    }

    // MARK: - Keys

    /// The page's facts, `onBoard: false`: the gate's rows are the page's. `online` reads them as if the Harness answered.
    private func facts(online: Bool = false) -> TicketKeyFacts {
        var f = TicketKeyFacts.of(task, workspace: workspace, board: board, runs: runs, onBoard: false)
        if online { f.offline = nil }
        return f
    }

    private var source: KeySource {
        KeySource([
            .surface(TicketGlanceKeys.self, facts: { facts() }, run: { action, _ in run(action) }),
            .surface(TicketGateKeys.self, facts: { facts() }, run: { action, _ in runGate(action) }, prompt: { action in ticket.flatMap { workspace.verbs.prompt(action, $0, detail: workspace.detail) } }),
        ])
    }

    private func run(_ action: TicketGlanceKeys.Action) {
        switch action {
        case .open: open(nil)
        case .comment: commenting = true
        case .issue: if let ticket, let url = TicketKeyFacts.issue(ticket) { openURL(url) }
        case .close: onBack()
        }
    }

    private func runGate(_ action: TicketGateKeys.Action) {
        guard let ticket else { return }
        let live = runs.liveSession(for: task)
        switch TicketGlanceKeys.route(action, live: live != nil) {
        case .page(let section): open(section)
        case .session: if let live { onOpenSession(live.id) }
        case .verb:
            switch action {
            case .pull: if let url = workspace.detail?.ship?.pr.flatMap({ URL(string: $0.url) }) ?? task.pullRequest?.url { openURL(url) }
            case .startHere: runs.startHere(task.id)
            default: workspace.verbs.run(action, ticket)
            }
        }
    }
}
