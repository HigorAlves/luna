import Foundation
import LunaCore
import LunaMachine
import Observation

/// "Done: LUNA-36" with Undo, for a moment. The view drops it (`dropToast`).
struct InboxToast: Identifiable, Equatable {
    let id: UUID
    let verb: String
    let label: String
}

/// The Inbox's state in the window: what the list shows (a view, a search, a filter), the pick, the folds, the tab, the marks with their Undo,
/// and the feed. What it lists is the notch's queue (the deck's entries) and the machine's marked lists, worked out once per change of what
/// they depend on, never per read. As `GitStore` caches its list, and as `InboxNeeds` watches its inputs.
@MainActor
@Observable
final class InboxStore {
    static let shared = InboxStore()

    /// The sidebar's pick. Leaving What changed clears its entry. The pick moves to a row that is shown.
    var view: InboxView = .needsYou {
        didSet {
            guard view != oldValue else { return }
            if view != .changed { selectedEntry = nil }
            listChanged()
        }
    }
    var query = "" { didSet { if query != oldValue { listChanged() } } }
    var filter: InboxFilter = .all { didSet { if filter != oldValue { listChanged() } } }
    /// The item shown in the side panel (`InboxItem.id`).
    var selected: String? { didSet { if selected != oldValue { keepTab() } } }
    /// The feed entry picked in What changed. Its item is the pick.
    var selectedEntry: String? {
        didSet {
            guard selectedEntry != oldValue, let id = selectedEntry else { return }
            selected = feed.all.first { $0.id == id }.flatMap { item(forKey: $0.itemKey)?.id }
        }
    }
    /// Sections folded or opened against their default, by `InboxSection.id`.
    var toggled: Set<String> = [] { didSet { if toggled != oldValue { listChanged() } } }
    var feedFilter: InboxFeedFilter = .all { didSet { if feedFilter != oldValue { feedCache = nil } } }
    /// Kept across picks while the new pick has it (`InboxStory.tabs`).
    var tab: InboxTab?
    /// The list's keys and questions; the side panel asks through it too.
    @ObservationIgnored let keys = KeyDesk()

    /// "Done" or "Snoozed", for a moment.
    private(set) var toast: InboxToast?

    /// The requests of this Mac picked once in this window.
    private(set) var seenHere: Set<String> = [] {
        didSet { baseCache = nil; listingCache = nil }
    }

    /// Bumped a turn after something it depends on changed, once that change has landed: what read the lists reads them again.
    private(set) var generation = 0

    /// How many times the lists were worked out: the tests' window on the cache.
    @ObservationIgnored private(set) var workings = 0

    // MARK: - What it works from

    @ObservationIgnored private let deck: InboxDeck
    @ObservationIgnored private let machine: InboxMachine
    @ObservationIgnored private let board: BoardStore
    @ObservationIgnored private let git: GitStore
    @ObservationIgnored private let sessions: AgentSessionStore
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let hasMachine: @MainActor () -> Bool
    @ObservationIgnored private let marksSeen: Bool
    @ObservationIgnored private let held = BoardVerbsHeld()

    @ObservationIgnored private var baseCache: Base?
    @ObservationIgnored private var listingCache: Listing?
    @ObservationIgnored private var feedCache: Feed?
    @ObservationIgnored private var watching = false
    @ObservationIgnored private var landing = false
    /// The rows as they were before the last change of the order: where a pick that left goes next.
    @ObservationIgnored private var previousOrder: [String] = []
    @ObservationIgnored private var currentOrder: [String] = []
    @ObservationIgnored private var seenSent: Set<String> = []
    @ObservationIgnored private var last: Undo?

    private enum Undo: Equatable {
        case done
        case snoozed(key: String)
        case snoozedHere(id: String)
    }

    /// `marksSeen` is false in the test host by default: no `PATCH seen` and no `POST /digest/seen` there.
    /// `hasMachine` says whether a Harness is set up; the tests hand in their own.
    init(deck: InboxDeck = .shared, machine: InboxMachine = .shared, board: BoardStore = .shared, git: GitStore = .shared,
         sessions: AgentSessionStore = .shared, now: @escaping @MainActor () -> Date = { Date() },
         hasMachine: @escaping @MainActor () -> Bool = { GitStore.hasMachine }, marksSeen: Bool? = nil) {
        self.deck = deck
        self.machine = machine
        self.board = board
        self.git = git
        self.sessions = sessions
        self.now = now
        self.hasMachine = hasMachine
        self.marksSeen = marksSeen ?? !HookServer.isTestHost
    }

    // MARK: - The lists, worked out once per change

    private struct Base {
        let needs: [InboxItem]
        let snoozed: [InboxItem]
        let done: [InboxItem]
        let stories: [String: InboxRowStory]
        let groupCounts: [InboxGroup: Int]
        let projects: [(project: InboxProject, count: Int)]
        let needsYou: Int
        let late: Int
        var all: [InboxItem] { needs + snoozed + done }
    }

    private struct Listing {
        let sections: [InboxSection]
        let order: [String]
    }

    private struct Feed {
        /// Before the filter.
        let all: [InboxFeedEntry]
        let shown: [InboxFeedEntry]
        let days: [InboxFeedDay]
        let counts: [InboxFeedFilter: Int]
        let unseen: Int
        let seenAt: Date?
    }

    private var base: Base {
        _ = generation
        _ = seenHere
        if let baseCache { return baseCache }
        watch()
        let made = makeBase()
        workings += 1
        baseCache = made
        return made
    }

    private var listing: Listing {
        _ = view; _ = query; _ = filter; _ = toggled
        let b = base
        if let listingCache { return listingCache }
        let sections = InboxItems.sections(needs: b.needs, snoozed: b.snoozed, done: b.done, view: view, query: query, filter: filter)
        let order = InboxItems.order(sections, toggled: toggled)
        if order != currentOrder {
            previousOrder = currentOrder
            currentOrder = order
        }
        let made = Listing(sections: sections, order: order)
        listingCache = made
        return made
    }

    private var feed: Feed {
        _ = generation
        _ = feedFilter
        if let feedCache { return feedCache }
        watch()
        let model = board.board
        let seenAt = machine.feedSeenAt
        let at = now()
        let all = InboxFeed.entries(machine.feed, name: { Self.name($0, board: model) })
        let shown = InboxFeed.filtered(all, feedFilter)
        let made = Feed(all: all, shown: shown, days: InboxFeed.days(shown, seenAt: seenAt, now: at), counts: InboxFeed.counts(all),
                        unseen: InboxFeed.unseen(all, seenAt: seenAt, now: at), seenAt: seenAt)
        feedCache = made
        return made
    }

    private func makeBase() -> Base {
        let at = now()
        let model = board.board
        // What the machine says of a ticket's state wins over the board's.
        var states: [String: String] = [:]
        for t in model.tasks { if let s = t.machine?.state { states[t.id.uuidString.lowercased()] = s } }
        for m in (machine.items ?? []) + machine.snoozed + machine.done {
            if let id = m.taskId, let s = m.state { states[id] = s }
        }
        let facts = InboxItemFacts(board: model, states: states, seenHere: seenHere, now: at)
        let needs = InboxItems.sorted(deck.entries(now: at).map { InboxItems.item($0, facts: facts) })
        let heldHere = deck.heldHere(now: at).map { InboxItems.heldHere($0.entry, until: $0.until, facts: facts) }
        let snoozed = (machine.snoozed.map { InboxItems.marked($0, facts: facts) } + heldHere)
            .sorted { ($0.snoozedUntil ?? .distantFuture) < ($1.snoozedUntil ?? .distantFuture) }
        let finished = machine.done.map { InboxItems.marked($0, facts: facts) }
            .sorted { ($0.doneAt ?? .distantPast) > ($1.doneAt ?? .distantPast) }

        let all = needs + snoozed + finished
        let story = storyFacts(now: at, items: all, model: model)
        let offline = offlineReason
        let pulls = story.pulls
        var stories: [String: InboxRowStory] = [:]
        for item in all {
            var s = InboxStory.story(item, story)
            s.button = InboxVerbs.first(item, verbFacts(item, model: model, offline: offline, pulls: pulls, withSession: false))
            stories[item.id] = s
        }
        return Base(needs: needs, snoozed: snoozed, done: finished, stories: stories, groupCounts: InboxItems.counts(needs),
                    projects: InboxItems.projects(needs), needsYou: NeedsYou(entries: deck.entries(now: at)).count,
                    late: needs.filter(\.overdue).count)
    }

    // MARK: - What the lists show

    /// Sorted: late first, then by priority, then the oldest.
    var needs: [InboxItem] { base.needs }
    /// The machine's and this Mac's, soonest first.
    var snoozed: [InboxItem] { base.snoozed }
    /// Newest first.
    var done: [InboxItem] { base.done }
    var sections: [InboxSection] { listing.sections }
    /// The rows j and k walk.
    var order: [String] { listing.order }
    /// The picked item, in any list.
    var pick: InboxItem? {
        guard let selected else { return nil }
        return base.all.first { $0.id == selected }
    }
    /// By item id: `InboxStory.story` with `button` from `InboxVerbs.first`.
    var stories: [String: InboxRowStory] { base.stories }
    var groupCounts: [InboxGroup: Int] { base.groupCounts }
    var projects: [(project: InboxProject, count: Int)] { base.projects }
    /// The mode's badge and Needs you's count: the notch's queue counted (`NeedsYou(entries:)`).
    var needsYou: Int { base.needsYou }
    var late: Int { base.late }

    /// Filtered.
    var feedEntries: [InboxFeedEntry] { feed.shown }
    var feedDays: [InboxFeedDay] { feed.days }
    var feedCounts: [InboxFeedFilter: Int] { feed.counts }
    var unseen: Int { feed.unseen }
    var seenAt: Date? { feed.seenAt }
    /// False from an older machine: What changed is then empty for want of a list.
    var keepsFeed: Bool { machine.keepsFeed }
    /// False from an older machine: Snoozed and Done are then empty for want of a list.
    var keepsMarks: Bool { machine.keepsMarks }

    /// No Harness set up, or no source: notSetUp. Down: offline, in the source's words. Not read yet: reading. Else live.
    var harness: InboxHarness {
        guard hasMachine(), let source = machine.source else { return .notSetUp }
        if source.isDown { return .offline(source.refusal ?? "The Harness can't be reached.") }
        if source.readAt == nil { return .reading }
        return .live
    }

    /// The board's ticket verbs, held while the board's tickets are (`BoardVerbsHeld`).
    var verbs: TicketVerbs? { held.of(board) }

    /// Whether ⌘Z has a done or a snooze to take back.
    var canUndo: Bool { last != nil }

    private var offlineReason: String? {
        if case .offline(let why) = harness { return why }
        return nil
    }

    // MARK: - Facts for the words

    /// What a row's and the panel's words are worked out from: each ticket from the board, Git's pulls by id and Git's facts.
    func storyFacts(now: Date) -> InboxStoryFacts {
        storyFacts(now: now, items: base.all, model: board.board)
    }

    private func storyFacts(now: Date, items: [InboxItem], model: Board) -> InboxStoryFacts {
        var tickets: [UUID: InboxTicketFacts] = [:]
        let verbs = verbs
        for item in items {
            guard let id = item.taskId, tickets[id] == nil, let t = model.tasks.first(where: { $0.id == id }) else { continue }
            let ticket = verbs?.ticket(id)
            let questions = ticket?.card.record?.qa.filter { $0.answer == nil }.count ?? 0
            tickets[id] = InboxTicketFacts(
                label: model.displayId(of: t) ?? "“\(t.title)”", title: t.title,
                steps: t.checklist.isEmpty ? nil : t.checklist.count, size: ticket?.card.record?.size, estimateMinutes: t.estimateMinutes,
                criteriaDone: t.acceptance.isEmpty ? nil : t.acceptance.filter(\.done).count,
                criteriaTotal: t.acceptance.isEmpty ? nil : t.acceptance.count,
                questions: questions, stage: BoardStage(rawValue: t.columnId)?.name, branch: t.branch, pr: t.pullRequest)
        }
        let pulls = Dictionary(git.pulls.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return InboxStoryFacts(now: now, tickets: tickets, pulls: pulls, git: git.storyFacts(now: now))
    }

    /// What the verbs need beside the item: why the Harness is off, the machine actions that are off, the agent, the estimate, Git's pull.
    func verbFacts(_ item: InboxItem) -> InboxVerbFacts {
        let pulls = Dictionary(git.pulls.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return verbFacts(item, model: board.board, offline: offlineReason, pulls: pulls, withSession: true)
    }

    /// `withSession` reads the sessions' list, which a streamed reply changes often: the cached rows leave it out. Their first verb never needs it.
    private func verbFacts(_ item: InboxItem, model: Board, offline: String?, pulls: [String: GitPull], withSession: Bool) -> InboxVerbFacts {
        var facts = InboxVerbFacts()
        facts.offline = offline
        let task = item.taskId.flatMap { id in model.tasks.first { $0.id == id } }
        var actions = (task?.machine?.actions ?? []).map { (id: $0.id, allowed: $0.allowed, reason: $0.reason, confirm: $0.confirm) }
        if actions.isEmpty { actions = (item.machine?.actions ?? []).map { (id: $0.id, allowed: $0.allowed, reason: $0.reason, confirm: $0.confirm) } }
        for a in actions where !a.allowed { facts.offs[a.id] = a.reason ?? "The Harness does not allow it now." }
        for a in actions { if let said = a.confirm, !said.isEmpty { facts.confirms[a.id] = said } }
        facts.agent = item.entry?.asker?.who ?? task?.machine?.session?.agent ?? task?.agent.displayName
        facts.estimate = task?.estimateMinutes.map(Self.estimate)
        if item.kind == .pr {
            let named = item.entry?.pr?.id ?? item.machine?.pr.map { "\($0.repo)#\($0.number)" }
            let keyed = item.machine.flatMap { InboxMachine.pullID($0.key) }
            facts.pull = named.flatMap { pulls[$0] } ?? keyed.flatMap { pulls[$0] }
        }
        facts.directBuild = GitStore.directBuild
        if withSession, let sid = item.entry?.sessionId {
            facts.runByLuna = sessions.sessions.contains { $0.agentSessionId == sid }
        }
        return facts
    }

    /// "about 45 m", "about 2 h", "about 1 h 30 m".
    nonisolated static func estimate(_ minutes: Int) -> String {
        guard minutes >= 60 else { return "about \(minutes) m" }
        let rest = minutes % 60
        return rest == 0 ? "about \(minutes / 60) h" : "about \(minutes / 60) h \(rest) m"
    }

    /// A notice's ticket or pull request by name; nil when the board does not know it: the entry is then left out.
    nonisolated static func name(_ notice: MachineNotice, board: Board) -> String? {
        if notice.ref.entity == "pr" { return InboxMachine.pullID(notice.itemKey) }
        guard let id = UUID(uuidString: notice.ref.id), let t = board.tasks.first(where: { $0.id == id }) else { return nil }
        return board.displayId(of: t) ?? "“\(t.title)”"
    }

    private func label(_ item: InboxItem) -> String {
        base.stories[item.id]?.label ?? item.machine?.title ?? item.id
    }

    /// The item a feed entry or a notice is about: by the machine's key, or a pull request's id.
    private func item(forKey key: String) -> InboxItem? {
        let pull = InboxMachine.pullID(key)
        return base.all.first { item in
            if item.machine?.key == key { return true }
            guard let pull else { return false }
            return item.entry?.pr?.id == pull || item.machine.flatMap { InboxMachine.pullID($0.key) } == pull
        }
    }

    // MARK: - Watching

    /// The inputs, read once so a change of any of them reaches `changed()`.
    private func watch() {
        guard !watching else { return }
        watching = true
        withObservationTracking {
            _ = deck.generation
            _ = deck.snoozes
            _ = machine.items
            _ = machine.snoozed
            _ = machine.done
            _ = machine.feed
            _ = machine.feedSeenAt
            _ = board.board
            _ = git.pulls
        } onChange: { [weak self] in
            // Observation calls this as the change begins, on the main actor where every input changes.
            MainActor.assumeIsolated {
                self?.watching = false
                self?.changed()
            }
        }
    }

    /// Something it depends on is changing: forget the lists now, and again a turn later once the change has landed
    /// (a read in between would have seen the old value), then tell the readers and move a pick that left.
    private func changed() {
        baseCache = nil
        listingCache = nil
        feedCache = nil
        guard !landing else { return }
        landing = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.landing = false
            self.baseCache = nil
            self.listingCache = nil
            self.feedCache = nil
            self.generation &+= 1
            self.settlePick()
        }
    }

    /// The search, the Filter, the view or a fold changed.
    private func listChanged() {
        listingCache = nil
        settlePick()
    }

    /// A pick that is not on a row shown moves to the next in `order`, else the one before it. What changed has no rows: its pick is the entry's.
    private func settlePick() {
        guard view != .changed, let s = selected else { return }
        let order = listing.order
        guard !order.contains(s) else { return }
        selected = Self.neighbor(of: s, in: previousOrder, kept: Set(order)) ?? order.first
    }

    /// The row after `id` in `old` that `kept` still holds, else the nearest before it.
    nonisolated static func neighbor(of id: String, in old: [String], kept: Set<String>) -> String? {
        guard let at = old.firstIndex(of: id) else { return nil }
        return old[(at + 1)...].first(where: kept.contains) ?? old[..<at].last(where: kept.contains)
    }

    private func keepTab() {
        guard let tab, let pick else { return }
        if !InboxStory.tabs(pick).contains(tab) { self.tab = nil }
    }

    /// `pick`: the machine's item to show in the side panel, by key.
    func show(_ view: InboxView, pick: String? = nil) {
        self.view = view
        if let id = pick.flatMap(item(forKey:))?.id { selected = id }
    }

    // MARK: - Marks

    /// Done: the machine's item leaves the list until it changes. A request of this Mac is answered, never marked done.
    func done(_ item: InboxItem) {
        guard !item.isLocal, item.doneAt == nil else { return }
        guard let m = item.machine else { board.refuse(InboxMachine.notTheHarness); return }
        let name = label(item)
        let taken = InboxToast(id: UUID(), verb: "Done", label: name)
        toast = taken
        last = .done
        Task { [weak self] in
            guard let self, let why = await machine.done(m, name: name) else { return }
            failed(why, taken)
        }
    }

    /// Held back until `until`: the machine's item on the machine, a request or any other item on this Mac.
    func snooze(_ item: InboxItem, until: Date) {
        let name = label(item)
        let taken = InboxToast(id: UUID(), verb: "Snoozed", label: name)
        if let m = item.machine {
            toast = taken
            last = .snoozed(key: m.key)
            Task { [weak self] in
                guard let self else { return }
                let why = await (item.entry == nil ? machine.mark(m, .snooze(until: until)) : machine.mark(m.key, .snooze(until: until)))
                if let why { failed(why, taken) }
            }
        } else if let e = item.entry {
            toast = taken
            last = .snoozedHere(id: e.id)
            deck.snooze(e, until: until)
        }
    }

    /// Back now: the machine's snoozed item, or what this Mac holds back.
    func wake(_ item: InboxItem) {
        switch item.source {
        case .marked(let m):
            Task { [weak self] in
                guard let self, let why = await machine.mark(m, .wake) else { return }
                board.refuse(why)
            }
        case .heldHere(let e, _):
            deck.wake(e.id)
        case .entry:
            return
        }
    }

    /// ⌘Z: the last done or snooze taken back.
    func undo() {
        guard let taken = last else { return }
        last = nil
        toast = nil
        switch taken {
        case .done:
            Task { [weak self] in
                guard let self, let why = await machine.undoDone() else { return }
                board.refuse(why)
            }
        case .snoozed(let key):
            Task { [weak self] in
                guard let self, let why = await machine.mark(key, .wake) else { return }
                board.refuse(why)
            }
        case .snoozedHere(let id):
            deck.wake(id)
        }
    }

    func dropToast(_ id: UUID) {
        if toast?.id == id { toast = nil }
    }

    /// The machine refused: it is said, and the mark is not kept for Undo.
    private func failed(_ why: String, _ taken: InboxToast) {
        board.refuse(why)
        dropToast(taken.id)
        last = nil
    }

    // MARK: - What it asks

    /// Snooze's question: "Snooze LUNA-41 until", `InboxVerbs.snoozeRows` as a pick (1–4), "It comes back earlier if it changes: a new gate,
    /// a new push."; y or ↩.
    func snoozePrompt(_ item: InboxItem, now: Date) -> KeyPrompt {
        let rows = InboxVerbs.snoozeRows(now: now)
        let name = label(item)
        let target = InboxTarget(key: item.id, name: name, rev: item.machine?.rev ?? 0)
        return KeyPrompt(target, question: "Snooze \(name) until",
                         facts: [.init(label: "Back", value: "It comes back earlier if it changes: a new gate, a new push.")],
                         verb: "Snooze", accepts: .yOrReturn,
                         body: .pick(.init(options: rows.map { .init(id: $0.id, title: $0.title, detail: $0.time) })),
                         stillValid: { [weak self] t in self?.pick(id: t.key) != nil }) { [weak self] t, reply in
            guard let self, case .pick(let id) = reply, let until = rows.first(where: { $0.id == id })?.until,
                  let item = pick(id: t.key) else { return }
            snooze(item, until: until)
        }
    }

    /// "Approve 2 together?" with `InboxVerbs.togetherFacts`; y only; `InboxMachine.approveAll`. Nil with fewer than one gate.
    func togetherPrompt() -> KeyPrompt? {
        let list = needs
        let gates = InboxVerbs.together(list)
        let names = Dictionary(gates.compactMap { g in g.machine.map { ($0.key, label(g)) } }, uniquingKeysWith: { first, _ in first })
        let targets = InboxMachine.together(gates.compactMap(\.machine)) { names[$0.key] ?? $0.title }
        let ids = Set(targets.map(\.ticket.id))
        let kept = gates.filter { g in g.machine?.taskId.map(ids.contains) == true }
        guard !targets.isEmpty, !kept.isEmpty else { return nil }
        let labels = Dictionary(list.map { ($0.id, label($0)) }, uniquingKeysWith: { first, _ in first })
        let facts = InboxVerbs.togetherFacts(kept, all: list, labels: labels)
        let machine = machine
        return KeyPrompt.approveAll(targets, question: "Approve \(targets.count) together?", facts: facts, verb: "Approve", as: nil, stillValid: { gate in
            machine.items?.contains { $0.taskId == gate.ticket.id && $0.gate?.id == gate.gate && $0.split == .approve } == true
        }) { held in
            Task { await machine.approveAll(held) }
        }
    }

    /// An item of any list by its id.
    private func pick(id: String) -> InboxItem? { base.all.first { $0.id == id } }

    // MARK: - Seen

    /// The row's dot: a machine item's `PATCH seen` once; a request of this Mac in memory. The machine is not asked in the test host.
    func seen(_ item: InboxItem) {
        if let m = item.machine {
            guard marksSeen, m.seenAt == nil, seenSent.insert(m.key).inserted else { return }
            Task { [machine] in _ = await machine.mark(m.key, .seen) }
        } else if item.isLocal {
            seenHere.insert(item.id)
        }
    }

    /// Git's review opened on a pull request: its item here is seen.
    func pullReviewed(_ pullID: String) {
        let found = base.needs.first { item in
            item.entry?.pr?.id == pullID || item.machine.flatMap { InboxMachine.pullID($0.key) } == pullID
        }
        if let found { seen(found) }
    }

    /// Mark all seen: the newest entry's time (`InboxMachine.seenUpTo`). A mark the machine refuses is said, and the entries stay new.
    func markFeedSeen() async {
        guard marksSeen, let newest = feed.all.first?.at else { return }
        if let why = await machine.seenUpTo(newest) { board.refuse(why) }
    }
}
