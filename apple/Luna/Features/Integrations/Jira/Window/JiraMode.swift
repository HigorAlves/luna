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
        // Jira's inspector is the study's 400 pt, beside the list while an issue is picked and the band's toggle is on.
        if jira.isSetUp, inspector, let pick = jiraPick {
            // The column stays while the pick changes; only what is in it is new, at once. With the id on the column, the
            // old inspector and the new one slid side by side, and the column was twice as wide for a moment.
            ZStack(alignment: .topLeading) {
                JiraInspector(row: pick, now: Date(), onOpenTicket: { nav.show(task: $0) })
                    .id(pick.id)
                    .transition(.identity)
            }
            .frame(width: JiraInspector.width)
            .frame(maxHeight: .infinity)
            .background(SettingsTheme.page)
            .overlay(alignment: .leading) { Rectangle().fill(WindowChrome.hairline).frame(width: 1) }
            .ignoresSafeArea(edges: .top)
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
