import SwiftUI
import LunaDesign
import AppKit

/// The picked issue beside the list, 400 pt as the study draws it: its type,
/// key and site with Open in Jira and More; the title; the facts (status,
/// priority, due, assignee); the sync card (Jira's status beside the ticket's,
/// the next move); the tabs Activity, Comments and Description; and the foot
/// with the ticket or Import, and Comment in Jira.
struct JiraInspector: View {
    let row: JiraIssueItem
    let now: Date
    var onOpenTicket: (UUID) -> Void = { _ in }
    var onDiscuss: ((JiraIssue, UUID?) -> Void)? = nil
    @Environment(JiraWindow.self) private var window
    @Environment(JiraStore.self) private var jira
    @Environment(BoardStore.self) private var boardStore
    @Environment(IslandState.self) private var island
    @State private var linking = false
    @State private var linkQuery = ""
    @State private var more = false
    @State private var failure: String?
    @State private var tab: Tab = .activity

    static let width: CGFloat = 400

    private enum Tab: Hashable { case activity, comments, description }

    /// What the parts of one pass share, worked out once.
    private struct Facts {
        let issue: JiraIssue
        let task: BoardTask?
        let tag: JiraTicketTag?
        let settings: JiraProjectSettings
        let blocked: JiraLink.Block?
        let run: JiraRun?
        let next: JiraNextMove?
    }

    var body: some View {
        let facts = facts()
        VStack(alignment: .leading, spacing: 0) {
            header(facts.issue, task: facts.task)
            syncCard(facts)
                .padding(.horizontal, 16)
            tabs(facts.issue)
            ScrollView {
                tabBody(facts)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 14)
            }
            .scrollIndicators(.never)
            foot(facts)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: row.id) {
            // One inspector takes each pick in place, as the board's does: what was open for the last one closes.
            tab = .activity
            linking = false
            linkQuery = ""
            more = false
            await window.loadDetail(row.id)
        }
        .alert("Jira", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") { failure = nil }
        } message: { Text(failure ?? "") }
    }

    private func facts() -> Facts {
        let issue = window.issue(for: row)
        let task = row.ticket.flatMap { boardStore.task($0.id) }
        let projectId = task?.projectId ?? jira.project(forJiraKey: issue.projectKey)
        let settings = projectId.map { jira.settings(for: $0) } ?? JiraProjectSettings()
        let blocked = task?.jira?.blocked ?? issue.ticketFacts?.blocked
        let run = JiraStory.run(of: task)
        let next = row.ticket.flatMap {
            JiraStory.nextMove(stage: $0.stage, run: run, refused: blocked != nil, issueStatus: issue.status, settings: settings)
        }
        return Facts(issue: issue, task: task, tag: row.ticket, settings: settings, blocked: blocked, run: run, next: next)
    }

    // MARK: Header

    private func header(_ issue: JiraIssue, task: BoardTask?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                JiraTypeTile(type: issue.issueType, size: 14)
                Text((issue.issueType ?? "Issue") + " ·")
                Text(issue.key).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.primary).textSelection(.enabled)
                if let site = window.siteTag(of: issue) { JiraSiteTag(name: site) }
                Spacer(minLength: 4)
                if let onDiscuss { InspectorIconButton(symbol: TicketTalk.symbol, help: "Discuss in a session") { onDiscuss(issue, row.ticket?.id) } }
                InspectorIconButton(symbol: "arrow.up.right", help: "Open in Jira (o)") { open(issue.url) }
                Button { more = true } label: {
                    Image(systemName: "ellipsis").font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .frame(width: 22, height: 22).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("More")
                .accessibilityLabel("More")
                .popover(isPresented: $more, arrowEdge: .bottom) { moreList(issue, task: task) }
            }
            .font(.system(size: 11.5)).foregroundStyle(.secondary)
            .frame(height: 22)
            Text(issue.summary).font(.system(size: 15, weight: .semibold)).lineSpacing(1)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                .padding(.top, 6).padding(.bottom, 9)
            factChips(issue)
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
    }

    private func moreList(_ issue: JiraIssue, task: BoardTask?) -> some View {
        var rows = [PopoverListRow(id: "copy", title: "Copy key")]
        if JiraUnlink.of(task) == .unlink { rows.append(PopoverListRow(id: "unlink", title: "Unlink")) }
        return PopoverList(title: nil, rows: rows, chosen: nil, width: 200, foot: false,
                           onPick: { id in
                               more = false
                               switch id {
                               case "copy":
                                   NSPasteboard.general.clearContents()
                                   NSPasteboard.general.setString(issue.key, forType: .string)
                               case "unlink":
                                   guard let task else { return }
                                   runMachine { try await $0.unlink(ticket: task.id) }
                               default: break
                               }
                           }) { EmptyView() }
    }

    // MARK: Facts

    private func factChips(_ issue: JiraIssue) -> some View {
        let sendOff = window.offline ?? issue.off["transition"]
        let due = issue.dueAt.map { JiraInbox.due($0, now: now, timeZone: window.timeZone(of: issue)) }
        let me = window.account(of: issue)
        let assignee = issue.assignee.map { $0 == me?.displayName ? "You" : $0 }
        return HStack(spacing: 6) {
            Button { window.moving = issue } label: {
                chip(trailingPadding: 5) {
                    JiraLozengeView(status: issue.status, category: issue.statusCategory).padding(.horizontal, -2)
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .disabled(sendOff != nil)
            .help(sendOff.map(JiraMachineWords.off) ?? "Move it in Jira (m)")
            .accessibilityLabel("Move in Jira, from \(issue.status ?? "no status")")
            if let priority = issue.priority?.trimmingCharacters(in: .whitespaces), !priority.isEmpty {
                chip { Text(priority) }
            }
            if let due {
                chip(red: due.tone != .plain) {
                    Image(systemName: "flag").font(.system(size: 10))
                    Text("Due " + due.text)
                }
            }
            if let assignee {
                chip {
                    JiraPersonMark(name: assignee, accountId: issue.assigneeId, site: issue.site,
                                   mine: assignee == "You", size: 14)
                    Text(assignee).lineLimit(1)
                }
            }
        }
    }

    private func chip<Content: View>(red: Bool = false, trailingPadding: CGFloat = 8, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 5) { content() }
            .font(.system(size: 11.5, weight: red ? .semibold : .regular))
            .foregroundStyle(red ? InspectorInk.removed : Color.secondary)
            .padding(.leading, 8).padding(.trailing, trailingPadding)
            .frame(height: 22)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
            .fixedSize()
    }

    // MARK: The sync card

    private func syncCard(_ f: Facts) -> some View {
        let issue = f.issue
        let kind: JiraSyncCard.Kind = f.tag == nil ? .offBoard : (f.blocked.map(JiraSyncCard.Kind.refused) ?? .linked)
        // The machine's raw reasons: the card words them itself.
        let offline = window.offline
        return JiraSyncCard(
            kind: kind, issue: issue, tag: f.tag, run: f.run, runWords: f.task.map(JiraStory.runWords(of:)), next: f.next,
            syncedAt: issue.ticketFacts?.syncedAt.map(Self.clock),
            comments: f.tag == nil ? nil : JiraStory.commentsLine(f.settings),
            branch: f.tag == nil ? nil : JiraStory.branchLine(ticket: f.task, issue: issue, settings: f.settings),
            importing: window.importReading == issue.id,
            importFailure: window.importFailure.flatMap { $0.id == issue.id ? $0.words : nil },
            importOff: offline ?? issue.off["import"],
            linkOff: offline,
            onMove: { window.moving = issue },
            onEditMapping: { island.openSettings(at: .projects) },
            onImport: { Task { await window.startImport(issue) } },
            onLink: { linking = true })
            .popover(isPresented: $linking, arrowEdge: .top) { linkList(issue) }
    }

    nonisolated private static func clock(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    // MARK: Tabs

    private func tabs(_ issue: JiraIssue) -> some View {
        let count = issue.commentFacts?.count ?? issue.comments.count
        return ThemedSegments(
            segments: [ThemedSegment(id: Tab.activity, label: "Activity"),
                       ThemedSegment(id: Tab.comments, label: count > 0 ? "Comments \(count)" : "Comments"),
                       ThemedSegment(id: Tab.description, label: "Description")],
            selection: $tab, labelPadding: 0, labelSize: 11.5)
            .padding(.horizontal, 16).padding(.top, 14)
    }

    @ViewBuilder private func tabBody(_ f: Facts) -> some View {
        let issue = f.issue
        if let failed = window.detailFailure, failed.id == row.id {
            Text("Couldn't read the issue: \(failed.words)").font(.system(size: 11.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else if window.detail?.id != row.id {
            reading(issue)
        } else {
            switch tab {
            case .activity:
                JiraActivityList(entries: JiraFeed.issueActivity(issue, next: f.next, accountId: window.account(of: issue)?.accountId, now: now),
                                 site: issue.site)
            case .comments:
                JiraCommentsList(comments: issue.comments, site: issue.site, accountId: window.account(of: issue)?.accountId,
                                 commentOff: window.offline ?? issue.off["comment"], onComment: { window.commenting = issue })
            case .description:
                JiraDescriptionCard(description: issue.description)
            }
        }
    }

    /// Still, as every skeleton here is: the ring and the lines never move.
    private func reading(_ issue: JiraIssue) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                ZStack {
                    Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1.8)
                    Circle().trim(from: 0, to: 0.7).stroke(SettingsTheme.accent, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
                Text("Reading \(issue.key) from \(issue.site ?? "Jira")…").font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
            ForEach([0.9, 0.7, 0.8], id: \.self) { share in
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.07)).frame(height: 10)
                    .containerRelativeFrame(.horizontal) { width, _ in width * share }
            }
            .accessibilityHidden(true)
        }
    }

    // MARK: Foot

    private func foot(_ f: Facts) -> some View {
        let issue = f.issue
        let importOff = (window.offline ?? issue.off["import"]).map(JiraMachineWords.off)
        let commentOff = (window.offline ?? issue.off["comment"]).map(JiraMachineWords.off)
        return VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                if let tag = f.tag {
                    Button { onOpenTicket(tag.id) } label: {
                        HStack(spacing: 6) { Text("Open \(tag.label)").lineLimit(1); ListKeycap("t") }
                    }
                    .buttonStyle(InspectorButtonStyle(tone: f.blocked == nil ? .primary : .grey, height: 30, fullWidth: true))
                    .help("The board's ticket for this issue")
                } else {
                    Button { Task { await window.startImport(issue) } } label: {
                        HStack(spacing: 6) { Text(JiraImportWords.button).lineLimit(1); ListKeycap("↩") }
                    }
                    .buttonStyle(InspectorButtonStyle(tone: .primary, height: 30, fullWidth: true))
                    .disabled(window.importReading == issue.id || importOff != nil)
                    .help(importOff ?? JiraImportWords.help)
                }
                Button { window.commenting = issue } label: {
                    HStack(spacing: 6) { Text("Comment in Jira…").lineLimit(1); ListKeycap("c") }
                }
                .buttonStyle(InspectorButtonStyle(tone: .grey, height: 30, fullWidth: true))
                .disabled(!jira.isSetUp || commentOff != nil)
                .help(commentOff ?? "Write on the issue in Jira; sent only when you press Comment")
            }
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 12)
        }
    }

    // MARK: Link

    /// The open tickets with no issue yet, to link this one to.
    private func linkList(_ issue: JiraIssue) -> some View {
        let board = boardStore.board
        let q = linkQuery.trimmingCharacters(in: .whitespaces)
        let open = board.tasks.filter { !$0.isDone && $0.jira == nil }
            .filter { q.isEmpty || $0.title.localizedCaseInsensitiveContains(q) || (board.displayId(of: $0) ?? "").localizedCaseInsensitiveContains(q) }
            .prefix(40)
        return PopoverList(title: "Link \(issue.key) to a ticket",
                           rows: open.map { t in PopoverListRow(id: t.id.uuidString, title: t.title,
                                                                detail: [board.displayId(of: t), BoardLogic.stage(of: t).name]
                                                                    .compactMap { $0 }.joined(separator: " · ")) },
                           chosen: nil, search: $linkQuery, searchPrompt: "Find a ticket", empty: "No open ticket without an issue.",
                           width: 320,
                           onPick: { id in
                               linking = false
                               guard let uuid = UUID(uuidString: id) else { return }
                               if let ref = issue.ref { runMachine { try await $0.link(ref, ticket: uuid) } }
                           }) { EmptyView() }
    }

    /// A link or unlink on the machine; the board hears of it from there.
    private func runMachine(_ action: @escaping (any JiraMachine) async throws -> Void) {
        guard let machine = jira.machine, !HookServer.isTestHost else { return }
        Task { do { try await action(machine) } catch { failure = JiraMachineWords.words(error) } }
    }

    private func open(_ url: String) {
        guard let u = URL(string: url), !HookServer.isTestHost else { return }
        NSWorkspace.shared.open(u)
    }
}
