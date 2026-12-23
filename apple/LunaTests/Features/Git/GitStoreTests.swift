import Testing
import Foundation
@testable import Luna
import LunaCore
import LunaMachine
import LunaDesign
@testable import BuddyEngine

/// Git in the window: the list narrowed by the search and the Filter, the
/// rows the arrows walk, the board ticket a pull request is, and a pull
/// request shown from elsewhere.
@MainActor
@Suite(.serialized, .tags(.serial))
struct GitStoreTests {
    private typealias T = GitInboxTests

    private var pulls: [GitPull] {
        [T.pull(T.pr(1, repo: "o/a", review: .approved, hoursAgo: 2)),
         T.pull(T.pr(2, repo: "o/b", checks: T.red, hoursAgo: 3)),
         T.pull(T.pr(3, repo: "o/a", checks: T.running)),
         T.pull(T.pr(4, repo: "o/a", author: "them"), asked: true)]
    }

    @Test func theListIsTheViewNarrowedByTheSearchAndTheFilter() {
        let all = GitStore.sections(pulls, view: .needsYou, query: "", repository: nil)
        #expect(all.map(\.split) == [.reviewRequested, .ciFailed, .readyToMerge, .ciRunning])
        #expect(GitStore.sections(pulls, view: .needsYou, query: "", repository: "O/B").flatMap(\.pulls).map(\.pr.number) == [2])
        #expect(GitStore.sections(pulls, view: .needsYou, query: "#3", repository: nil).map(\.split) == [.ciRunning])
    }

    @Test func theArrowsWalkTheOpenSectionsTopToBottom() {
        let sections = GitStore.sections(pulls, view: .needsYou, query: "", repository: nil)
        let id = { (n: Int) in "o/\(n == 2 ? "b" : "a")#\(n)" }
        #expect(GitStore.order(sections, toggled: []) == [id(4), id(2), id(1)], "review requested, CI failed, ready; CI running is folded")
        #expect(GitStore.order(sections, toggled: [.ciRunning]).count == 4, "a folded section opened")
        #expect(GitStore.order(sections, toggled: [.ciFailed]).count == 2, "an open section folded")
        #expect(GitStore.step(["a", "b", "c"], from: "b", by: 1) == "c")
        #expect(GitStore.step(["a", "b", "c"], from: "c", by: 1) == "c", "the last row stays")
        #expect(GitStore.step(["a", "b", "c"], from: "a", by: -1) == "a")
        #expect(GitStore.step(["a", "b", "c"], from: nil, by: 1) == "a" && GitStore.step(["a", "b"], from: "gone", by: -1) == "b")
        #expect(GitStore.step([], from: nil, by: 1) == nil)
    }

    @Test func aPullRequestIsTheTicketTheBoardMadeOfItOrLinksIt() {
        let pr = T.pr(212, repo: "acme/pandacode")
        var board = Board()
        var made = BoardTask(number: 9, title: "PR", columnId: BoardStage.verify.rawValue, order: 0)
        made.pullRequest = BoardPullRequest(number: pr.number, url: pr.url, state: .open, checks: .none, additions: 0, deletions: 0)
        board.tasks = [made]
        #expect(GitStore.ticket(for: pr, in: board)?.id == made.id)
        var linked = BoardTask(number: 3, title: "Mine", columnId: BoardStage.build.rawValue, order: 0)
        linked.pullRequest = BoardPullRequest(number: 212, url: pr.url, state: .open, checks: .passing, additions: 0, deletions: 0)
        board.tasks = [linked]
        #expect(GitStore.ticket(for: pr, in: board)?.id == linked.id)
        #expect(GitStore.ticket(for: T.pr(1), in: board) == nil)
    }

    @Test func showingAPullRequestPicksItAndOpensItsSection() {
        let state = IslandState.shared, git = GitStore.shared
        let saved = state.githubSnapshot
        defer { state.githubSnapshot = saved; git.view = .needsYou; git.selected = nil; git.toggled = []; git.repository = nil }
        let running = T.pr(3, repo: "o/a", checks: T.running), red = T.pr(2, repo: "o/b", checks: T.red)
        state.githubSnapshot = GitHubSnapshot(login: "me", myPullRequests: [running, red],
                                              myPullRequestCount: 2, reviewRequests: [], reviewRequestCount: 0)
        git.view = .split(.ciFailed); git.repository = "o/b"
        #expect(git.show(url: running.url))
        #expect(git.view == .needsYou && git.repository == nil && git.selected == running.id && git.toggled == [.ciRunning])
        #expect(git.needsYou == 1)
        #expect(!git.show(url: URL(string: "https://github.com/o/a/pull/99")!), "one the poll has not read")
        #expect(BoardNavigator.shared.show(pullRequest: red.url) && git.selected == red.id)
    }

    private func snapshot(_ prs: [GitHubPullRequest], reviews: [GitHubPullRequest] = []) -> GitHubSnapshot {
        GitHubSnapshot(login: "me", myPullRequests: prs, myPullRequestCount: prs.count,
                       reviewRequests: reviews, reviewRequestCount: reviews.count)
    }

    /// A store of its own.
    private func make() -> GitStore { GitStore() }

    /// The list is worked out once per change of what it depends on, not per
    /// read; each input it depends on makes it again.
    @Test func theListIsCachedAndMadeAgainWhenItsInputsChange() {
        let state = IslandState.shared
        let saved = state.githubSnapshot
        defer { state.githubSnapshot = saved }
        let git = make()
        let a = T.pr(1, repo: "o/a", checks: T.red), b = T.pr(2, repo: "o/b", checks: T.red)
        state.githubSnapshot = snapshot([a])
        #expect(git.pulls.map(\.pr.number) == [1] && git.pulls.first?.checkout == nil)
        state.githubSnapshot = snapshot([a, b])
        #expect(git.pulls.map(\.pr.number) == [1, 2], "a new snapshot")
        #expect(git.counts[.ciFailed] == 2 && git.needsYou == 2 && git.shownCount == 2)
        git.query = "#2"
        #expect(git.order == [b.id] && git.shownCount == 1, "the search")
        git.query = ""
        git.repository = "o/a"
        #expect(git.order == [a.id], "the Filter")
        git.repository = nil
        git.toggled = [.ciFailed]
        #expect(git.order.isEmpty && git.sections.count == 1, "a folded section")
        git.toggled = []
        git.gone(a.id)
        #expect(git.pulls.map(\.pr.number) == [2], "merged here: off the list before the poll catches up")
        state.githubSnapshot = snapshot([a, b])
        #expect(git.pulls.map(\.pr.number) == [2], "a poll that still lists it keeps it hidden")
    }

    /// A repository picked in the sidebar, or the Filter's, lists every open pull request the Harness read there
    /// (`/github/prs/all`), not only the inbox's (yours and the ones asking you); each once, the inbox's as it is.
    @Test func aRepositoryListsEveryOpenPullRequestInIt() {
        let state = IslandState.shared
        let saved = (state.githubSnapshot, state.githubAllSnapshot)
        defer { state.githubSnapshot = saved.0; state.githubAllSnapshot = saved.1 }
        let git = make()
        let mine = T.pr(1, repo: "o/discover", checks: T.red), theirs = T.pr(7, repo: "o/discover", author: "them")
        let elsewhere = T.pr(9, repo: "o/other", author: "them")
        state.githubSnapshot = snapshot([mine])
        state.githubAllSnapshot = snapshot([mine, theirs, elsewhere])
        #expect(git.pulls.map(\.pr.number) == [1], "the inbox stays yours")
        git.view = .repository("o/discover")
        // What the view is over (as All repos'), then narrowed to the repository by its sections and count.
        #expect(Set(git.shownPulls.map(\.pr.number)).isSuperset(of: [1, 7]), "the sidebar's repository")
        #expect(git.shownCount == 2)
        #expect(Set(git.sections.flatMap(\.pulls).map(\.pr.number)) == [1, 7])
        git.view = .needsYou
        git.repository = "o/discover"
        #expect(Set(git.sections.flatMap(\.pulls).map(\.pr.number)).isSuperset(of: [1]) && git.pull(theirs.id) != nil, "the Filter's repository")
        // Not read yet: the inbox's alone, never an empty list.
        state.githubAllSnapshot = nil
        git.repository = nil
        git.view = .repository("o/discover")
        #expect(git.shownPulls.map(\.pr.number) == [1])
    }

    /// The pick follows what is shown: a search that hides it moves it to
    /// the first row shown, so no key acts on a hidden pull request.
    @Test func thePickNeverStaysOnAHiddenRow() {
        let state = IslandState.shared
        let saved = state.githubSnapshot
        defer { state.githubSnapshot = saved }
        let git = make()
        let a = T.pr(1, repo: "o/a", checks: T.red, hoursAgo: 5), b = T.pr(2, repo: "o/b", checks: T.red, hoursAgo: 1)
        state.githubSnapshot = snapshot([a, b])
        git.selected = a.id
        #expect(git.pick?.id == a.id)
        git.query = "#2"
        #expect(git.selected == b.id && git.pick?.id == b.id, "the search hid #1")
        git.query = "nothing like it"
        #expect(git.selected == nil && git.pick == nil)
        git.query = ""
        git.selected = a.id
        git.toggled = [.ciFailed]
        #expect(git.pick == nil, "a folded row is no pick")
    }

    /// The sidebar's repository and the Filter never leave the list empty by
    /// disagreeing: the newer pick wins.
    @Test func theSidebarsRepositoryAndTheFilterAgree() {
        let git = make()
        git.repository = "o/a"
        git.view = .repository("o/b")
        #expect(git.repository == nil, "the sidebar's pick clears a Filter that would hide it all")
        git.repository = "o/c"
        #expect(git.view == .repository("o/c"), "a Filter picked over a repository view moves the view with it")
        git.view = .repository("O/C")
        #expect(git.repository == "o/c", "the same repository in any case")
        git.view = .needsYou
        git.repository = "o/a"
        #expect(git.view == .needsYou)
    }

    /// The inspector's ticket card, read once.
    @Test func theTicketCardNamesTheTicketAndItsStage() {
        let pr = T.pr(212, repo: "acme/pandacode")
        var board = Board()
        var made = BoardTask(number: 9, title: "PR", columnId: BoardStage.verify.rawValue, order: 0)
        made.pullRequest = BoardPullRequest(number: pr.number, url: pr.url, state: .open, checks: .none, additions: 0, deletions: 0)
        board.tasks = [made]
        let card = GitStore.ticketCard(for: pr, in: board)
        #expect(card?.id == made.id && card?.title == "PR" && card?.stage == BoardLogic.stage(of: made).name)
        #expect(GitStore.ticketCard(for: T.pr(1), in: board) == nil)
    }

    // MARK: Groups, the feed and the review

    private func event(_ id: String, _ pull: GitHubPullRequest, hoursAgo: Double, kind: GitEventKind = .pushed) -> GitEvent {
        GitEvent(id: id, at: T.now.addingTimeInterval(-hoursAgo * 3600), kind: kind, repository: pull.repository, number: pull.number,
                 title: pull.title, url: nil, actor: "them", mine: false, text: "them did it", short: "did it", strong: nil, detail: nil,
                 quote: nil, path: nil, line: nil, tone: .plain)
    }

    private func headed(_ n: Int, head: String) -> GitPull {
        var pr = T.pr(n)
        var facts = MachinePullFacts()
        facts.head = head
        pr.machine = facts
        return T.pull(pr)
    }

    @Test func theGroupsFollowTheViewTheSearchTheFilterAndTheSort() {
        let state = IslandState.shared
        let saved = state.githubSnapshot
        defer { state.githubSnapshot = saved }
        let git = make()
        let a = T.pr(1, repo: "o/a", checks: T.red, hoursAgo: 5), b = T.pr(2, repo: "o/b", checks: T.red, hoursAgo: 1)
        let c = T.pr(3, repo: "o/a", checks: T.running)
        state.githubSnapshot = snapshot([a, b, c])
        #expect(git.groups.map(\.kind) == [.ciFailed, .ciRunning])
        #expect(git.groups.first?.pulls.map(\.id) == GitInbox.oldestFirst(git.pulls.filter { $0.id != c.id }).map(\.id))
        git.sort = .updated
        #expect(git.groups.first?.pulls.map(\.id) == [b.id, a.id], "the newest update first")
        git.query = "#2"
        #expect(git.groups.flatMap(\.pulls).map(\.id) == [b.id], "the search")
        git.query = ""
        git.repository = "o/a"
        #expect(Set(git.groups.flatMap(\.pulls).map(\.id)) == [a.id, c.id], "the Filter")
        git.repository = nil
        git.view = .split(.ciRunning)
        #expect(git.groups.map(\.kind) == [.ciRunning])
    }

    @Test func theArrowsWalkTheGroups() {
        let state = IslandState.shared
        let saved = state.githubSnapshot
        defer { state.githubSnapshot = saved }
        let git = make()
        let a = T.pr(1, repo: "o/a", checks: T.red, hoursAgo: 5), c = T.pr(3, repo: "o/a", checks: T.running)
        state.githubSnapshot = snapshot([a, c])
        #expect(git.order == [a.id], "CI running is folded")
        git.toggled = [.ciRunning]
        #expect(git.order == [a.id, c.id], "a folded group opened")
        #expect(git.needsYou == 1 && git.groupCounts[.ciRunning] == 1)
    }

    @Test func inWhatChangedTheOrderIsTheEntriesPullRequestsOnceEach() {
        let a = T.pull(T.pr(1, repo: "o/a")), b = T.pull(T.pr(2, repo: "o/b"))
        let events = [event("e1", a.pr, hoursAgo: 3), event("e2", b.pr, hoursAgo: 2, kind: .commented),
                      event("e3", a.pr, hoursAgo: 1), event("e4", T.pr(9, repo: "o/z"), hoursAgo: 0.5)]
        func made(_ filter: GitFeedFilter) -> GitStore.Listed {
            GitStore.listed([a, b], view: .changed, query: "", repository: nil, sort: .waiting, toggled: [], filter: filter,
                            notes: [:], events: events, seenAt: nil, logins: [], now: T.now)
        }
        #expect(made(.all).order == [a.id, b.id], "newest first, a once, a pull request the list lacks left out")
        #expect(made(.all).groups.isEmpty)
        #expect(made(.comments).order == [b.id])
        #expect(made(.all).feedCounts[.pushes] == 3)
    }

    @Test func openReviewPicksTheFirstFileNotViewedAndCloseKeepsThePick() throws {
        let state = IslandState.shared
        let saved = state.githubSnapshot
        defer { state.githubSnapshot = saved }
        let git = GitStore(files: { _ in ["a.swift", "b.swift", "c.swift"] })
        let a = T.pr(1, repo: "o/a", checks: T.red)
        state.githubSnapshot = snapshot([a])
        git.selected = a.id
        let pull = try #require(git.pick)
        git.openReview()
        #expect(git.review == GitReviewPlace(pull: a.id, path: "a.swift", line: nil))
        git.toggleViewed("a.swift", of: pull)
        git.openReview()
        #expect(git.review?.path == "b.swift")
        git.openReview(path: "c.swift")
        #expect(git.review?.path == "c.swift", "the file asked")
        git.showFile("a.swift")
        git.setLine(GitLineAnchor(path: "a.swift", line: 4))
        #expect(git.review?.path == "a.swift" && git.review?.line?.line == 4)
        git.closeReview()
        #expect(git.review == nil && git.selected == a.id)
    }

    @Test func stepPullMovesTheReviewToTheNextPullRequest() throws {
        let state = IslandState.shared
        let saved = state.githubSnapshot
        defer { state.githubSnapshot = saved }
        let git = GitStore(files: { _ in ["x.swift", "y.swift"] })
        let a = T.pr(1, repo: "o/a", checks: T.red, hoursAgo: 5), b = T.pr(2, repo: "o/b", checks: T.red, hoursAgo: 1)
        state.githubSnapshot = snapshot([a, b])
        let first = try #require(git.order.first)
        let second = try #require(git.order.last)
        git.selected = first
        git.openReview()
        git.toggleViewed("x.swift", of: try #require(git.pull(second)))
        git.stepPull(by: 1)
        #expect(git.selected == second && git.review == GitReviewPlace(pull: second, path: "y.swift", line: nil))
    }

    @Test func viewedMarksAreKeptPerHead() {
        let git = make()
        let one = headed(1, head: "h1"), moved = headed(1, head: "h2")
        git.toggleViewed("a.swift", of: one)
        #expect(git.viewed(of: one) == ["a.swift"])
        #expect(git.viewed(of: moved).isEmpty, "a new head starts with none")
        git.toggleViewed("a.swift", of: one)
        #expect(git.viewed(of: one).isEmpty)
    }

    @Test func theScreenIsTheHarnessPageWithNoMachineOrAnUnusableOne() {
        #expect(GitStore.gate(hasMachine: false, status: .live, problem: nil))
        #expect(!GitStore.gate(hasMachine: true, status: .live, problem: nil))
        #expect(GitStore.gate(hasMachine: true, status: .down("no"), problem: .unreachable("no")))
    }

    @Test func theHarnessNotesComeFromTheTaskAtItsGateAndAStuckOne() throws {
        let gated = #"{"id":"t1","title":"R","state":"awaiting_ship","route":"review","waitingOnYou":true,"spentUsd":0.5,"updatedAt":"2026-12-23T10:00:00Z","gate":{"id":"g1","state":"awaiting_ship","requested":{"actions":[{"kind":"pr_review_post","payload":{"event":"REQUEST_CHANGES","body":"b","comments":[{"path":"a.swift","line":3,"body":"x"}]}}]}}}"#
        let stuck = #"{"id":"t2","title":"F","state":"escalated","route":"ci_fix","updatedAt":"2026-12-23T10:00:00Z","reason":"CI kept failing"}"#
        let decode = { (json: String) in try JSONDecoder().decode(MachineTask.self, from: Data(json.utf8)) }
        let at = MachineGitHub.date("2026-12-23T10:00:00Z")
        let review = GitStore.note(try decode(gated), job: .init(id: "t1", state: "awaiting_ship", action: .review))
        #expect(review == GitHarnessNote(stage: .reviewReady, verdict: "request changes", comments: 1, spentUsd: 0.5, at: at))
        let stopped = GitStore.note(try decode(stuck), job: .init(id: "t2", state: "escalated", action: .fixCI))
        #expect(stopped == GitHarnessNote(stage: .stuck, why: "CI kept failing", at: at))
        #expect(GitStore.note(try decode(stuck), job: .init(id: "t2", state: "pr_watch", action: .fixCI))?.stage == .stuck)
    }
}
