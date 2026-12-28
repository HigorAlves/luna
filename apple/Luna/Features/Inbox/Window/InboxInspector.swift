import SwiftUI
import LunaDesign
import LunaMachine

/// The picked item beside the list: the header (kind, id, Open, More, title, facts), the decision box, the tabs and the foot.
/// It has no `.id`: it takes a new pick in place, keeps the tab, and resets one pick's state in `.task(id:)`.
struct InboxInspector: View {
    let item: InboxItem
    let now: Date

    /// The ticket's page at work, made once for each pick: the tabs read the ticket through it.
    @State private var workspace: TicketWorkspace?
    @Environment(InboxStore.self) private var store
    @Environment(InboxDeck.self) private var deck
    @Environment(BoardStore.self) private var board
    @Environment(BoardNavigator.self) private var nav
    @Environment(RunController.self) private var runs
    @Environment(ProposalDesk.self) private var proposals
    @Environment(ChangeDesk.self) private var changes
    #if !APPSTORE
    @Environment(GitPullDetails.self) private var details
    #endif

    var body: some View {
        let facts = store.verbFacts(item)
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    decision(facts)
                    tabs
                    InboxTabBody(item: item, tab: tab, now: now, workspace: workspace, pull: facts.pull, onOpenSession: { run(.openSession) })
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 14)
            }
            .scrollIndicators(.never)
            foot
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: item.id) {
            // One panel takes each pick in place: what the last pick held is let go.
            workspace?.close()
            workspace = makeWorkspace()
            workspace?.load()
            workspace?.loadTimeline()
        }
        .task(id: proposalStamp) {
            // The desk refuses a card that was not drawn.
            if let card = proposalCard { proposals.shown(card.id, revision: card.revision) }
        }
        #if !APPSTORE
        .task(id: pullStamp(facts.pull)) {
            guard let pull = facts.pull else { return }
            async let detail: Void = details.read(pull)
            async let checks: Void = details.readChecks(pull)
            _ = await (detail, checks)
        }
        #endif
        .onChange(of: workspace?.ticket?.seq) { _, _ in
            workspace?.load()
            workspace?.loadTimeline()
        }
        .onDisappear { workspace?.close() }
    }

    // MARK: Reads

    private func makeWorkspace() -> TicketWorkspace? {
        guard let id = item.taskId, board.task(id) != nil, let source = board.tickets else { return nil }
        return TicketWorkspace(id: id, source: source, verbs: TicketVerbs.live(source: source, store: board, runs: runs))
    }

    private var proposalCard: ProposalBook.Card? {
        item.entry?.proposal.flatMap { proposals.book.card($0.id) }
    }

    /// A revision of the card is a new drawing.
    private var proposalStamp: String {
        proposalCard.map { "\($0.id) \($0.revision)" } ?? ""
    }

    #if !APPSTORE
    /// What the list says of the pull request: when it moves, the detail and the checks are read again.
    private func pullStamp(_ pull: GitPull?) -> String {
        guard let pull else { return "" }
        return "\(pull.id) \(pull.pr.updatedAt.timeIntervalSince1970) \(pull.pr.machine?.head ?? "") \(pull.pr.unresolvedThreads) \(pull.checks.state) \(pull.checks.passed)/\(pull.checks.total)"
    }
    #endif

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                InboxKindTile(kind: item.kind, size: 18)
                Text(item.kind.label)
                Text(verbatim: store.stories[item.id]?.label ?? item.machine?.title ?? item.id)
                    .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.primary).lineLimit(1).textSelection(.enabled)
                Spacer(minLength: 4)
                InspectorIconButton(symbol: "arrow.up.right", help: "Open where it is acted on (↩)") { acts.open(item) }
                InspectorIconButton(symbol: "ellipsis", help: "More: every key for this item (x)") { store.keys.openMenu() }
            }
            .font(.system(size: 11.5)).foregroundStyle(.secondary)
            .frame(height: 22)
            Text(store.stories[item.id]?.title ?? item.machine?.title ?? "")
                .font(.system(size: 15, weight: .semibold)).lineSpacing(1)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                .padding(.top, 6).padding(.bottom, 9)
            factChips
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
    }

    private var factChips: some View {
        WrapLayout(spacing: 6) {
            if let project = item.project {
                chip {
                    Circle().fill(Color(hex: project.hex)).frame(width: 6, height: 6)
                    Text(project.name).lineLimit(1)
                }
            }
            if let badge = item.priority.flatMap(InboxSay.priority).flatMap({ InboxBadge.of($0) }) {
                chip { InboxPriorityBadge(badge: badge) }
            }
            if let who = store.stories[item.id]?.who {
                chip {
                    InboxWhoMark(who: who, size: 14)
                    Text(Self.name(of: who)).lineLimit(1)
                }
            }
            // The count goes up while the panel shows: only this chip redraws.
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let late = item.overdue
                chip {
                    Text("waiting \(InboxQueue.age(item.since, now: max(context.date, now)))\(late ? " · late" : "")")
                }
                .foregroundStyle(late ? InspectorInk.removed : Color.secondary)
                .fontWeight(late ? .semibold : .regular)
            }
        }
    }

    private static func name(of who: InboxWho) -> String {
        switch who {
        case .agent(let kind): kind.displayName
        case .person(let login): login
        case .luna: "Luna"
        }
    }

    private func chip<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 5) { content() }
            .font(.system(size: 11.5))
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
            .fixedSize()
    }

    // MARK: Decision

    @ViewBuilder private func decision(_ facts: InboxVerbFacts) -> some View {
        // What a terminal's agent proposes has no thread here: its card is the decision.
        if let set = item.machine.flatMap({ changes.set(inbox: $0.key) }) {
            ChangeCard(set: set, desk: changes).id(set.id)
        } else {
            box(facts)
        }
    }

    @ViewBuilder private func box(_ facts: InboxVerbFacts) -> some View {
        let box = InboxStory.box(item, store.storyFacts(now: now))
        let lines = InboxVerbs.lines(item, facts)
        let picks = item.entry.map { deck.picks($0) } ?? []
        #if !APPSTORE
        InboxDecisionBox(item: item, box: box, lines: lines, gitBox: gitBox(facts.pull), picks: picks,
                         onPick: { acts.pick($0, item) }, onVerb: act)
        #else
        InboxDecisionBox(item: item, box: box, lines: lines, picks: picks, onPick: { acts.pick($0, item) }, onVerb: act)
        #endif
    }

    #if !APPSTORE
    private func gitBox(_ pull: GitPull?) -> GitBoxStory? {
        guard item.kind == .pr, let pull else { return nil }
        return GitBox.box(pull, threads: details.detail(pull)?.threads, checks: details.checks(pull), now: now)
    }
    #endif

    private var acts: InboxActs {
        InboxActs(verbs: store.verbs, keys: store.keys, deck: deck, board: board, nav: nav, proposals: proposals, changes: changes, runs: runs)
    }

    /// The marks are the store's; every other verb goes through the acts, and a refusal is said.
    private func act(_ verb: InboxVerb) {
        switch verb {
        case .snooze: store.keys.ask(store.snoozePrompt(item, now: now))
        case .done: store.done(item)
        case .wake: store.wake(item)
        case .undo: store.undo()
        default: run(verb)
        }
    }

    private func run(_ verb: InboxVerb) {
        if let why = acts.run(verb, item) { board.refuse(why) }
    }

    // MARK: Tabs

    private var shownTabs: [InboxTab] { InboxStory.tabs(item) }

    /// The kept tab, or the first when this pick has no such tab.
    private var tab: InboxTab {
        let all = shownTabs
        if let kept = store.tab, all.contains(kept) { return kept }
        return all.first ?? .details
    }

    private var tabs: some View {
        ThemedSegments(segments: shownTabs.map { ThemedSegment(id: $0, label: $0.label) },
                       selection: Binding(get: { tab }, set: { store.tab = $0 }), labelPadding: 0, labelSize: 11.5)
            .padding(.top, 4)
    }

    // MARK: Foot

    private var foot: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                ForEach(InboxVerbs.foot(item), id: \.self) { verb in
                    Button { act(verb) } label: {
                        HStack(spacing: 6) {
                            if let symbol = Self.symbol(verb) { Image(systemName: symbol).font(.system(size: 11.5)) }
                            Text(verb.title).lineLimit(1)
                            if let key = verb.key { InspectorKeycap(keys: key) }
                        }
                    }
                    .buttonStyle(InspectorButtonStyle(tone: .grey, height: 30, fullWidth: true))
                }
                Button { store.keys.openMenu() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "ellipsis").font(.system(size: 11.5))
                        InspectorKeycap(keys: "x")
                    }
                }
                .buttonStyle(InspectorButtonStyle(tone: .grey, height: 30))
                .help("More: every key for this item (x)")
                .accessibilityLabel("More")
            }
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 12)
        }
    }

    private static func symbol(_ verb: InboxVerb) -> String? {
        switch verb {
        case .snooze: "moon"
        case .done: "checkmark"
        default: nil
        }
    }
}
