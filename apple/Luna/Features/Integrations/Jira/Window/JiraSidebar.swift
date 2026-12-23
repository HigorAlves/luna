import SwiftUI
import LunaDesign
import BuddyEngine

/// Jira's sidebar, as the study draws it: "Key or text" (a key jumps to its
/// issue), the six views with their counts, then each site with its health
/// and its projects.
struct JiraSidebar: View {
    @Environment(IslandState.self) private var island
    /// Bumped by `/` in the list: the search takes the cursor.
    var searchAsks = 0
    @Environment(JiraWindow.self) private var window
    @Environment(JiraStore.self) private var jira
    @Environment(BoardStore.self) private var boardStore

    var body: some View {
        @Bindable var window = window
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // With no machine the list beside says "Connect a Harness"; this column only says what a machine without a site lacks.
                if !jira.hasMachine() {
                    EmptyView()
                } else if !jira.isSetUp {
                    Text("Add a site in Settings → Integrations → Jira: your issues show here.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 10).padding(.top, 10)
                } else {
                    views
                    sites
                }
            }
            .padding(.horizontal, 10).padding(.bottom, 12)
        }
        .scrollIndicators(.never)
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                SidebarSearchField(text: $window.query, prompt: jira.machineReads?.mixes == true ? "Key or text, every site" : "Key or text: PLAT-123", keycap: "/", focusAsk: searchAsks)
                    .onSubmit { window.submit() }
                if window.looking {
                    Text("Reading \(JiraInbox.key(in: window.query) ?? "the issue")…")
                        .font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 8)
                } else if let why = window.lookFailure {
                    Text(why).font(.system(size: 11)).foregroundStyle(InspectorInk.removed)
                        .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8)
                }
            }
            .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 2)
        }
    }

    // MARK: Views

    private var views: some View {
        let board = boardStore.board
        let counts = window.counts(board: board, now: Date())
        let takesIn = board.projects.contains { p in
            let s = jira.settings(for: p.id)
            return !p.archived && s.isLinked && s.takesIn
        }
        // Counts of a Harness that is down or has read nothing would mislead.
        let live = !window.gated && jira.machineReads?.readAt != nil
        let shown = JiraView.shown.filter { $0 != .intake || (takesIn && window.intakeRead) }
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(shown, id: \.self) { v in
                row(v, count: live ? counts[v] ?? 0 : 0)
                if v == .changed { Color.clear.frame(height: 8) }
            }
        }
        .padding(.top, 6)
    }

    private func row(_ v: JiraView, count: Int) -> some View {
        let on = window.view == v
        return ThemedSidebarRow(selected: on, horizontal: 10, vertical: 6, action: { window.view = v }) {
            HStack(spacing: 8) {
                Image(systemName: v.symbol).font(.system(size: 13)).frame(width: 16)
                    .foregroundStyle(on ? SettingsTheme.onAccent : Color.primary)
                Text(v.label).font(.system(size: 13, weight: on ? .semibold : .regular))
                Spacer(minLength: 4)
                if count > 0 { countView(v, count, on: on) }
            }
        }
    }

    @ViewBuilder private func countView(_ v: JiraView, _ count: Int, on: Bool) -> some View {
        let quiet = SidebarRowStyle.subtitle(selected: on)
        HStack(spacing: 5) {
            if v == .changed {
                Circle().fill(on ? SidebarRowStyle.subtitle(selected: true) : SettingsTheme.accent).frame(width: 6, height: 6)
            }
            Text("\(count)").font(.system(size: 11, weight: v == .needs ? .semibold : .regular)).monospacedDigit()
                .foregroundStyle(v == .needs && !on ? InspectorInk.approval : quiet)
        }
    }

    // MARK: Sites

    private var sites: some View {
        // The words under a site count up ("Read 3 m ago"): only this part redraws each 30 s.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let reads = jira.machineReads
            let open = jira.assigned.filter { $0.statusCategory != .done }
            let only = reads?.sites.count == 1 ? reads?.sites.first?.site : nil
            let counts = Dictionary(grouping: open) { $0.site ?? only ?? "" }.mapValues(\.count)
            let lines = JiraHealth.sites(reads, gated: window.gated, counts: counts, now: context.date, started: window.readStarted)
            let projects = window.projects(board: boardStore.board)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 0) {
                    Text("Sites").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                    Button { island.openSettings(at: .machineJira) } label: {
                        Text("Settings").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Settings → Integrations → Jira")
                }
                .padding(.horizontal, 10).padding(.bottom, 4)
                ForEach(lines) { line in
                    siteRow(line)
                    ForEach(projects.filter { $0.site == line.site || ($0.site == nil && lines.count == 1) }) { p in
                        projectRow(p, count: open.filter { $0.projectKey == p.key && (p.site == nil || $0.site == p.site) }.count)
                    }
                }
            }
            .padding(.top, 14)
        }
    }

    private func siteRow(_ line: JiraSiteLine) -> some View {
        let on = window.site == line.site
        return ThemedSidebarRow(selected: on, horizontal: 10, vertical: 6, action: { window.site = on ? nil : line.site }) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 8) {
                    JiraHealthDot(tone: line.tone)
                    Text(line.tag).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    if line.count > 0 {
                        Text("\(line.count)").font(.system(size: 11)).monospacedDigit()
                            .foregroundStyle(SidebarRowStyle.subtitle(selected: on))
                    }
                }
                Text(line.words).font(.system(size: 11)).lineLimit(1).foregroundStyle(Self.ink(line.tone, on: on))
                    .padding(.leading, 15)
            }
        }
        .help(line.site)
    }

    private func projectRow(_ p: JiraWindowProject, count: Int) -> some View {
        let view = JiraView.project(p.key, site: p.site)
        let on = window.view == view
        return ThemedSidebarRow(selected: on, horizontal: 10, vertical: 3, action: { window.view = view }) {
            HStack(spacing: 6) {
                Text(p.key).font(.system(size: 10.5, weight: .bold, design: .monospaced)).lineLimit(1)
                    .foregroundStyle(on ? SettingsTheme.onAccent : GitInk.strong)
                Text("→").foregroundStyle(SidebarRowStyle.subtitle(selected: on))
                Circle().fill(p.hue.map { Color(hex: BoardPalette.hex($0)) } ?? Color.secondary).frame(width: 6, height: 6)
                Text(p.project).lineLimit(1)
                Spacer(minLength: 4)
                if count > 0 { Text("\(count)").font(.system(size: 11)).monospacedDigit().foregroundStyle(SidebarRowStyle.subtitle(selected: on)) }
            }
            .font(.system(size: 11.5))
        }
        .padding(.leading, 13)
        .help(JiraHealth.projectTitle(key: p.key, boardProject: p.project))
    }

    /// A problem tints the words under a site; the rest stay quiet.
    private static func ink(_ tone: JiraHealthTone, on: Bool) -> Color {
        switch tone {
        case .warn: InspectorInk.approval
        case .bad: InspectorInk.removed
        default: SidebarRowStyle.subtitle(selected: on)
        }
    }
}
