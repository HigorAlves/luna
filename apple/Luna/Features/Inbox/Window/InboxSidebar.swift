import SwiftUI
import LunaDesign

/// The Inbox's sidebar, as the study draws it: Find in the Inbox, the four views of what you do
/// (Needs you, What changed, Snoozed, Done), the seven groups in the list's order, then the projects.
struct InboxSidebar: View {
    @Environment(InboxStore.self) private var store

    /// Bumped by `/` in the list: the search takes the cursor.
    var searchAsks = 0

    var body: some View {
        // Counts of a Harness that is down or not read yet would mislead. Needs you and Questions are this Mac's, so they stay.
        let live = store.harness == .live
        let counts = store.groupCounts
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                row(view: .needsYou, symbol: "tray", label: "Needs you", count: store.needsYou, alarm: true)
                row(view: .changed, symbol: "waveform.path.ecg", label: "What changed", count: live ? store.unseen : 0, dot: true)
                row(view: .snoozed, symbol: "moon", label: "Snoozed", count: live ? store.snoozed.count : 0)
                row(view: .done, symbol: "checkmark", label: "Done", count: live ? store.done.count : 0)
                Color.clear.frame(height: 8)
                ForEach(InboxGroup.allCases, id: \.self) { g in
                    let count = g == .questions || live ? counts[g] ?? 0 : 0
                    row(view: .group(g), symbol: g.symbol, label: g.label, count: count, alarm: g == .questions, quiet: g.faint)
                }
                let projects = store.projects
                if !projects.isEmpty {
                    header("Projects")
                    ForEach(projects, id: \.project.name) { p in projectRow(p.project, count: live ? p.count : 0) }
                }
            }
            .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 12)
        }
        .scrollIndicators(.never)
        .safeAreaInset(edge: .top, spacing: 0) {
            SidebarSearchField(text: Binding(get: { store.query }, set: { store.query = $0 }), prompt: "Find in the Inbox", keycap: "/", focusAsk: searchAsks)
                .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 2)
        }
    }

    private func row(view: InboxView, symbol: String, label: String, count: Int,
                     alarm: Bool = false, quiet: Bool = false, dot: Bool = false) -> some View {
        let on = store.view == view
        let amber = alarm && count > 0 && !on
        return ThemedSidebarRow(selected: on, horizontal: 10, vertical: 6, action: { store.view = view }) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 13)).frame(width: 16)
                    .foregroundStyle(on ? SettingsTheme.onAccent : quiet ? GitInk.strong : Color.primary)
                Text(label).font(.system(size: 13, weight: on ? .semibold : .regular))
                    .foregroundStyle(on ? SettingsTheme.onAccent : quiet ? GitInk.strong : Color.primary)
                Spacer(minLength: 4)
                if count > 0 {
                    HStack(spacing: 5) {
                        if dot {
                            Circle().fill(on ? SidebarRowStyle.subtitle(selected: true) : SettingsTheme.accent).frame(width: 6, height: 6)
                        }
                        Text("\(count)").font(.system(size: 11, weight: alarm ? .semibold : .regular)).monospacedDigit()
                            .foregroundStyle(amber ? InspectorInk.approval : SidebarRowStyle.subtitle(selected: on))
                    }
                }
            }
        }
    }

    private func projectRow(_ project: InboxProject, count: Int) -> some View {
        let view = InboxView.project(project.name)
        let on = store.view == view
        return ThemedSidebarRow(selected: on, horizontal: 10, vertical: 6, action: { store.view = view }) {
            HStack(spacing: 8) {
                Circle().fill(Color(hex: project.hex)).frame(width: 6, height: 6).frame(width: 16)
                Text(project.name).font(.system(size: 13, weight: on ? .semibold : .regular)).lineLimit(1)
                    .foregroundStyle(on ? SettingsTheme.onAccent : Color.primary)
                Spacer(minLength: 4)
                if count > 0 {
                    Text("\(count)").font(.system(size: 11)).monospacedDigit()
                        .foregroundStyle(SidebarRowStyle.subtitle(selected: on))
                }
            }
        }
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }
}
