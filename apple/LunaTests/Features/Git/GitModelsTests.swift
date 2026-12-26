import Testing
import Foundation
@testable import Luna

/// What the app keeps of the Harness's words about a pull request: new facts are optional, so every old caller still builds.
struct GitModelsTests {
    @Test func aCheckBuiltAsBeforeIsNotRequired() {
        let check = GitHubCheck(name: "lint", state: "FAILURE", verdict: .failed, url: nil)
        #expect(check.required == nil)
        #expect(GitHubCheck.run(name: "build", status: "COMPLETED", conclusion: "SUCCESS", url: nil).required == nil)
    }

    @Test func aPullRequestBuiltAsBeforeHasNoneOfTheNewFacts() {
        let pr = GitInboxTests.pr()
        #expect(pr.headCommittedAt == nil && pr.additions == nil && pr.deletions == nil && pr.changedFiles == nil)
        #expect(pr.commentCount == nil && pr.commitCount == nil && pr.headAuthor == nil)
        #expect(pr.labels.isEmpty && pr.requested.isEmpty && pr.reviews.isEmpty)
        #expect(pr.requestedTeam == nil && pr.askedBy == nil && pr.lastComment == nil)
        #expect(MachinePullFacts().blocker == nil)
    }

    @Test func aReviewerIsNamedByLoginOrTeam() {
        #expect(GitReviewer(login: "mkato", team: nil).name == "mkato")
        #expect(GitReviewer(login: nil, team: "luna/board").name == "@luna/board")
        #expect(GitReviewer(login: nil, team: nil).name == "someone")
    }

    @Test func theGroupsAreInTheStudysOrder() {
        let order: [GitSplit] = [.reviewRequested, .updatedSinceReview, .ciFailed, .changesRequested, .readyToMerge, .ciRunning, .mine]
        #expect(GitSplit.allCases == order)
        #expect(GitSplit.sectionOrder == order)
    }

    @Test func theHarnessViewHoldsWhatWaitsForYou() {
        func job(_ state: String) -> MachinePullFacts.Job { .init(id: "t", state: state, action: .review) }
        let waiting = GitInboxTests.machinePull(GitInboxTests.pr(1), job: job("awaiting_ship"))
        let watching = GitInboxTests.machinePull(GitInboxTests.pr(2), job: job("pr_watch"))
        let working = GitInboxTests.machinePull(GitInboxTests.pr(3), job: job("implementing"))
        let none = GitInboxTests.pull(GitInboxTests.pr(4))
        let held = GitInbox.pulls([waiting, watching, working, none], in: .harness)
        #expect(held.map(\.pr.number) == [1])
        #expect(GitInbox.pulls([waiting, watching, working, none], in: .changed).count == 4)
    }

    @Test func theTwoNewViewsAreNamed() {
        #expect(GitInbox.title(.harness) == "The Harness needs you")
        #expect(GitInbox.title(.changed) == "What changed")
    }

    @Test func anAnchorSaysItsPlace() {
        #expect(GitLineAnchor(path: "src/app/hooks.ts", line: 88).place == "hooks.ts:88")
        #expect(GitLineAnchor(path: "README.md", line: 3, side: .left).place == "README.md:3")
    }
}
