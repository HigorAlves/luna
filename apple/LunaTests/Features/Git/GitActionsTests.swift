import Testing
import Foundation
@testable import Luna
import LunaCore
import LunaMachine
import LunaDesign

/// What Git asks of the machine, from the user's click only: how a merge is described before it is sent,
/// and how a pull request is named to an agent.
@MainActor
struct GitActionsTests {
    private typealias T = GitInboxTests
    private let machine = FakeMachine()
    private let fake = FakeHost()

    private func actions() -> GitActions {
        let connection = MachineConnection(client: MachineClient(transport: machine, tokenPath: "/tmp/t", token: fake.token), isTestHost: false, host: fake.host,
                                           running: { _ in [] }, pause: { _ in await Task.yield() })
        return GitActions(store: GitStore(), connection: connection)
    }

    private func pull(head: String?) -> GitPull {
        var pr = T.pr(28, repo: "acme/web", draft: true, mergeState: "BEHIND")
        pr.machine = MachinePullFacts(split: .mine, account: .id("c1"), mine: true, head: head)
        return T.pull(pr)
    }

    @Test func theMachineMergesAsTheRepoPicksAndTheBranchGoesUnlessItLivesInAFork() {
        let policy = GitMergePolicy.machine(fromFork: false)
        #expect(policy.deleteBranch && policy.branchLine == "Deleted after" && policy.methodLine == "The repo's, as the Harness picks it")
        let fork = GitMergePolicy.machine(fromFork: true)
        #expect(!fork.deleteBranch && fork.branchLine == "Kept (it lives in a fork)")
    }

    @Test func anAgentIsToldWhichPullRequestAndWhereItGoes() {
        let pull = T.pull(T.pr(28, repo: "HigorAlves/luna-notch"))
        #expect(GitAgentJob.header(pull) == "Pull request https://github.com/HigorAlves/luna-notch/pull/28 (luna-notch #28, feat/x → main).")
    }

    @Test func updateBranchGoesWithTheHeadItWasAskedAt() async throws {
        machine.answer("POST /github/prs/acme/web/28/update-branch", 202, "{}")
        try await actions().updateBranch(pull(head: "abc"))
        #expect(machine.last("POST /github/prs/acme/web/28/update-branch")?.json == .object(["expectedHead": "abc"]))
    }

    @Test func updateBranchWithNoHeadSendsNothingAndSaysWhy() async {
        await #expect(throws: GitActions.Failure.self) { try await actions().updateBranch(pull(head: nil)) }
        #expect(machine.requests.isEmpty)
        do { try await actions().updateBranch(pull(head: nil)) } catch { #expect(error.localizedDescription == "The head isn't known yet: read GitHub again.") }
    }

    @Test func aHeadThatMovedIsSaidInTheMachinesWords() async {
        machine.answer("POST /github/prs/acme/web/28/update-branch", 409, #"{"error":"head_moved","message":"the branch moved: read it again"}"#)
        do { try await actions().updateBranch(pull(head: "abc")); Issue.record("sent") } catch { #expect(error.localizedDescription == "the branch moved: read it again") }
    }

    @Test func readyForReviewIsOneCallOnThePullRequest() async throws {
        machine.answer("POST /github/prs/acme/web/28/ready", 200, "{}")
        try await actions().ready(pull(head: "abc"))
        #expect(machine.count("POST /github/prs/acme/web/28/ready") == 1)
    }
}
