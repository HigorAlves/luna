import SwiftUI
import LunaDesign
import AppKit
import BuddyEngine

/// The window's Git mode: its sidebar, list, inspector and confirmations, as `AgentsView` places them.
extension AgentsView {
    enum GitSheet: Identifiable {
        case clone(GitPull, GitAction)
        var id: String {
            switch self {
            case .clone(let p, let a): "clone:\(a.rawValue):" + p.id
            }
        }
    }

    @ViewBuilder var gitSidebar: some View {
        GitSidebar(searchAsks: gitSearchAsks)
    }

    @ViewBuilder var gitDetail: some View {
        Group {
            #if !APPSTORE
            if git.review != nil {
                GitReviewPage(onRun: runGit, inspector: $inspector)
            } else {
                GitListView(onRun: runGit, onSearch: { gitSearchAsks += 1 }, inspector: $inspector)
            }
            #else
            GitListView(onRun: runGit, onSearch: { gitSearchAsks += 1 }, inspector: $inspector)
            #endif
        }
        .transition(.opacity)
    }

    @ViewBuilder var gitInspector: some View {
        // The board's column, as Jira has it: one panel that takes the next pick in place, with no `.id`.
        if inspector, let pick = gitPick {
            InspectorColumn(width: $inspectorWidth, available: detailWidth) {
                GitInspector(pull: pick, now: Date(), onRun: { runGit($0, pick) }, onOpenTicket: { nav.show(task: $0) })
            }
            .transition(.move(edge: .trailing))
        }
    }

    /// The pull request in the side panel: the pick, while the list shows it.
    var gitPick: GitPull? {
        guard mode == .git, !git.gated else { return nil }
        return git.pick
    }

    @ViewBuilder func gitSheetContent(_ sheet: GitSheet) -> some View {
        switch sheet {
        case .clone(let p, let a):
            GitCloneSheet(pull: p, action: a, onCloned: { cloned in gitSheet = nil; startGit(a, cloned) }, onCancel: { gitSheet = nil })
        }
    }

    /// An action on a pull request, from its row's menu, a key or the
    /// inspector: Merge and Close ask first; an agent's job starts a task on the machine
    /// (after a clone when the machine has no checkout of the repository).
    func runGit(_ action: GitAction, _ pull: GitPull) {
        guard GitInbox.blocker(pull, action, directBuild: GitStore.directBuild) == nil else { return }
        switch action {
        case .openOnGitHub:
            if !HookServer.isTestHost { NSWorkspace.shared.open(pull.pr.url) }
        case .merge, .close: break // the list's and the panel's questions ask first
        case .fixCI, .answerThreads, .review:
            if GitInbox.needsClone(pull, action) { gitSheet = .clone(pull, action) } else { startGit(action, pull) }
        }
    }

    /// An agent's task on a pull request, on the machine; the row wears its tag.
    func startGit(_ action: GitAction, _ pull: GitPull) {
        Task {
            do { try await gitActions.start(action, pull) }
            catch { errorTitle = "Could not start"; self.error = error.localizedDescription }
        }
    }
}
