import SwiftUI
import LunaDesign

/// The window's Inbox mode: its sidebar, list and inspector, as `AgentsView` places them.
extension AgentsView {
    @ViewBuilder var inboxSidebar: some View {
        // Git's search count: only one of the two modes shows at a time, so one bump serves both.
        InboxSidebar(searchAsks: gitSearchAsks)
    }

    @ViewBuilder var inboxDetail: some View {
        InboxListView(onSearch: { gitSearchAsks += 1 }, inspector: $inspector)
            .transition(.opacity)
    }

    @ViewBuilder var inboxInspector: some View {
        // The board's column, as Git has it: one panel that takes the next pick in place, with no `.id`.
        if inspector, let pick = inboxPick {
            InspectorColumn(width: $inspectorWidth, available: detailWidth) {
                InboxInspector(item: pick, now: Date())
            }
            .transition(.move(edge: .trailing))
        }
    }

    /// The item in the side panel: the pick, while the Inbox shows. In What changed, the picked entry's item.
    var inboxPick: InboxItem? {
        guard mode == .inbox else { return nil }
        return inboxStore.pick
    }
}
