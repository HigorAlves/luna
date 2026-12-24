import Foundation
import LunaDesign
import LunaMachine
import SwiftUI

#if !APPSTORE
import BuddyEngine
#endif

// MARK: - InboxTabBody
// The side panel's tab, drawn under the tab bar. The tab kinds come from `InboxStory.tabs`.
// A fact that Luna does not hold is left out, never made up.

struct InboxTabBody: View {
    let item: InboxItem
    let tab: InboxTab
    let now: Date
    /// A ticket's, made by the panel per pick.
    var workspace: TicketWorkspace? = nil
    var pull: GitPull? = nil
    var onOpenSession: () -> Void = {}
    @Environment(AgentSessionStore.self) private var sessions
    @Environment(IslandState.self) private var island

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch tab {
            case .context: context
            case .session: session
            case .plan: plan
            case .said: said
            case .details: details
            case .activity: activity
            case .threads: threads
            case .change: change
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Context

    private var sessionId: String? { item.entry?.sessionId }

    /// A session that Luna runs: its last assistant message. A terminal session: its last step.
    private var lastWords: String? {
        guard let sid = sessionId else { return nil }
        if let run = sessions.sessions.first(where: { $0.agentSessionId == sid }),
           let text = run.messages.last(where: { $0.role == .assistant })?.text.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            return text
        }
        return island.tasks.first { $0.id == "claude_\(sid)" }?.steps.last.flatMap { $0.isEmpty ? nil : $0 }
    }

    @ViewBuilder private var context: some View {
        let words = lastWords ?? item.entry?.approval?.reason?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        if let words {
            label("What it was doing", first: true)
            quote(words)
        } else {
            quiet("Luna holds no words from this session yet.")
        }
    }

    // MARK: Session

    private var agentTask: AgentTask? { sessionId.flatMap { sid in island.tasks.first { $0.id == "claude_\(sid)" } } }

    @ViewBuilder private var session: some View {
        let e = item.entry
        let agent = e?.asker?.agent?.displayName ?? e?.asker?.who
        let project = e?.asker?.project ?? item.project?.name
        VStack(alignment: .leading, spacing: 3) {
            if let agent { keyValue("Agent") { Text(agent) } }
            if let project { keyValue("Where") { Text(project) } }
            if let began = agentTask?.turnStartedAt { keyValue("Running") { InboxElapsed(since: began) } }
            keyValue("Ticket") { Text(ticketWords) }
        }
        if sessionId != nil {
            Button(action: onOpenSession) {
                HStack(spacing: 6) {
                    Text("Open the session")
                    InspectorKeycap(keys: "f")
                }
            }
            .buttonStyle(InspectorButtonStyle(tone: .grey, height: 24))
            .padding(.top, 12)
            .help("Open the session where it runs (f)")
        }
    }

    private var ticketWords: String {
        if let id = workspace?.ticket?.identifier?.nilIfEmpty { return id }
        if let display = item.entry?.ticket?.display, !display.isEmpty { return display }
        if let label = item.machine?.ref?.label, !label.isEmpty { return label }
        return item.taskId == nil ? "none: a terminal session" : "none"
    }

    // MARK: Plan

    @ViewBuilder private var plan: some View {
        if let ticket = workspace?.ticket, let page = PlanPage(ticket, workspace?.detail) {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(page.steps.enumerated()), id: \.offset) { i, step in
                    HStack(alignment: .top, spacing: 6) {
                        Text("\(i + 1)").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary).monospacedDigit()
                            .frame(width: 18, height: 18)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.18)))
                        Text(step.text).font(.system(size: 12)).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.top, 4).padding(.bottom, page.steps.isEmpty ? 0 : 12)
            VStack(alignment: .leading, spacing: 3) {
                if let brief = page.brief { keyValue("What ships") { Text(brief) } }
                if let risk = page.risk { keyValue("Risk") { Text(risk) } }
                if let minutes = ticket.plan.estimateMinutes { keyValue("Size") { Text("About \(BoardLogic.duration(minutes: minutes))") } }
                if ticket.criteriaTotal > 0 {
                    keyValue("Criteria") {
                        Text(ticket.criteriaTotal == 1 ? "\(ticket.criteriaDone) of 1 has a test" : "\(ticket.criteriaDone) of \(ticket.criteriaTotal) have a test")
                    }
                }
            }
        } else if workspace == nil || (workspace?.detail == nil && workspace?.problem == nil) {
            InboxSkeleton()
        } else {
            quiet("There is no plan to show.")
        }
    }

    // MARK: What it said

    @ViewBuilder private var said: some View {
        let m = item.machine
        let lines = ([m?.pr?.checks?.failed.first].compactMap { $0 } + Self.firstLines(m?.lastRun?.summary, 4)).joined(separator: "\n")
        if lines.isEmpty {
            quiet("The Harness did not say what failed.")
        } else {
            mono(lines, ink: InspectorInk.removed)
        }
        if let note = m?.gate?.autoSuggestion?.nilIfEmpty ?? m?.why.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty {
            label("The Harness's last note")
            quote(note)
        }
    }

    private static func firstLines(_ summary: String?, _ n: Int) -> [String] {
        let all = (summary ?? "").split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return Array(all.prefix(n))
    }

    // MARK: Details

    private var stage: String? {
        let m = item.machine
        if item.kind == .failed, let run = m?.lastRun {
            var out = run.stage.prefix(1).uppercased() + run.stage.dropFirst()
            if let tries = m?.tries, tries >= 2 {
                out += " · try \(tries)"
                if let of = m?.gate?.autoOf { out += " of \(of)" }
            }
            return out
        }
        return item.entry?.ticket?.stage.nilIfEmpty
    }

    @ViewBuilder private var details: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let project = item.project?.name { keyValue("Project") { Text(project) } }
            if let priority = item.priority, priority != .unknown { keyValue("Priority") { Text(priority.rawValue) } }
            if item.since != .distantPast {
                keyValue("Waiting") { InboxElapsed(since: item.since, suffix: item.overdue ? " · late" : "") }
            }
            if let stage { keyValue("Stage") { Text(stage) } }
        }
    }

    // MARK: Activity

    @ViewBuilder private var activity: some View {
        #if !APPSTORE
        if item.kind == .pr {
            if let pull { InboxPullTab(pull: pull, tab: .activity, now: now) } else { quiet("Git does not hold this pull request yet.") }
        } else {
            journey
        }
        #else
        journey
        #endif
    }

    @ViewBuilder private var journey: some View {
        if let workspace {
            if let timeline = workspace.journey, workspace.timelineProblem == nil {
                let entries = TicketGlance.entries(timeline)
                if entries.isEmpty {
                    quiet("No activity yet.")
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(entries) { entry in
                            HStack(alignment: .top, spacing: 9) {
                                TaskAvatar(actor: entry.actor, size: 22)
                                    .background(Circle().fill(SettingsTheme.page).padding(-3))
                                VStack(alignment: .leading, spacing: 4) {
                                    let when = TaskTimes.day(entry.at).map { "  " + $0 } ?? ""
                                    Text("\(Text(entry.text).foregroundStyle(entry.tone == .waiting ? InspectorInk.approval : Color.primary))\(Text(when).font(.system(size: 11)).foregroundStyle(.tertiary))")
                                        .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                                    if let quote = entry.quote, !quote.isEmpty {
                                        Text(quote).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                                            .padding(.horizontal, 9).padding(.vertical, 6)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(WindowChrome.hairline))
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.vertical, 5)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .background(alignment: .leading) {
                        Rectangle().fill(WindowChrome.hairline).frame(width: 1).padding(.leading, 10).padding(.vertical, 12)
                    }
                }
            } else if workspace.timelineProblem != nil {
                quiet("Activity isn't available right now.")
            } else {
                InboxSkeleton()
            }
        } else if item.since != .distantPast {
            HStack(alignment: .center, spacing: 9) {
                TaskAvatar(actor: .init(kind: .system, name: "Luna"), size: 22)
                Text("It waits on you since \(InboxQueue.age(item.since, now: now)) ago").font(.system(size: 12))
            }
        } else {
            quiet("No activity yet.")
        }
    }

    // MARK: Threads

    @ViewBuilder private var threads: some View {
        #if !APPSTORE
        if let pull { InboxPullTab(pull: pull, tab: .threads, now: now) } else { quiet("Git does not hold this pull request yet.") }
        #else
        EmptyView()
        #endif
    }

    // MARK: The change

    @ViewBuilder private var change: some View {
        let m = item.machine
        let why = m?.why.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        if let why {
            label("Why it waits", first: true)
            mono(why)
        }
        if let episode = m?.episode?.nilIfEmpty {
            label("Reference", first: why == nil)
            mono(episode)
        }
        if why == nil, m?.episode?.nilIfEmpty == nil { quiet("The Harness did not name the change.") }
    }

    // MARK: Parts

    private func label(_ text: String, first: Bool = false) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary).padding(.top, first ? 2 : 10).padding(.bottom, 5)
    }

    private func quote(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) { Rectangle().fill(Color.primary.opacity(0.18)).frame(width: 2) }
    }

    private func mono(_ text: String, ink: Color = Color.primary) -> some View {
        ScrollView(.horizontal) {
            Text(text).font(.system(size: 11, design: .monospaced)).foregroundStyle(ink).textSelection(.enabled)
                .fixedSize(horizontal: true, vertical: true)
                .padding(.horizontal, 10).padding(.vertical, 8)
        }
        .scrollIndicators(.never)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(WindowChrome.hairline))
    }

    private func keyValue<Value: View>(_ key: String, @ViewBuilder _ value: () -> Value) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(key).foregroundStyle(.tertiary).frame(width: 82, alignment: .leading)
            value().frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 11.5))
    }

    private func quiet(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary).padding(.vertical, 6)
    }
}

/// A time that counts up. It redraws every 30 s, and this small view only.
private struct InboxElapsed: View {
    let since: Date
    var suffix = ""

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            Text(verbatim: InboxQueue.age(since, now: max(context.date, since)) + suffix)
        }
    }
}

/// Three still lines for a part that Luna is reading. They do not move.
private struct InboxSkeleton: View {
    private let widths: [CGFloat] = [0.9, 0.7, 0.8]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(widths.enumerated()), id: \.offset) { _, w in
                GeometryReader { geo in
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.07))
                        .frame(width: geo.size.width * w, height: 10)
                }
                .frame(height: 10)
            }
        }
        .padding(.top, 6)
        .accessibilityLabel("Reading")
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

// MARK: - A pull request's Activity and Threads

#if !APPSTORE
/// Git's lists over what Git reads of the pull request. The panel keeps one tab body for each pick, so the reads follow the pick.
private struct InboxPullTab: View {
    let pull: GitPull
    let tab: InboxTab
    let now: Date
    @Environment(GitPullDetails.self) private var details
    @Environment(GitStore.self) private var git
    @Environment(BoardNavigator.self) private var nav

    var body: some View {
        Group {
            switch tab {
            case .threads: threads
            default: activity
            }
        }
        .task(id: stamp) {
            async let detail: Void = details.read(pull)
            async let timeline: Void = details.readTimeline(pull)
            _ = await (detail, timeline)
            guard tab == .threads else { return }
            let paths = (details.detail(pull)?.open ?? []).compactMap(\.path)
            for path in NSOrderedSet(array: paths).array.compactMap({ $0 as? String }).prefix(6) {
                await details.readPatch(path, of: pull)
            }
        }
    }

    /// What the list says of the pull request; when it moves, the reads run again.
    private var stamp: String {
        "\(pull.id) \(tab.rawValue) \(pull.pr.updatedAt.timeIntervalSince1970) \(pull.pr.machine?.head ?? "") \(pull.pr.unresolvedThreads)"
    }

    private var activity: some View {
        let timeline = details.timeline(pull)
        let note = git.harnessNotes[pull.id]
        return GitActivityList(
            entries: GitFeed.pullActivity(timeline: timeline, events: git.events, harness: note.flatMap { GitFeed.harnessEntry(pull, note: $0) },
                                          now: now, pullID: pull.id),
            reading: timeline == nil && details.isReadingTimeline(pull),
            onOpen: { path, line in openReview(path: path, line: line) })
    }

    private var threads: some View {
        let detail = details.detail(pull)
        return GitThreadsList(pull: pull, threads: detail?.threads ?? [], comments: detail?.comments ?? [], context: context(detail),
                              reading: detail == nil && details.isReading(pull),
                              onOpenInReview: { thread in openReview(path: thread.path, line: thread.line) })
            .id(pull.id)
    }

    /// Git's review page is where a thread or a comment is answered.
    private func openReview(path: String?, line: Int?) {
        nav.showGit(pick: pull.pr.url)
        git.review(pull.id, path: path, line: path.flatMap { path in line.map { GitLineAnchor(path: path, line: $0) } })
    }

    /// The code around each open thread, once its file is read.
    private func context(_ detail: GitPullDetails.Detail?) -> [String: [DiffLine]] {
        var lines: [String: [DiffLine]] = [:]
        for thread in detail?.threads ?? [] {
            guard let path = thread.path, let line = thread.line, case .read(let patch)? = details.patch(path, of: pull) else { continue }
            let found = GitReview.context(patch, line: line)
            if !found.isEmpty { lines[thread.id] = found }
        }
        return lines
    }
}
#endif
