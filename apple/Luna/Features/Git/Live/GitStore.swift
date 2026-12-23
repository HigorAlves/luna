import Foundation
import Observation
#if !APPSTORE
import LunaMachine
#endif

/// The board ticket a pull request is, as the inspector's card shows it:
/// read once when the pick changes, not on every draw.
struct GitTicketCard: Equatable, Sendable {
    let id: UUID
    /// "PAN-9", or its title when it has no number.
    let label: String
    let stage: String
    let title: String
}

/// The inspector's tabs. Kept across picks: the tab stays when another pull request is picked.
enum GitInspectorTab: String, CaseIterable, Sendable {
    case activity, threads, files, checks

    var label: String {
        switch self {
        case .activity: "Activity"
        case .threads: "Threads"
        case .files: "Files"
        case .checks: "Checks"
        }
    }
}

/// The review page: the pull request, the file shown, the line cursor.
struct GitReviewPlace: Equatable, Sendable {
    var pull: String
    var path: String?
    var line: GitLineAnchor?
}

/// Git's state in the window: what the list shows (a view, a search, a
/// repository) and the pull request picked. The pull requests themselves are
/// the Luna machine's snapshot (`IslandState.githubSnapshot`), read again on
/// Refresh; nothing here polls or keeps a timer.
///
/// The list is worked out once per change of what it depends on (the
/// snapshot, the pull requests merged or closed from here, the filters),
/// never per read.
@MainActor
@Observable
final class GitStore {
    static let shared = GitStore()

    @ObservationIgnored private let app: IslandState
    #if APPSTORE
    // The App Store build has no Luna machine.
    init(app: IslandState = .shared, files: (@MainActor (GitPull) -> [String])? = nil) {
        self.app = app
        self.files = files ?? { _ in [] }
    }
    #else
    @ObservationIgnored private let machine: MachineConnection

    /// `files` says the paths of a pull request's files, as the detail read them; a test hands in its own.
    init(app: IslandState = .shared, machine: MachineConnection = .shared, details: @autoclosure @escaping @MainActor () -> GitPullDetails = .shared,
         files: (@MainActor (GitPull) -> [String])? = nil) {
        self.app = app
        self.machine = machine
        // Lazy: the details reach GitDesk, and GitDesk reaches this store.
        self.files = files ?? { details().detail($0)?.files.map(\.path) ?? [] }
    }
    #endif
    @ObservationIgnored private let files: @MainActor (GitPull) -> [String]

    /// The sidebar's pick. A repository picked there that the Filter leaves
    /// out clears the Filter: the newer pick wins, the list is never empty
    /// for it.
    var view: GitView = .needsYou {
        didSet {
            guard view != oldValue else { return }
            if view != .changed { selectedEntry = nil }
            if case .repository(let r) = view, let f = repository, f.caseInsensitiveCompare(r) != .orderedSame { repository = nil }
            listChanged()
        }
    }
    /// The pull request shown in the inspector (`GitHubPullRequest.id`).
    var selected: String?
    /// The feed entry picked in What changed; `selected` is its pull request.
    var selectedEntry: String?
    /// What is typed in "Find a pull request".
    var query = "" { didSet { if query != oldValue { listChanged() } } }
    /// The Filter's repository ("owner/name"), or nil for every one. Picked
    /// while the sidebar shows another repository, the sidebar follows it.
    var repository: String? {
        didSet {
            guard repository != oldValue else { return }
            if case .repository(let r) = view, let f = repository, f.caseInsensitiveCompare(r) != .orderedSame { view = .repository(f) }
            listChanged()
        }
    }
    /// The groups the user opened or folded against their default: a
    /// folded one (not waiting on you) opened, an open one folded.
    var toggled: Set<GitGroupKind> = [] { didSet { if toggled != oldValue { listChanged() } } }
    var sort: GitSort = .waiting { didSet { if sort != oldValue { listChanged() } } }
    var feedFilter: GitFeedFilter = .all { didSet { if feedFilter != oldValue { listChanged() } } }
    /// Kept across picks (the study): the tab and the scroll stay.
    var inspectorTab: GitInspectorTab = .activity
    /// The review page; nil when the list shows.
    private(set) var review: GitReviewPlace?
    /// A read the person started (R, Read again): the pill says "Reading GitHub…" only then and before the first read.
    private(set) var readStarted = false
    /// The files marked viewed, by pull request at its head. In memory only.
    private var viewedMarks: [String: Set<String>] = [:]
    /// Pull requests merged or closed from here: gone from the list at once,
    /// whether or not the next poll has caught up.
    private(set) var hidden: Set<String> = [] { didSet { if hidden != oldValue { pullsChanged() } } }
    /// GitHub is being read again (Refresh).
    private(set) var refreshing = false

    @ObservationIgnored private var pullsCache: Derived?
    @ObservationIgnored private var listCache: Listed?
    @ObservationIgnored private var watching = false

    // MARK: The list, worked out once per change

    private struct Derived {
        let all: [GitPull]
        let counts: [GitSplit: Int]
        let groupCounts: [GitGroupKind: Int]
        let needsYou: Int
        let repositories: [GitRepository]
    }

    struct Listed {
        let sections: [GitSection]
        let groups: [GitGroup]
        /// The rows the arrows walk; in What changed, the filtered entries' pull requests, each once.
        let order: [String]
        let count: Int
        /// By pull request id.
        let stories: [String: GitRowStory]
        /// Filtered.
        let entries: [GitFeedEntry]
        let days: [GitFeedDay]
        let feedCounts: [GitFeedFilter: Int]
        let unseen: Int
        /// The newest entry's time, before the filter.
        let newest: Date?
    }

    private var derived: Derived {
        let snapshot = app.githubSnapshot
        _ = hidden
        touchMachine()
        if let pullsCache { return pullsCache }
        watchSnapshot()
        let all = snapshot.map { GitInbox.pulls($0, updatedSince: app.githubAllSnapshot).filter { !hidden.contains($0.id) } } ?? []
        let made = Derived(all: all, counts: GitInbox.counts(all), groupCounts: GitGroups.counts(all), needsYou: GitGroups.needsYou(all),
                           repositories: GitInbox.repositories(all))
        pullsCache = made
        return made
    }

    /// Git's All repos: every open PR in the repos you reach, from the Luna machine.
    private var allRepoPulls: [GitPull] {
        let snapshot = app.githubAllSnapshot
        _ = hidden
        watchSnapshot()
        if let allCache { return allCache }
        let made = snapshot.map { GitInbox.pulls($0).filter { !hidden.contains($0.id) } } ?? []
        allCache = made
        return made
    }
    @ObservationIgnored private var allCache: [GitPull]?
    @ObservationIgnored private var allSeen: GitHubSnapshot?

    private var listed: Listed {
        let all: [GitPull]
        if view == .allRepos || scopedToRepository {
            let seen = app.githubAllSnapshot
            if seen != allSeen { allSeen = seen; allCache = nil; listCache = nil }
            all = view == .allRepos ? allRepoPulls : Self.union(derived.all, allRepoPulls)
        } else {
            all = derived.all
        }
        _ = view; _ = query; _ = repository; _ = toggled; _ = sort; _ = feedFilter
        if let listCache { return listCache }
        let made = Self.listed(all, view: view, query: query, repository: repository, sort: sort, toggled: toggled, filter: feedFilter,
                               notes: notes(of: all), events: events, seenAt: seenAt, logins: logins, now: Date())
        listCache = made
        return made
    }

    /// Everything the list shows, worked out from plain inputs.
    nonisolated static func listed(_ all: [GitPull], view: GitView, query: String, repository: String?, sort: GitSort,
                                   toggled: Set<GitGroupKind>, filter: GitFeedFilter, notes: [String: GitHarnessNote],
                                   events: [GitEvent], seenAt: Date?, logins: [String], now: Date) -> Listed {
        let sections = Self.sections(all, view: view, query: query, repository: repository)
        let kept = all.filter { p in
            GitInbox.matches(p, query: query) && (repository.map { p.pr.repository.caseInsensitiveCompare($0) == .orderedSame } ?? true)
        }
        let groups = GitGroups.groups(all, in: view, query: query, repository: repository, sort: sort)
        let harness = all.compactMap { p in notes[p.id].flatMap { GitFeed.harnessEntry(p, note: $0) } }
        let every = GitFeed.entries(events: events, harness: harness)
        let shown = GitFeed.filtered(every, filter)
        let facts = GitStoryFacts(now: now, seenAt: seenAt, logins: logins, events: events, harness: notes)
        let stories = Dictionary(groups.flatMap(\.pulls).map { ($0.id, GitStory.story($0, facts)) }, uniquingKeysWith: { first, _ in first })
        let order: [String]
        if view == .changed {
            // A pull request the list no longer holds cannot be picked.
            let known = Set(all.map(\.id))
            var seen = Set<String>()
            order = shown.map(\.pullID).filter { known.contains($0) && seen.insert($0).inserted }
        } else {
            order = GitGroups.order(groups, toggled: toggled)
        }
        return Listed(sections: sections, groups: groups, order: order, count: GitInbox.count(kept, in: view), stories: stories,
                      entries: shown, days: GitFeed.days(shown, seenAt: seenAt, now: now), feedCounts: GitFeed.counts(every),
                      unseen: GitFeed.unseen(every, seenAt: seenAt, now: now), newest: every.first?.at)
    }

    /// Every pull request the last poll read, with what Luna knows on top.
    var pulls: [GitPull] { derived.all }
    /// The list the view is over: every repository's for All repos; for a repository (the sidebar's or the Filter's)
    /// every open pull request read there, the inbox's and the rest; else the inbox's.
    var shownPulls: [GitPull] {
        if view == .allRepos { return allRepoPulls }
        return scopedToRepository ? Self.union(derived.all, allRepoPulls) : derived.all
    }

    /// A repository is picked, in the sidebar or the Filter: its list is every open pull request in it, not the inbox's.
    private var scopedToRepository: Bool {
        if case .repository = view { return true }
        return repository != nil
    }

    /// The inbox's pull requests, then the rest of every repository's, each once (the inbox's as it is: it knows
    /// what asks you).
    nonisolated static func union(_ inbox: [GitPull], _ every: [GitPull]) -> [GitPull] {
        let ids = Set(inbox.map(\.id))
        return inbox + every.filter { !ids.contains($0.id) }
    }
    /// All repos' count in the sidebar.
    var allCount: Int { allRepoPulls.count }
    /// A row of the list shown, by id.
    func pull(_ id: String?) -> GitPull? { shownPulls.first { $0.id == id } ?? derived.all.first { $0.id == id } }
    /// How many sit in each group (the sidebar's counts).
    var counts: [GitSplit: Int] { derived.counts }
    /// The sidebar's counts by group.
    var groupCounts: [GitGroupKind: Int] { derived.groupCounts }
    /// The switch's badge.
    var needsYou: Int { derived.needsYou }
    /// The list as groups, in the study's order.
    var groups: [GitGroup] { listed.groups }
    /// By pull request id, for the groups' rows.
    var stories: [String: GitRowStory] { listed.stories }
    /// What changed, filtered.
    var feedEntries: [GitFeedEntry] { listed.entries }
    var feedDays: [GitFeedDay] { listed.days }
    var feedCounts: [GitFeedFilter: Int] { listed.feedCounts }
    var unseen: Int { listed.unseen }
    /// The Harness's task on each pull request, by pull request id.
    var harnessNotes: [String: GitHarnessNote] { notes(of: shownPulls) }
    var seenAt: Date? {
        #if APPSTORE
        nil
        #else
        machine.github.seenAt
        #endif
    }
    var keepsActivity: Bool {
        #if APPSTORE
        false
        #else
        machine.github.keepsActivity
        #endif
    }
    var events: [GitEvent] {
        #if APPSTORE
        []
        #else
        machine.github.events
        #endif
    }

    /// Git's screen is the Harness page: no machine, or one that can't be used. The side panel closes then.
    var gated: Bool {
        #if APPSTORE
        true
        #else
        Self.gate(hasMachine: Self.hasMachine, status: machine.status, problem: machine.problem)
        #endif
    }

    /// What a row's story is worked out from.
    func storyFacts(now: Date) -> GitStoryFacts {
        GitStoryFacts(now: now, seenAt: seenAt, logins: logins, events: events, harness: harnessNotes)
    }

    /// Your logins, the first account's first.
    private var logins: [String] {
        #if APPSTORE
        []
        #else
        var out: [String] = []
        for login in machine.github.readers.compactMap(\.login) + [app.githubSnapshot?.login].compactMap({ $0 })
        where !out.contains(where: { $0.caseInsensitiveCompare(login) == .orderedSame }) {
            out.append(login)
        }
        return out
        #endif
    }

    /// Reads what the caches depend on, so a view that reads the list sees the machine's changes.
    private func touchMachine() {
        #if !APPSTORE
        _ = machine.github.events
        _ = machine.github.seenAt
        _ = machine.github.tasks
        _ = machine.github.readers
        #endif
    }

    private func notes(of pulls: [GitPull]) -> [String: GitHarnessNote] {
        #if APPSTORE
        [:]
        #else
        var out: [String: GitHarnessNote] = [:]
        for p in pulls {
            if let job = p.pr.machine?.job, let task = machine.github.tasks[job.id], let note = Self.note(task, job: job) { out[p.id] = note }
        }
        return out
        #endif
    }
    /// The sidebar's repositories, most pull requests first.
    var repositories: [GitRepository] { derived.repositories }
    /// The list as shown: the view, narrowed by the search and the Filter.
    var sections: [GitSection] { listed.sections }
    /// The rows the arrows walk, top to bottom.
    var order: [String] { listed.order }
    /// The band's count for what is shown.
    var shownCount: Int { listed.count }

    /// The pull request picked, while it is shown: one the search, the
    /// Filter or a folded section hides is no pick, so no key acts on it.
    var pick: GitPull? {
        guard let selected, order.contains(selected) else { return nil }
        return pull(selected)
    }

    private func pullsChanged() {
        pullsCache = nil
        allCache = nil
        listCache = nil
    }

    /// The search, the Filter, the view or a section changed: a pick they
    /// hide moves to the first row shown.
    private func listChanged() {
        listCache = nil
        if let s = selected, !order.contains(s) { selected = order.first }
        if let r = review, r.pull != selected { review = nil }
    }

    /// The snapshot is about to change: the list is worked out again at its
    /// next read.
    private func watchSnapshot() {
        guard !watching else { return }
        watching = true
        withObservationTracking {
            _ = app.githubSnapshot
            _ = app.githubAllSnapshot
            touchMachine()
        } onChange: { [weak self] in
            // IslandState is the main actor's: its changes, and so this, happen there.
            MainActor.assumeIsolated {
                guard let self else { return }
                self.watching = false
                self.pullsChanged()
                Task { @MainActor [weak self] in self?.snapshotLanded() }
            }
        }
    }

    private func snapshotLanded() {
        let state = app
        // All repos' list is gone (the machine off): Needs you, not an empty view.
        if view == .allRepos, state.githubAllSnapshot == nil { view = .needsYou }
        // An account's list, and the machine no longer reads with it (or at all).
        if case .account(let id) = view, !machineReads(account: id) { view = .needsYou }
        // Merged or closed here: forgotten once GitHub stops listing them.
        if let snapshot = state.githubSnapshot {
            let every = [snapshot, state.githubAllSnapshot].compactMap { $0 }
            let listed = Set(every.flatMap { $0.myPullRequests + $0.reviewRequests }.map(\.id))
            let still = hidden.intersection(listed)
            if still != hidden { hidden = still }
        }
        if let s = selected, !order.contains(s) { selected = order.first }
        watchSnapshot()
    }

    /// Whether the machine still reads with this account.
    private func machineReads(account id: String) -> Bool {
        #if APPSTORE
        false
        #else
        machine.github.readers.contains { $0.id == id }
        #endif
    }

    // MARK: Pure rules

    /// Whether a Luna machine is Luna's GitHub: Git, Pulls and every reader of its lists draw what it says.
    /// With none they ask for one ("Connect a Harness"), never a local fallback.
    @MainActor static var hasMachine: Bool {
        #if APPSTORE
        false
        #else
        MachineConnection.shared.isSetUp
        #endif
    }

    /// Whether this build can run Git's actions: the App Store build has no machine, so nothing to ask.
    /// The Harness runs on this Mac, so its checkouts are this Mac's folders: Show in Finder and New session here.
    var harnessOnThisMac: Bool {
        #if APPSTORE
        false
        #else
        (try? machine.client.endpoint.get())?.isLoopback == true
        #endif
    }

    nonisolated static var directBuild: Bool {
        #if APPSTORE
        false
        #else
        true
        #endif
    }

    /// The list as shown: the view, narrowed by the search and the Filter.
    nonisolated static func sections(_ pulls: [GitPull], view: GitView, query: String, repository: String?) -> [GitSection] {
        let kept = pulls.filter { p in
            GitInbox.matches(p, query: query)
                && (repository.map { p.pr.repository.caseInsensitiveCompare($0) == .orderedSame } ?? true)
        }
        return GitInbox.sections(kept, in: view)
    }

    /// Whether a section shows its rows: its default, unless the user toggled it.
    nonisolated static func isOpen(_ s: GitSection, toggled: Set<GitGroupKind>) -> Bool {
        let kind = GitGroupKind(s.split)
        return s.folded ? toggled.contains(kind) : !toggled.contains(kind)
    }

    /// The rows the arrows walk: every open section's, top to bottom.
    nonisolated static func order(_ sections: [GitSection], toggled: Set<GitGroupKind>) -> [String] {
        sections.filter { isOpen($0, toggled: toggled) }.flatMap { $0.pulls.map(\.id) }
    }

    /// The next row up or down from `current`; the first when none is picked.
    nonisolated static func step(_ ids: [String], from current: String?, by delta: Int) -> String? {
        guard !ids.isEmpty else { return nil }
        guard let current, let i = ids.firstIndex(of: current) else { return delta < 0 ? ids.last : ids.first }
        return ids[min(ids.count - 1, max(0, i + delta))]
    }

    #if !APPSTORE
    /// The Gate rule `HarnessGate` shows the Harness page by: no machine, or a connection that can't be used.
    static func gate(hasMachine: Bool, status: MachineConnection.Status, problem: HarnessUnavailable.Problem?) -> Bool {
        guard hasMachine else { return true }
        let connection: HarnessUnavailable.Connection = switch status {
        case .off: .off
        case .connecting: .connecting
        case .live: .live
        case .down: .down
        }
        return HarnessUnavailable.reason(.init(isSetUp: true, connection: connection, problem: problem)) != nil
    }

    /// The Harness's task on a pull request, in the words a row and the feed need. Nil when it has nothing to say.
    nonisolated static func note(_ task: MachineTask, job: MachinePullFacts.Job) -> GitHarnessNote? {
        let at = MachineGitHub.date(task.updatedAt)
        if task.state == "awaiting_ship", let draft = task.gate?.review {
            let verdict: String? = switch draft.event {
            case .approve: "approve"
            case .requestChanges: "request changes"
            case .comment: "comment"
            case .unknown: nil
            }
            return GitHarnessNote(stage: .reviewReady, verdict: verdict, comments: draft.comments.count, spentUsd: task.spentUsd, at: at)
        }
        if task.isStuck { return GitHarnessNote(stage: .stuck, why: task.reason, spentUsd: task.spentUsd, at: at) }
        if job.waits { return GitHarnessNote(stage: .waits, why: task.reason, spentUsd: task.spentUsd, at: at) }
        if job.isWorking { return GitHarnessNote(stage: .working, spentUsd: task.spentUsd, at: at) }
        return nil
    }
    #endif

    /// The board ticket a pull request is: the one whose session or branch the machine says has its link.
    nonisolated static func ticket(for pr: GitHubPullRequest, in board: Board) -> BoardTask? {
        board.tasks.first { $0.pullRequest?.url == pr.url }
    }

    /// The inspector's ticket card for a pull request.
    nonisolated static func ticketCard(for pr: GitHubPullRequest, in board: Board) -> GitTicketCard? {
        guard let t = ticket(for: pr, in: board) else { return nil }
        return GitTicketCard(id: t.id, label: board.displayId(of: t) ?? t.title,
                             stage: BoardLogic.stage(of: t).name, title: t.title)
    }

    // MARK: Showing

    /// Shows a pull request by its link: its group's view if the inbox would
    /// fold it, picked. False when the poll has not read it.
    @discardableResult
    func show(url: URL) -> Bool {
        guard let p = pulls.first(where: { $0.pr.url == url }) else { return false }
        query = ""
        if repository.map({ p.pr.repository.caseInsensitiveCompare($0) != .orderedSame }) ?? false { repository = nil }
        let elsewhere: Bool = switch view {
        case .needsYou: false
        case .allRepos, .harness, .changed: true
        case .split(let s): s != p.split
        case .repository(let r): p.pr.repository.caseInsensitiveCompare(r) != .orderedSame
        case .account(let id): p.pr.machine?.account != .id(id)
        }
        if elsewhere { view = .needsYou }
        // Its section open, whichever way it was.
        let kind = GitGroups.kind(of: p)
        if view == .needsYou && !kind.needsMe { toggled.insert(kind) } else { toggled.remove(kind) }
        selected = p.id
        return true
    }

    // MARK: Merged or closed from here

    /// Merged or closed from here: off the list now.
    func gone(_ pull: String) {
        hidden.insert(pull)
        if selected == pull { selected = order.first }
        if review?.pull == pull { review = nil }
    }

    // MARK: The review

    /// The files marked viewed, for the pull request at its head; in memory only.
    func viewed(of pull: GitPull) -> Set<String> { viewedMarks[Self.viewedKey(pull)] ?? [] }

    func toggleViewed(_ path: String, of pull: GitPull) {
        let key = Self.viewedKey(pull)
        var marks = viewedMarks[key] ?? []
        if !marks.insert(path).inserted { marks.remove(path) }
        viewedMarks[key] = marks
    }

    /// A new head starts with none viewed.
    private static func viewedKey(_ pull: GitPull) -> String { "\(pull.id)@\(pull.pr.machine?.head ?? "")" }

    private func firstToReview(_ pull: GitPull) -> String? {
        let paths = files(pull)
        let seen = viewed(of: pull)
        return paths.first { !seen.contains($0) } ?? paths.first
    }

    /// The pick's review, on the file asked, else its first file not viewed.
    func openReview(path: String? = nil) {
        guard let pull = pick else { return }
        review = GitReviewPlace(pull: pull.id, path: path ?? firstToReview(pull), line: nil)
    }

    /// From elsewhere: picks the pull request (as `show(url:)` does) and opens its review.
    func review(_ id: String, path: String?, line: GitLineAnchor? = nil) {
        guard let p = pull(id) else { return }
        if !show(url: p.pr.url) { selected = p.id }
        review = GitReviewPlace(pull: p.id, path: path ?? firstToReview(p), line: line)
    }

    /// Back to the list, the pick kept.
    func closeReview() { review = nil }

    func showFile(_ path: String) {
        guard review != nil else { return }
        review?.path = path
        review?.line = nil
    }

    func setLine(_ anchor: GitLineAnchor?) { review?.line = anchor }

    /// The next pull request of `order`; the review follows it, on its first file not viewed.
    func stepPull(by delta: Int) {
        guard review != nil, let next = Self.step(order, from: selected, by: delta), next != selected, let p = pull(next) else { return }
        selected = next
        review = GitReviewPlace(pull: next, path: firstToReview(p), line: nil)
    }

    /// Mark all seen: the newest entry's time goes to the machine. Never in the test host.
    func markSeen() async {
        #if !APPSTORE
        guard !HookServer.isTestHost, let newest = listed.newest else { return }
        // A mark the machine did not take leaves the entries new, so the person can press it again.
        _ = await machine.github.markSeen(newest)
        #endif
    }

    // MARK: Reading

    /// Refresh: the machine polls now, and All repos asks it for every repo.
    func refresh() {
        guard !refreshing, !HookServer.isTestHost else { return }
        #if !APPSTORE
        refreshing = true
        readStarted = true
        let all = view == .allRepos
        Task {
            let came = all ? await machine.github.refreshAll() : await machine.github.refresh()
            // A refusal is said by the offline card, in the machine's words.
            if case .refused(let why) = came { app.githubError = why }
            refreshing = false
            readStarted = false
        }
        #endif
    }
}
