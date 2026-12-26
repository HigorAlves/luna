import SwiftUI
import LunaDesign

/// Git's sidebar, as the study draws it: Find a pull request, Needs you and
/// What changed, the eight groups in the list's order (the Harness's first),
/// All repos, the repositories in their colours, and the accounts that read
/// GitHub with the words of their last read.
struct GitSidebar: View {
    @Environment(GitStore.self) private var git
    @Environment(IslandState.self) private var state
    @Environment(GitDesk.self) private var desk
    @Environment(BoardStore.self) private var board

    var body: some View {
        let pulls = git.pulls
        // Counts of a Harness that is down would mislead.
        let live = !git.gated
        let counts = git.groupCounts
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                row(view: .needsYou, symbol: "tray", label: "Needs you", count: live ? git.needsYou : 0, alarm: true)
                row(view: .changed, symbol: "waveform.path.ecg", label: "What changed", count: live ? git.unseen : 0, dot: true)
                Color.clear.frame(height: 8)
                ForEach(GitGroupKind.allCases, id: \.self) { k in
                    row(view: k.view, symbol: k.symbol, label: k.sidebarLabel, count: live ? counts[k] ?? 0 : 0,
                        alarm: k == .harness || k == .reviewRequested, red: k == .ciFailed, quiet: !k.needsMe)
                }
                // The Luna machine's all-list: every open PR in your repos, newest first.
                if state.githubAllSnapshot != nil {
                    row(view: .allRepos, symbol: "square.grid.2x2", label: "All repos", count: live ? git.allCount : 0, quiet: true)
                }
                let repos = GitInbox.repositories(pulls)
                if !repos.isEmpty {
                    header("Repositories")
                    // Read once for every row: the colours are the board's projects'.
                    let projects = board.board.projects
                    ForEach(repos) { r in repoRow(r, hex: GitInbox.colorHex(r.name, projects: projects), live: live) }
                }
                // The machine's accounts, where several read GitHub.
                if desk.readers.count > 1 { accounts(live: live) }
            }
            .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 12)
        }
        .scrollIndicators(.never)
        .safeAreaInset(edge: .top, spacing: 0) {
            SidebarSearchField(text: Binding(get: { git.query }, set: { git.query = $0 }), prompt: "Find a pull request", keycap: "/", focusAsk: searchAsks)
                .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 2)
        }
    }

    /// Bumped by `/` in the list: the search takes the cursor.
    var searchAsks = 0

    private func row(view: GitView, symbol: String, label: String, count: Int,
                     alarm: Bool = false, red: Bool = false, quiet: Bool = false, dot: Bool = false) -> some View {
        let on = git.view == view
        let amber = alarm && count > 0 && !on
        return ThemedSidebarRow(selected: on, horizontal: 10, vertical: 6, action: { pick(view) }) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 13)).frame(width: 16)
                    .foregroundStyle(on ? SettingsTheme.onAccent : red ? InspectorInk.removed : quiet ? GitInk.strong : Color.primary)
                Text(label).font(.system(size: 13, weight: on ? .semibold : .regular))
                    .foregroundStyle(on ? SettingsTheme.onAccent : quiet ? GitInk.strong : Color.primary)
                Spacer(minLength: 4)
                if count > 0 {
                    HStack(spacing: 5) {
                        if dot {
                            Circle().fill(on ? SidebarRowStyle.subtitle(selected: true) : SettingsTheme.accent).frame(width: 6, height: 6)
                        }
                        Text("\(count)").font(.system(size: 11, weight: amber || (alarm && view == .needsYou) ? .semibold : .regular)).monospacedDigit()
                            .foregroundStyle(amber ? InspectorInk.approval : SidebarRowStyle.subtitle(selected: on))
                    }
                }
            }
        }
    }

    private func repoRow(_ r: GitRepository, hex: String, live: Bool) -> some View {
        let on = git.view == .repository(r.name)
        return ThemedSidebarRow(selected: on, horizontal: 10, vertical: 6, action: { pick(.repository(r.name)) }) {
            HStack(spacing: 8) {
                GitRepoDot(hex: hex).frame(width: 16)
                Text(r.shortName).font(.system(size: 13, weight: on ? .semibold : .regular)).lineLimit(1)
                    .foregroundStyle(on ? SettingsTheme.onAccent : r.hasCheckout ? Color.primary : GitInk.strong)
                Spacer(minLength: 4)
                if r.hasCheckout {
                    if live { Text("\(r.count)").font(.system(size: 11)).monospacedDigit().foregroundStyle(SidebarRowStyle.subtitle(selected: on)) }
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: "house").font(.system(size: 9.5))
                        Text("no checkout")
                    }
                    .font(.system(size: 11)).foregroundStyle(SidebarRowStyle.subtitle(selected: on))
                    .help(GitStory.noCheckout(r.name))
                }
            }
        }
    }

    private func accounts(live: Bool) -> some View {
        // The words under an account count up ("Read 3 m ago"): only this part redraws each 30 s.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let lines = GitHealth.accounts(desk.readers, gated: git.gated, now: context.date)
            VStack(alignment: .leading, spacing: 1) {
                header("Accounts")
                ForEach(lines) { line in accountRow(line, live: live) }
            }
        }
    }

    private func accountRow(_ line: JiraSiteLine, live: Bool) -> some View {
        let view = GitView.account(line.site)
        let on = git.view == view
        let help = desk.readers.first { $0.id == line.site }.map { $0.error ?? GitAccountWords.facts($0) }
        return ThemedSidebarRow(selected: on, horizontal: 10, vertical: 6, action: { pick(view) }) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 8) {
                    JiraHealthDot(tone: line.tone)
                    Text(line.tag).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    if live, line.count > 0 {
                        Text("\(line.count)").font(.system(size: 11)).monospacedDigit()
                            .foregroundStyle(SidebarRowStyle.subtitle(selected: on))
                    }
                }
                Text(line.words).font(.system(size: 11)).lineLimit(1).foregroundStyle(Self.ink(line.tone, on: on))
                    .padding(.leading, 15)
            }
        }
        .help(help ?? line.tag)
    }

    /// A problem tints the words under an account; the rest stay quiet.
    private static func ink(_ tone: JiraHealthTone, on: Bool) -> Color {
        switch tone {
        case .warn: InspectorInk.approval
        case .bad: InspectorInk.removed
        default: SidebarRowStyle.subtitle(selected: on)
        }
    }

    private func pick(_ view: GitView) {
        // The store moves a pick the new view hides to its first row.
        git.view = view
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }
}
