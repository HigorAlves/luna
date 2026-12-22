import BuddyEngine
import LunaDesign
import LunaMachine
import SwiftUI

/// The ticket's title, edited in place.
struct TicketTitleField: View {
    let task: BoardTask
    let store: BoardStore
    let offline: String?

    var body: some View {
        Group {
            if offline == nil {
                TextField("Title", text: Binding(get: { task.title }, set: { v in store.edit(task.id) { $0.title = v } }), axis: .vertical).textFieldStyle(.plain)
            } else {
                Text(task.title)
            }
        }
        .font(.system(size: 20, weight: .bold)).fixedSize(horizontal: false, vertical: true)
    }
}

/// The page's left pane: the title, the filter and the stage strip pinned on top; the story as one feed, newest at the bottom; the gate
/// and the composer under it. What the feed says is `TicketStory`'s. Views only.
struct TicketStoryFeed<Title: View, Gate: View, Composer: View>: View {
    let story: TicketStory
    let steps: [TaskJourney.Step]
    let line: String?
    let ink: TicketGlance.Ink
    @Binding var filter: TicketStory.Filter
    /// A click on an event or a card opens the tab it belongs to.
    let onOpen: (TicketStory.Tab) -> Void
    /// The description, as the first card, with Read all.
    var opening: TicketOpening?
    var onReadAll: () -> Void = {}
    /// The item the keys stand on, and the folds and threads that are open.
    var cursor: String?
    @Binding var expanded: Set<String>
    @ViewBuilder let title: () -> Title
    @ViewBuilder let gate: () -> Gate
    @ViewBuilder let composer: () -> Composer
    @State private var inView: String?
    @State private var flash: String?
    @State private var visible: [String] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The id of the feed's last item, which is the gate.
    private static var gateId: String { "gate" }

    var body: some View {
        GeometryReader { g in
            VStack(spacing: 0) {
                header(width: g.size.width)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if story.hasEarlier { earlier }
                            if story.rows.isEmpty { TicketNote(filter == .everything ? "Nothing has happened yet." : "Nothing here with this filter.").padding(.vertical, 12) }
                            if let opening, filter != .harness { TicketOpeningCard(opening: opening, onReadAll: onReadAll).padding(.bottom, 14) }
                            ForEach(story.rows) { row in
                                switch row {
                                case .group(let group): TicketStoryGroup(group: group, flashing: flash == group.id, cursor: cursor, expanded: $expanded, onOpen: onOpen).id(group.id)
                                case .passes(let passes): TicketStoryPasses(passes: passes, flashing: flash == passes.id).id(passes.id)
                                }
                            }
                            gate().padding(.top, 14).id(Self.gateId)
                        }
                        .scrollTargetLayout()
                        .padding(.horizontal, 20).padding(.vertical, 12)
                        .frame(maxWidth: 760).frame(maxWidth: .infinity)
                    }
                    .defaultScrollAnchor(.bottom, for: .initialOffset)
                    // The stage whose group is at the top of the view, or the last one with the gate in sight.
                    .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.15) { ids in
                        inView = Self.stage(of: ids, in: story)
                        visible = ids
                    }
                    .onChange(of: cursor) { _, new in
                        guard let new else { return }
                        // An item of a group that is not drawn yet has no place to go to: the group first, then the item.
                        if let row = Self.row(containing: new, in: story), !visible.contains(row) {
                            proxy.scrollTo(row, anchor: .top)
                            Task { try? await Task.sleep(for: .milliseconds(80)); proxy.scrollTo(new) }
                        } else {
                            proxy.scrollTo(new)
                        }
                    }
                    .onChange(of: pick) { _, new in
                        guard let new else { return }
                        withAnimation(Motion.select(reduceMotion)) { proxy.scrollTo(new, anchor: .top) }
                        flash(new)
                        pick = nil
                    }
                }
                composer()
                    .padding(.horizontal, 20).padding(.vertical, 10)
                    .frame(maxWidth: 760 + 40).frame(maxWidth: .infinity)
                    .overlay(alignment: .top) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
            }
        }
    }

    /// A stage asked for from the strip, until the scroll has gone to it.
    @State private var pick: String?

    private func header(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                title().frame(maxWidth: .infinity, alignment: .leading)
                filterChip
            }
            TicketStageStrip(steps: steps, line: line, ink: ink, width: width, onOpen: {}, onPick: jump, inView: inView)
        }
        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 10)
        .frame(maxWidth: 760 + 40).frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
    }

    private var filterChip: some View {
        TaskFieldChip(height: 26, help: "What the story shows") {
            Image(systemName: "line.3.horizontal.decrease").font(.system(size: 11)).foregroundStyle(.secondary)
            Text(Self.name(filter))
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(.tertiary)
        } editor: { close in
            PopoverList(title: "Show", rows: TicketStory.Filter.allCases.map { PopoverListRow(id: $0.rawValue, title: Self.name($0), value: "\(story.counts[$0])") },
                        chosen: filter.rawValue, width: 240) { id in
                if let picked = TicketStory.Filter(rawValue: id) { filter = picked }
                close()
            }
        }
    }

    /// The feed pages by the timeline's cursor, which the workspace does not read yet.
    private var earlier: some View {
        VStack(spacing: 4) {
            Button("Load earlier") {}.buttonStyle(InspectorButtonStyle(tone: .grey, height: 26)).disabled(true)
            Text("Older entries are not read yet.").font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.bottom, 12)
    }

    // MARK: Jump and spy

    private func jump(_ step: TaskJourney.Step) {
        guard let row = Self.row(of: step.stage, in: story) else { return }
        pick = row
    }

    private func flash(_ id: String) {
        withAnimation(Motion.press(reduceMotion)) { flash = id }
        Task {
            try? await Task.sleep(for: .milliseconds(1100))
            withAnimation(Motion.press(reduceMotion)) { if flash == id { flash = nil } }
        }
    }

    /// The first row of a stage; a stage the feed does not show has none.
    nonisolated static func row(of stage: String, in story: TicketStory) -> String? {
        story.rows.first { row in
            switch row {
            case .group(let g): g.stage == stage
            case .passes(let p): p.stages.contains(stage)
            }
        }?.id
    }

    /// The stage of what is in view: the topmost row, or the last while the gate is in sight.
    nonisolated static func stage(of ids: [String], in story: TicketStory) -> String? {
        let stages = ids.compactMap { id in story.rows.first { $0.id == id } }.map { row -> String? in
            switch row {
            case .group(let g): g.stage
            case .passes(let p): p.stages.last
            }
        }
        return ids.contains(gateId) ? stages.last ?? nil : stages.first ?? nil
    }

    // MARK: The keys' items

    /// What j and k walk: the events and cards, the folds, and the events of a fold that is open. A group's header is not one.
    struct Nav: Equatable {
        enum Kind { case event, card, fold }
        let id: String
        let kind: Kind
        /// The tab ↩ opens; none for a fold, which ↩ opens in place.
        let tab: TicketStory.Tab?
        let group: String
        /// A review's threads, which space folds.
        let threads: [String]
    }

    nonisolated static func nav(_ story: TicketStory, expanded: Set<String>) -> [Nav] {
        var out: [Nav] = []
        for row in story.rows {
            guard case .group(let group) = row else { continue }
            for item in group.items {
                switch item {
                case .event(let e): out.append(Nav(id: e.id, kind: .event, tab: e.tab, group: group.id, threads: []))
                case .card(let c):
                    let threads: [String] = switch c.body {
                    case .comment: []
                    case .review(_, let t): t.map(\.id)
                    case .threads(let t): t.map(\.id)
                    }
                    out.append(Nav(id: c.id, kind: .card, tab: c.tab, group: group.id, threads: threads))
                case .fold(let f):
                    out.append(Nav(id: f.id, kind: .fold, tab: nil, group: group.id, threads: []))
                    if expanded.contains(f.id) { out += f.events.map { Nav(id: $0.id, kind: .event, tab: $0.tab, group: group.id, threads: []) } }
                }
            }
        }
        return out
    }

    /// The row that holds an item.
    nonisolated static func row(containing id: String, in story: TicketStory) -> String? {
        nav(story, expanded: Set(story.rows.flatMap { row -> [String] in
            guard case .group(let g) = row else { return [] }
            return g.items.compactMap { if case .fold(let f) = $0 { f.id } else { nil } }
        })).first { $0.id == id }?.group
    }

    nonisolated static func name(_ filter: TicketStory.Filter) -> String {
        switch filter {
        case .everything: "Everything"
        case .conversation: "Conversation"
        case .harness: "Harness"
        }
    }
}

// MARK: - A stage

/// One stage of the story: its header on the timeline's line, then what happened in it.
struct TicketStoryGroup: View {
    let group: TicketStory.Group
    let flashing: Bool
    var cursor: String?
    @Binding var expanded: Set<String>
    let onOpen: (TicketStory.Tab) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            ForEach(group.items) { item in
                switch item {
                case .event(let event): TicketStoryEvent(event: event, picked: cursor == event.id, onOpen: onOpen).id(event.id)
                case .card(let card): TicketStoryCard(card: card, picked: cursor == card.id, expanded: $expanded, onOpen: onOpen).id(card.id)
                case .fold(let fold): foldRow(fold)
                }
            }
        }
        .padding(.bottom, 16)
        .background(alignment: .topLeading) { TicketStoryLine().padding(.top, 10) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                TicketStoryCell { Image(systemName: group.current ? "diamond.fill" : "diamond").font(.system(size: 8)).foregroundStyle(group.current ? InspectorInk.working : Color.secondary) }
                Text(Self.eyebrow(group)).font(.system(size: 10.5, weight: .bold)).tracking(0.6).foregroundStyle(group.current ? InspectorInk.working : Color.secondary).lineLimit(1)
                if Self.isLate(group) { InspectorPill(text: "Late", fill: InspectorInk.removed.opacity(0.15), ink: InspectorInk.removed, size: 10, vertical: 1, horizontal: 7, radius: 9) }
            }
            if let summary = group.summary?.text { Text(summary).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2).padding(.leading, 36) }
        }
        .padding(.vertical, 3).padding(.trailing, 8)
        .background(Color(hex: BotState.working.hex).opacity(flashing ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    @ViewBuilder private func foldRow(_ fold: TicketStory.Fold) -> some View {
        let shown = expanded.contains(fold.id)
        Button {
            withAnimation(Motion.select(reduceMotion)) { if shown { expanded.remove(fold.id) } else { expanded.insert(fold.id) } }
        } label: {
            HStack(spacing: 10) {
                TicketStoryCell { Image(systemName: shown ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary) }
                Text(fold.summary).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.trailing, 8)
            .picked(cursor == fold.id)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .id(fold.id)
        .accessibilityValue(shown ? "Open" : "Folded")
        if shown { ForEach(fold.events) { TicketStoryEvent(event: $0, picked: cursor == $0.id, onOpen: onOpen).id($0.id) } }
    }

    /// "BUILD · PASS 2 · 44M OF 4H".
    nonisolated static func eyebrow(_ group: TicketStory.Group) -> String {
        let span = TaskTimes.span(group.durationMs) + (group.limitMs.map { " of \(TaskTimes.span($0))" } ?? "")
        return ([group.stage, group.pass.map { "Pass \($0)" }, span].compactMap { $0 }).joined(separator: " · ").uppercased()
    }

    nonisolated static func isLate(_ group: TicketStory.Group) -> Bool { group.limitMs.map { group.durationMs > $0 } ?? false }
}

/// Stages that held nothing, as one muted line.
struct TicketStoryPasses: View {
    let passes: TicketStory.Passes
    let flashing: Bool

    var body: some View {
        HStack(spacing: 10) {
            TicketStoryCell { Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 10)).foregroundStyle(.tertiary) }
            Text(passes.summary).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .background(Color(hex: BotState.working.hex).opacity(flashing ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .padding(.bottom, 16)
        .background(alignment: .topLeading) { TicketStoryLine().padding(.top, 10) }
    }
}

/// The line the stage's items hang on.
private struct TicketStoryLine: View {
    var body: some View { Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1.5).padding(.leading, 12.25).frame(maxHeight: .infinity) }
}

/// A 26 pt cell at the start of a row, over the line: its mark sits on the page's own colour.
struct TicketStoryCell<Mark: View>: View {
    var ring = false
    @ViewBuilder let mark: () -> Mark

    var body: some View {
        mark().frame(width: 26, height: 26)
            .background(SettingsTheme.page, in: Circle())
            .overlay { if ring { Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 1) } }
    }
}

// MARK: - An event

struct TicketStoryEvent: View {
    let event: TicketStory.Event
    var picked = false
    let onOpen: (TicketStory.Tab) -> Void
    @State private var hovered = false

    var body: some View {
        Button { onOpen(event.tab) } label: {
            HStack(alignment: .top, spacing: 10) {
                TicketStoryCell(ring: true) { Image(systemName: Self.symbol(event.kind)).font(.system(size: 11)).foregroundStyle(Self.ink(event)) }
                    .background(WindowChrome.raised, in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        (Text(Self.name(event.actor)).fontWeight(.semibold) + Text(" " + event.text))
                            .font(.system(size: 12.5)).foregroundStyle(event.tone == .back ? InspectorInk.removed : Color.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Text(TaskTimes.hour(event.at) ?? "").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                        Image(systemName: Self.symbol(event.tab)).font(.system(size: 10)).foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                    if let quote = Self.quote(event) { TicketPreview(quote, size: 12).body.foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                }
                .padding(.top, 4)
            }
            .padding(.trailing, 8)
            .background(hovered ? Color.primary.opacity(0.04) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .picked(picked)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("Opens \(Self.tabName(event.tab))")
    }

    /// What was said under the line, when the line's own words do not already carry it.
    nonisolated static func quote(_ event: TicketStory.Event) -> String? {
        guard let quote = event.quote?.trimmingCharacters(in: .whitespacesAndNewlines), !quote.isEmpty, !event.text.contains(quote) else { return nil }
        return quote
    }

    nonisolated static func name(_ actor: TaskTimeline.Actor) -> String {
        actor.kind == .person ? "You" : actor.name.isEmpty ? "Harness" : actor.name
    }

    nonisolated static func symbol(_ kind: TaskTimeline.Kind) -> String {
        switch kind {
        case .captured: "plus.circle"
        case .linkedJira: "link"
        case .jiraMoved: "arrow.left.arrow.right"
        case .runStarted: "play.fill"
        case .runFinished: "checkmark.circle"
        case .phase: "arrow.right.circle"
        case .wrotePlan: "doc.text"
        case .questionAsked: "questionmark.circle"
        case .answered: "arrowshape.turn.up.left"
        case .planReady: "hourglass"
        case .planRevised: "pencil.line"
        case .sentBack: "arrow.uturn.backward"
        case .approved: "checkmark.circle.fill"
        case .waitingForStart, .waitingOnYou, .queued: "clock"
        case .comment: "text.bubble"
        case .prOpened: "arrow.triangle.pull"
        case .checksFailed: "xmark.circle"
        case .checksPassed: "checkmark.circle"
        case .merged: "arrow.triangle.merge"
        case .escalated: "exclamationmark.triangle"
        case .stopped: "stop.fill"
        case .resumed: "play.circle"
        case .archived: "archivebox"
        case .cancelled: "xmark.circle"
        case .sessionTaken: "terminal"
        case .sessionReported: "doc.plaintext"
        case .suggestion: "lightbulb"
        case .other, .unknown: "ellipsis.circle"
        }
    }

    /// The glyph carries the state's colour; nothing else of the row does.
    static func ink(_ event: TicketStory.Event) -> Color {
        if event.tone == .back { return InspectorInk.removed }
        switch event.kind {
        case .checksFailed, .escalated, .stopped: return InspectorInk.removed
        case .approved, .checksPassed, .merged: return InspectorInk.added
        default: return .secondary
        }
    }

    /// The icon that says which tab a click opens.
    nonisolated static func symbol(_ tab: TicketStory.Tab) -> String {
        switch tab {
        case .overview: "square.grid.2x2"
        case .plan: "doc.text"
        case .changes: "plusminus"
        case .tests: "checklist"
        case .evidence: "photo.on.rectangle"
        case .pr: "arrow.triangle.pull"
        case .runs: "play.rectangle"
        }
    }

    nonisolated static func tabName(_ tab: TicketStory.Tab) -> String {
        switch tab {
        case .overview: "the Overview"
        case .plan: "the plan"
        case .changes: "the changes"
        case .tests: "the tests"
        case .evidence: "the evidence"
        case .pr: "the pull request"
        case .runs: "the runs"
        }
    }
}

// MARK: - A card

/// A comment or a review, said at length: a rounded card with its Markdown body. A review's threads fold under it.
struct TicketStoryCard: View {
    let card: TicketStory.Card
    var picked = false
    /// The open threads, kept by the page so a key can turn them.
    @Binding var expanded: Set<String>
    let onOpen: (TicketStory.Tab) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            TicketStoryCell { TaskAvatar(actor: Self.actor(card), size: 22) }
            VStack(alignment: .leading, spacing: 0) {
                Button { onOpen(card.tab) } label: {
                    HStack(spacing: 6) {
                        (Text(Self.who(card)).fontWeight(.semibold) + Text(" " + Self.verb(card)).foregroundColor(.secondary)).font(.system(size: 12.5))
                        if let pill = Self.pill(card) { InspectorPill(text: pill.text, fill: pill.ink.opacity(0.15), ink: pill.ink, size: 10, vertical: 1, horizontal: 7, radius: 9) }
                        Spacer(minLength: 8)
                        Text(TaskTimes.hour(card.at) ?? "").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8).contentShape(.rect)
                }
                .buttonStyle(.plain)
                body_
            }
            .background(WindowChrome.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(picked ? SettingsTheme.accent : WindowChrome.hairline, lineWidth: picked ? 1.5 : 1))
        }
    }

    @ViewBuilder private var body_: some View {
        switch card.body {
        case .comment(let comment): content { TicketText(comment.body) }
        case .review(_, let threads): if !threads.isEmpty { content { threadList(threads) } }
        case .threads(let threads): content { threadList(threads) }
        }
    }

    private func content(@ViewBuilder _ view: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) { view() }
            .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
    }

    private func threadList(_ threads: [PrDetail.Thread]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(threads, id: \.id) { thread in
                let shown = expanded.contains(thread.id)
                Button {
                    withAnimation(Motion.select(reduceMotion)) { if shown { expanded.remove(thread.id) } else { expanded.insert(thread.id) } }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: shown ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                        Text(Self.line(thread)).font(.system(size: 12)).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                if shown {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(thread.comments.enumerated()), id: \.offset) { _, comment in
                            VStack(alignment: .leading, spacing: 2) {
                                (Text(comment.author).fontWeight(.semibold) + Text("  " + (TaskTimes.hour(comment.at) ?? "")).foregroundColor(.secondary)).font(.system(size: 11.5))
                                TicketText(comment.body)
                            }
                        }
                    }
                    .padding(.leading, 15)
                }
            }
        }
    }

    /// "Sources/Retry.swift:42 · 3 messages · Resolved".
    nonisolated static func line(_ thread: PrDetail.Thread) -> String {
        let place = thread.path.map { path in thread.line.map { "\(path):\($0)" } ?? path } ?? "General"
        let n = thread.comments.count
        return [place, "\(n) \(n == 1 ? "message" : "messages")", thread.resolved ? "Resolved" : nil, thread.outdated ? "Outdated" : nil].compactMap { $0 }.joined(separator: " · ")
    }

    nonisolated static func actor(_ card: TicketStory.Card) -> TaskTimeline.Actor {
        switch card.body {
        case .comment(let c):
            switch c.author {
            case .person: return .init(kind: .person, name: c.name ?? "you")
            case .session: return .init(kind: .agent, name: c.name ?? "")
            case .machine, .unknown: return .init(kind: .system, name: "Luna")
            }
        case .review, .threads: return .init(kind: .system, name: "GitHub")
        }
    }

    nonisolated static func who(_ card: TicketStory.Card) -> String {
        switch card.body {
        case .comment(let c): c.author == .person ? "You" : (c.name?.isEmpty == false ? c.name! : "Harness")
        case .review(let r, _): r.author ?? "A reviewer"
        case .threads: "Review"
        }
    }

    nonisolated static func verb(_ card: TicketStory.Card) -> String {
        switch card.body {
        case .comment(let c):
            switch c.kind {
            case .summary: "reported"
            case .question: "asked"
            case .answer: "answered"
            default: c.author == .person ? "commented" : "commented"
            }
        case .review: "reviewed"
        case .threads: "threads on the pull request"
        }
    }

    static func pill(_ card: TicketStory.Card) -> (text: String, ink: Color)? {
        guard case .review(let review, _) = card.body else { return nil }
        switch review.state.uppercased() {
        case "APPROVED": return ("Approved", InspectorInk.added)
        case "CHANGES_REQUESTED": return ("Changes requested", InspectorInk.removed)
        case "DISMISSED": return ("Dismissed", .secondary)
        default: return ("Commented", .secondary)
        }
    }
}

extension View {
    /// The item the keys stand on: a wash and a ring in the accent, which is the selection's.
    func picked(_ on: Bool) -> some View {
        background(on ? SettingsTheme.accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay { if on { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SettingsTheme.accent, lineWidth: 1.5) } }
    }
}

// MARK: - The description as the first card

/// What opened the ticket: who, from where, when, and its description.
struct TicketOpening: Equatable {
    let who: String
    let from: String?
    let at: Date
    let text: String
    let actor: TaskTimeline.Actor

    init(task: BoardTask, jira: String?, text: String) {
        switch task.source {
        case .jira: who = "Jira"; from = jira.map { "from \($0)" }; actor = .init(kind: .system, name: "Jira")
        case .github: who = "GitHub"; from = nil; actor = .init(kind: .system, name: "GitHub")
        case .capture: who = "You"; from = "from Quick Capture"; actor = .init(kind: .person, name: "you")
        case .event: who = "Luna"; from = "from an event"; actor = .init(kind: .system, name: "Luna")
        case .template: who = "You"; from = "from a template"; actor = .init(kind: .person, name: "you")
        case .recurrence: who = "Luna"; from = "from a recurrence"; actor = .init(kind: .system, name: "Luna")
        case .you, .board: who = "You"; from = nil; actor = .init(kind: .person, name: "you")
        }
        at = task.createdAt
        self.text = text
    }
}

/// The description in four lines, with Read all opening the ticket's own text.
struct TicketOpeningCard: View {
    let opening: TicketOpening
    let onReadAll: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            TicketStoryCell { TaskAvatar(actor: opening.actor, size: 22) }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    (Text(opening.who).fontWeight(.semibold) + Text(" opened it" + (opening.from.map { " " + $0 } ?? "")).foregroundColor(.secondary)).font(.system(size: 12.5))
                    Spacer(minLength: 8)
                    Text(opening.at.formatted(.dateTime.day().month(.abbreviated))).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                VStack(alignment: .leading, spacing: 6) {
                    TicketPreview(opening.text).body.lineLimit(4).fixedSize(horizontal: false, vertical: true)
                    Button("Read all", action: onReadAll).buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(SettingsTheme.accent)
                }
                .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
            }
            .background(WindowChrome.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(WindowChrome.hairline))
        }
    }
}
