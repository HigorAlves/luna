import SwiftUI
import LunaDesign
import AppKit
import BuddyEngine

/// The window's Jira mode: its sidebar, list and inspector, as `AgentsView` places them.
extension AgentsView {
    @ViewBuilder var jiraSidebar: some View {
        JiraSidebar(searchAsks: gitSearchAsks)
    }

    @ViewBuilder var jiraDetail: some View {
        JiraListView(onSearch: { gitSearchAsks += 1 }, onOpenTicket: { nav.show(task: $0) }, inspector: $inspector)
            .transition(.opacity)
    }

    @ViewBuilder var jiraInspector: some View {
        // The board's column, as the board has it: one inspector that takes the next pick in place, resizable from
        // its leading edge, shown while an issue is picked and the band's toggle is on.
        if jira.isSetUp, inspector, let pick = jiraPick {
            InspectorColumn(width: $inspectorWidth, available: detailWidth) {
                JiraInspector(row: pick, now: Date(), onOpenTicket: { nav.show(task: $0) })
            }
            .transition(.move(edge: .trailing))
        }
    }

    /// The Jira issue in the inspector: the pick, while the list shows it.
    var jiraPick: JiraIssueItem? {
        // On the Harness page the inspector closes.
        guard mode == .jira, !jiraWindow.gated else { return nil }
        return jiraWindow.pick(in: jiraWindow.listed(board: boardStore.board))
    }
}
