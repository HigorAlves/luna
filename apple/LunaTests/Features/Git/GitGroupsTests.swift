import Testing
import Foundation
@testable import Luna
import LunaCore

/// One order for the list and the sidebar: the Harness's group first, folds, counts, the digits.
struct GitGroupsTests {
    private typealias T = GitInboxTests

    private static func job(_ state: String) -> MachinePullFacts.Job { .init(id: "j", state: state, action: .review) }

    // One pull request in each group; numbers 1 to 8 follow the study's order.
    private static let harness = T.machinePull(T.pr(1, author: "kim"), asked: true, job: job("awaiting_ship"))
    private static let review = T.pull(T.pr(2, author: "kim"), asked: true)
    private static var updated: GitPull { var p = T.pull(T.pr(3, author: "kim")); p.updatedSinceReview = true; return p }
    private static let failed = T.pull(T.pr(4, checks: T.red))
    private static let changes = T.pull(T.pr(5, review: .changesRequested))
    private static let ready = T.pull(T.pr(6))
    private static let running = T.pull(T.pr(7, checks: T.running))
    private static let mine = T.pull(T.pr(8, draft: true))
    private static var all: [GitPull] { [mine, running, ready, changes, failed, updated, review, harness] }

    private func ids(_ g: [GitGroup]) -> [String] { g.flatMap { $0.pulls.map(\.pr.number) }.map(String.init) }
    /// The walk's ids as the fixture's numbers.
    private func numbers(_ order: [String]) -> [String] { order.compactMap { id in Self.all.first { $0.id == id }?.pr.number }.map(String.init) }

    @Test func needsYouHasEightGroupsInTheStudysOrderWithTwoFolded() {
        let groups = GitGroups.groups(Self.all, in: .needsYou)
        #expect(groups.map(\.kind) == GitGroupKind.allCases)
        #expect(groups.map(\.folded) == [false, false, false, false, false, false, true, true])
    }

    @Test func aWaitingTasksPullRequestIsInTheHarnessGroupOnly() {
        #expect(GitGroups.kind(of: Self.harness) == .harness)
        let groups = GitGroups.groups(Self.all, in: .needsYou)
        #expect(groups.first { $0.kind == .reviewRequested }?.pulls.map(\.pr.number) == [2])
        #expect(GitGroups.groups(Self.all, in: .split(.reviewRequested)).flatMap(\.pulls).map(\.pr.number) == [2])
    }

    @Test func aWatchingTasksPullRequestStaysInItsGitHubGroup() {
        let watching = T.machinePull(T.pr(9, author: "kim"), asked: true, job: Self.job("pr_watch"))
        #expect(GitGroups.kind(of: watching) == .reviewRequested)
        let running = T.machinePull(T.pr(10, author: "kim"), asked: true, job: Self.job("implementing"))
        #expect(GitGroups.kind(of: running) == .reviewRequested)
    }

    @Test func aGroupViewHoldsItsOneGroup() {
        let harness = GitGroups.groups(Self.all, in: .harness)
        #expect(harness.map(\.kind) == [.harness] && ids(harness) == ["1"])
        let one = GitGroups.groups(Self.all, in: .split(.ciFailed))
        #expect(one.map(\.kind) == [.ciFailed] && one.map(\.folded) == [false])
        let mine = GitGroups.groups(Self.all, in: .split(.mine))
        #expect(mine.map(\.folded) == [false], "a group opened by its view is not folded")
    }

    @Test func aRepositoryOrAccountShowsEveryGroupOfWhatItHolds() {
        let other = T.pull(T.pr(20, repo: "o/b"))
        let groups = GitGroups.groups(Self.all + [other], in: .repository("o/b"))
        #expect(groups.map(\.kind) == [.readyToMerge] && ids(groups) == ["20"])
        #expect(groups.map(\.folded) == [false])
        let repo = GitGroups.groups(Self.all + [other], in: .repository("O/A"))
        #expect(repo.count == 8 && repo.allSatisfy { !$0.folded })
    }

    @Test func theSearchAndTheFilterNarrow() {
        #expect(ids(GitGroups.groups(Self.all, in: .needsYou, query: "#4")) == ["4"])
        let other = T.pull(T.pr(20, repo: "o/b"))
        #expect(ids(GitGroups.groups(Self.all + [other], in: .needsYou, repository: "o/b")) == ["20"])
        #expect(GitGroups.groups(Self.all, in: .needsYou, query: "#99").isEmpty)
    }

    @Test func anEmptyGroupIsLeftOut() {
        let groups = GitGroups.groups([Self.failed, Self.mine], in: .needsYou)
        #expect(groups.map(\.kind) == [.ciFailed, .mine])
    }

    @Test func whatChangedHasNoGroups() {
        #expect(GitGroups.groups(Self.all, in: .changed).isEmpty)
    }

    @Test func waitingLongestIsOldestFirstAndUpdatedIsNewestFirst() {
        func made(_ n: Int, hoursAgo: Double, openedHoursAgo: Double) -> GitPull {
            var pr = T.pr(n, hoursAgo: hoursAgo)
            pr.createdAt = T.now.addingTimeInterval(-openedHoursAgo * 3600)
            return T.pull(pr)
        }
        let a = made(30, hoursAgo: 5, openedHoursAgo: 9), b = made(31, hoursAgo: 1, openedHoursAgo: 2)
        #expect(ids(GitGroups.groups([b, a], in: .split(.readyToMerge))) == ["30", "31"])
        #expect(ids(GitGroups.groups([a, b], in: .split(.readyToMerge), sort: .updated)) == ["31", "30"])
        #expect(ids(GitGroups.groups([a, b], in: .allRepos)) == ["31", "30"], "All repos is newest first")
    }

    @Test func orderSkipsAFoldedGroupUntilItIsOpened() {
        let groups = GitGroups.groups(Self.all, in: .needsYou)
        #expect(numbers(GitGroups.order(groups, toggled: [])) == ["1", "2", "3", "4", "5", "6"])
        #expect(numbers(GitGroups.order(groups, toggled: [.ciRunning, .mine])) == ["1", "2", "3", "4", "5", "6", "7", "8"])
        #expect(numbers(GitGroups.order(groups, toggled: [.harness])) == ["2", "3", "4", "5", "6"])
    }

    @Test func countsAndNeedsYouFollowTheHarnessGroup() {
        let counts = GitGroups.counts(Self.all)
        #expect(GitGroupKind.allCases.allSatisfy { counts[$0] == 1 })
        #expect(GitGroups.counts([])[.harness] == 0)
        #expect(GitGroups.needsYou(Self.all) == 6)
        #expect(GitGroups.needsYou([Self.running, Self.mine]) == 0)
        #expect(GitGroups.needsYou([Self.harness]) == 1, "the Harness's group needs you")
    }

    @Test func theLabelsAndSymbolsFollowTheHarnessThenGitSplit() {
        #expect(GitGroupKind.harness.label == "The Harness needs you" && GitGroupKind.harness.symbol == "server.rack")
        #expect(GitGroupKind.harness.why != nil && GitGroupKind.ciFailed.why == nil)
        #expect(GitGroupKind.mine.sidebarLabel == "Mine, waiting" && GitGroupKind.mine.sectionLabel == "Mine, waiting on others")
        #expect(GitGroupKind.ciFailed.label == GitSplit.ciFailed.label)
        #expect(GitGroupKind.harness.split == nil && GitGroupKind(.mine).split == .mine)
        #expect(GitGroupKind.allCases.compactMap(\.split) == GitSplit.allCases)
    }

    @Test func digitsAreNeedsYouThenTheEight() {
        #expect(GitGroups.digits.count == 9)
        #expect(GitGroups.digits.first == .needsYou && GitGroups.digits[1] == .harness)
        #expect(GitGroups.digits[2] == .split(.reviewRequested) && GitGroups.digits.last == .split(.mine))
    }

    @Test func cycleHasAllReposOnlyWhenTheMachineListedEveryRepository() {
        let without = GitGroups.cycle(hasAll: false), with = GitGroups.cycle(hasAll: true)
        #expect(without.count == 10 && without.prefix(2) == [.needsYou, .changed] && without[2] == .harness)
        #expect(!without.contains(.allRepos))
        #expect(with.count == 11 && with.last == .allRepos)
    }
}
