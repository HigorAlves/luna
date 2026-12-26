import Foundation
import LunaMachine
import Observation

/// Jira's state in Luna's window: what the list shows (a view, a search, a
/// project), the issue picked, and the reads the window makes itself: the
/// intake's matches (when Jira opens and on Refresh), an issue looked up by
/// its key, and the picked issue read whole when only its ticket's link
/// knew it. Your issues are `JiraStore`'s five-minute read; nothing here
/// polls or keeps a timer, and nothing is read in the test host.
///
/// Issue text is held while shown and never stored: the intake's, a looked
/// up issue's and the picked one's are in memory only, and a looked up
/// issue goes when its view is left.
@MainActor
@Observable
final class JiraWindow {
    static let shared = JiraWindow(jira: .shared, live: !HookServer.isTestHost)

    /// The sidebar's pick. Leaving the found issue's view lets it go.
    var view: JiraView = .assigned {
        didSet {
            guard view != oldValue else { return }
            if oldValue == .found, view != .found { found = nil; hits = [] }
        }
    }
    /// The issue picked (its key).
    var selected: String?
    /// What is typed in "Key or text".
    var query = ""
    /// The sections the user opened or folded against their default.
    var toggled: Set<JiraSectionKind> = []
    /// Each view's grouping, Luna's work unless the person picked Jira status there. In memory only.
    private(set) var groupings: [JiraView: JiraGrouping] = [:]
    /// The groups the person opened or folded against their default.
    var groupToggled: Set<JiraGroupKind> = []
    var feedFilter: JiraFeedFilter = .all
    /// The Filter's Jira project key, or nil for every one.
    var project: String?
    /// The machine's site shown, or nil for all of them.
    var site: String?
    /// What the projects' intakes matched at the machine's last read, on the board or not.
    var intake: [JiraIssue] {
        previewIntake ?? jira.machineReads?.intake ?? []
    }
    /// An intake was read since Jira was set up.
    var intakeRead: Bool { previewIntake != nil || jira.machineReads?.readAt != nil }
    @ObservationIgnored private var previewIntake: [JiraIssue]?
    /// The issue the search looked up by its key, or the one just made.
    private(set) var found: JiraIssue?
    /// What a search found on the machine's sites, held while shown.
    private(set) var hits: [JiraIssue] = []
    /// The picked issue, read whole: only its ticket's link knew it.
    private(set) var detail: JiraIssue?
    /// Why the picked issue could not be read whole, in the machine's words: said where its description goes, never an empty space.
    private(set) var detailFailure: (id: String, words: String)?
    /// A key is being looked up.
    private(set) var looking = false
    /// Why the last look-up failed, in Jira's words.
    var lookFailure: String?
    /// Refresh is reading.
    private(set) var refreshing = false
    /// The person asked for the read under way (R, Refresh, Read again): the pill shows it. The Harness's own reads stay quiet.
    private(set) var readStarted = false
    /// The issue the Comment in Jira sheet is open on, from the inspector's button or c.
    var commenting: JiraIssue?
    /// The issue the Move sheet is open on (the machine's Jira only).
    var moving: JiraIssue?
    /// The New issue sheet is up, from the band's button or n.
    var creating = false
    /// The issue the Import sheet is open on, from the inspector's
    /// button, the row's Import or i.
    var importing: JiraIssue?
    /// The issue Import reads now, and the last read that failed: said on its row and in the inspector, never under the search.
    private(set) var importReading: String?
    private(set) var importFailure: JiraFailure?

    @ObservationIgnored private let jira: JiraStore
    @ObservationIgnored private let live: Bool
    @ObservationIgnored private let board: () -> Board
    @ObservationIgnored private var opened = false

    /// `live` false: never reads Jira by itself (the test host).
    init(jira: JiraStore, live: Bool, boards: BoardStore = .shared, board: (() -> Board)? = nil) {
        self.jira = jira
        self.live = live
        self.board = board ?? { boards.board }
    }

    // MARK: The list

    /// The account's zone, where a due date's day ends; this Mac's until Jira says.
    var timeZone: TimeZone {
        jira.machineReads?.sites.first?.account?.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current
    }

    /// The issue's own site's account: whose its zone and its comments are.
    func account(of issue: JiraIssue) -> JiraAccount? {
        jira.machineReads?.site(issue.site)?.account
    }

    /// Where the issue's due day ends.
    func timeZone(of issue: JiraIssue) -> TimeZone {
        issue.site.flatMap { jira.machineReads?.site($0)?.zone } ?? timeZone
    }

    /// The issue's site as a row says it, only where two meet.
    func siteTag(of issue: JiraIssue) -> String? {
        guard let reads = jira.machineReads, reads.mixes, let site = issue.site else { return nil }
        return JiraMachineWords.tag(site, among: reads.sites.map(\.site))
    }

    /// What the list is worked out from, now.
    func inputs(board: Board? = nil) -> JiraInputs {
        JiraInputs(assigned: jira.assigned, doneThisWeek: jira.doneThisWeek, intake: intake, found: found, hits: hits,
                   zones: (jira.machineReads?.sites ?? []).reduce(into: [:]) { if let zone = $1.zone { $0[$1.site] = zone } },
                   board: board ?? self.board())
    }

    /// The list as shown and the rows the arrows walk.
    struct Listed {
        /// Jira's status categories.
        let sections: [JiraSection]
        /// The groups' open rows; in What changed, the filtered entries' ids.
        let order: [String]
        let rows: [JiraIssueItem]
        var groups: [JiraGroup] = []
        /// By row id.
        var stories: [String: JiraRowStory] = [:]
        var grouping: JiraGrouping = .luna
        var offersGrouping = false
        /// Filtered.
        var entries: [JiraFeedEntry] = []
        var days: [JiraFeedDay] = []
        var filterCounts: [JiraFeedFilter: Int] = [:]
        var band = JiraBandFacts()
    }

    func listed(board: Board? = nil, now: Date = Date()) -> Listed {
        let board = board ?? self.board()
        let inputs = inputs(board: board)
        let rows = JiraInbox.rows(view, inputs, now: now, timeZone: timeZone)
        // What was searched for on the machine is what is shown.
        let narrows = view == .found ? "" : query
        let sections = JiraInbox.sections(rows, view: view, query: narrows, project: project, site: site)
        let facts = storyFacts(board: board, now: now)
        let by = grouping(of: view)
        let groups = JiraGroups.groups(view, rows: rows, grouping: by, facts: facts, query: narrows, project: project, site: site)
        let all = feed(inputs, now: now)
        let entries = JiraFeed.filtered(all, feedFilter)
        let order = view == .changed ? entries.map(\.id) : JiraGroups.order(groups, toggled: groupToggled)
        return Listed(sections: sections, order: order, rows: rows, groups: groups,
                      stories: Dictionary(rows.map { ($0.id, JiraStory.story($0, facts)) }, uniquingKeysWith: { first, _ in first }),
                      grouping: by, offersGrouping: JiraGroups.offersGrouping(view),
                      entries: view == .changed ? entries : [],
                      days: view == .changed ? JiraFeed.days(entries, seenAt: seenAt, now: now) : [],
                      filterCounts: view == .changed ? JiraFeed.counts(all) : [:],
                      band: bandFacts(view, rows: rows, facts: facts, feed: all))
    }

    /// The row picked, while it is shown: one the search, the Filter or a
    /// folded group hides is no pick, so no key acts on it. In What changed
    /// the pick is an entry: its issue is the row the window knows, else one made from the entry.
    func pick(in listed: Listed) -> JiraIssueItem? {
        guard let selected, listed.order.contains(selected) else { return nil }
        if view == .changed {
            guard let entry = listed.entries.first(where: { $0.id == selected }), let id = entry.issueId, let key = entry.key else { return nil }
            if let row = listed.rows.first(where: { $0.id == id }) { return row }
            let site = id.dropLast(key.count + 1)
            return JiraIssueItem(issue: JiraIssue(key: key, url: "", summary: entry.text, description: "", site: site.isEmpty ? nil : String(site), isWhole: false), ticket: nil)
        }
        return listed.groups.lazy.flatMap(\.rows).first { $0.id == selected }
    }

    // MARK: Groups, the feed and the seen mark

    func grouping(of view: JiraView) -> JiraGrouping { groupings[view] ?? .luna }

    /// The current view's grouping.
    func setGrouping(_ grouping: JiraGrouping) { groupings[view] = grouping }

    func isOpen(_ group: JiraGroup) -> Bool { JiraGroups.isOpen(group, toggled: groupToggled) }

    func toggle(_ kind: JiraGroupKind) {
        if !groupToggled.insert(kind).inserted { groupToggled.remove(kind) }
    }

    /// Jira's screen is the Harness page: no machine, or its connection is down. The inspector closes then.
    var gated: Bool { !jira.hasMachine() || jira.machine?.gated == true }

    /// Where the person last looked, as the machine keeps it.
    var seenAt: Date? { jira.machineReads?.seenAt }

    /// What a row's story is worked out from.
    func storyFacts(board: Board, now: Date) -> JiraStoryFacts {
        let reads = jira.machineReads
        return JiraStoryFacts(board: board, projects: reads?.projects ?? [:], sites: reads?.sites ?? [], seenAt: seenAt, now: now,
                              zones: (reads?.sites ?? []).reduce(into: [:]) { if let zone = $1.zone { $0[$1.site] = zone } },
                              timeZone: timeZone, importing: importReading, importFailure: importFailure)
    }

    /// The sidebar's six counts: the groups' counts, and What changed's unseen entries. Zero when gated or not set up.
    func counts(board: Board, now: Date) -> [JiraView: Int] {
        guard !gated, jira.isSetUp else { return Dictionary(uniqueKeysWithValues: JiraView.shown.map { ($0, 0) }) }
        let inputs = inputs(board: board)
        var counts = JiraGroups.counts(inputs, facts: storyFacts(board: board, now: now))
        counts[.changed] = JiraFeed.unseen(feed(inputs, now: now), seenAt: seenAt, now: now)
        return counts
    }

    /// The Needs you count, for the mode switch's badge.
    func needsYou(board: Board, now: Date) -> Int { counts(board: board, now: now)[.needs] ?? 0 }

    /// Mark all seen: the newest entry's time goes to the machine. Never in the test host.
    func markSeen() async {
        guard live, let machine = jira.machine, let newest = feed(inputs(), now: Date()).first?.at else { return }
        // A mark the machine did not take leaves the entries new, so the person can press it again.
        try? await machine.markSeen(newest)
    }

    /// The picked feed entry's issue, in a list that holds it (↩ in What changed).
    func openPickedEntry(board: Board) {
        guard view == .changed, let id = listed(board: board).entries.first(where: { $0.id == selected })?.issueId else { return }
        // What changed holds every row, so show(key:) would stay here: leave first.
        view = .assigned
        show(key: id)
    }

    private func feed(_ inputs: JiraInputs, now: Date) -> [JiraFeedEntry] {
        JiraFeed.entries(activity: jira.machineReads?.activity ?? [], rows: JiraInbox.rows(.changed, inputs, now: now, timeZone: timeZone))
    }

    private func bandFacts(_ view: JiraView, rows: [JiraIssueItem], facts: JiraStoryFacts, feed: [JiraFeedEntry]) -> JiraBandFacts {
        let open = rows.filter { JiraInbox.section(of: $0.issue) != .done }
        let needs = open.map { JiraStory.need($0, ticket: facts.ticket(of: $0)) }
        let due = JiraGroups.groups(.dueThisWeek, rows: rows, grouping: .luna, facts: facts)
        func count(_ kind: JiraGroupKind) -> Int { due.first { $0.kind == kind }?.rows.count ?? 0 }
        let noTicket = open.filter { $0.ticket == nil && facts.ticket(of: $0) == nil }
        var band = JiraBandFacts()
        band.open = open.count
        band.sites = jira.machineReads?.sites.count ?? 0
        band.onBoard = open.count - noTicket.count
        band.refused = needs.filter { $0 == .refused }.count
        band.waiting = needs.filter { $0 == .waiting }.count
        band.triage = needs.filter { $0 == .triage }.count
        band.needs = needs.compactMap { $0 }.count
        band.matched = rows.count
        band.inIntake = open.filter { $0.ticket?.stage == .intake }.count
        band.brief = noTicket.filter { $0.issue.lastEvent?.kind == .intakeBrief }.count
        band.tickets = rows.count
        band.running = open.filter { JiraStory.run(of: facts.ticket(of: $0)) == .work }.count
        band.overdue = count(.overdue)
        band.dueToday = count(.today)
        band.due = band.overdue + band.dueToday + count(.week)
        band.changed = JiraFeed.unseen(feed, seenAt: seenAt, now: facts.now)
        band.seenAt = seenAt
        band.keepsActivity = jira.machineReads?.keepsActivity ?? true
        return band
    }

    /// The pick moved to the first row when what it was is no longer shown.
    func settle(_ order: [String]) {
        if let s = selected, order.contains(s) { return }
        selected = order.first
    }

    /// The board project names for the sidebar's projects: Jira key, Jira
    /// name, board project, in the board's order.
    func projects(board: Board? = nil) -> [JiraWindowProject] {
        (board ?? self.board()).projects.filter { !$0.archived }.compactMap { p in
            let s = jira.settings(for: p.id)
            guard s.isLinked else { return nil }
            return JiraWindowProject(key: s.projectKey, name: s.projectKey, project: p.name, site: s.site, hue: p.hue)
        }
    }

    /// Why nothing can be sent to Jira now; nil when it can.
    var offline: String? { jira.machine.map(\.offline) ?? JiraMachineWords.unreachable }

    // MARK: Opening and reading

    /// Jira opened in the window; the intakes are the store's loop's to read.
    func open() {
        opened = true
    }

    /// The window closed: what was looked up goes.
    func close() {
        opened = false
        if view == .found { view = .assigned }
        found = nil
        hits = []
        detail = nil
        detailFailure = nil
    }

    /// Refresh: the machine reads your issues and the intake again, now.
    func refresh() async {
        guard live, !refreshing else { return }
        refreshing = true
        readStarted = true
        defer {
            refreshing = false
            readStarted = false
        }
        await jira.pollNow()
    }

    /// The issue the inspector shows. Not `selected`: in What changed, `selected` is a feed entry's id, and
    /// an answer for an issue the inspector has left must be dropped.
    @ObservationIgnored private var inspected: String?

    /// The picked issue read whole when only a ticket's link knew it; one
    /// already read, or a read under way for it, is left.
    func loadDetail(_ key: String) async {
        inspected = key
        if detail?.id != key { detail = nil }
        // Read whole on each pick, even one a list holds: a search may carry
        // a cut-down comment list. Only on the user's pick, never polled.
        guard live, detail?.id != key else { return }
        if detailFailure?.id != key { detailFailure = nil }
        guard let ref = JiraRef(id: key), let machine = jira.machine else { return }
        do {
            let issue = try await machine.issue(ref)
            guard inspected == key else { return }
            detail = issue
            detailFailure = nil
        } catch {
            guard inspected == key else { return }
            detailFailure = (key, JiraMachineWords.words(error))
        }
    }

    /// The issue shown read again, after the user's comment, so the thread has it.
    func reread(_ key: String) async {
        guard inspected == key else { return }
        detail = nil
        await loadDetail(key)
    }

    /// The issue to show for a row: as read, else as read whole, else as its link knew it.
    func issue(for row: JiraIssueItem) -> JiraIssue {
        detail?.id == row.id ? detail ?? row.issue : row.issue
    }

    /// Import on it: read whole first, since a row of the machine's has no description, and a ticket must not get an empty one.
    func startImport(_ issue: JiraIssue) async {
        if issue.isWhole { importing = issue; return }
        if let detail, detail.id == issue.id { importing = detail; return }
        guard live, let ref = issue.ref, let machine = jira.machine else { return }
        importReading = issue.id
        importFailure = nil
        defer { if importReading == issue.id { importReading = nil } }
        do { importing = try await machine.issue(ref) } catch { importFailure = JiraFailure(id: issue.id, words: JiraMachineWords.words(error)) }
    }

    /// The issue as a write of the user's left it.
    func took(_ issue: JiraIssue) {
        jira.took(issue)
        if inspected == issue.id { detail = issue }
    }

    // MARK: Showing

    /// Shows an issue by its key, from the search's return or another part
    /// of Luna: picked in a view that holds it (this one first), its section
    /// open; looked up from Jira when none does.
    func show(key: String) {
        query = ""
        project = nil
        lookFailure = nil
        let board = self.board()
        let inputs = inputs(board: board)
        let views = [view] + JiraView.sidebar.filter { $0 != view }
        site = nil
        // A key alone, on two of the machine's sites: both are shown, and the user picks.
        if JiraRef(id: key) == nil {
            let named = Set(views.flatMap { JiraInbox.rows($0, inputs, now: Date(), timeZone: timeZone) }.filter { $0.issue.key == key }.map(\.id))
            if named.count == 1, let only = named.first { return show(key: only) }
            Task { await lookUp(key) }
            return
        }
        for v in views {
            let rows = JiraInbox.rows(v, inputs, now: Date(), timeZone: timeZone)
            guard let row = rows.first(where: { $0.id == key }) else { continue }
            view = v
            let kind = JiraInbox.section(of: row.issue)
            if kind == .done { toggled.insert(.done) } else { toggled.remove(kind) }
            let facts = storyFacts(board: board, now: Date())
            let groups = JiraGroups.groups(v, rows: rows, grouping: grouping(of: v), facts: facts)
            if let group = groups.first(where: { $0.rows.contains { $0.id == row.id } }) {
                if group.folded { groupToggled.insert(group.kind) } else { groupToggled.remove(group.kind) }
            }
            selected = row.id
            return
        }
        Task { await lookUp(key) }
    }

    /// The search's return: a key jumps to its issue; any other text only narrows.
    func submit() {
        if let key = JiraInbox.key(in: query) { return show(key: key) }
        // The machine searches every site for words too.
        let words = query.trimmingCharacters(in: .whitespaces)
        if words.count > 1 { Task { await search(words) } }
    }

    /// Reads one issue from the machine and shows it on its own, held while shown.
    func lookUp(_ key: String) async {
        guard let ref = JiraRef(id: key) else { return await search(key) }
        await ask { machine in
            let issue = try await machine.issue(ref)
            self.hits = []
            self.found = issue
            self.view = .found
            self.selected = issue.id
        }
    }

    /// Asks every site of the machine's; one answer is picked, several are shown.
    func search(_ words: String) async {
        await ask { machine in
            let found = try await machine.search(words, site: self.site)
            guard !found.isEmpty else {
                self.lookFailure = "No site has anything for “\(words)”."
                return
            }
            self.found = nil
            self.hits = found
            self.view = .found
            self.selected = found.first?.id
        }
    }

    private func ask(_ what: (any JiraMachine) async throws -> Void) async {
        guard live, let machine = jira.machine else { return }
        looking = true
        lookFailure = nil
        defer { looking = false }
        do { try await what(machine) } catch { lookFailure = JiraMachineWords.words(error) }
    }

    /// Makes an issue on one of the machine's sites, from the New issue sheet.
    func create(_ issue: MachineJiraNewIssue, key: String) async throws {
        guard live else { return }
        guard let machine = jira.machine else { throw JiraMachineRefusal(words: JiraMachineWords.unreachable) }
        let made = try await machine.create(issue, key: key)
        hits = []
        found = made
        view = .found
        selected = made.id
    }

    #if DEBUG
    /// Tests and snapshots: what the window's own reads would have left.
    func preview(intake: [JiraIssue]? = [], found: JiraIssue? = nil, hits: [JiraIssue] = [], detail: JiraIssue? = nil) {
        self.previewIntake = intake
        self.found = found
        self.hits = hits
        self.detail = detail
    }
    #endif
}

/// A Jira project set up for a board project, as the sidebar and New issue list it.
struct JiraWindowProject: Equatable, Identifiable {
    /// PLAT.
    var key: String
    /// Platform.
    var name: String
    /// The board project.
    var project: String
    /// The site it is on.
    var site: String?
    /// The board project's hue.
    var hue: Int? = nil
    var id: String { (site.map { $0 + "/" } ?? "") + key + "/" + project }
}
