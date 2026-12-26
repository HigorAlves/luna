import Foundation
import LunaMachine
import Testing
@testable import Luna
import LunaCore
import LunaDesign
@testable import BuddyEngine

/// A pull request read on demand through the machine, and a person's comments, replies, resolves and re-runs.
@MainActor
@Suite(.serialized, .tags(.serial))
struct GitPullDetailsTests {
    private typealias T = GitInboxTests
    private let machine = FakeMachine()

    private final class World { var on = true }
    private let world = World()

    private func details() -> (GitPullDetails, GitDesk) {
        let desk = GitDesk(store: GitStore(), accounts: .init(writer: { _ in .login("me") }))
        let client = MachineClient(transport: machine, tokenPath: "/tmp/t", token: { "t" })
        return (GitPullDetails(desk: desk, isOn: { [world] in world.on }, client: { client }), desk)
    }

    private var pull: GitPull {
        var pr = T.pr(28, repo: "acme/web")
        pr.machine = MachinePullFacts(split: .mine, account: .id("c1"), mine: true, head: "abc")
        return T.pull(pr)
    }

    static func detail(threads: String = "[]", files: String = "[]", state: String = "open", checks: String? = nil, comments: String? = nil) -> String {
        let checks = checks ?? #"{"state":"failure","passed":1,"total":2,"failed":[{"name":"lint","state":"FAILURE","url":"https://ci/1"}],"all":[{"name":"build","state":"SUCCESS","url":null},{"name":"lint","state":"FAILURE","url":"https://ci/1"}]}"#
        let extra = comments.map { ",\"comments\":\($0)" } ?? ""
        return #"{"repo":"acme/web","number":28,"state":"\#(state)","facts":{"repo":"acme/web","number":28,"title":"feat: export","url":"https://github.com/acme/web/pull/28","author":"me","isDraft":false,"headRef":"feat/x","baseRef":"main","mine":true,"reviewRequested":false,"reviewDecision":"CHANGES_REQUESTED","mergeable":"CONFLICTING","mergeState":"DIRTY","checks":\#(checks),"unresolvedThreads":1,"account":"c1"},"threads":\#(threads),"reviews":[],"files":\#(files)\#(extra)}"#
    }
    private static let threads = #"[{"id":"T1","path":"src/a.ts","line":8,"resolved":false,"outdated":false,"comments":[{"author":"jrocha","body":" why? ","at":"2026-11-27T10:00:00Z"},{"author":"me","body":"because","at":"x"}]},{"id":"T2","path":null,"line":null,"resolved":true,"outdated":true,"comments":[]}]"#
    private static let files = #"[{"path":"src/a.ts","additions":4,"deletions":1},{"path":"b.png","additions":0,"deletions":0,"previousPath":"a.png"}]"#

    @Test func aPickReadsItOnceWithItsThreadsAndFiles() async throws {
        machine.answer("GET /github/prs/acme/web/28", 200, Self.detail(threads: Self.threads, files: Self.files))
        let (d, _) = details()
        await d.read(pull)
        let read = try #require(d.detail(pull))
        #expect(read.open.map(\.place) == ["a.ts:8"] && read.open[0].comments.map(\.body) == ["why?", "because"])
        #expect(read.settled.map(\.id) == ["T2"] && read.settled[0].place == "On the pull request")
        #expect(read.files.map(\.path) == ["src/a.ts", "b.png"] && read.files[1].previousPath == "a.png")
        await d.read(pull)
        #expect(machine.count("GET /github/prs/acme/web/28") == 1, "not again while nothing changed")
        await d.read(pull, again: true)
        #expect(machine.count("GET /github/prs/acme/web/28") == 2)
    }

    @Test func aReadThatFailsKeepsWhatWasReadAndSaysWhy() async {
        machine.answer("GET /github/prs/acme/web/28", 200, Self.detail(threads: Self.threads))
        let (d, _) = details()
        await d.read(pull)
        machine.answer("GET /github/prs/acme/web/28", 502, #"{"error":"github_failed","message":"GitHub: 502"}"#)
        await d.read(pull, again: true)
        #expect(d.detail(pull) != nil && d.problem(pull) == "GitHub: 502")
    }

    @Test func offIsAsIfNeverSetUp() async {
        machine.answer("GET /github/prs/acme/web/28", 200, Self.detail())
        let (d, _) = details()
        await d.read(pull)
        d.say("half a thought", .comment, on: pull)
        d.forget()
        #expect(d.detail(pull) == nil && d.words(.comment, on: pull).isEmpty)
        world.on = false
        await d.read(pull)
        #expect(d.detail(pull) == nil && machine.count("GET /github/prs/acme/web/28") == 1)
        // One asked before it was off is nobody's.
        world.on = true
        machine.hold("GET /github/prs/acme/web/28")
        let late = Task { await d.read(pull) }
        await eventually("asked") { machine.count("GET /github/prs/acme/web/28") == 2 }
        d.forget()
        machine.release("GET /github/prs/acme/web/28")
        await late.value
        #expect(d.detail(pull) == nil)
    }

    // MARK: Words

    @Test func aCommentIsSentOnceUnderItsKeyAndItsWordsGoOnceItIsThere() async throws {
        machine.answer("POST /github/prs/acme/web/28/comments", 502, #"{"error":"github_failed","message":"GitHub: 502"}"#)
        let (d, desk) = details()
        let slot = GitDesk.Slot(pull.id, GitPullDetails.Part.comment.name)
        #expect(d.prompt(.comment, on: pull) == nil, "nothing to say")
        d.say("  Looks right.  ", .comment, on: pull)
        let prompt = try #require(d.prompt(.comment, on: pull))
        #expect(prompt.question == "Comment on web #28?" && prompt.facts == [.init(label: "Says", value: "Looks right."), .init(label: "As", value: "me")])
        #expect(prompt.accepts == .yOnly)
        d.send(.comment, on: pull)
        await eventually("refused") { !desk.isWorking(slot) }
        #expect(desk.failure(slot) == "GitHub: 502" && d.words(.comment, on: pull) == "  Looks right.  ", "nothing typed is lost")
        let first = machine.last("POST /github/prs/acme/web/28/comments")?.headers["Idempotency-Key"]
        machine.answer("POST /github/prs/acme/web/28/comments", 201, #"{"id":"1","url":"u"}"#)
        machine.answer("GET /github/prs/acme/web/28", 200, Self.detail())
        d.send(.comment, on: pull)
        await eventually("sent") { d.words(.comment, on: pull).isEmpty }
        #expect(machine.last("POST /github/prs/acme/web/28/comments")?.headers["Idempotency-Key"] == first, "a retry can't post twice")
        #expect(machine.body("POST /github/prs/acme/web/28/comments") == ["body": "Looks right."])
        await eventually("read again") { d.detail(pull) != nil }
    }

    @Test func onePostedOrNotIsSentAgainOnlyOnAnotherYes() async throws {
        machine.answer("POST /github/prs/acme/web/28/threads/T1/replies", 409, #"{"error":"idempotency_pending","message":"the first request with this Idempotency-Key has no recorded answer"}"#)
        machine.answer("GET /github/prs/acme/web/28", 200, Self.detail(threads: Self.threads))
        let (d, desk) = details()
        await d.read(pull)
        let part = GitPullDetails.Part.reply("T1"), slot = GitDesk.Slot(pull.id, part.name)
        d.say("Done.", part, on: pull)
        d.send(part, on: pull)
        await eventually("pending") { !desk.isWorking(slot) }
        let prompt = try #require(d.prompt(part, on: pull))
        #expect(prompt.verb == "Reply again" && prompt.facts.contains { $0.label == "It may be there" } && prompt.facts.first == .init(label: "Thread", value: "a.ts:8"))
        let first = machine.last("POST /github/prs/acme/web/28/threads/T1/replies")?.headers["Idempotency-Key"]
        machine.answer("POST /github/prs/acme/web/28/threads/T1/replies", 201, #"{"id":"1","url":"u"}"#)
        d.send(part, on: pull)
        await eventually("sent") { d.words(part, on: pull).isEmpty }
        #expect(machine.last("POST /github/prs/acme/web/28/threads/T1/replies")?.headers["Idempotency-Key"] != first)
    }

    @Test func withNoAccountNothingIsSent() async throws {
        let desk = GitDesk(store: GitStore(), accounts: .init(writer: { _ in .refused("no GitHub account is chosen for acme/web") }))
        let client = MachineClient(transport: machine, tokenPath: "/tmp/t", token: { "t" })
        let d = GitPullDetails(desk: desk, isOn: { true }, client: { client })
        d.say("hi", .comment, on: pull)
        #expect(d.prompt(.comment, on: pull) == nil)
        d.send(.comment, on: pull)
        #expect(machine.requests.isEmpty && desk.failure(.init(pull.id, "comment")) == "No GitHub account is chosen for acme/web.")
    }

    // MARK: Threads, checks, files

    @Test func aThreadIsResolvedAndLeavesTheOpenOnes() async throws {
        machine.answer("GET /github/prs/acme/web/28", 200, Self.detail(threads: Self.threads))
        machine.answer("POST /github/prs/acme/web/28/threads/T1/resolve", 200, #"{"resolved":true}"#)
        let (d, _) = details()
        await d.read(pull)
        let prompt = try #require(d.prompt(.resolve("T1"), on: pull))
        #expect(prompt.question == "Resolve this thread on web #28?" && prompt.facts.contains(.init(label: "By", value: "jrocha")))
        // Before the read that follows it comes back.
        machine.hold("GET /github/prs/acme/web/28")
        d.send(.resolve("T1"), on: pull)
        await eventually("resolved") { d.detail(pull)?.open.isEmpty == true }
        machine.release("GET /github/prs/acme/web/28")
        #expect(machine.last("POST /github/prs/acme/web/28/threads/T1/resolve")?.json == .object(["resolved": true]))
    }

    @Test func theFailedChecksRunAgain() async throws {
        machine.answer("POST /github/prs/acme/web/28/checks/rerun", 202, #"{"rerun":["77"]}"#)
        machine.answer("GET /github/prs/acme/web/28", 200, Self.detail())
        let (d, desk) = details()
        var red = pull
        red = T.pull({ var pr = red.pr; pr.checkList = [GitHubCheck(name: "lint", state: "FAILURE", verdict: .failed, url: nil)]; return pr }())
        let prompt = try #require(d.prompt(.rerun, on: red))
        #expect(prompt.question == "Run the failed checks of web #28 again?" && prompt.facts.first == .init(label: "Failed", value: "lint"))
        #expect(d.prompt(.rerun, on: pull) == nil, "none failed")
        d.send(.rerun, on: red)
        await eventually("sent") { machine.count("POST /github/prs/acme/web/28/checks/rerun") == 1 && !desk.isWorking(.init(red.id, "rerun")) }
        #expect(d.saidOfChecks(red) == "1 run started again")
    }

    @Test func aFilesPatchIsReadWhenItIsOpenedAndKeptForThatHead() async throws {
        machine.answer("GET /github/prs/acme/web/28/files/patch", 200, #"{"path":"src/a.ts","previousPath":null,"patch":"@@ -1,2 +1,2 @@\n same\n--- gone\n+++ new\n\\ No newline at end of file","truncated":false}"#)
        let (d, _) = details()
        await d.readPatch("src/a.ts", of: pull)
        await d.readPatch("src/a.ts", of: pull)
        #expect(machine.count("GET /github/prs/acme/web/28/files/patch") == 1)
        guard case .read(let patch) = d.patch("src/a.ts", of: pull) else { Issue.record("not read"); return }
        // A removed "-- gone" is a line of the file's, not a diff's header.
        #expect(patch.lines.map(\.mark) == [.hunk, .same, .removed, .added] && patch.lines[2].text == "-- gone")
        machine.answer("GET /github/prs/acme/web/28/files/patch", 404, #"{"error":"no_file","message":"it does not change that file"}"#)
        await d.readPatch("other", of: pull)
        #expect(d.patch("other", of: pull) == .failed("it does not change that file"))
    }

    @Test func aPatchGitHubLeftOutSaysSo() {
        #expect(GitPatch(patch: nil, truncated: true).why == "GitHub left this change out: it is too large. Open it on GitHub.")
        #expect(GitPatch(patch: nil, truncated: false).why == "No text changed here: a binary file, or a new name.")
        #expect(GitPatch(patch: "@@ -1 +1 @@\n-a\n+b", truncated: false).why == nil)
    }

    // MARK: The story, the checks and the new writes

    private static let timeline = #"{"items":[{"id":"g2","at":"2026-11-27T10:05:00Z","kind":"pushed","repo":"acme/web","number":28,"title":"feat: export","url":"https://github.com/acme/web/pull/28","actor":"mkato","mine":false,"text":"mkato pushed 2 commits to web #28","short":"mkato pushed 2 commits"},{"id":"g1","at":"2026-11-27T10:00:00Z","kind":"opened","repo":"acme/web","number":28,"title":"feat: export","url":"https://github.com/acme/web/pull/28","actor":"me","mine":true,"text":"You opened web #28"}]}"#
    private static let checksRead = #"{"head":"abc","checks":[{"name":"build","state":"SUCCESS","verdict":"passed","url":null,"runId":null},{"name":"lint","state":"FAILURE","verdict":"failed","url":"https://ci/1","runId":"77","startedAt":"2026-11-27T10:00:00Z","completedAt":"2026-11-27T10:02:00Z"}],"failures":[{"runId":"77","checks":["lint"],"gist":"no-unused-vars at a.ts:3"}]}"#

    @Test func theDetailKeepsItsConversationAndItsState() async throws {
        let comments = #"[{"id":"C1","author":"jrocha","body":" ship it ","at":"2026-11-27T10:00:00Z","url":"https://github.com/acme/web/pull/28#issuecomment-1"},{"id":"C2","author":null,"body":"gone","at":null,"url":"https://github.com/acme/web/pull/28#issuecomment-2"}]"#
        machine.answer("GET /github/prs/acme/web/28", 200, Self.detail(state: "merged", comments: comments))
        let (d, _) = details()
        await d.read(pull)
        let read = try #require(d.detail(pull))
        #expect(read.state == "merged")
        #expect(read.comments.map(\.id) == ["C1", "C2"] && read.comments[0].body == "ship it" && read.comments[0].author == "jrocha")
        #expect(read.comments[1].author == "someone" && read.comments[1].at == nil)
        // A machine older than the comments sends none.
        machine.answer("GET /github/prs/acme/web/28", 200, Self.detail())
        await d.read(pull, again: true)
        #expect(d.detail(pull)?.comments == [])
    }

    @Test func theTimelineIsReadOnceAndMapsTheMachinesItems() async throws {
        machine.answer("GET /github/prs/acme/web/28/activity", 200, Self.timeline)
        let (d, _) = details()
        #expect(d.timeline(pull) == nil && d.keepsTimeline)
        await d.readTimeline(pull)
        let events = try #require(d.timeline(pull))
        #expect(events.map(\.id) == ["g2", "g1"] && events[0].kind == .pushed && events[0].short == "mkato pushed 2 commits")
        #expect(events[1].mine && events[1].short == "You opened web #28", "short is the text when missing")
        await d.readTimeline(pull)
        #expect(machine.count("GET /github/prs/acme/web/28/activity") == 1, "not again while nothing changed")
        await d.readTimeline(pull, again: true)
        #expect(machine.count("GET /github/prs/acme/web/28/activity") == 2)
        #expect(!d.isReadingTimeline(pull))
    }

    @Test func anOlderMachinesNoRouteLeavesNoTimelineAndNoProblem() async {
        machine.answer("GET /github/prs/acme/web/28", 200, Self.detail())
        machine.answer("GET /github/prs/acme/web/28/activity", 404, #"{"error":"not_found","message":"no such route"}"#)
        let (d, _) = details()
        await d.read(pull)
        await d.readTimeline(pull)
        #expect(d.timeline(pull) == nil && !d.keepsTimeline && d.problem(pull) == nil)
        await d.readTimeline(pull)
        #expect(machine.count("GET /github/prs/acme/web/28/activity") == 1, "not asked again of a machine that has none")
    }

    @Test func aTimelineIsTheOneOfItsOwnPullRequestAndAnswersAfterForgettingAreDropped() async {
        machine.answer("GET /github/prs/acme/web/28/activity", 200, Self.timeline)
        let (d, _) = details()
        let elsewhere = T.pull(T.pr(29, repo: "acme/web"))
        machine.hold("GET /github/prs/acme/web/28/activity")
        let late = Task { await d.readTimeline(pull) }
        await eventually("asked") { machine.count("GET /github/prs/acme/web/28/activity") == 1 }
        #expect(d.isReadingTimeline(pull) && !d.isReadingTimeline(elsewhere))
        d.forget()
        machine.release("GET /github/prs/acme/web/28/activity")
        await late.value
        #expect(d.timeline(pull) == nil && d.timeline(elsewhere) == nil)
    }

    @Test func theChecksMapTheirFailuresAndAreReadByHead() async throws {
        machine.answer("GET /github/prs/acme/web/28/checks", 200, Self.checksRead)
        let (d, _) = details()
        #expect(d.checks(pull) == nil)
        await d.readChecks(pull)
        let read = try #require(d.checks(pull))
        #expect(read.head == "abc" && read.checks.map(\.name) == ["build", "lint"] && read.checks.map(\.verdict) == [.passed, .failed])
        #expect(read.checks[1].runId == "77" && read.checks[1].url?.absoluteString == "https://ci/1" && read.checks[1].completedAt != nil)
        #expect(read.failures == [.init(runId: "77", checks: ["lint"], gist: "no-unused-vars at a.ts:3")])
        await d.readChecks(pull)
        #expect(machine.count("GET /github/prs/acme/web/28/checks") == 1)
        // The pull request shown is at another head: what was read for the old one is not shown.
        var pushed = pull.pr
        pushed.machine?.head = "def"
        #expect(d.checks(T.pull(pushed)) == nil)
        await d.readChecks(T.pull(pushed))
        #expect(machine.count("GET /github/prs/acme/web/28/checks") == 2)
    }

    @Test func aChecksReadFromAnOlderMachineIsNoProblem() async {
        machine.answer("GET /github/prs/acme/web/28", 200, Self.detail())
        machine.answer("GET /github/prs/acme/web/28/checks", 404, #"{"error":"not_found","message":"no such route"}"#)
        let (d, _) = details()
        await d.read(pull)
        await d.readChecks(pull)
        #expect(d.checks(pull) == nil && d.problem(pull) == nil && !d.isReadingChecks(pull))
    }

    @Test func aLineCommentAsksFirstSaysItsPlaceAndGoesWithTheHeadUnderItsKey() async throws {
        machine.answer("POST /github/prs/acme/web/28/threads", 201, #"{"id":"1","url":"u"}"#)
        machine.answer("GET /github/prs/acme/web/28", 200, Self.detail())
        let (d, _) = details()
        let part = GitPullDetails.Part.lineComment(GitLineAnchor(path: "agents/hooks.ts", line: 88))
        #expect(part.name == "line:agents/hooks.ts:88")
        #expect(d.prompt(part, on: pull) == nil, "nothing to say")
        d.say("  Why here?  ", part, on: pull)
        let prompt = try #require(d.prompt(part, on: pull))
        #expect(prompt.question == "Comment on web #28 at hooks.ts:88?" && prompt.verb == "Comment" && prompt.accepts == .yOnly)
        #expect(prompt.facts == [.init(label: "Line", value: "agents/hooks.ts:88"), .init(label: "Says", value: "Why here?"), .init(label: "As", value: "me")])
        d.send(part, on: pull)
        await eventually("sent") { d.words(part, on: pull).isEmpty }
        let call = try #require(machine.last("POST /github/prs/acme/web/28/threads"))
        #expect(call.headers["Idempotency-Key"]?.isEmpty == false)
        #expect(call.json == .object(["commitId": "abc", "path": "agents/hooks.ts", "line": 88, "side": "RIGHT", "body": "Why here?"]))
    }

    @Test func aLineCommentOnAMovedHeadSaysSoInTheMachinesWordsAndKeepsWhatWasTyped() async {
        machine.answer("POST /github/prs/acme/web/28/threads", 409, #"{"error":"head_moved","message":"the branch moved: read it again"}"#)
        let (d, desk) = details()
        let part = GitPullDetails.Part.lineComment(GitLineAnchor(path: "a.ts", line: 3))
        let slot = GitDesk.Slot(pull.id, part.name)
        d.say("Hm.", part, on: pull)
        d.send(part, on: pull)
        await eventually("refused") { !desk.isWorking(slot) }
        #expect(desk.failure(slot) == "the branch moved: read it again" && d.words(part, on: pull) == "Hm.")
    }

    @Test func aLineCommentNeedsTheHeadAndSendsNothingWithoutIt() {
        let (d, desk) = details()
        var headless = pull.pr
        headless.machine?.head = nil
        let none = T.pull(headless)
        let part = GitPullDetails.Part.lineComment(GitLineAnchor(path: "a.ts", line: 3))
        d.say("Hm.", part, on: none)
        #expect(d.prompt(part, on: none) == nil)
        d.send(part, on: none)
        #expect(machine.requests.isEmpty && desk.failure(.init(none.id, part.name)) == "The head isn't known yet: read GitHub again.")
    }

    @Test func aThreadIsOpenedAgainAfterAskingWithYOrReturn() async throws {
        machine.answer("GET /github/prs/acme/web/28", 200, Self.detail(threads: Self.threads))
        machine.answer("POST /github/prs/acme/web/28/threads/T2/resolve", 200, #"{"resolved":false}"#)
        let (d, _) = details()
        await d.read(pull)
        #expect(d.prompt(.unresolve("T1"), on: pull) == nil, "it is open already")
        let prompt = try #require(d.prompt(.unresolve("T2"), on: pull))
        #expect(prompt.question == "Open this thread again on web #28?" && prompt.verb == "Open again" && prompt.accepts == .yOrReturn)
        #expect(prompt.facts == [.init(label: "Thread", value: "On the pull request"), .init(label: "By", value: "someone"), .init(label: "As", value: "me")])
        #expect(GitPullDetails.Part.unresolve("T2").name == "unresolve:T2")
        // Before the read that follows it comes back.
        machine.hold("GET /github/prs/acme/web/28")
        d.send(.unresolve("T2"), on: pull)
        await eventually("open") { d.detail(pull)?.open.map(\.id) == ["T1", "T2"] }
        machine.release("GET /github/prs/acme/web/28")
        #expect(machine.last("POST /github/prs/acme/web/28/threads/T2/resolve")?.json == .object(["resolved": false]))
    }
}
