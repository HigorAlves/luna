import Foundation
import Testing
@testable import Luna
import LunaCore
import LunaDesign
@testable import BuddyEngine

/// What Git asks before it sends anything through the machine, and what it holds meanwhile.
@MainActor
@Suite(.serialized, .tags(.serial))
struct GitDeskTests {
    private typealias T = GitInboxTests

    private final class World {
        var writer: MachineWriter = .login("me")
        var readers: [MachineReader] = []
    }

    private let world = World()
    private let state = IslandState.shared

    private func machinePR(_ n: Int = 28, head: String = "abc", blockers: [GitAction: String] = [:], checkout: URL? = nil, account: MachinePullFacts.Account = .id("c1")) -> GitHubPullRequest {
        var pr = T.pr(n, repo: "acme/web")
        pr.machine = MachinePullFacts(split: .readyToMerge, blockers: blockers, checkout: checkout, account: account, mine: true, head: head)
        return pr
    }

    private func show(_ prs: [GitHubPullRequest]) {
        var s = GitHubSnapshot(login: "me", myPullRequests: prs, myPullRequestCount: prs.count, reviewRequests: [], reviewRequestCount: 0)
        state.githubSnapshot = s
    }

    /// The desk over these PRs, and the state as it was once it's done.
    private func with(_ prs: [GitHubPullRequest], _ body: (GitDesk, GitStore) async throws -> Void) async rethrows {
        let saved = (state.githubSnapshot, state.githubAllSnapshot)
        defer { state.githubSnapshot = saved.0; state.githubAllSnapshot = saved.1 }
        show(prs)
        let store = GitStore()
        let desk = GitDesk(store: store, accounts: .init(readers: { [world] in world.readers }, writer: { [world] _ in world.writer }))
        try await body(desk, store)
    }

    private func answer(_ prompt: KeyPrompt, _ key: String) -> KeyPrompt.Step {
        var p = prompt
        return p.take(KeyInput(KeySequence.parse(key)!.first!.stroke))
    }

    @Test func mergeNamesThePRTheMethodTheBranchAndWhoItGoesAs() async throws {
        try await with([machinePR()]) { desk, store in
            let pull = try #require(store.pulls.first)
            let prompt = try #require(desk.prompt(.merge, pull))
            #expect(prompt.question == "Merge web #28 into main?")
            #expect(prompt.facts == [.init(label: "Method", value: "The repo's, as the Harness picks it"), .init(label: "Branch", value: "Deleted after"), .init(label: "As", value: "me")])
            #expect(prompt.accepts == .yOnly && prompt.tone == .plain)
            #expect(answer(prompt, "enter") == .stay, "↩ never merges")
            #expect(answer(prompt, "n") == .cancelled && answer(prompt, "y") == .answered(.yes))
            let close = try #require(desk.prompt(.close, pull))
            #expect(close.question == "Close web #28 without merging it?" && close.tone == .red && answer(close, "enter") == .stay)
            #expect(desk.prompt(.fixCI, pull) == nil && desk.prompt(.openOnGitHub, pull) == nil)
        }
    }

    /// An older machine, or an account GitHub hasn't named: no name is made up.
    @Test func anAccountThatIsntSaidIsNoLine() async throws {
        try await with([machinePR(account: .unsaid)]) { desk, store in
            world.writer = .unsaid
            let pull = try #require(store.pulls.first)
            let prompt = try #require(desk.prompt(.merge, pull))
            #expect(!prompt.facts.contains { $0.label == "As" })
        }
    }

    @Test func withNoAccountNothingIsAskedAndTheReasonIsSaid() async throws {
        try await with([machinePR(account: .notChosen)]) { desk, store in
            world.writer = .refused("no GitHub account is chosen for acme/web: choose one in Settings → Integrations → GitHub")
            let pull = try #require(store.pulls.first)
            #expect(desk.prompt(.merge, pull) == nil && desk.prompt(.close, pull) == nil && desk.clonePrompt(pull) == nil)
            #expect(desk.off(pull) == "no GitHub account is chosen for acme/web: choose one in Settings → Integrations → GitHub")
            #expect(desk.facts(pull, filtered: false, refreshing: false, hasAll: true, hasRows: true).cloneOff == desk.off(pull))
        }
    }

    @Test func aPushAnotherAccountOrARefusalMeanwhileMakesTheAnswerSendNothing() async throws {
        try await with([machinePR()]) { desk, store in
            let pull = try #require(store.pulls.first)
            let target = GitPrompts.target(pull, as: .login("me"))
            #expect(desk.holds(target, pull.id, action: .merge))
            show([machinePR(head: "def")])
            _ = store.pulls
            await eventually("the push is seen") { !desk.holds(target, pull.id, action: .merge) }
            #expect(!desk.holds(target, pull.id, action: .merge), "pushed since")
            #expect(desk.holds(target, pull.id), "a comment doesn't mind a push")
            show([machinePR(blockers: [.merge: "a check is red"])])
            await eventually("the blocker is seen") { desk.holds(target, pull.id, action: .close) }
            #expect(!desk.holds(target, pull.id, action: .merge) && desk.holds(target, pull.id, action: .close))
            show([machinePR()])
            await eventually("the blocker is gone") { desk.holds(target, pull.id, action: .merge) }
            world.writer = .login("me-work")
            #expect(!desk.holds(target, pull.id, action: .merge) && !desk.holds(target, pull.id), "never as another account than the one shown")
            world.writer = .refused("why")
            #expect(!desk.holds(target, pull.id))
            world.writer = .login("me")
            show([])
            await eventually("the pull is gone") { !desk.holds(target, pull.id) }
            #expect(!desk.holds(target, pull.id), "gone")
        }
    }

    @Test func whileTheMachineCantBeReachedNothingIsAskedOrKeptForLater() async throws {
        try await with([machinePR()]) { desk, store in
            let pull = try #require(store.pulls.first)
            let target = GitPrompts.target(pull, as: .login("me"))
            let before = state.machineProblem
            defer { state.machineProblem = before }
            state.machineProblem = "The Luna machine isn't running at 127.0.0.1:4318."
            #expect(desk.prompt(.merge, pull) == nil && desk.off(pull) == "the Harness can't be reached" && !desk.holds(target, pull.id))
            let facts = desk.facts(pull, filtered: false, refreshing: false, hasAll: true, hasRows: true)
            #expect(facts.off?[.merge] == "the Harness can't be reached" && facts.off?[.review] != nil && facts.off?[.openOnGitHub] == nil)
            #expect(!desk.ask(.merge, pull) && desk.failure(.init(pull.id, "merge")) == "The Harness can't be reached.")
        }
    }

    @Test func cloneSaysWhyItCant() async throws {
        try await with([machinePR(checkout: URL(fileURLWithPath: "/r/web"))]) { desk, store in
            let pull = try #require(store.pulls.first)
            #expect(desk.clonePrompt(pull) == nil)
            #expect(GitDesk.cloneOff(pull, writer: .unsaid) == "already checked out")
        }
        var cloning = machinePR()
        cloning.machine?.cloning = true
        #expect(GitDesk.cloneOff(T.pull(cloning, checkout: false), writer: .unsaid) == "the Harness is cloning it now")
    }

    @Test func oneOfAKindIsOutAtATimeAndARefusalIsKeptInItsWords() async {
        let desk = GitDesk(store: GitStore(), accounts: .init())
        let slot = GitDesk.Slot("acme/web#28", "merge")
        var sent = 0
        desk.send(slot) { sent += 1; throw GitActions.Failure(message: "GitHub: the branch is behind") }
        desk.send(slot) { sent += 1 }
        #expect(desk.isWorking(slot))
        await eventually("answered") { !desk.isWorking(slot) }
        #expect(sent == 1 && desk.failure(slot) == "GitHub: the branch is behind")
        desk.send(slot) {}
        await eventually("answered") { !desk.isWorking(slot) }
        #expect(desk.failure(slot) == nil)
    }

    // MARK: Accounts

    @Test func anAccountsNameIsSaidOnlyWhereTheyMix() async throws {
        try await with([machinePR()]) { desk, store in
            let pull = try #require(store.pulls.first)
            world.readers = [MachineReader(id: "c1", login: "me", error: nil, readAt: nil)]
            #expect(desk.tag(pull) == nil && !desk.isMixed)
            world.readers.append(MachineReader(id: "c2", login: "work", error: nil, readAt: nil))
            #expect(desk.tag(pull) == "me" && desk.isMixed)
            #expect(GitInbox.subtitle(count: 5, accounts: 2) == "5 pull requests from 2 accounts · oldest first")
            #expect(GitInbox.subtitle(count: 1, accounts: 1) == "1 pull request · oldest first")
            #expect(GitInbox.accounts(store.pulls, in: .needsYou) == 1)
            #expect(GitInbox.pulls(store.pulls, in: .account("c1")).count == 1 && GitInbox.pulls(store.pulls, in: .account("c2")).isEmpty)
            #expect(GitInbox.title(.account("c2"), readers: world.readers) == "work")
        }
    }

    @Test func whatIsWrongWithAnAccountIsSaidAndThatTheOthersCarryOn() {
        let failing = MachineReader(id: "c2", login: "higor-acme", error: "GitHub refused the token (401)", readAt: nil, pulls: 2)
        #expect(GitAccountWords.failed(failing, others: 2) == "higor-acme: GitHub refused the token (401). Its 2 pull requests show as last read; the other accounts carry on.")
        #expect(GitAccountWords.failed(MachineReader(id: "c", login: "a", error: "no", readAt: nil), others: 1) == "a: no. The other account carries on.")
        #expect(GitAccountWords.unchosenLine(["acme/web"]) == "acme/web has no account: several see it. Nothing is sent to it until you choose one.")
        #expect(GitAccountWords.unchosenLine(["a/a", "b/b", "c/c"]) == "a/a, b/b and 1 more have no account: several see them. Nothing is sent to them until you choose one.")
        #expect(GitAccountWords.facts(failing) == "2 pull requests")
        #expect(GitAccountWords.facts(MachineReader(id: "c", login: "a", error: nil, readAt: nil)) == "Not read yet")
    }

    // MARK: Update branch and Ready for review

    private func headed(_ pr: GitHubPullRequest, head: String? = "abc1234def") -> GitPull {
        var read = pr
        read.machine = MachinePullFacts(split: .mine, account: .id("c1"), mine: true, head: head)
        return T.pull(read)
    }

    private func bareDesk() -> GitDesk { GitDesk(store: GitStore(), accounts: .init(writer: { [world] _ in world.writer })) }

    @Test func updateBranchAsksFromTheBaseNamesTheHeadAndTakesYOrReturn() throws {
        let desk = bareDesk()
        let behind = headed(T.pr(29, repo: "HigorAlves/luna-notch", mergeState: "BEHIND"))
        #expect(desk.updateBranchOff(behind) == nil)
        let prompt = try #require(desk.updateBranchPrompt(behind))
        #expect(prompt.question == "Update the branch of luna-notch #29 from main?" && prompt.verb == "Update" && prompt.accepts == .yOrReturn)
        #expect(prompt.facts == [.init(label: "Head", value: "abc1234: GitHub refuses it if the head moved"), .init(label: "How", value: "GitHub merges main into it"), .init(label: "As", value: "me")])
        #expect(answer(prompt, "enter") == .answered(.yes) && answer(prompt, "y") == .answered(.yes) && answer(prompt, "n") == .cancelled)
    }

    @Test func updateBranchIsOffForAForkWhenNotBehindWithoutAHeadAndWithoutAnAccount() {
        let desk = bareDesk()
        #expect(desk.updateBranchOff(headed(T.pr(29, mergeState: "BEHIND", fork: true))) == "its branch lives in a fork")
        #expect(desk.updateBranchOff(headed(T.pr(29, mergeState: "CLEAN"))) == "its branch is not behind main")
        #expect(desk.updateBranchOff(headed(T.pr(29, mergeState: "BEHIND"), head: nil)) == "the head isn't known yet")
        #expect(desk.updateBranchPrompt(headed(T.pr(29, mergeState: "CLEAN"))) == nil)
        world.writer = .refused("no GitHub account is chosen for o/a")
        #expect(desk.updateBranchOff(headed(T.pr(29, mergeState: "BEHIND"))) == "no GitHub account is chosen for o/a")
        #expect(desk.updateBranchPrompt(headed(T.pr(29, mergeState: "BEHIND"))) == nil)
    }

    @Test func aRefusedUpdateBranchKeepsItsReasonWhereItsAnswerWouldBe() {
        let desk = bareDesk()
        let fork = headed(T.pr(29, mergeState: "BEHIND", fork: true))
        #expect(!desk.askUpdateBranch(fork))
        #expect(desk.failure(.init(fork.id, "updateBranch")) == "Its branch lives in a fork.")
    }

    @Test func readyForReviewAsksAndNamesWhatGitHubDoesNext() throws {
        let desk = bareDesk()
        let draft = headed(T.pr(26, repo: "HigorAlves/luna-notch", draft: true))
        #expect(desk.readyOff(draft) == nil)
        let prompt = try #require(desk.readyPrompt(draft))
        #expect(prompt.question == "Mark luna-notch #26 ready for review?" && prompt.verb == "Ready for review" && prompt.accepts == .yOrReturn)
        #expect(prompt.facts == [.init(label: "Then", value: "GitHub tells the reviewers asked"), .init(label: "As", value: "me")])
    }

    @Test func readyForReviewIsOffForATeammatesAndForOneThatIsNotADraft() {
        let desk = bareDesk()
        let theirs = headed(T.pr(26, author: "ana", draft: true))
        #expect(desk.readyOff(theirs) == "it is not yours" && desk.readyPrompt(theirs) == nil)
        let open = headed(T.pr(26))
        #expect(desk.readyOff(open) == "it is not a draft" && desk.readyPrompt(open) == nil)
        #expect(!desk.askReady(open) && desk.failure(.init(open.id, "ready")) == "It is not a draft.")
        world.writer = .refused("why")
        #expect(desk.readyOff(headed(T.pr(26, draft: true))) == "why")
    }
}
