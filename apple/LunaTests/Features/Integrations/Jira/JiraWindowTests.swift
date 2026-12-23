import Testing
import Foundation
import LunaMachine
@testable import Luna
import LunaCore
import LunaDesign
@testable import BuddyEngine

/// Jira in Luna's window, on the machine's reads: the mode switch, an issue asked for while the
/// window was closed, a key shown in the view that holds it or looked up.
@MainActor
struct JiraWindowTests {
    typealias F = JiraFixture
    private let machine = StubJiraMachine()

    private func make(assigned: [JiraIssue] = F.assigned, activity: [JiraActivityEntry] = [], seenAt: Date? = nil,
                      machine: (any JiraMachine)? = nil, live: Bool = true) -> (JiraWindow, JiraStore) {
        let jira = JiraStore()
        var reads = JiraMachineReads(sites: [JiraSiteFacts(site: "acme.atlassian.net")], assigned: assigned, doneThisWeek: F.done, state: .connected, readAt: F.now)
        reads.projects = [F.luna.id: F.platform, F.panda.id: JiraProjectSettings(projectKey: "PAN")]
        reads.activity = activity
        reads.seenAt = seenAt
        reads.keepsActivity = true
        jira.preview(reads, machine: machine ?? self.machine)
        let board = F.board
        return (JiraWindow(jira: jira, live: live, board: { board }), jira)
    }

    private func activity(_ id: String, _ key: String, ago: TimeInterval, by: JiraActivityBy = .machine) -> JiraActivityEntry {
        JiraActivityEntry(id: id, at: F.now.addingTimeInterval(-ago), site: "acme.atlassian.net", key: key, taskId: nil, kind: .moved, by: by,
                          text: "Luna moved \(key)", short: "Luna moved it", strong: nil, detail: nil, quote: nil, tone: .plain)
    }

    /// PLAT-430 carries a refused move, so it needs you.
    private var withRefused: [JiraIssue] {
        F.assigned.map { i in
            guard i.key == "PLAT-430" else { return i }
            var i = i
            i.ticketFacts = JiraTicketFacts(taskId: nil, state: "Build", stage: .build, blocked: JiraLink.Block(wanted: "Done", current: "To do", why: "No path"))
            return i
        }
    }

    // MARK: The mode

    @Test func jiraIsOneOfTheSwitchsModes() {
        let jira = AgentsView.modes(gitBadge: 3).first { $0.mode == .jira }
        #expect(jira != nil, "Jira is one of the modes")
        #expect(jira?.badge == nil)
    }

    @Test func theWindowOpensOnJiraWhenItWasAskedLast() {
        #expect(AgentsView.openingMode(.board, board: false, git: false, jira: true) == .jira)
        #expect(AgentsView.openingMode(.git, board: false, git: false, jira: false) == .git)
    }

    @Test func jiraAskedForIsKeptUntilTheWindowShowsIt() {
        let nav = BoardNavigator()
        #expect(!nav.takeJira())
        let asks = nav.jiraAsks
        nav.showJira()
        #expect(nav.jiraAsks == asks + 1 && nav.jiraPending)
        #expect(nav.takeJira(), "a window built afresh reads it as it appears")
        #expect(!nav.takeJira(), "once")

        nav.showJira()
        nav.show(task: UUID())
        #expect(!nav.takeJira(), "the board asked after: the board wins")
        nav.showJira()
        nav.showGit()
        #expect(!nav.takeJira() && nav.takeGit(), "Git asked after: Git wins")
        nav.showGit()
        nav.showJira()
        #expect(!nav.takeGit() && nav.takeJira(), "and the other way round")
    }

    // MARK: Showing a key

    @Test func aKeyIsShownInTheViewThatHoldsIt() {
        let (window, _) = make()
        window.query = "something"
        window.show(key: "acme.atlassian.net/PLAT-421")
        #expect(window.view == .assigned && window.selected == "acme.atlassian.net/PLAT-421" && window.query.isEmpty)

        window.toggled = []
        window.show(key: "acme.atlassian.net/PLAT-382")
        #expect(window.selected == "acme.atlassian.net/PLAT-382" && window.toggled.contains(.done), "Done opened to show it")
        #expect(window.pick(in: window.listed(now: F.now))?.issue.key == "PLAT-382")
    }

    @Test func anIntakeKeyIsShownInNewFromIntake() {
        let (window, _) = make()
        window.preview(intake: F.intake)
        window.show(key: "acme.atlassian.net/PLAT-440")
        #expect(window.view == .intake && window.selected == "acme.atlassian.net/PLAT-440")
    }

    @Test func aKeyNotReadIsLookedUpOnTheMachineAndHeldWhileShown() async {
        let (window, _) = make()
        machine.issues["acme.atlassian.net/PLAT-123"] = F.issue("PLAT-123", "Elsewhere", status: "Open", .new, type: "Task")
        await window.lookUp("acme.atlassian.net/PLAT-123")
        #expect(machine.asked == ["issue acme.atlassian.net/PLAT-123"])
        #expect(window.view == .found && window.found?.key == "PLAT-123" && window.selected == "acme.atlassian.net/PLAT-123")
        window.view = .assigned
        #expect(window.found == nil, "left, it is let go")
    }

    @Test func aFailedLookUpSaysWhyInTheMachinesWords() async {
        let (window, _) = make()
        await window.lookUp("acme.atlassian.net/PLAT-999")
        #expect(window.view == .assigned && window.found == nil)
        #expect(window.lookFailure == "Jira has no issue PLAT-999")
    }

    @Test func theSearchsReturnJumpsOnlyForAKey() {
        let (window, _) = make()
        window.view = .linked
        window.query = "codex"
        window.submit()
        #expect(window.query == "codex" && window.view == .linked, "one word only narrows")
        window.query = "pan-77"
        window.submit()
        #expect(window.view == .assigned && window.selected == "acme.atlassian.net/PAN-77")
    }

    // MARK: The window's reads

    @Test func theIntakeIsWhatTheMachineReadWithNoReadOfItsOwn() {
        let jira = JiraStore()
        let window = JiraWindow(jira: jira, live: true, board: { F.board })
        #expect(!window.intakeRead && window.intake.isEmpty)
        jira.preview(JiraMachineReads(sites: [JiraSiteFacts(site: "acme.atlassian.net")], intake: F.intake, state: .connected, readAt: F.now), machine: machine)
        #expect(window.intake.count == 3 && window.intakeRead)
        #expect(machine.asked.isEmpty, "the machine reads intakes, never the window")
    }

    @Test func nothingIsReadFromTheTestHostsWindow() async {
        let jira = JiraStore()
        jira.preview(nil, machine: machine)
        let window = JiraWindow(jira: jira, live: false, board: { F.board })
        await window.lookUp("acme.atlassian.net/PLAT-1")
        await window.loadDetail("acme.atlassian.net/PLAT-1")
        await window.refresh()
        #expect(machine.asked.isEmpty)
    }

    @Test func thePickedIssueIsReadWholeOnTheMachine() async {
        let (window, _) = make()
        machine.issues["acme.atlassian.net/PLAT-412"] = F.issue("PLAT-412", "Whole", status: "Open", .new, type: "Task")
        window.selected = "acme.atlassian.net/PLAT-412"
        await window.loadDetail("acme.atlassian.net/PLAT-412")
        #expect(window.detail?.summary == "Whole")
        await window.loadDetail("acme.atlassian.net/PLAT-405")
        #expect(window.detail == nil, "another pick lets it go")
    }

    @Test func aPickThatCannotBeReadSaysWhy() async {
        let (window, _) = make()
        window.selected = "acme.atlassian.net/PLAT-9"
        await window.loadDetail("acme.atlassian.net/PLAT-9")
        #expect(window.detail == nil)
        #expect(window.detailFailure?.id == "acme.atlassian.net/PLAT-9" && window.detailFailure?.words == "Jira has no issue PLAT-9", "said, not an empty space")
        machine.issues["acme.atlassian.net/PLAT-412"] = F.issue("PLAT-412", "Whole", status: "Open", .new, type: "Task")
        window.selected = "acme.atlassian.net/PLAT-412"
        await window.loadDetail("acme.atlassian.net/PLAT-412")
        #expect(window.detail?.summary == "Whole" && window.detailFailure == nil, "a pick that reads lets the last failure go")
    }

    @Test func aCommentPostedReadsThePickAgain() async {
        let (window, _) = make()
        let id = "acme.atlassian.net/PLAT-412"
        machine.issues[id] = F.issue("PLAT-412", "Whole", status: "Open", .new, type: "Task")
        window.selected = id
        await window.loadDetail(id)
        await window.loadDetail(id)
        #expect(machine.asked.filter { $0.hasPrefix("issue") }.count == 1, "the same pick is read once")
        await window.reread(id)
        #expect(machine.asked.filter { $0.hasPrefix("issue") }.count == 2, "after a comment, the thread is read again")
        await window.reread("acme.atlassian.net/PLAT-9")
        #expect(machine.asked.filter { $0.hasPrefix("issue") }.count == 2, "only the issue shown")
    }

    @Test func thePickSettlesOnTheFirstRowShown() {
        let (window, _) = make()
        window.selected = "nothing"
        window.settle(window.listed(now: F.now).order)
        #expect(window.selected == "acme.atlassian.net/PLAT-412")
    }

    @Test func theSidebarsProjectsAreTheSetUpOnes() {
        let (window, _) = make()
        #expect(Set(window.projects().map(\.key)) == ["PLAT", "PAN"])
        #expect(window.timeZone == .current, "this Mac's until the machine says who the account is")
    }

    // MARK: The groups

    @Test func eachViewKeepsItsOwnGroupingAndANewOneStartsOnLunasWork() {
        let (window, _) = make()
        #expect(window.grouping(of: .assigned) == .luna && window.grouping(of: .linked) == .luna)
        window.setGrouping(.jira)
        #expect(window.grouping(of: .assigned) == .jira, "set for the view shown")
        window.view = .linked
        #expect(window.grouping(of: window.view) == .luna, "another view starts on Luna's work")
        window.setGrouping(.luna)
        window.view = .assigned
        #expect(window.listed(now: F.now).grouping == .jira, "the first view's choice is kept")
    }

    @Test func assignedHasLunasGroupsAndTheArrowsWalkTheOpenOnes() {
        let (window, _) = make(assigned: withRefused)
        let listed = window.listed(now: F.now)
        #expect(listed.groups.map(\.kind).first == .needs && listed.groups.map(\.kind).suffix(3) == [.luna, .offBoard, .done])
        #expect(listed.groups.first?.rows.map(\.issue.key).contains("PLAT-430") == true)
        #expect(listed.offersGrouping)
        let open = listed.groups.filter(window.isOpen).flatMap { $0.rows.map(\.id) }
        #expect(listed.order == open && !open.isEmpty)
        #expect(GitStore.step(listed.order, from: listed.order[0], by: 1) == listed.order[1])
        #expect(listed.order.allSatisfy { !$0.contains("PLAT-38") }, "Done is folded")
        window.toggle(.done)
        #expect(window.listed(now: F.now).order.count == listed.order.count + 4, "opened, its rows are walked")
        window.toggle(.done)
        #expect(window.listed(now: F.now).order == listed.order)
        #expect(listed.stories["acme.atlassian.net/PLAT-412"]?.run != nil, "every row has its story")
    }

    @Test func showingAKeyOpensTheGroupThatHoldsIt() {
        let (window, _) = make()
        window.show(key: "acme.atlassian.net/PLAT-382")
        #expect(window.groupToggled.contains(.done) && window.toggled.contains(.done))
        #expect(window.pick(in: window.listed(now: F.now))?.issue.key == "PLAT-382")
    }

    @Test func theSidebarsProjectsCarryTheBoardProjectsHue() {
        let (window, _) = make()
        #expect(window.projects().first { $0.key == "PLAT" }?.hue == F.luna.hue)
    }

    // MARK: What changed

    @Test func whatChangedWalksItsFilteredEntries() {
        let (window, _) = make(activity: [activity("a1", "PLAT-412", ago: 7200), activity("a2", "PLAT-405", ago: 3600, by: .person)])
        window.view = .changed
        var listed = window.listed(now: F.now)
        #expect(listed.order == ["a2", "a1"] && listed.entries.map(\.id) == ["a2", "a1"], "newest first")
        #expect(listed.filterCounts[.all] == 2 && listed.filterCounts[.luna] == 1)
        window.feedFilter = .luna
        listed = window.listed(now: F.now)
        #expect(listed.order == ["a1"] && listed.filterCounts[.all] == 2, "the counts are of all of them")
    }

    @Test func aFeedPickIsTheRowTheWindowKnowsOrOneMadeFromTheEntry() {
        let (window, _) = make(activity: [activity("a1", "PLAT-412", ago: 7200), activity("a2", "PLAT-999", ago: 3600)])
        window.view = .changed
        window.selected = "a1"
        let known = window.pick(in: window.listed(now: F.now))
        #expect(known?.issue.key == "PLAT-412" && known?.ticket != nil && known?.issue.summary == F.assigned[0].summary)
        window.selected = "a2"
        let made = window.pick(in: window.listed(now: F.now))
        #expect(made?.id == "acme.atlassian.net/PLAT-999" && made?.issue.site == "acme.atlassian.net" && made?.ticket == nil)
        window.selected = "nothing"
        #expect(window.pick(in: window.listed(now: F.now)) == nil)
    }

    @Test func returnOnAnEntryShowsItsIssueInAList() {
        let (window, _) = make(activity: [activity("a1", "PLAT-405", ago: 3600)])
        window.view = .changed
        window.selected = "a1"
        window.openPickedEntry(board: F.board)
        #expect(window.view == .assigned && window.selected == "acme.atlassian.net/PLAT-405")
    }

    @Test func theSidebarCountsUnseenEntriesAndNeedsYou() {
        let (window, _) = make(assigned: withRefused, activity: [activity("a1", "PLAT-412", ago: 7200), activity("a2", "PLAT-405", ago: 3600)],
                               seenAt: F.now.addingTimeInterval(-5400))
        let counts = window.counts(board: F.board, now: F.now)
        #expect(counts[.changed] == 1, "one entry is newer than the seen mark")
        window.view = .needs
        let needing = window.listed(now: F.now).groups.flatMap(\.rows).count
        #expect(needing >= 1 && counts[.needs] == needing && window.needsYou(board: F.board, now: F.now) == needing)
    }

    @Test func nothingNeedsYouWhileJiraIsGated() {
        let (window, _) = make(assigned: withRefused)
        #expect(!window.gated)
        let gone = JiraStore()
        gone.preview(nil, machine: machine)
        let gated = JiraWindow(jira: gone, live: true, board: { F.board })
        #expect(gated.gated && gated.needsYou(board: F.board, now: F.now) == 0)
        #expect(gated.counts(board: F.board, now: F.now).values.allSatisfy { $0 == 0 })
    }

    @Test func theMachinesDownConnectionGatesJira() {
        let down = RecordingJiraMachine()
        down.isGated = true
        let (window, _) = make(machine: down)
        #expect(window.gated)
    }

    // MARK: The seen mark

    @Test func markSeenSendsTheNewestEntrysTime() async {
        let seen = RecordingJiraMachine()
        let (window, _) = make(activity: [activity("a1", "PLAT-412", ago: 7200), activity("a2", "PLAT-405", ago: 3600)], machine: seen)
        await window.markSeen()
        #expect(seen.marked == [F.now.addingTimeInterval(-3600)])
    }

    @Test func markSeenAsksNothingWithNoEntryOrInTheTestHost() async {
        let seen = RecordingJiraMachine()
        let (empty, _) = make(machine: seen)
        await empty.markSeen()
        let (quiet, _) = make(activity: [activity("a1", "PLAT-412", ago: 60)], machine: seen, live: false)
        await quiet.markSeen()
        #expect(seen.marked.isEmpty)
    }

    @Test func theSeenMarkIsTheMachinesRead() {
        let mark = F.now.addingTimeInterval(-60)
        let (window, _) = make(seenAt: mark)
        #expect(window.seenAt == mark)
    }

    // MARK: Reads

    @Test func aReadThePersonStartedIsMarkedWhileItRuns() async {
        let seen = RecordingJiraMachine()
        let (window, _) = make(machine: seen)
        var during: Bool?
        seen.onRefresh = { during = window.readStarted }
        #expect(!window.readStarted)
        await window.refresh()
        #expect(during == true && !window.readStarted, "set while the read runs, cleared when it ends")
    }

    @Test func importSaysItsReadOnTheWindowNotUnderTheSearch() async {
        let seen = RecordingJiraMachine()
        let (window, _) = make(machine: seen)
        var row = F.assigned[1]
        row.isWhole = false
        var during: String?
        seen.issues[row.id] = F.assigned[1]
        seen.onIssue = { during = window.importReading }
        await window.startImport(row)
        #expect(during == row.id && window.importReading == nil && window.importing?.id == row.id)
        #expect(!window.looking && window.lookFailure == nil && window.importFailure == nil)

        seen.issues = [:]
        await window.startImport(row)
        #expect(window.importFailure?.id == row.id && window.importFailure?.words == "Jira has no issue PLAT-405")
        #expect(window.lookFailure == nil && !window.looking, "never under the search")
        #expect(window.storyFacts(board: F.board, now: F.now).importFailure == window.importFailure)
    }

    @Test func aMoveIsOnTheRowAtOnce() {
        let (window, _) = make()
        var moved = F.assigned[1]
        moved.status = "In review"
        window.took(moved)
        #expect(window.listed(now: F.now).rows.first { $0.issue.key == "PLAT-405" }?.issue.status == "In review")
    }
}

/// A machine that says what it was asked, with hooks to look at the window while a call runs.
@MainActor
private final class RecordingJiraMachine: JiraMachine {
    var offline: String?
    var isGated = false
    var gated: Bool { isGated }
    var marked: [Date] = []
    var issues: [String: JiraIssue] = [:]
    var onRefresh: (() -> Void)?
    var onIssue: (() -> Void)?

    func markSeen(_ at: Date) async throws { marked.append(at) }
    func refresh() async { onRefresh?() }
    func issue(_ ref: JiraRef) async throws -> JiraIssue {
        onIssue?()
        guard let issue = issues[ref.id] else { throw MachineError.api(status: 404, code: "no_issue", message: "Jira has no issue \(ref.key)") }
        return issue
    }
    func search(_ text: String, site: String?) async throws -> [JiraIssue] { [] }
    func transitions(_ ref: JiraRef) async throws -> [MachineJiraTransition] { [] }
    func move(_ ref: JiraRef, transition: String, fields: [String: String], key: String) async throws -> JiraIssue { try await issue(ref) }
    func comment(_ markdown: String, on ref: JiraRef, key: String) async throws {}
    func issueTypes(site: String, project: String) async throws -> [String] { [] }
    func create(_ issue: MachineJiraNewIssue, key: String) async throws -> JiraIssue { throw CancellationError() }
    func link(_ ref: JiraRef, ticket: UUID) async throws {}
    func unlink(ticket: UUID) async throws {}
    func importIssue(_ ref: JiraRef, edit: JiraImportEdit, start: Bool, key: String) async throws -> JiraImported { throw CancellationError() }
    func finish(_ made: JiraImported, edit: JiraImportEdit, start: Bool) async -> JiraImported { made }
}
