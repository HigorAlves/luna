import Testing
import Foundation
@testable import Luna

/// A row's second line, its change words, tag and button, for the study's pull requests.
struct GitStoryTests {
    static let now = GitInboxTests.now
    private static let me = ["me"]

    private static func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }

    /// A pull request as the machine read it, with the new facts.
    private static func pull(_ pr: GitHubPullRequest, asked: Bool = false, blocker: GitBlocker? = nil, job: MachinePullFacts.Job? = nil,
                             myReview: MyReviewFacts? = nil, since: Bool = false, blockers: [GitAction: String] = [:],
                             checkout: URL? = URL(fileURLWithPath: "/r/a"), cloning: Bool = false) -> GitPull {
        var read = pr
        read.machine = MachinePullFacts(split: nil, blockers: blockers, checkout: checkout, job: job, cloning: cloning,
                                        myReview: myReview, blocker: blocker)
        var p = GitPull(pr: read, mine: pr.author == "me", reviewRequested: asked, checks: GitChecks.of(read), checkout: checkout)
        p.updatedSinceReview = since
        return p
    }

    private static func blocker(_ kind: GitBlocker.Kind, _ reason: String = "", checks: [String] = [], who: [String] = []) -> GitBlocker {
        GitBlocker(kind: kind, reason: reason, checks: checks, who: who)
    }

    private static func facts(seen: Date? = ago(60), events: [GitEvent] = [], harness: [String: GitHarnessNote] = [:]) -> GitStoryFacts {
        GitStoryFacts(now: now, seenAt: seen, logins: me, events: events, harness: harness)
    }

    private static func event(_ kind: GitEventKind, pr: GitHubPullRequest, minutes: Double, actor: String = "mkato", mine: Bool = false,
                              short: String = "") -> GitEvent {
        GitEvent(id: "\(kind)-\(minutes)", at: ago(minutes), kind: kind, repository: pr.repository, number: pr.number, title: pr.title,
                 url: nil, actor: actor, mine: mine, text: short, short: short, strong: nil, detail: nil, quote: nil, path: nil, line: nil,
                 tone: .plain)
    }

    private static func line(_ p: GitPull, _ f: GitStoryFacts = facts()) -> GitLine { GitStory.line(p, f) }

    // MARK: Line, in its order

    @Test func theHarnessesReviewComesFirst() {
        let p = Self.pull(GitInboxTests.pr(208, author: "mkato"), asked: true, blocker: Self.blocker(.reviewAsked))
        let note = GitHarnessNote(stage: .reviewReady, verdict: "request changes", comments: 3)
        #expect(Self.line(p, Self.facts(harness: [p.id: note])) ==
                GitLine(text: "The Harness reviewed it · request changes, 3 line comments", strong: "The Harness reviewed it", tone: .warn))
        let bare = GitHarnessNote(stage: .reviewReady)
        #expect(Self.line(p, Self.facts(harness: [p.id: bare])).text == "The Harness reviewed it")
    }

    @Test func aWaitingOrStuckTaskSaysWhy() {
        let p = Self.pull(GitInboxTests.pr(5, author: "mkato"), asked: true, blocker: Self.blocker(.reviewAsked))
        let waits = GitHarnessNote(stage: .waits, why: "it needs a decision")
        #expect(Self.line(p, Self.facts(harness: [p.id: waits])) ==
                GitLine(text: "The Harness waits for you · it needs a decision", strong: "The Harness waits for you", tone: .warn))
        let stuck = GitHarnessNote(stage: .stuck, why: "the sandbox ran out of disk")
        #expect(Self.line(p, Self.facts(harness: [p.id: stuck])) ==
                GitLine(text: "The Harness stopped · the sandbox ran out of disk", strong: "The Harness stopped", tone: .bad))
    }

    @Test func aWorkingTaskLeavesTheLineToTheBlocker() {
        let p = Self.pull(GitInboxTests.pr(5, author: "mkato"), asked: true, blocker: Self.blocker(.reviewAsked))
        #expect(Self.line(p, Self.facts(harness: [p.id: GitHarnessNote(stage: .working)])).text == "Waiting on your review")
    }

    @Test func updatedSinceYourReviewSaysWhatYouDid() {
        let review = { (v: MyReviewFacts.Verdict, at: Date?) in MyReviewFacts(verdict: v, at: at) }
        let at = Self.now.addingTimeInterval(-2 * 86_400)
        let pr = GitInboxTests.pr(33, author: "mkato")
        #expect(Self.line(Self.pull(pr, myReview: review(.changesRequested, at), since: true)) == GitLine(text: "You asked for changes 2 d ago"))
        #expect(Self.line(Self.pull(pr, myReview: review(.approved, at), since: true)).text == "You approved 2 d ago")
        #expect(Self.line(Self.pull(pr, myReview: review(.commented, at), since: true)).text == "You commented 2 d ago")
        #expect(Self.line(Self.pull(pr, myReview: review(.dismissed, nil), since: true)).text == "You reviewed")
        #expect(Self.line(Self.pull(pr, since: true)).text == "New commits since your review")
    }

    @Test func yourReviewAskedNamesWhoApproved() {
        var pr = GitInboxTests.pr(212, author: "mkato")
        pr.reviewRequestedAt = Self.now.addingTimeInterval(-3 * 86_400)
        pr.reviews = [GitLatestReview(author: "ana-l", verdict: .approved, at: nil)]
        let p = Self.pull(pr, asked: true, blocker: Self.blocker(.reviewAsked))
        #expect(Self.line(p) == GitLine(text: "Waiting on your review · asked 3 d ago · ana-l approved", strong: "Waiting on your review"))
    }

    @Test func aTeamsReviewAskedAddsTheRunningChecks() {
        var pr = GitInboxTests.pr(87, author: "mkato", checks: [
            .run(name: "build", status: "COMPLETED", conclusion: "SUCCESS", url: nil),
            .run(name: "e2e", status: "IN_PROGRESS", conclusion: nil, url: nil)])
        pr.requestedTeam = "luna/board"
        let p = Self.pull(pr, asked: true, blocker: Self.blocker(.reviewAsked))
        #expect(Self.line(p) == GitLine(text: "Asked of @luna/board · checks running, 1 of 2", strong: "@luna/board"))
    }

    @Test func aFailedCheckCountsAndSaysTheHarnessFixesIt() {
        let pr = GitInboxTests.pr(28, checks: GitInboxTests.red)
        let b = Self.blocker(.checkFailed, "lint failed")
        let alone = Self.pull(pr, blocker: b)
        #expect(Self.line(alone) == GitLine(text: "lint failed (1 of 2)", strong: "lint failed", tone: .bad))
        let fixing = Self.pull(pr, blocker: b, job: .init(id: "j", state: "ci_watch", action: .fixCI))
        #expect(Self.line(fixing).text == "lint failed (1 of 2) · the Harness is fixing it")
        let watching = Self.pull(pr, blocker: b, job: .init(id: "j", state: "pr_watch", action: .fixCI))
        #expect(Self.line(watching).text == "lint failed (1 of 2)")
    }

    @Test func changesAskedNamesWhoAndTheOpenThreads() {
        let pr = GitInboxTests.pr(29, review: .changesRequested, threads: 2)
        let p = Self.pull(pr, blocker: Self.blocker(.changesRequested, who: ["jrocha"]))
        #expect(Self.line(p) == GitLine(text: "jrocha asked for changes · 2 open threads", strong: "jrocha asked for changes", tone: .warn))
        let quiet = Self.pull(GitInboxTests.pr(29, review: .changesRequested), blocker: Self.blocker(.changesRequested))
        #expect(Self.line(quiet).text == "Changes requested")
    }

    @Test func theOtherBlockersHaveTheirWords() {
        let pr = GitInboxTests.pr(30, checks: [.run(name: "e2e", status: "IN_PROGRESS", conclusion: nil, url: nil)], threads: 2)
        #expect(Self.line(Self.pull(pr, blocker: Self.blocker(.threadsOpen))) == GitLine(text: "2 open threads", tone: .warn))
        #expect(Self.line(Self.pull(pr, blocker: Self.blocker(.conflicts))) == GitLine(text: "Has conflicts with main", tone: .warn))
        #expect(Self.line(Self.pull(pr, blocker: Self.blocker(.behind))) == GitLine(text: "Behind main"))
        #expect(Self.line(Self.pull(pr, blocker: Self.blocker(.checksRunning))).text == "Checks running, 0 of 1 · e2e")
        #expect(Self.line(Self.pull(pr, blocker: Self.blocker(.draft))).text == "Draft")
        #expect(Self.line(Self.pull(pr, blocker: Self.blocker(.blocked))).text == "Blocked · a rule of the repository still waits")
    }

    @Test func aMissingReviewNamesWhoWasAsked() {
        let pr = GitInboxTests.pr(26)
        #expect(Self.line(Self.pull(pr, blocker: Self.blocker(.reviewMissing, who: ["mkato"]))).text == "Waiting on a review · asked of mkato")
        #expect(Self.line(Self.pull(pr, blocker: Self.blocker(.reviewMissing))).text == "Waiting on a review")
    }

    @Test func noBlockerOnAReadyPullRequestIsGood() {
        var pr = GitInboxTests.pr(27, review: .approved, mergeState: "CLEAN")
        pr.reviews = [GitLatestReview(author: "ana-l", verdict: .approved, at: nil)]
        #expect(Self.line(Self.pull(pr)) == GitLine(text: "Approved by ana-l · 2 of 2 green · up to date", strong: "Approved by ana-l", tone: .good))
        let plain = Self.pull(GitInboxTests.pr(27, mergeState: "CLEAN"))
        #expect(Self.line(plain) == GitLine(text: "Mergeable · 2 of 2 green", tone: .good))
    }

    @Test func anOlderMachineFallsBackOnTheReason() {
        let p = GitInboxTests.pull(GitInboxTests.pr(28, checks: GitInboxTests.red))
        let reason = GitInbox.reason(p, now: Self.now)
        #expect(Self.line(p) == GitLine(text: reason.text, tone: .bad))
        let waiting = GitInboxTests.pull(GitInboxTests.pr(14, author: "mkato"), asked: true)
        #expect(Self.line(waiting) == GitLine(text: "Waiting on your review"))
        let ready = GitInboxTests.pull(GitInboxTests.pr(27, review: .approved))
        #expect(Self.line(ready).tone == .good)
    }

    // MARK: Change

    @Test func aPushSaysHowManyCommitsWhenItKnows() {
        let pr = GitInboxTests.pr(212, author: "mkato", hoursAgo: 5)
        let p = Self.pull(pr, asked: true)
        let counted = Self.facts(events: [Self.event(.pushed, pr: pr, minutes: 12, short: "mkato pushed 2 commits")])
        #expect(GitStory.changed(p, counted))
        #expect(GitStory.change(p, counted) == "2 new commits · 12 m")
        let one = Self.facts(events: [Self.event(.pushed, pr: pr, minutes: 12, short: "mkato pushed 1 commit")])
        #expect(GitStory.change(p, one) == "1 new commit · 12 m")
        let bare = Self.facts(events: [Self.event(.pushed, pr: pr, minutes: 12, short: "mkato pushed")])
        #expect(GitStory.change(p, bare) == "new commits · 12 m")
    }

    @Test func aCommentAFailureAndAnApprovalHaveTheirWords() {
        let pr = GitInboxTests.pr(29, hoursAgo: 5)
        let p = Self.pull(pr)
        #expect(GitStory.change(p, Self.facts(events: [Self.event(.commented, pr: pr, minutes: 25)])) == "new comment · 25 m")
        #expect(GitStory.change(p, Self.facts(events: [Self.event(.checksFailed, pr: pr, minutes: 40, actor: "ci")])) == "failed 40 m ago")
        #expect(GitStory.change(p, Self.facts(events: [Self.event(.approved, pr: pr, minutes: 2)])) == "approved · 2 m")
        #expect(GitStory.change(p, Self.facts(events: [Self.event(.behind, pr: pr, minutes: 12)])) == "updated 12 m")
    }

    @Test func theNewestEventThatIsNotYoursDecides() {
        let pr = GitInboxTests.pr(29, hoursAgo: 5)
        let p = Self.pull(pr)
        let f = Self.facts(events: [Self.event(.pushed, pr: pr, minutes: 5, actor: "me"),
                                    Self.event(.commented, pr: pr, minutes: 25)])
        #expect(GitStory.change(p, f) == "new comment · 25 m")
        let byAccount = Self.facts(events: [Self.event(.pushed, pr: pr, minutes: 5, actor: "other", mine: true)])
        #expect(!GitStory.changed(p, byAccount))
    }

    @Test func yourOwnPushIsNoChange() {
        let pr = GitInboxTests.pr(29, hoursAgo: 0.1)
        let p = Self.pull(pr)
        let f = Self.facts(events: [Self.event(.pushed, pr: pr, minutes: 5, actor: "me", short: "me pushed 2 commits")])
        #expect(!GitStory.changed(p, f))
        #expect(GitStory.change(p, f) == nil)
        #expect(!GitStory.story(p, f).changed)
    }

    @Test func anEventBeforeTheMarkIsNoChange() {
        let pr = GitInboxTests.pr(29, hoursAgo: 5)
        let f = Self.facts(seen: Self.ago(10), events: [Self.event(.commented, pr: pr, minutes: 25)])
        #expect(!GitStory.changed(Self.pull(pr), f))
    }

    @Test func withNoEventTheUpdateTimeDecides() {
        let recent = GitInboxTests.pr(29, hoursAgo: 0.2)
        let p = Self.pull(recent)
        #expect(GitStory.changed(p, Self.facts()))
        #expect(GitStory.change(p, Self.facts()) == "updated 12 m")
        let old = Self.pull(GitInboxTests.pr(29, hoursAgo: 3))
        #expect(!GitStory.changed(old, Self.facts()))
        #expect(GitStory.change(old, Self.facts()) == nil)
    }

    @Test func updatedSinceYourReviewWithNoEventSaysNewCommitsSince() {
        let p = Self.pull(GitInboxTests.pr(33, author: "mkato", hoursAgo: 0.2), since: true)
        #expect(GitStory.change(p, Self.facts()) == "new commits since")
    }

    @Test func withNoMarkTheLastDayCounts() {
        let inDay = Self.pull(GitInboxTests.pr(29, hoursAgo: 23))
        let outOfDay = Self.pull(GitInboxTests.pr(29, hoursAgo: 25))
        #expect(GitStory.changed(inDay, Self.facts(seen: nil)))
        #expect(!GitStory.changed(outOfDay, Self.facts(seen: nil)))
    }

    // MARK: Tag

    @Test func theTagIsTheTaskACloneOrNoCheckout() {
        let pr = GitInboxTests.pr(1)
        #expect(GitStory.tag(Self.pull(pr)) == nil, "checked out has none")
        #expect(GitStory.tag(Self.pull(pr, checkout: nil)) == .noCheckout)
        #expect(GitStory.tag(Self.pull(pr, checkout: nil, cloning: true)) == .cloning)
        #expect(GitStory.tag(Self.pull(pr, job: .init(id: "j", state: "pr_watch", action: .fixCI))) == .watching)
        #expect(GitStory.tag(Self.pull(pr, job: .init(id: "j", state: "ci_watch", action: .fixCI))) == .harness("Fixing CI", waits: false))
        #expect(GitStory.tag(Self.pull(pr, job: .init(id: "j", state: "escalated", action: .fixCI))) == .harness("Waits for you", waits: true))
        #expect(GitStory.tag(Self.pull(pr, job: .init(id: "j", state: "awaiting_ship", action: .review))) == .harness("Review ready", waits: true))
    }

    // MARK: Button

    @Test func theHarnessesReviewIsReadWithAWarnButton() {
        let p = Self.pull(GitInboxTests.pr(208, author: "mkato"), asked: true)
        let f = Self.facts(harness: [p.id: GitHarnessNote(stage: .reviewReady)])
        let b = GitStory.button(p, f)
        #expect(b?.button == .readReview && b?.style == .warn)
    }

    @Test func yourReviewAskedIsPrimaryWhenTheChecksPassOrThereAreNone() {
        let green = Self.pull(GitInboxTests.pr(1, author: "mkato"), asked: true)
        #expect(GitStory.button(green, Self.facts())?.style == .primary && GitStory.button(green, Self.facts())?.button == .review)
        let none = Self.pull(GitInboxTests.pr(1, author: "mkato", checks: []), asked: true)
        #expect(GitStory.button(none, Self.facts())?.style == .primary)
        let red = Self.pull(GitInboxTests.pr(1, author: "mkato", checks: GitInboxTests.red), asked: true)
        #expect(GitStory.button(red, Self.facts())?.style == .tinted)
        let running = Self.pull(GitInboxTests.pr(1, author: "mkato", checks: GitInboxTests.running), asked: true)
        #expect(GitStory.button(running, Self.facts())?.style == .tinted)
    }

    @Test func updatedSinceYourReviewIsReviewAgainTinted() {
        let p = Self.pull(GitInboxTests.pr(33, author: "mkato"), since: true)
        let b = GitStory.button(p, Self.facts())
        #expect(b?.button == .reviewAgain && b?.style == .tinted)
    }

    @Test func answerThreadsShowsOnlyWhereItCanRun() {
        let pr = GitInboxTests.pr(29, review: .changesRequested, threads: 2)
        let b = GitStory.button(Self.pull(pr), Self.facts())
        #expect(b?.button == .answerThreads && b?.style == .tinted)
        let off = Self.pull(pr, blockers: [.answerThreads: "no thread is open"])
        #expect(GitStory.button(off, Self.facts()) == nil)
    }

    @Test func mergeIsPrimaryWhereItCanRun() {
        let pr = GitInboxTests.pr(27, review: .approved, mergeState: "CLEAN")
        let b = GitStory.button(Self.pull(pr), Self.facts())
        #expect(b?.button == .merge && b?.style == .primary)
        #expect(GitStory.button(Self.pull(pr, blockers: [.merge: "a rule waits"]), Self.facts()) == nil)
    }

    @Test func aPullRequestWithNothingToDoHasNoButton() {
        #expect(GitStory.button(Self.pull(GitInboxTests.pr(30, checks: GitInboxTests.running)), Self.facts()) == nil)
        #expect(GitStory.story(Self.pull(GitInboxTests.pr(30, checks: GitInboxTests.running)), Self.facts()).button == nil)
    }

    @Test func theButtonsTitles() {
        #expect([GitRowButton.review, .reviewAgain, .readReview, .answerThreads, .merge].map(\.title)
                == ["Review", "Review again", "Read the review", "Answer threads", "Merge…"])
    }

    // MARK: Words

    @Test func noCheckoutNamesTheRepository() {
        #expect(GitStory.noCheckout("acme/web") == "No checkout on the Harness: it clones acme/web first")
    }

    @Test func yoursMeansOneOfYourLogins() {
        let f = GitStoryFacts(now: Self.now, logins: ["Me", "work"])
        #expect(GitStory.isYours("me", f) && GitStory.isYours("work", f))
        #expect(!GitStory.isYours("mkato", f) && !GitStory.isYours(nil, f))
    }
}
