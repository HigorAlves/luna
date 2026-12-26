import Testing
import Foundation
@testable import Luna

/// The side panel's box: what stands in the way of a merge, line by line, and the words around it.
struct GitBoxTests {
    private static let now = GitInboxTests.now

    private static func passing(_ n: Int) -> [GitHubCheck] {
        (1...n).map { .run(name: "check\($0)", status: "COMPLETED", conclusion: "SUCCESS", url: nil) }
    }

    private static func lint(_ others: Int) -> [GitHubCheck] {
        passing(others) + [.run(name: "lint", status: "COMPLETED", conclusion: "FAILURE", url: nil)]
    }

    private static func reviewer(_ login: String) -> GitReviewer { GitReviewer(login: login, team: nil) }

    private static func approval(_ author: String, hoursAgo: Double = 2) -> GitLatestReview {
        GitLatestReview(author: author, verdict: .approved, at: now.addingTimeInterval(-hoursAgo * 3600))
    }

    private static func thread(_ author: String, resolved: Bool = false) -> GitThread {
        GitThread(id: "t-\(author)-\(resolved)", path: "agents/warm-host.ts", line: 41, resolved: resolved,
                  comments: [.init(author: author, body: "Does it drop?", at: nil)])
    }

    private static func read(gist: String) -> GitChecksRead {
        GitChecksRead(head: "abc1234", checks: [], failures: [.init(runId: "9", checks: ["lint"], gist: gist)])
    }

    /// The machine read it, with its word for what stands in the way.
    private static func withBlocker(_ pull: GitPull, _ kind: GitBlocker.Kind, reason: String = "", who: [String] = []) -> GitPull {
        var pr = pull.pr
        var machine = pr.machine ?? MachinePullFacts(split: nil, checkout: pull.checkout)
        machine.blocker = GitBlocker(kind: kind, reason: reason, checks: [], who: who)
        pr.machine = machine
        return GitPull(pr: pr, mine: pull.mine, reviewRequested: pull.reviewRequested, checks: pull.checks,
                       checkout: pull.checkout, updatedSinceReview: pull.updatedSinceReview)
    }

    private static func box(_ p: GitPull, threads: [GitThread]? = nil, checks: GitChecksRead? = nil) -> GitBoxStory {
        GitBox.box(p, threads: threads, checks: checks, now: now)
    }

    // MARK: The box

    @Test func aReadyPullRequestHasEveryLineOk() {
        var pr = GitInboxTests.pr(27, checks: Self.passing(7), review: .approved, mergeState: "CLEAN")
        pr.reviews = [Self.approval("ana-l")]
        let box = Self.box(GitInboxTests.pull(pr))
        #expect(box.tone == .good && box.title == "Ready to merge" && box.githubSays)
        #expect(box.lines.map(\.part) == [.checks, .review, .threads, .branch])
        #expect(box.lines.map(\.state) == [.ok, .ok, .ok, .ok])
        #expect(box.lines.map(\.text) == ["7 of 7 passed", "ana-l approved · 2 h", "none open", "up to date with main"])
        #expect(box.lines.compactMap(\.step).isEmpty)
        #expect(box.lines.map(\.label) == ["Checks", "Review", "Threads", "Branch"])
    }

    @Test func aRedCheckSaysItsGistAndOffersARerun() {
        var pr = GitInboxTests.pr(28, checks: Self.lint(6), review: .required, mergeState: "BLOCKED")
        pr.requested = [Self.reviewer("jrocha")]
        let pull = Self.withBlocker(GitInboxTests.machinePull(pr), .checkFailed, reason: "lint failed")
        let box = Self.box(pull, checks: Self.read(gist: "2 problems in hooks.ts\nhooks.ts:88  no-floating-promises"))
        #expect(box.tone == .bad && box.title == "Blocked: lint failed" && box.githubSays)
        let checks = box.lines[0]
        #expect(checks.state == .bad && checks.text == "lint failed: 2 problems in hooks.ts · 6 of 7 passed")
        #expect(checks.strong == "lint failed" && checks.step == .runAgain)
        let review = box.lines[1]
        #expect(review.state == .warn && review.text == "a review is still missing · asked of jrocha" && review.step == nil)
        #expect(box.lines[2].state == .ok && box.lines[3].state == .ok)
    }

    @Test func aRedCheckBeforeItsGistWasReadHasNoGist() {
        let pr = GitInboxTests.pr(28, checks: Self.lint(6), mergeState: "BLOCKED")
        let line = Self.box(GitInboxTests.pull(pr)).lines[0]
        #expect(line.text == "lint failed · 6 of 7 passed" && line.step == .runAgain)
    }

    @Test func aGistIsItsFirstLineCutAtSixtyCharacters() {
        let pr = GitInboxTests.pr(28, checks: Self.lint(1), mergeState: "BLOCKED")
        let long = String(repeating: "x", count: 80)
        let text = Self.box(GitInboxTests.pull(pr), checks: Self.read(gist: long + "\nnext")).lines[0].text
        #expect(text == "lint failed: " + String(repeating: "x", count: 59) + "… · 1 of 2 passed")
    }

    @Test func severalRedChecksAreCounted() {
        let list: [GitHubCheck] = [.run(name: "a", status: "COMPLETED", conclusion: "FAILURE", url: nil),
                                   .run(name: "b", status: "COMPLETED", conclusion: "FAILURE", url: nil)]
        let line = Self.box(GitInboxTests.pull(GitInboxTests.pr(checks: list))).lines[0]
        #expect(line.text == "2 checks failed · 0 of 2 passed" && line.step == .runAgain)
    }

    @Test func runningChecksAndNoChecks() {
        let running = [GitHubCheck.run(name: "build", status: "COMPLETED", conclusion: "SUCCESS", url: nil),
                       .run(name: "test", status: "IN_PROGRESS", conclusion: nil, url: nil)]
        let line = Self.box(GitInboxTests.pull(GitInboxTests.pr(checks: running))).lines[0]
        #expect(line.state == .running && line.text == "1 of 2 running" && line.step == nil)
        let none = Self.box(GitInboxTests.pull(GitInboxTests.pr(checks: []))).lines[0]
        #expect(none.state == .ok && none.text == "no checks")
    }

    @Test func yourReviewAskedStartsTheReview() {
        var pr = GitInboxTests.pr(208, author: "mkato", review: .required, mergeState: "BEHIND")
        pr.reviewRequestedAt = Self.now.addingTimeInterval(-3 * 86_400)
        let box = Self.box(GitInboxTests.pull(pr, asked: true))
        #expect(box.tone == .warn && box.title == "Blocked: waiting on your review")
        let review = box.lines[1]
        #expect(review.state == .warn && review.text == "yours is asked · 3 d ago" && review.step == .startReview)
        let branch = box.lines[3]
        #expect(branch.state == .warn && branch.text == "behind main" && branch.step == .updateBranch)
    }

    @Test func aForkCannotUpdateItsBranch() {
        let pr = GitInboxTests.pr(208, author: "mkato", mergeState: "BEHIND", fork: true)
        let branch = Self.box(GitInboxTests.pull(pr, asked: true)).lines[3]
        #expect(branch.text == "behind main" && branch.step == nil)
    }

    @Test func yourReviewAskedWithAnApprovalAndAThread() {
        var pr = GitInboxTests.pr(212, author: "mkato", review: .required, mergeState: "BLOCKED", threads: 1)
        pr.reviewRequestedAt = Self.now.addingTimeInterval(-3 * 86_400)
        pr.reviews = [Self.approval("ana-l")]
        let pull = GitInboxTests.pull(pr, asked: true)
        let box = Self.box(pull, threads: [Self.thread("ana-l"), Self.thread("jrocha", resolved: true)])
        #expect(box.lines[1].text == "yours is asked · 3 d ago · ana-l approved" && box.lines[1].step == .startReview)
        #expect(box.lines[2].state == .warn && box.lines[2].text == "1 open from ana-l" && box.lines[2].step == .openThreads)
        #expect(box.lines[3].text == "up to date with main")
        // Before the threads are read, only their count is known.
        #expect(Self.box(pull).lines[2].text == "1 open")
    }

    @Test func threadsCutShortAreNotAllRead() {
        var pr = GitInboxTests.pr(threads: 2)
        pr.threadsComplete = false
        #expect(Self.box(GitInboxTests.pull(pr)).lines[2].text == "2+ open")
        var none = GitInboxTests.pr()
        none.threadsComplete = false
        let line = Self.box(GitInboxTests.pull(none)).lines[2]
        #expect(line.state == .warn && line.text == "not all read yet" && line.step == .openThreads)
    }

    @Test func changesAskedOfYouCanBeAnswered() {
        var pr = GitInboxTests.pr(review: .changesRequested, mergeState: "BLOCKED", threads: 2)
        pr.reviews = [GitLatestReview(author: "jrocha", verdict: .changesRequested, at: nil)]
        let box = Self.box(GitInboxTests.pull(pr))
        #expect(box.title == "Blocked: changes requested" && box.lines[1].text == "jrocha asked for changes")
        #expect(box.lines[1].step == .answerThreads)
        let refused = Self.box(GitInboxTests.machinePull(pr, blockers: [.answerThreads: "no thread is open"]))
        #expect(refused.lines[1].step == nil)
    }

    @Test func aReviewIsMissingWithoutNamingWhoWasAsked() {
        let pr = GitInboxTests.pr(review: .required, mergeState: "BLOCKED")
        #expect(Self.box(GitInboxTests.pull(pr)).lines[1].text == "a review is still missing")
    }

    @Test func noReviewIsNeededWhenNoneIsAsked() {
        let pr = GitInboxTests.pr(mergeState: "CLEAN")
        #expect(Self.box(GitInboxTests.pull(pr)).lines[1].text == "no review needed")
    }

    @Test func theBranchSaysConflictsDraftAndWhatGitHubHasNotSaid() {
        let conflict = Self.box(GitInboxTests.pull(GitInboxTests.pr(mergeable: "CONFLICTING", mergeState: "DIRTY")))
        #expect(conflict.lines[3].state == .bad && conflict.lines[3].text == "conflicts with main")
        #expect(conflict.tone == .bad && conflict.title == "Blocked: conflicts with main")
        let draft = Self.box(GitInboxTests.pull(GitInboxTests.pr(draft: true, mergeState: "DRAFT")))
        #expect(draft.lines[3].state == .warn && draft.lines[3].text == "still a draft")
        let unsaid = Self.box(GitInboxTests.pull(GitInboxTests.pr()))
        #expect(unsaid.lines[3].text == "GitHub hasn't said yet" && !unsaid.githubSays)
    }

    @Test func theMachinesBlockerNamesTheTitle() {
        let pr = GitInboxTests.pr(mergeState: "BLOCKED")
        let running = Self.box(Self.withBlocker(GitInboxTests.pull(pr), .checksRunning))
        #expect(running.tone == .warn && running.title == "Blocked: checks running")
        let rule = Self.box(Self.withBlocker(GitInboxTests.pull(pr), .blocked))
        #expect(rule.title == "Blocked: a rule of the repository still waits")
        let missing = Self.box(Self.withBlocker(GitInboxTests.pull(pr), .reviewMissing))
        #expect(missing.title == "Blocked: waiting on a review")
    }

    // MARK: The Merge button

    @Test func mergeAsksAndSaysWhyItIsOff() {
        #expect(GitBox.mergeButton(GitInboxTests.pull(GitInboxTests.pr())) == "Merge…")
        let off = GitInboxTests.machinePull(GitInboxTests.pr(), blockers: [.merge: "checks failed"])
        #expect(GitBox.mergeButton(off) == "Merge · checks failed")
        #expect(GitBox.mergeButton(Self.withBlocker(off, .checkFailed, reason: "lint failed")) == "Merge · lint failed")
        let silent = Self.withBlocker(GitInboxTests.machinePull(GitInboxTests.pr()), .checkFailed, reason: "lint failed")
        #expect(GitBox.mergeButton(silent) == "Merge…")
    }

    // MARK: The Harness's chips

    @Test func chipsKeepWhatCanRunAndWhatNeedsOnlyAClone() {
        let pull = GitInboxTests.machinePull(GitInboxTests.pr(), blockers: [.fixCI: "checks are green", .answerThreads: "no checkout"],
                                             needsClone: [.answerThreads])
        #expect(GitBox.chips(pull, directBuild: true) == [.answerThreads, .review])
        #expect(GitBox.chips(pull, directBuild: false).isEmpty)
    }

    @Test func hiddenSaysWhyForEachOfTheRest() {
        let pull = GitInboxTests.machinePull(GitInboxTests.pr(), blockers: [.fixCI: "checks are green"])
        let hidden = GitBox.hidden(pull, directBuild: true)
        #expect(hidden.map(\.action) == [.fixCI] && hidden.map(\.why) == ["checks are green"])
        let appStore = GitBox.hidden(pull, directBuild: false)
        #expect(appStore.map(\.action) == [.fixCI, .answerThreads, .review])
        #expect(Set(appStore.map(\.why)) == ["needs Luna's direct build"])
    }

    // MARK: More

    @Test func moreForYourPullRequest() {
        let behind = GitInboxTests.pull(GitInboxTests.pr(mergeState: "BEHIND"))
        #expect(GitBox.more(behind, cloneOff: nil, offline: nil).map(\.item) == [.close, .updateBranch, .copyBranch])
        let fork = GitInboxTests.pull(GitInboxTests.pr(mergeState: "BEHIND", fork: true))
        #expect(GitBox.more(fork, cloneOff: nil, offline: nil).map(\.item) == [.close, .copyBranch])
        let refused = GitInboxTests.machinePull(GitInboxTests.pr(), blockers: [.close: "already closed"])
        #expect(GitBox.more(refused, cloneOff: nil, offline: nil).first?.off == "already closed")
    }

    @Test func moreForYourDraft() {
        let draft = GitInboxTests.pull(GitInboxTests.pr(draft: true, mergeState: "DRAFT"))
        let more = GitBox.more(draft, cloneOff: nil, offline: nil)
        #expect(more.map(\.item) == [.close, .ready, .copyBranch] && more.allSatisfy { $0.off == nil })
    }

    @Test func moreForATeammatesPullRequest() {
        let theirs = GitInboxTests.pull(GitInboxTests.pr(author: "mkato", mergeState: "BEHIND"), asked: true)
        #expect(GitBox.more(theirs, cloneOff: nil, offline: nil).map(\.item) == [.updateBranch, .copyBranch])
        let current = GitInboxTests.pull(GitInboxTests.pr(author: "mkato", mergeState: "CLEAN"))
        #expect(GitBox.more(current, cloneOff: nil, offline: nil).map(\.item) == [.copyBranch])
    }

    @Test func moreOffersACloneOnlyWithNoCheckout() {
        let bare = GitInboxTests.pull(GitInboxTests.pr(author: "mkato", mergeState: "CLEAN"), checkout: false)
        #expect(GitBox.more(bare, cloneOff: nil, offline: nil).map(\.item) == [.copyBranch, .clone])
        let off = GitBox.more(bare, cloneOff: "needs Luna's direct build", offline: nil)
        #expect(off.last?.off == "needs Luna's direct build")
        var read = GitInboxTests.pr(author: "mkato", mergeState: "CLEAN")
        read.machine = MachinePullFacts(split: nil, checkout: nil)
        read.machine?.cloning = true
        let cloning = GitPull(pr: read, mine: false, reviewRequested: false, checks: GitChecks.of(read), checkout: nil)
        #expect(GitBox.more(cloning, cloneOff: nil, offline: nil).map(\.item) == [.copyBranch])
    }

    @Test func offlineTurnsOffEveryWriteButNotTheCopy() {
        let draft = GitInboxTests.pull(GitInboxTests.pr(draft: true, mergeState: "DRAFT"), checkout: false)
        let more = GitBox.more(draft, cloneOff: nil, offline: "the Harness is offline")
        #expect(more.map(\.item) == [.close, .ready, .copyBranch, .clone])
        #expect(more.map(\.off) == ["the Harness is offline", "the Harness is offline", nil, "the Harness is offline"])
    }

    // MARK: The foot

    private static func foot(_ p: GitPull, harness: GitHarnessNote?) -> [GitFootAction] {
        let foot = GitBox.foot(p, harness: harness)
        return [foot.primary, foot.secondary]
    }

    @Test func theFootFollowsWhoWaitsOnWhat() {
        let mine = GitInboxTests.pull(GitInboxTests.pr())
        #expect(Self.foot(mine, harness: nil) == [.merge, .more])
        let asked = GitInboxTests.pull(GitInboxTests.pr(author: "mkato"), asked: true)
        #expect(Self.foot(asked, harness: nil) == [.startReview, .reviewOnGitHub])
        let ready = GitHarnessNote(stage: .reviewReady)
        #expect(Self.foot(asked, harness: ready) == [.readReview, .reviewOnGitHub])
        #expect(Self.foot(mine, harness: ready) == [.readReview, .reviewOnGitHub])
        #expect(Self.foot(asked, harness: GitHarnessNote(stage: .working)) == [.startReview, .reviewOnGitHub])
        let theirs = GitInboxTests.pull(GitInboxTests.pr(author: "mkato"))
        #expect(Self.foot(theirs, harness: nil) == [.merge, .more])
    }

    @Test func stepsAndMoreItemsHaveTheirWords() {
        #expect([GitBoxStep.runAgain, .startReview, .openThreads, .answerThreads, .updateBranch].map(\.title)
                == ["Run failed again…", "Start review", "Open", "Answer threads", "Update branch"])
        #expect(GitMoreItem.allCases.map(\.title) == ["Close…", "Ready for review", "Update branch", "Copy the branch", "Clone…"])
    }
}
