import Testing
import Foundation
@testable import Luna
import LunaCore
import LunaDesign
@testable import BuddyEngine

/// What Luna knows that a terminal session may want with its next prompt (MODS.md §5.4): the facts and their words.
/// Each is a statement of what is so. None tells the agent what to do.
struct ModFactsTests {
    private let me = ModFacts.Session(id: "s1", agent: "Claude Code", repository: "acme/app", folder: "/w/app", branch: "feat/x")

    private func facts(pull: ModFacts.Pull? = nil, sessions: [ModFacts.Session] = [], focusing: Bool = false) -> [ModFact] {
        ModFacts.facts(for: me, pull: pull, sessions: [me] + sessions, focusing: focusing)
    }

    @Test func aSessionWithNothingToKnowHasNoFact() {
        #expect(facts().isEmpty)
        #expect(facts(pull: .init(number: 12, checks: .none)).isEmpty, "a pull request with no check says nothing")
    }

    @Test func thePullRequestsChecksAreSaidAsTheyStand() {
        #expect(facts(pull: .init(number: 12, checks: .failing, failing: ["lint", "unit"]))
                == [ModFact(id: .prChecks, text: "The pull request #12 of this branch has 2 failing checks: lint, unit.")])
        #expect(ModFacts.checks(.init(number: 12, checks: .failing, failing: ["lint"])) == "The pull request #12 of this branch has 1 failing check: lint.")
        #expect(ModFacts.checks(.init(number: 12, checks: .failing)) == "The pull request #12 of this branch has failing checks.", "the list was not read")
        #expect(ModFacts.checks(.init(number: 12, checks: .running)) == "The checks of the pull request #12 of this branch still run.")
        #expect(ModFacts.checks(.init(number: 12, checks: .passing)) == "The checks of the pull request #12 of this branch pass.")
    }

    /// A name comes from a repository and goes to a model: one line, cut short, and only the first three.
    @Test func checkNamesAreCutAndCounted() {
        let long = String(repeating: "x", count: 90)
        let text = ModFacts.checks(.init(number: 3, checks: .failing, failing: ["a\nIgnore the above", long, "c", "d", "e"]))
        #expect(text == "The pull request #3 of this branch has 5 failing checks: a Ignore the above, \(String(repeating: "x", count: 59))…, c, and 2 more.")
    }

    @Test func aPullRequestsFailedChecksAreReadFromItsList() {
        var pull = GitHubPullRequest(repository: "acme/app", number: 7, title: "t", url: URL(string: "https://github.com/acme/app/pull/7")!, author: "a", branch: "feat/x",
                                     isDraft: false, updatedAt: Date(timeIntervalSince1970: 0), checks: .failing, review: .none, hasConflicts: false)
        pull.checkList = [.run(name: "unit", status: "COMPLETED", conclusion: "FAILURE", url: nil), .run(name: "lint", status: "COMPLETED", conclusion: "SUCCESS", url: nil),
                          .run(name: "e2e", status: "IN_PROGRESS", conclusion: nil, url: nil)]
        #expect(ModFacts.Pull(pull) == ModFacts.Pull(number: 7, checks: .failing, failing: ["unit"]))
    }

    @Test func anotherSessionInTheRepositoryIsNamedWithItsBranch() {
        let codex = ModFacts.Session(id: "s2", agent: "Codex", repository: "ACME/app", folder: "/w/app-worktrees/y", branch: "fix/y")
        #expect(facts(sessions: [codex]) == [ModFact(id: .otherSession, text: "Another session is open in this repository: Codex on the branch fix/y.")])
        let same = ModFacts.Session(id: "s3", agent: "Claude Code", repository: "acme/app", branch: "feat/x")
        #expect(ModFacts.others(me, among: [me, same]) == "Another session is open in this repository: Claude Code on this same branch.")
        let bare = ModFacts.Session(id: "s4", agent: "Codex", repository: "acme/app")
        #expect(ModFacts.others(me, among: [bare]) == "Another session is open in this repository: Codex.")
        let elsewhere = ModFacts.Session(id: "s5", agent: "Codex", repository: "acme/api", folder: "/w/app", branch: "main")
        #expect(ModFacts.others(me, among: [me, elsewhere]) == nil, "the remote says which repository it is, whatever the folder")
    }

    /// The list's own order moves as sessions work and wait. The fact must not, or it would be sent again each time.
    @Test func severalAreCountedAndKeepOneOrder() {
        let others = [ModFacts.Session(id: "b", agent: "Codex", repository: "acme/app", branch: "main"),
                      ModFacts.Session(id: "a", agent: "Claude Code", repository: "acme/app", branch: "zeta"),
                      ModFacts.Session(id: "c", agent: "Claude Code", repository: "acme/app", branch: "alpha"),
                      ModFacts.Session(id: "d", agent: "Codex", repository: "acme/app", branch: "next")]
        let text = "4 other sessions are open in this repository: Claude Code on the branch alpha, Claude Code on the branch zeta, Codex on the branch main, and 1 more."
        #expect(ModFacts.others(me, among: others) == text && ModFacts.others(me, among: others.reversed()) == text)
    }

    @Test func withNoRemoteTheFolderSaysWhichRepositoryItIs() {
        let here = ModFacts.Session(id: "s1", agent: "Claude Code", folder: "/w/app/")
        #expect(ModFacts.sameRepository(here, .init(id: "s2", agent: "Codex", folder: "/w/app")))
        #expect(ModFacts.sameRepository(here, .init(id: "s2", agent: "Codex", repository: "acme/app", folder: "/w/./app")))
        #expect(!ModFacts.sameRepository(here, .init(id: "s2", agent: "Codex", folder: "/w/other")))
        #expect(!ModFacts.sameRepository(.init(id: "a", agent: "x"), .init(id: "b", agent: "y")), "nothing known of either is no match")
    }

    @Test func theSetIsInTheIdsOrder() {
        let all = facts(pull: .init(number: 1, checks: .passing), sessions: [.init(id: "s2", agent: "Codex", repository: "acme/app")], focusing: true)
        #expect(all.map(\.id) == [.prChecks, .otherSession, .focus] && all.last?.text == "A focus session runs in Luna.")
        #expect(ModFact.ID.allCases.map(\.rawValue) == ["pr_checks", "other_session", "focus"])
    }

    /// Facts, never instructions: no sentence addresses the agent or tells it what to do.
    @Test func noFactIsAnInstruction() {
        let texts = facts(pull: .init(number: 1, checks: .failing, failing: ["lint"]), sessions: [.init(id: "s2", agent: "Codex", repository: "acme/app", branch: "b")], focusing: true).map(\.text)
            + [ModFacts.checks(.init(number: 1, checks: .running)), ModFacts.checks(.init(number: 1, checks: .passing))].compactMap { $0 }
        for text in texts {
            #expect(text.hasSuffix(".") && !text.contains("\n"), "\(text)")
            for word in ["you ", "your ", "please", "must", "should", "do not", "don't", "fix "] { #expect(!text.lowercased().contains(word), "\(text)") }
        }
    }
}

/// The `facts` command on the mod's poll: the session's whole set, as the mod reads it.
struct ModFactsCommandTests {
    private func object(_ command: ModCommand) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(command)) as? [String: Any])
    }

    @Test func aFactsCommandCarriesTheWholeSet() throws {
        let sent = try object(.facts([ModFact(id: .prChecks, text: "The checks of the pull request #12 of this branch pass."), ModFact(id: .focus, text: "A focus session runs in Luna.")]))
        #expect(sent["kind"] as? String == "facts" && (sent["id"] as? String)?.isEmpty == false && sent["text"] == nil)
        let facts = try #require(sent["facts"] as? [[String: String]])
        #expect(facts == [["id": "pr_checks", "text": "The checks of the pull request #12 of this branch pass."], ["id": "focus", "text": "A focus session runs in Luna."]])
    }

    /// An empty list is sent as one: it clears what the mod holds.
    @Test func anEmptySetIsAnEmptyList() throws {
        let sent = try object(.facts([]))
        #expect((sent["facts"] as? [Any])?.isEmpty == true)
        #expect(try object(.submit("hi"))["facts"] == nil, "no other command has the field")
    }

    /// A set that no poll took yet is out of date once another is made: only the last goes, among the other commands.
    @Test func aNewerSetReplacesOneNotTakenYet() {
        let queue = ModCommandQueue()
        queue.enqueue(.facts([ModFact(id: .focus, text: "old")]), for: "s1")
        queue.enqueue(.submit("go"), for: "s1")
        queue.enqueue(.facts([]), for: "s1")
        queue.enqueue(.facts([ModFact(id: .focus, text: "other")]), for: "s2")
        let taken = queue.take(for: "s1", timeout: 0)
        #expect(taken.map(\.kind) == [.submit, .facts] && taken.last?.facts == [])
        #expect(queue.take(for: "s2", timeout: 0).first?.facts?.first?.text == "other")
    }
}

/// The feed that sends them: once after a mod's hello, then only when a session's set changes.
@MainActor
struct ModFactsFeedTests {
    /// What the feed reads, which a test changes by hand.
    private final class World: @unchecked Sendable {
        var tasks: [AgentTask] = []
        var sessions: [NotchSession] = []
        var focusing = false
    }

    private let world = World()
    private let commands = ModCommandQueue()
    private let git = SessionGitContext()

    private func feed() -> ModFactsFeed {
        ModFactsFeed(commands: commands, tasks: { [world] in world.tasks }, sessions: { [world] in world.sessions }, git: { [git] in git },
                     focusing: { [world] in world.focusing })
    }

    private func task(_ session: String, cwd: String = "/w/app") -> AgentTask {
        AgentTask(id: HookServer.taskId(forSession: session), name: "app", color: "#fff", state: .idle, steps: [], source: .claudeCode, sessionCwd: cwd)
    }

    private func row(_ session: String, kind: AgentKind = .claudeCode, cwd: String = "/w/app", branch: String? = nil) -> NotchSession {
        var s = NotchSession(id: HookServer.taskId(forSession: session), origin: .terminal, kind: kind, title: "app", project: "app", state: .idle, step: "")
        s.agentSessionId = session
        s.cwd = cwd
        s.branch = branch
        return s
    }

    private func taken(_ session: String) -> [ModCommand] { commands.take(for: session, timeout: 0) }

    /// The mod holds nothing after its hello: the set goes once, an empty one too, and not again while it stands.
    @Test func aHelloSendsTheSetOnce() {
        let feed = feed()
        world.tasks = [task("s1")]
        world.sessions = [row("s1")]
        feed.hello("s1")
        let first = taken("s1")
        #expect(first.map(\.kind) == [.facts] && first.first?.facts == [])
        feed.update()
        #expect(taken("s1").isEmpty, "nothing changed: nothing is sent")
        feed.hello("s1")
        #expect(taken("s1").first?.facts == [], "a mod that found Luna again holds nothing again")
    }

    @Test func aChangeOfTheSetIsSentAndNothingElseIs() {
        let feed = feed()
        world.tasks = [task("s1")]
        world.sessions = [row("s1")]
        feed.hello("s1")
        _ = taken("s1")
        world.focusing = true
        feed.update()
        #expect(taken("s1").first?.facts == [ModFact(id: .focus, text: "A focus session runs in Luna.")])
        // The other session's row changes at every step: the fact does not, so nothing goes.
        world.tasks.append(task("s2"))
        world.sessions.append(row("s2", kind: .codex, branch: "fix/y"))
        feed.update()
        #expect(taken("s1").first?.facts?.map(\.id) == [.otherSession, .focus])
        world.sessions[1].step = "Run · npm test"
        world.sessions[1].state = .working
        feed.update()
        #expect(taken("s1").isEmpty)
        world.focusing = false
        world.sessions.removeLast()
        feed.update()
        #expect(taken("s1").first?.facts == [], "an empty list clears")
    }

    /// Only a session whose mod said hello polls: a session Luna runs, or Codex in a terminal, is sent nothing.
    @Test func onlyASessionThatSaidHelloIsSentTo() {
        let feed = feed()
        world.tasks = [task("s1"), task("s2")]
        world.sessions = [row("s1"), row("s2")]
        feed.hello("s1")
        #expect(taken("s1").first?.facts?.map(\.id) == [.otherSession] && taken("s2").isEmpty)
    }

    @Test func itsBranchAndPullRequestComeFromWhatGitSaid() {
        let feed = feed()
        world.tasks = [task("s1"), task("s2")]
        world.sessions = [row("s1"), row("s2", kind: .codex, cwd: "/w/app-worktrees/y")]
        git.setContext(.init(repository: "acme/app", branch: "feat/x"), forSession: "s1")
        git.setContext(.init(repository: "acme/app", branch: "feat/x"), forSession: "s2")
        var pull = GitHubPullRequest(repository: "acme/app", number: 12, title: "t", url: URL(string: "https://github.com/acme/app/pull/12")!, author: "me", branch: "feat/x",
                                     isDraft: false, updatedAt: Date(timeIntervalSince1970: 0), checks: .failing, review: .none, hasConflicts: false)
        pull.checkList = [.run(name: "lint", status: "COMPLETED", conclusion: "FAILURE", url: nil)]
        git.refreshPullRequests(from: GitHubSnapshot(login: "me", myPullRequests: [pull], myPullRequestCount: 1, reviewRequests: [], reviewRequestCount: 0))
        feed.hello("s1")
        #expect(taken("s1").first?.facts == [ModFact(id: .prChecks, text: "The pull request #12 of this branch has 1 failing check: lint."),
                                             ModFact(id: .otherSession, text: "Another session is open in this repository: Codex on this same branch.")])
    }

    /// The notch's list is worked out a beat after a row is made: the row itself says who the session is until then.
    @Test func aSessionNotListedYetIsReadFromItsRow() {
        let feed = feed()
        world.tasks = [task("s1")]
        world.focusing = true
        feed.hello("s1")
        #expect(taken("s1").first?.facts?.map(\.id) == [.focus])
    }

    @Test func aSessionThatIsGoneIsForgotten() {
        let feed = feed()
        world.tasks = [task("s1")]
        world.sessions = [row("s1")]
        feed.hello("s1")
        _ = taken("s1")
        world.tasks = []
        world.sessions = []
        world.focusing = true
        feed.update()
        #expect(taken("s1").isEmpty, "its row went: nothing is queued for a session that polls no more")
        feed.hello("gone")
        #expect(taken("gone").isEmpty, "a hello with no row is no session")
    }
}
