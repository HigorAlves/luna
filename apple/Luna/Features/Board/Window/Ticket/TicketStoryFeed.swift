import BuddyEngine
import LunaDesign
import LunaMachine
import SwiftUI

private typealias M = TicketPageMetrics

/// The feed's own greys, as the study names them: the ring round a glyph or a card, a quoted header's wash, code's fill.
private enum FeedInk {
    static let ring = Color.primary.opacity(0.11)
    static let quote = Color.primary.opacity(0.035)
    static let code = Color.primary.opacity(0.045)
    static let hover = Color.primary.opacity(0.04)
}

/// The ticket's title on one line; a click edits it in place.
struct TicketTitleField: View {
    let task: BoardTask
    let store: BoardStore
    let offline: String?
    @State private var editing = false
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if editing, offline == nil {
                TextField("Title", text: Binding(get: { task.title }, set: { v in store.edit(task.id) { $0.title = v } }))
                    .textFieldStyle(.plain).focused($focused)
                    .onSubmit { editing = false }
                    .onChange(of: focused) { _, now in if !now { editing = false } }
                    .onAppear { focused = true }
            } else {
                Text(task.title).lineLimit(1).truncationMode(.tail)
                    .help(task.title)
                    .contentShape(.rect)
                    .onTapGesture { if offline == nil { editing = true } }
                    .accessibilityAddTraits(offline == nil ? .isButton : [])
                    .accessibilityAction(named: "Edit the title") { if offline == nil { editing = true } }
            }
        }
        .font(.system(size: M.featureTitle, weight: .semibold)).tracking(-0.2)
    }
}

/// What a review thread's buttons do in the story: Git mode's reply and resolve, each asking first and sent through the machine.
struct TicketThreadVerbs {
    /// Why nothing can be sent now; nil when a reply and a resolve can be asked.
    var off: String?
    var words: (String) -> Binding<String>
    var resolving: (String) -> Bool
    var replying: (String) -> Bool
    var failure: (String) -> String?
    var resolve: (String) -> Void
    var reply: (String) -> Void
}

/// What the review cards need from the page: the patches the excerpts come from, and the thread's verbs, or the way to Git.
struct TicketThreadContext {
    var patches: [String: TicketWorkspace.ReviewPatch] = [:]
    var verbs: TicketThreadVerbs?
    var openInGit: (() -> Void)?
}

/// The page's left pane: the title, the filter and the stage strip pinned on top; the story as one feed, newest at the bottom; the gate
/// and the composer under it. What the feed says is `TicketStory`'s. Views only.
struct TicketStoryFeed<Title: View, Gate: View, Composer: View>: View {
    let story: TicketStory
    let steps: [TaskJourney.Step]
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
    var threads = TicketThreadContext()
    @ViewBuilder let title: () -> Title
    @ViewBuilder let gate: () -> Gate
    @ViewBuilder let composer: () -> Composer
    @State private var inView: String?
    @State private var flash: String?
    @State private var visible: [String] = []
    @State private var filterOpen = false
    @State private var filterHover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The id of the feed's last item, which is the gate.
    nonisolated private static var gateId: String { "gate" }

    var body: some View {
        GeometryReader { g in
            VStack(spacing: 0) {
                header(width: g.size.width)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if story.hasEarlier { earlier }
                            if story.rows.isEmpty { TicketNote(filter == .everything ? "Nothing has happened yet." : "Nothing here with this filter.").padding(.vertical, 12) }
                            if let opening, filter != .harness { TicketOpeningCard(opening: opening, onReadAll: onReadAll).padding(.top, 5).padding(.bottom, 7) }
                            ForEach(story.rows) { row in
                                switch row {
                                case .group(let group): TicketStoryGroup(group: group, ink: ink, flashing: flash == group.id, cursor: cursor, expanded: $expanded, threads: threads, onOpen: onOpen).id(group.id)
                                case .passes(let passes): TicketStoryPasses(passes: passes, flashing: flash == passes.id).id(passes.id)
                                }
                            }
                            gate().padding(.top, 12).id(Self.gateId)
                        }
                        .scrollTargetLayout()
                        .padding(.horizontal, M.feedPadding).padding(.top, 4).padding(.bottom, 18)
                        .frame(maxWidth: M.feedMaxWidth).frame(maxWidth: .infinity)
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
                    .padding(.horizontal, M.feedPadding).padding(.top, 10).padding(.bottom, 12)
                    .frame(maxWidth: M.feedMaxWidth).frame(maxWidth: .infinity)
                    .overlay(alignment: .top) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
            }
        }
    }

    /// A stage asked for from the strip, until the scroll has gone to it.
    @State private var pick: String?

    private func header(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                title().frame(maxWidth: .infinity, alignment: .leading)
                filterButton
            }
            TicketStageStrip(steps: steps, line: nil, ink: ink, width: width, onOpen: {}, onPick: jump, inView: inView)
        }
        .padding(.horizontal, M.feedPadding).padding(.top, 13).padding(.bottom, 12)
        .frame(maxWidth: M.feedMaxWidth).frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
    }

    /// The study's quiet filter: the glyph, the filter's name and a chevron; framed only while it narrows the feed.
    private var filterButton: some View {
        let on = filter != .everything
        return Button { filterOpen.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: "line.3.horizontal.decrease").font(.system(size: 11))
                Text(Self.name(filter))
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(.tertiary)
            }
            .font(.system(size: M.filterButton)).lineLimit(1)
            .foregroundStyle(on || filterHover || filterOpen ? Color.primary : Color.secondary)
            .padding(.leading, 6).padding(.trailing, 7).frame(height: 24)
            .background(on ? WindowChrome.raised : filterHover || filterOpen ? FeedInk.hover : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay { if on { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(FeedInk.ring) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { filterHover = $0 }
        .help("What the story shows")
        .popover(isPresented: $filterOpen, arrowEdge: .bottom) {
            PopoverList(title: "Show", rows: TicketStory.Filter.allCases.map { PopoverListRow(id: $0.rawValue, title: Self.name($0), detail: Self.about($0), value: "\(story.counts[$0])") },
                        chosen: filter.rawValue, width: 272) { id in
                if let picked = TicketStory.Filter(rawValue: id) { filter = picked }
                filterOpen = false
            }
        }
    }

    /// The feed pages by the timeline's cursor, which the workspace does not read yet.
    private var earlier: some View {
        VStack(spacing: 4) {
            Button("Load earlier") {}.buttonStyle(InspectorButtonStyle(tone: .grey, height: 24, size: 12)).disabled(true)
            Text("Older entries are not read yet.").font(.system(size: M.time)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 8)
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
        /// What space folds: a review's resolved threads, or an event's quote.
        let threads: [String]
    }

    nonisolated static func nav(_ story: TicketStory, expanded: Set<String>) -> [Nav] {
        var out: [Nav] = []
        let event = { (e: TicketStory.Event, group: String) in Nav(id: e.id, kind: .event, tab: e.tab, group: group, threads: TicketStoryEvent.quote(e) == nil ? [] : [e.id]) }
        for row in story.rows {
            guard case .group(let group) = row else { continue }
            for item in group.items {
                switch item {
                case .event(let e): out.append(event(e, group.id))
                case .card(let c):
                    let threads: [String] = switch c.body {
                    case .comment: []
                    case .review(_, let t): t.filter(\.resolved).map(\.id)
                    case .threads(let t): t.filter(\.resolved).map(\.id)
                    }
                    out.append(Nav(id: c.id, kind: .card, tab: c.tab, group: group.id, threads: threads))
                case .fold(let f):
                    out.append(Nav(id: f.id, kind: .fold, tab: nil, group: group.id, threads: []))
                    if expanded.contains(f.id) { out += f.events.map { event($0, group.id) } }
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

    nonisolated static func about(_ filter: TicketStory.Filter) -> String {
        switch filter {
        case .everything: "Every event in order"
        case .conversation: "People, decisions, comments and review threads"
        case .harness: "The Harness and the agents only"
        }
    }
}

// MARK: - A stage

/// The line the feed's items hang on, through the middle of the glyphs.
private struct TicketStoryLine: View {
    var body: some View {
        Rectangle().fill(FeedInk.ring).frame(width: 1).padding(.leading, (M.iconCircle - 1) / 2).frame(maxHeight: .infinity, alignment: .top)
    }
}

/// A stage's mark on the line: a diamond, filled in the card's colour for the stage the ticket is in.
private struct TicketStoryDiamond: View {
    var fill: Color?

    var body: some View {
        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
            .fill(fill ?? SettingsTheme.page)
            .overlay(RoundedRectangle(cornerRadius: 1.5, style: .continuous).strokeBorder(fill ?? Color.primary.opacity(0.4), lineWidth: 1.5))
            .frame(width: 8, height: 8).rotationEffect(.degrees(45))
            .frame(width: M.iconCircle)
    }
}

/// One stage of the story: its header on the timeline's line, then what happened in it.
struct TicketStoryGroup: View {
    let group: TicketStory.Group
    var ink: TicketGlance.Ink = .idle
    let flashing: Bool
    var cursor: String?
    @Binding var expanded: Set<String>
    var threads = TicketThreadContext()
    let onOpen: (TicketStory.Tab) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.top, 6)
            ForEach(Self.shown(group.items)) { shown in
                switch shown {
                case .item(let item): row(item)
                case .reviews(let id, let cards):
                    TicketStoryReviewRun(cards: cards, open: expanded.contains(id)) { if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) } }.id(id)
                    if expanded.contains(id) { ForEach(cards) { row(.card($0)) } }
                }
            }
        }
        .background(alignment: .topLeading) { TicketStoryLine().padding(.top, 14) }
    }

    @ViewBuilder private func row(_ item: TicketStory.Item) -> some View {
        switch item {
        case .event(let event): TicketStoryEvent(event: event, picked: cursor == event.id, expanded: $expanded, onOpen: onOpen).id(event.id)
        case .card(let card): TicketStoryCard(card: card, picked: cursor == card.id, expanded: $expanded, threads: threads, onOpen: onOpen).padding(.top, 5).padding(.bottom, 7).id(card.id)
        case .fold(let fold): TicketStoryFoldRow(fold: fold, cursor: cursor, expanded: $expanded, onOpen: onOpen).id(fold.id)
        }
    }

    /// What a group shows: its items, but three or more reviews in a row by one author, in one state and with no thread of their own (the
    /// replies the Harness posts under the account, one review each), as one line that opens in place.
    enum Shown: Identifiable {
        case item(TicketStory.Item)
        case reviews(id: String, cards: [TicketStory.Card])
        var id: String { switch self { case .item(let i): i.id; case .reviews(let id, _): id } }
    }

    nonisolated static func shown(_ items: [TicketStory.Item]) -> [Shown] {
        func bare(_ item: TicketStory.Item) -> (card: TicketStory.Card, key: String)? {
            guard case .card(let card) = item, case .review(let r, let threads) = card.body, threads.isEmpty else { return nil }
            return (card, "\(r.author ?? "")|\(r.state)")
        }
        var out: [Shown] = [], run: [TicketStory.Card] = [], runKey: String?
        func flush() {
            if run.count >= 3 { out.append(.reviews(id: "reviews-" + run[0].id, cards: run)) } else { out += run.map { .item(.card($0)) } }
            run = []; runKey = nil
        }
        for item in items {
            if let (card, key) = bare(item), runKey == nil || runKey == key { run.append(card); runKey = key; continue }
            flush()
            if let (card, key) = bare(item) { run = [card]; runKey = key } else { out.append(.item(item)) }
        }
        flush()
        return out
    }

    private var header: some View {
        HStack(spacing: 8) {
            TicketStoryDiamond(fill: group.current ? TicketStatusCard.ink(ink) : nil)
            Text(Self.label(group)).font(.system(size: M.stageHeader, weight: .bold)).tracking(0.66)
                .foregroundStyle(group.current ? TicketStatusCard.text(ink) : Color.secondary.opacity(0.75)).lineLimit(1)
            Text(TaskTimes.span(group.durationMs)).font(.system(size: M.time)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).fixedSize()
            if Self.isLate(group), let limit = group.limitMs {
                InspectorPill(text: "\(group.stage) \(TaskTimes.span(group.durationMs)) of \(TaskTimes.span(limit))", fill: Color(hex: BotState.error.hex).opacity(0.14), ink: InspectorInk.removed,
                              size: M.chip, weight: .semibold, vertical: 1, horizontal: 7, radius: 9)
            }
            Rectangle().fill(WindowChrome.hairline).frame(height: 1).frame(minWidth: 12)
        }
        .frame(height: 28)
        .background(Color(hex: BotState.working.hex).opacity(flashing ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .help(group.summary?.text ?? "")
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.eyebrow(group))
    }

    /// "BUILD · PASS 2 · 44M OF 4H", as one line for VoiceOver.
    nonisolated static func eyebrow(_ group: TicketStory.Group) -> String {
        let span = TaskTimes.span(group.durationMs) + (group.limitMs.map { " of \(TaskTimes.span($0))" } ?? "")
        return ([group.stage, group.pass.map { "Pass \($0)" }, span].compactMap { $0 }).joined(separator: " · ").uppercased()
    }

    /// "BUILD · PASS 2": the eyebrow the header draws; its time follows in plain case.
    nonisolated static func label(_ group: TicketStory.Group) -> String {
        ([group.stage, group.pass.map { "Pass \($0)" }].compactMap { $0 }).joined(separator: " · ").uppercased()
    }

    nonisolated static func isLate(_ group: TicketStory.Group) -> Bool { group.limitMs.map { group.durationMs > $0 } ?? false }
}

/// Stages that held nothing, as one muted header on the line.
struct TicketStoryPasses: View {
    let passes: TicketStory.Passes
    let flashing: Bool

    var body: some View {
        HStack(spacing: 8) {
            TicketStoryDiamond()
            Text(passes.summary).font(.system(size: M.time)).foregroundStyle(.secondary).lineLimit(1)
            Rectangle().fill(WindowChrome.hairline).frame(height: 1).frame(minWidth: 12)
        }
        .frame(height: 28)
        .background(Color(hex: BotState.working.hex).opacity(flashing ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .padding(.top, 6)
        .background(alignment: .topLeading) { TicketStoryLine() }
    }
}

/// A 23 pt circle on the line with a 12 pt glyph: the state's colour only on the glyph; a decision is filled.
struct TicketStoryGlyph: View {
    let symbol: String
    var ink: Color = .secondary
    var decision = false
    var dashed = false
    var picked = false

    var body: some View {
        Image(systemName: symbol).font(.system(size: M.iconGlyph))
            .foregroundStyle(decision ? SettingsTheme.page : ink)
            .frame(width: M.iconCircle, height: M.iconCircle)
            .background(decision ? Color.primary.opacity(0.82) : SettingsTheme.page, in: Circle())
            .overlay {
                if !decision || picked {
                    Circle().strokeBorder(picked ? SettingsTheme.accent : FeedInk.ring, style: StrokeStyle(lineWidth: 1, dash: dashed ? [2.5, 2] : []))
                }
            }
            .accessibilityHidden(true)
    }
}

/// A row's end: the tab a click opens, then the time, both quiet; in the accent while the keys stand on it.
private struct TicketStoryMeta: View {
    var tab: TicketStory.Tab?
    let time: String
    var picked = false
    var hovered = false

    var body: some View {
        HStack(spacing: 8) {
            if let tab { Image(systemName: TicketStoryEvent.symbol(tab)).font(.system(size: 11)).foregroundStyle(picked ? SettingsTheme.accent : hovered ? Color.primary : Color.secondary.opacity(0.75)).accessibilityHidden(true) }
            Text(time).font(.system(size: M.time)).monospacedDigit().foregroundStyle(Color.secondary.opacity(0.75))
        }
        .lineLimit(1).fixedSize()
    }
}

private extension View {
    /// A row of the feed: 31 pt at least, the hover's wash, the selection's in the accent.
    func feedRow(picked: Bool, hovered: Bool, open: Bool = false) -> some View {
        padding(.vertical, 3).padding(.trailing, 8)
            .frame(minHeight: M.rowGap)
            .background(picked ? SettingsTheme.accent.opacity(hovered ? 0.14 : 0.11) : hovered || open ? FeedInk.hover : .clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(.rect)
    }
}

// MARK: - An event

/// One line: the glyph, who did it and what, cut with "…"; the whole on hover. A click opens its tab, and shows a quote whole under it.
struct TicketStoryEvent: View {
    let event: TicketStory.Event
    var picked = false
    @Binding var expanded: Set<String>
    let onOpen: (TicketStory.Tab) -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let quote = Self.quote(event)
        let open = quote != nil && expanded.contains(event.id)
        VStack(alignment: .leading, spacing: 0) {
            Button {
                onOpen(event.tab)
                if quote != nil { withAnimation(Motion.select(reduceMotion)) { if open { expanded.remove(event.id) } else { expanded.insert(event.id) } } }
            } label: {
                HStack(spacing: M.iconColumnGap) {
                    TicketStoryGlyph(symbol: Self.symbol(event.kind), ink: Self.ink(event), decision: Self.isDecision(event), picked: picked)
                    Self.line(event, quote: quote).font(.system(size: M.eventText)).lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    TicketStoryMeta(tab: event.tab, time: TaskTimes.hour(event.at) ?? "", picked: picked, hovered: hovered)
                }
                .feedRow(picked: picked, hovered: hovered)
            }
            .buttonStyle(.plain)
            .onHover { hovered = $0 }
            .help(Self.whole(event) + " · Opens \(Self.tabName(event.tab))")
            .accessibilityValue(quote == nil ? "" : open ? "Open" : "Folded")
            if open, let quote {
                Text(quote).font(.system(size: M.eventText)).foregroundStyle(.secondary).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, M.iconCircle + M.iconColumnGap).padding(.trailing, 8).padding(.bottom, 6)
            }
        }
    }

    /// Who in bold, what they did in grey, what was said in quotes in the text's own colour.
    static func line(_ event: TicketStory.Event, quote: String?) -> Text {
        let said = quote.map { q in Text("\(event.text.hasSuffix(":") ? " " : ": ")\(Text("“\(q)”").foregroundStyle(.primary))") } ?? Text("")
        return Text("\(Text(name(event.actor)).fontWeight(.semibold).foregroundStyle(.primary)) \(Text(event.text).foregroundStyle(.secondary))\(said.foregroundStyle(.secondary))")
    }

    /// The line's words, uncut: the row's help.
    nonisolated static func whole(_ event: TicketStory.Event) -> String {
        name(event.actor) + " " + event.text + (quote(event).map { (event.text.hasSuffix(":") ? " " : ": ") + "“\($0)”" } ?? "")
    }

    /// What was said under the line, when the line's own words do not already carry it.
    nonisolated static func quote(_ event: TicketStory.Event) -> String? {
        guard let quote = event.quote?.trimmingCharacters(in: .whitespacesAndNewlines), !quote.isEmpty, !event.text.contains(quote) else { return nil }
        return quote
    }

    nonisolated static func name(_ actor: TaskTimeline.Actor) -> String {
        actor.kind == .person ? "You" : actor.name.isEmpty ? "Harness" : actor.name
    }

    /// A gate you passed: its glyph is filled, as the study marks a decision.
    nonisolated static func isDecision(_ event: TicketStory.Event) -> Bool { event.kind == .approved }

    nonisolated static func symbol(_ kind: TaskTimeline.Kind) -> String {
        switch kind {
        case .captured: "plus"
        case .linkedJira: "link"
        case .jiraMoved: "arrow.left.arrow.right"
        case .runStarted: "play"
        case .runFinished: "checkmark"
        case .phase: "arrow.right"
        case .wrotePlan: "doc.text"
        case .questionAsked: "questionmark"
        case .answered: "arrowshape.turn.up.left"
        case .planReady: "hourglass"
        case .planRevised: "pencil.line"
        case .sentBack: "arrow.uturn.backward"
        case .approved: "checkmark"
        case .waitingForStart, .waitingOnYou, .queued: "clock"
        case .comment: "text.bubble"
        case .prOpened: "arrow.triangle.pull"
        case .checksFailed: "xmark"
        case .checksPassed: "checkmark"
        case .merged: "arrow.triangle.merge"
        case .escalated: "exclamationmark.triangle"
        case .stopped: "stop"
        case .resumed: "play"
        case .archived: "archivebox"
        case .cancelled: "xmark"
        case .sessionTaken: "terminal"
        case .sessionReported: "doc.plaintext"
        case .suggestion: "lightbulb"
        case .other, .unknown: "ellipsis"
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
        case .runs: "chart.bar"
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

// MARK: - A fold

/// Four or more of the machine's events in a row, as one line: the stage, the counts, a pill for what failed, the time they span.
/// Three or more bare reviews in a row by one author, as one line: who, how many times, in what state, from when to when.
struct TicketStoryReviewRun: View {
    let cards: [TicketStory.Card]
    let open: Bool
    let onToggle: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let review: PrDetail.Review? = if case .review(let r, _) = cards.first?.body { r } else { nil }
        let state = (review?.state ?? "").replacingOccurrences(of: "_", with: " ").lowercased().capitalized
        let times = [cards.first?.at, cards.last?.at].compactMap { $0.flatMap { TaskTimes.hour($0) } }
        Button { withAnimation(Motion.select(reduceMotion)) { onToggle() } } label: {
            HStack(spacing: M.iconColumnGap) {
                TicketStoryGlyph(symbol: "text.bubble", dashed: true, picked: false)
                Text("\(Text(review?.author ?? "A reviewer").fontWeight(.semibold).foregroundStyle(.primary))\(Text(" reviewed \(cards.count) times\(state.isEmpty ? "" : " · \(state)")").foregroundStyle(.secondary))")
                    .font(.system(size: M.eventText)).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    Text(Set(times).count > 1 ? "\(times[0]) to \(times[1])" : (times.first ?? "")).monospacedDigit()
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(open ? 0 : -90))
                }
                .font(.system(size: M.time)).foregroundStyle(Color.secondary.opacity(0.75)).lineLimit(1).fixedSize()
            }
            .feedRow(picked: false, hovered: hovered, open: open)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("\(open ? "Fold" : "Show") \(cards.count) reviews")
        .accessibilityValue(open ? "Open" : "Folded")
    }
}

struct TicketStoryFoldRow: View {
    let fold: TicketStory.Fold
    var cursor: String?
    @Binding var expanded: Set<String>
    let onOpen: (TicketStory.Tab) -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shown = expanded.contains(fold.id)
        let words = Self.words(fold)
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(Motion.select(reduceMotion)) { if shown { expanded.remove(fold.id) } else { expanded.insert(fold.id) } }
            } label: {
                HStack(spacing: M.iconColumnGap) {
                    TicketStoryGlyph(symbol: "rectangle.stack", dashed: true, picked: cursor == fold.id)
                    HStack(spacing: 6) {
                        Text("\(Text(words.head).fontWeight(.semibold).foregroundStyle(.primary))\(Text(words.rest).foregroundStyle(.secondary))").lineLimit(1).truncationMode(.tail)
                        if fold.failed > 0 {
                            InspectorPill(text: "\(fold.failed) failed", fill: Color(hex: BotState.error.hex).opacity(0.14), ink: InspectorInk.removed, size: M.chip, weight: .semibold, vertical: 1, horizontal: 7, radius: 9).fixedSize()
                        }
                    }
                    .font(.system(size: M.eventText))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 8) {
                        Text(Self.span(fold)).monospacedDigit()
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(shown ? 0 : -90))
                    }
                    .font(.system(size: M.time)).foregroundStyle(Color.secondary.opacity(0.75)).lineLimit(1).fixedSize()
                }
                .feedRow(picked: cursor == fold.id && !shown, hovered: hovered, open: shown)
            }
            .buttonStyle(.plain)
            .onHover { hovered = $0 }
            .help("\(shown ? "Fold" : "Show") \(fold.events.count) events")
            .accessibilityValue(shown ? "Open" : "Folded")
            if shown { ForEach(fold.events) { TicketStoryEvent(event: $0, picked: cursor == $0.id, expanded: $expanded, onOpen: onOpen).id($0.id) } }
        }
    }

    /// "Build" in bold, then " · 13 events · 1 run · 2 pushes"; what failed is the pill's.
    nonisolated static func words(_ fold: TicketStory.Fold) -> (head: String, rest: String) {
        var parts = fold.summary.components(separatedBy: " · ")
        if fold.failed > 0, let last = parts.last, last.hasSuffix("failed") { parts.removeLast() }
        guard let head = parts.first else { return ("", "") }
        return (head, parts.dropFirst().map { " · " + $0 }.joined())
    }

    /// "12:04 to 12:14".
    nonisolated static func span(_ fold: TicketStory.Fold) -> String {
        let first = fold.events.first.flatMap { TaskTimes.hour($0.at) }, last = fold.events.last.flatMap { TaskTimes.hour($0.at) }
        guard let first else { return "" }
        guard let last, last != first else { return first }
        return "\(first) to \(last)"
    }
}

// MARK: - A card

/// A card hung on the line: the avatar on the line, then a rounded card with a one-line header and its body.
private struct TicketStoryCardFrame<Header: View, Content: View>: View {
    let avatar: TaskTimeline.Actor
    var picked = false
    @ViewBuilder let header: () -> Header
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(alignment: .top, spacing: M.iconColumnGap) {
            TaskAvatar(actor: avatar, size: M.avatar)
                .background(SettingsTheme.page, in: Circle())
                .padding(.top, 4)
            VStack(alignment: .leading, spacing: 0) {
                header()
                    .font(.system(size: M.cardHeader)).foregroundStyle(.secondary).lineLimit(1)
                    .padding(.horizontal, 12).padding(.vertical, 5).frame(minHeight: 32)
                content()
            }
            .background(WindowChrome.raised, in: RoundedRectangle(cornerRadius: M.cardRadius, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: M.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: M.cardRadius, style: .continuous).strokeBorder(picked ? SettingsTheme.accent : FeedInk.ring, lineWidth: picked ? 2 : 1))
        }
    }
}

/// A card's body under its header's line.
private struct TicketStoryCardBody<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
    }
}

/// Luna's Markdown at the card's size.
private struct TicketStoryMarkdown: View {
    let text: String
    var size: CGFloat = M.cardBody

    var body: some View {
        MarkdownView(text: text, baseSize: size, tint: .primary, lineSpacing: size * 0.3, codeFill: FeedInk.code)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A comment or a review, said at length: a rounded card with its Markdown body. A review's threads sit in it, each with its code,
/// its comments, its state and its buttons; a resolved one starts folded.
struct TicketStoryCard: View {
    let card: TicketStory.Card
    var picked = false
    /// The open threads, kept by the page so a key can turn them.
    @Binding var expanded: Set<String>
    var threads = TicketThreadContext()
    let onOpen: (TicketStory.Tab) -> Void
    @State private var replying: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TicketStoryCardFrame(avatar: Self.actor(card), picked: picked) {
            Button { onOpen(card.tab) } label: {
                HStack(spacing: 6) {
                    Text("\(Text(Self.who(card)).fontWeight(.semibold).foregroundStyle(.primary)) \(Self.verb(card))")
                    if let pill = Self.pill(card) { InspectorPill(text: pill.text, fill: pill.ink.opacity(0.15), ink: pill.ink, size: M.chip, weight: .semibold, vertical: 1, horizontal: 7, radius: 9) }
                    Spacer(minLength: 8)
                    TicketStoryMeta(tab: card.tab, time: TaskTimes.hour(card.at) ?? "", picked: picked)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Opens \(TicketStoryEvent.tabName(card.tab))")
        } content: {
            switch card.body {
            case .comment(let comment): TicketStoryCardBody { TicketStoryMarkdown(text: comment.body) }
            case .review(_, let list): if !list.isEmpty { TicketStoryCardBody { threadList(list) } }
            case .threads(let list): TicketStoryCardBody { threadList(list) }
            }
        }
    }

    private func threadList(_ list: [PrDetail.Thread]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(list, id: \.id) { thread($0) }
        }
    }

    // MARK: A thread

    private func thread(_ t: PrDetail.Thread) -> some View {
        // An open thread is always shown; a resolved one only once asked for.
        let shown = !t.resolved || expanded.contains(t.id)
        return VStack(alignment: .leading, spacing: 0) {
            threadHeader(t, shown: shown)
            if shown {
                if let rows = excerpt(t) { TicketThreadExcerpt(rows: rows) }
                ForEach(Array(t.comments.enumerated()), id: \.offset) { i, c in
                    message(c).overlay(alignment: .top) { if i > 0 { Rectangle().fill(WindowChrome.hairline).frame(height: 1) } }
                }
                if !t.resolved, replying == t.id, let verbs = threads.verbs { replyBox(t, verbs) }
                if !t.resolved, let failure = threads.verbs?.failure(t.id) {
                    Text(failure).font(.system(size: 11.5)).foregroundStyle(InspectorInk.removed).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12).padding(.bottom, 8)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: M.threadRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: M.threadRadius, style: .continuous).strokeBorder(FeedInk.ring))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Thread at \(Self.place(t))")
    }

    @ViewBuilder private func threadHeader(_ t: PrDetail.Thread, shown: Bool) -> some View {
        let head = HStack(spacing: 6) {
            Image(systemName: "text.bubble").font(.system(size: 11)).foregroundStyle(.secondary)
            Text(t.path ?? "General").font(.system(size: M.threadPath, design: .monospaced)).foregroundStyle(.primary).lineLimit(1).truncationMode(.middle).help(Self.place(t))
            if let line = t.line { Text("line \(line)").foregroundStyle(Color.secondary.opacity(0.75)).lineLimit(1).fixedSize() }
            Spacer(minLength: 6)
            if t.outdated { pill("Outdated", good: false) }
            if t.resolved {
                Text(Self.messages(t)).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize()
                pill("Resolved", good: true)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.secondary.opacity(0.75)).rotationEffect(.degrees(shown ? 0 : -90))
            } else {
                pill(Self.state(t), good: false)
                actions(t)
            }
        }
        .font(.system(size: M.threadHeader))
        .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 5).frame(minHeight: 34)
        .background(FeedInk.quote)
        .overlay(alignment: .bottom) { if shown { Rectangle().fill(WindowChrome.hairline).frame(height: 1) } }
        if t.resolved {
            Button { withAnimation(Motion.select(reduceMotion)) { if expanded.contains(t.id) { expanded.remove(t.id) } else { expanded.insert(t.id) } } } label: { head.contentShape(.rect) }
                .buttonStyle(.plain)
                .accessibilityValue(shown ? "Open" : "Folded")
        } else {
            head
        }
    }

    /// Git mode's Resolve and Reply, each asking first; with no way to send from here, Open in Git.
    @ViewBuilder private func actions(_ t: PrDetail.Thread) -> some View {
        if let verbs = threads.verbs {
            let resolving = verbs.resolving(t.id)
            Button(resolving ? "Resolving…" : "Resolve") { verbs.resolve(t.id) }
                .buttonStyle(InspectorButtonStyle(tone: .grey, height: 24, size: 12))
                .disabled(resolving || verbs.off != nil)
                .help(verbs.off.map { "Off: " + $0 } ?? "Asks first, and says who it goes as")
            Button("Reply…") { replying = replying == t.id ? nil : t.id }
                .buttonStyle(InspectorButtonStyle(tone: .grey, height: 24, size: 12))
                .disabled(verbs.off != nil)
                .help(verbs.off.map { "Off: " + $0 } ?? "Reply on this thread")
        } else if let openInGit = threads.openInGit {
            Button("Open in Git", action: openInGit)
                .buttonStyle(InspectorButtonStyle(tone: .grey, height: 24, size: 12))
                .help("Its reply and resolve are in Git")
        }
    }

    private func replyBox(_ t: PrDetail.Thread, _ verbs: TicketThreadVerbs) -> some View {
        let words = verbs.words(t.id)
        let sending = verbs.replying(t.id)
        let empty = words.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 6) {
            TextField("Reply on this thread", text: words, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: M.comment)).lineLimit(2...8)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(FeedInk.ring))
            HStack(spacing: 6) {
                if let off = verbs.off { Text("Off: " + off).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                Spacer(minLength: 0)
                Button("Cancel") { replying = nil }.buttonStyle(InspectorButtonStyle(tone: .grey, height: 24, size: 12))
                Button(sending ? "Sending…" : "Reply…") { verbs.reply(t.id) }
                    .buttonStyle(InspectorButtonStyle(tone: .tinted, height: 24, size: 12))
                    .disabled(sending || empty || verbs.off != nil)
                    .help(verbs.off.map { "Off: " + $0 } ?? "Shows it first, and who it goes as")
            }
        }
        .padding(10)
        .overlay(alignment: .top) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
    }

    private func message(_ c: PrDetail.Thread.Comment) -> some View {
        HStack(alignment: .top, spacing: 9) {
            GitAvatar(login: c.author, size: M.avatarSmall).padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Text(c.author).fontWeight(.semibold).foregroundStyle(.primary)) · \(TaskTimes.hour(c.at) ?? "")")
                    .font(.system(size: M.threadHeader)).foregroundStyle(.secondary).lineLimit(1)
                TicketStoryMarkdown(text: c.body, size: M.comment)
            }
        }
        .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func pill(_ text: String, good: Bool) -> some View {
        InspectorPill(text: text, fill: good ? Color(hex: BotState.finished.hex).opacity(0.14) : Color.primary.opacity(0.05), ink: good ? InspectorInk.added : .secondary,
                      size: M.chip, weight: .semibold, vertical: 2, horizontal: 8, radius: 9)
            .fixedSize()
    }

    /// The lines round the thread's line, from the ticket's diff; none while its patch is unread or holds no such line.
    private func excerpt(_ t: PrDetail.Thread) -> [TicketThreadExcerpt.Row]? {
        guard let path = t.path, let line = t.line, case .text(let patch)? = threads.patches[path] else { return nil }
        return TicketThreadExcerpt.rows(patch: patch, line: line)
    }

    /// "Sources/Retry.swift:42 · 3 messages · Resolved".
    nonisolated static func line(_ thread: PrDetail.Thread) -> String {
        let n = thread.comments.count
        return [place(thread), "\(n) \(n == 1 ? "message" : "messages")", thread.resolved ? "Resolved" : nil, thread.outdated ? "Outdated" : nil].compactMap { $0 }.joined(separator: " · ")
    }

    nonisolated static func place(_ thread: PrDetail.Thread) -> String {
        thread.path.map { path in thread.line.map { "\(path):\($0)" } ?? path } ?? "General"
    }

    nonisolated static func messages(_ thread: PrDetail.Thread) -> String {
        thread.comments.count == 1 ? "1 message" : "\(thread.comments.count) messages"
    }

    /// An open thread's pill: answered once someone replied to the first comment.
    nonisolated static func state(_ thread: PrDetail.Thread) -> String {
        thread.comments.count > 1 ? "Answered · open" : "Open"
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
            default: "commented"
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

/// A thread's code: the commented line and one line round it, with their numbers; the commented one marked in amber.
struct TicketThreadExcerpt: View {
    struct Row: Equatable, Identifiable {
        let id: Int
        let number: Int?
        let text: String
        let target: Bool
        let removed: Bool
    }

    let rows: [Row]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                HStack(spacing: 0) {
                    Text(row.number.map(String.init) ?? "").foregroundStyle(Color.secondary.opacity(0.75)).frame(width: 30, alignment: .leading)
                    Text(verbatim: row.text).foregroundStyle(row.removed ? Color.secondary : Color.primary).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .font(.system(size: M.excerpt, design: .monospaced))
                .padding(.horizontal, 10).frame(height: 17)
                .background(row.target ? Color(hex: BotState.approval.hex).opacity(0.14) : .clear)
                .overlay(alignment: .leading) { if row.target { Rectangle().fill(Color(hex: BotState.approval.hex)).frame(width: 2) } }
            }
        }
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(FeedInk.code)
        .overlay(alignment: .bottom) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    /// The new file's lines round `line`, numbered back and on from it; a removed line has no number.
    nonisolated static func rows(patch: String, line: Int) -> [Row]? {
        guard let window = ReviewHunk.window(patch: patch, line: line, side: nil, context: 1) else { return nil }
        var numbers = [Int?](repeating: nil, count: window.lines.count)
        var n = line
        for i in stride(from: window.target, through: 0, by: -1) where window.lines[i].mark != .removed {
            numbers[i] = n; n -= 1
        }
        n = line
        for i in window.target..<window.lines.count where window.lines[i].mark != .removed {
            numbers[i] = n; n += 1
        }
        return window.lines.enumerated().map { i, l in Row(id: i, number: numbers[i], text: l.text, target: i == window.target, removed: l.mark == .removed) }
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

/// The description as Luna's Markdown, cut at a height with a fade, and Read all opening the ticket's own text.
struct TicketOpeningCard: View {
    let opening: TicketOpening
    let onReadAll: () -> Void
    @State private var height: CGFloat = 0

    /// How much of the description the feed shows.
    private static let clamp: CGFloat = 220

    var body: some View {
        let cut = height > Self.clamp
        TicketStoryCardFrame(avatar: opening.actor) {
            HStack(spacing: 6) {
                Text("\(Text(opening.who).fontWeight(.semibold).foregroundStyle(.primary)) opened it\(opening.from.map { " " + $0 } ?? "")")
                Spacer(minLength: 8)
                Text(opening.at.formatted(.dateTime.day().month(.abbreviated))).font(.system(size: M.time)).foregroundStyle(Color.secondary.opacity(0.75))
            }
        } content: {
            TicketStoryCardBody {
                TicketStoryMarkdown(text: opening.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                    .frame(maxHeight: Self.clamp, alignment: .top)
                    .clipped()
                    .mask {
                        VStack(spacing: 0) {
                            Color.black
                            if cut { LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 48) }
                        }
                    }
                Button(action: onReadAll) {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                        Text("Read all")
                    }
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).contentShape(.rect)
                }
                .buttonStyle(.plain).padding(.top, 4)
                .help("Opens the ticket's own text")
            }
        }
    }
}
