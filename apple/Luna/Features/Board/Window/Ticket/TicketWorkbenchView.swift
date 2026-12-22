import BuddyEngine
import LunaDesign
import LunaMachine
import SwiftUI

/// The page's right pane: an underline tab bar over what the ticket has (`TicketWorkbench`), and the tab's own view. The tabs show the
/// views the old page's sections had; Overview is tiles and a gantt.
struct TicketWorkbenchView: View {
    let workspace: TicketWorkspace
    let ticket: MachineTicket
    let task: BoardTask
    let store: BoardStore
    let glance: TicketGlance
    let bench: TicketWorkbench
    let selected: TicketWorkbench.Tab
    let canAct: Bool
    let onPick: (TicketWorkbench.Tab) -> Void
    /// Set when the pane is a sheet: the close button.
    var onClose: (() -> Void)?
    let onAsk: (KeyPrompt?) -> Void
    let onOpenArtifact: (TicketArtifact) -> Void
    let onOpenReference: (TicketReference) -> Void
    /// Counts up when the E key asks for the engines: the Runs tab scrolls to them.
    var enginesJump = 0
    var propertiesOpen = false
    /// Counts up when something asks for the ticket's own text (Read all, e, the sidebar's Subtasks row): Overview scrolls to it.
    var bodyJump = 0
    var editRequest = 0
    var pendingEdit: Binding<Bool>?
    @Namespace private var underline
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 0) {
            TicketPropertiesRow(glance: glance, task: task, ticket: ticket, workspace: workspace, store: store, offline: canAct ? nil : "offline", onOpen: onOpenReference, startsOpen: propertiesOpen)
            tabBar
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) { content }
                        .padding(.horizontal, 20).padding(.vertical, 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .clipped()
                .task(id: bodyJump) { await jump(proxy, to: Self.ticketId, if: bodyJump > 0) }
                .task(id: workspace.picked) { await jump(proxy, to: Self.ticketId, if: workspace.picked == .detail) }
                .task(id: enginesJump) {
                    guard enginesJump > 0 else { return }
                    try? await Task.sleep(for: .milliseconds(80))
                    if !Task.isCancelled { withAnimation(Motion.select(reduceMotion)) { proxy.scrollTo(Self.enginesId, anchor: .top) } }
                }
            }
        }
        // The pull request's tab is read when it shows, whatever opened it.
        .task(id: selected) { if selected == .pr, workspace.pr == nil, workspace.picked == nil { workspace.loadPR() } }
    }

    // MARK: Tabs

    private var tabBar: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 18) {
                    ForEach(bench.tabs, id: \.tab) { item in
                        Button { onPick(item.tab) } label: { InspectorTabLabel(title: Self.name(item.tab), count: item.count, on: item.tab == selected, underline: underline) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
                .animation(Motion.select(reduceMotion), value: selected)
            }
            if let onClose { InspectorIconButton(symbol: "xmark", help: "Close the workbench (esc)", action: onClose).padding(.trailing, 14) }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
    }

    nonisolated static func name(_ tab: TicketWorkbench.Tab) -> String {
        switch tab {
        case .overview: "Overview"
        case .plan: "Plan"
        case .changes: "Changes"
        case .tests: "Tests"
        case .evidence: "Evidence"
        case .pr: "Pull request"
        case .runs: "Runs"
        }
    }

    // MARK: A tab

    @ViewBuilder private var content: some View {
        let reading = workspace.detail == nil && workspace.problem == nil && selected != .overview
        if reading { TicketNote("Reading…") }
        else if let problem = workspace.problem, workspace.detail == nil { TicketNote(problem) }
        switch selected {
        case .overview: overview
        case .plan:
            if let page = PlanPage(ticket, workspace.detail) { TicketPlanView(page: page, record: ticket.card.record, review: ticket.atPlanGate) }
            else { TicketNote("No plan yet: triage and the planner write one once the ticket starts.") }
        case .changes: TicketDiffView(diff: workspace.diff, patch: workspace.patch, file: workspace.file) { workspace.show(file: $0) }
        case .tests:
            // The cards first, then the plan's scenarios under their criteria with verifying's verdicts.
            let cases = TestsPage(ticket, workspace.detail)
            if let tests = workspace.detail?.tests { TaskTestsView(tests: tests, cases: cases == nil) }
            if let cases { TicketCasesView(page: cases) }
        case .evidence:
            if bench.special == .design, let page = workspace.detail.flatMap(DesignPage.init) {
                TicketDesignView(page: page, row: workspace.row, canWaive: canAct) { f, kind in onAsk(workspace.verbs.waive(ticket, f, kind)) }
            }
            TicketEvidenceView(evidence: ticket.card.evidence, artifacts: workspace.detail?.artifacts ?? [], row: workspace.row, canRate: canAct && ticket.card.evidence != nil,
                               onRate: { $0 ? workspace.verbs.rate(ticket, useful: true) : onAsk(workspace.verbs.notUseful(ticket)) }, onOpen: onOpenArtifact)
        case .pr:
            if bench.special == .result {
                TicketResultView(page: ResultPage(ticket, workspace.detail), workspace: workspace, canEditReview: canAct && TicketWords.postsReview(ticket),
                                 onDismiss: { onAsk(workspace.verbs.dismiss(ticket, $0)) }, canDismiss: canAct && ticket.state == "awaiting_ship")
            }
            TaskPRView(read: workspace.pr, local: workspace.detail?.pr, ship: workspace.detail?.ship, session: ticket.session, problem: workspace.prProblem) { openURL($0) }
            if let detail = workspace.prDetail { TicketPullThreads(detail: detail) }
        case .runs:
            if bench.special == .stopped { TicketStoppedView(page: StoppedPage(ticket, workspace.detail), card: false) }
            TicketRunsChart(runs: workspace.detail?.runs ?? [], ceiling: ticket.ceilingUsd)
            TicketRunsView(runs: workspace.detail?.runs ?? [], row: workspace.row) { workspace.row = $0 }
            enginesSection
        }
    }

    nonisolated static let enginesId = "engines"
    nonisolated static let ticketId = "ticket"

    private func jump(_ proxy: ScrollViewProxy, to id: String, if wanted: Bool) async {
        guard wanted else { return }
        try? await Task.sleep(for: .milliseconds(80))
        if !Task.isCancelled { withAnimation(Motion.select(reduceMotion)) { proxy.scrollTo(id, anchor: .top) } }
    }

    /// What each stage's pack was given and ran on, with the picker for the ones not started.
    @ViewBuilder private var enginesSection: some View {
        let page = EnginesPage(ticket, workspace.detail, packs: workspace.packs, engines: workspace.engines)
        let uses = workspace.detail?.engines ?? []
        if !uses.isEmpty || !page.rows.isEmpty {
            TaskEnginesView(uses: uses, page: page, row: -1) { onAsk(workspace.verbs.engine(ticket, $0)) }
                .padding(14)
                .background(WindowChrome.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(WindowChrome.hairline))
                .id(Self.enginesId)
        }
    }

    /// The question a gate asks, then the tiles and the gantt.
    @ViewBuilder private var overview: some View {
        if bench.special == .question {
            TicketQuestionView(page: QuestionPage(ticket, workspace.detail), answers: Bindable(workspace).answers, canAnswer: canAct && ticket.action("answer")?.allowed == true) { workspace.sendAnswers() }
        }
        TicketOverview(overview: bench.overview, onOpen: onPick)
        // The ticket's own text: the description with its editor, the criteria and the subtasks.
        VStack(alignment: .leading, spacing: 10) {
            Text("Ticket").font(.system(size: 13, weight: .semibold))
            TaskBodySections(ticket: ticket, detail: workspace.detail, task: task, store: store, readOnly: !canAct, editRequest: editRequest, pendingEdit: pendingEdit)
        }
        .id(Self.ticketId)
    }
}
