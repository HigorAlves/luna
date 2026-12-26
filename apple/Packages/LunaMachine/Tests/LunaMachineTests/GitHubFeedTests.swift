import Foundation
import Testing
@testable import LunaMachine

private func read<T: Decodable>(_ json: String, as type: T.Type = T.self) throws -> T { try JSONDecoder().decode(T.self, from: Data(json.utf8)) }

private final class FeedWire: MachineTransport, @unchecked Sendable {
    var answers: [String: (Int, String)] = [:]
    private(set) var requests: [URLRequest] = []
    private let lock = NSLock()

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { requests.append(request) }
        let (status, body) = answers["\(request.httpMethod ?? "") \(request.url!.path())"] ?? (404, #"{"error":"not_found","message":"no"}"#)
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    func lines(for request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<String, Error>) { throw URLError(.unsupportedURL) }

    var client: MachineClient { MachineClient(transport: self, tokenPath: "/tmp/token", token: { "t" }) }
    var last: URLRequest { requests.last! }
    var sent: WireValue? { last.httpBody.flatMap { try? JSONDecoder().decode(WireValue.self, from: $0) } }
    var route: String { "\(last.httpMethod ?? "") \(last.url!.path())" }
}

private let base = #"""
{"repo":"acme/web","number":4,"title":"t","url":"u","author":"a","mine":false,"reviewRequested":true,"isDraft":false,"headRef":"h","baseRef":"main","fromFork":false,
 "reviewDecision":null,"mergeable":"MERGEABLE","mergeState":"CLEAN","checks":{"state":"success","passed":1,"total":1,"failed":[],"all":[{"name":"lint","state":"SUCCESS","url":null}]},
 "unresolvedThreads":0,"split":"mine","localPath":null,"task":null,"updatedAt":"2026-12-01T10:00:00Z"
"""#

private let item = #"""
{"id":"comment:9","at":"2026-12-01T10:00:00.000Z","kind":"commented","repo":"acme/web","number":4,"title":"t","url":"u","actor":"mkato","mine":false,
 "text":"mkato commented on web #4","short":"mkato commented","strong":"mkato","detail":"d","quote":"q","path":"hooks.ts","line":88,"tone":"warn"}
"""#

@Suite struct GitHubFeedTests {
    @Test func aRowCarriesItsCheapFactsAndWhyItWaits() throws {
        let pr: MachinePullRequest = try read(base + #"""
        ,"headCommittedAt":"2026-12-01T09:00:00Z","additions":10,"deletions":2,"changedFiles":3,"commentCount":5,"commitCount":4,"headAuthor":"mkato",
        "labels":[{"name":"bug","color":"d73a4a"}],"requestedReviewers":[{"login":"jrocha","team":null},{"login":null,"team":"acme/core"}],
        "requestedTeam":"acme/core","reviewRequestedBy":"mkato",
        "latestReviews":[{"author":"jrocha","state":"APPROVED","at":"2026-12-01T09:30:00Z"},{"author":"lee","state":"CHANGES_REQUESTED","at":null}],
        "lastComment":{"author":"lee","at":"2026-12-01T09:40:00Z","excerpt":"please check"},
        "blocker":{"kind":"changes_requested","reason":"lee asked for changes","checks":[],"who":["lee"]}}
        """#)
        #expect(pr.headCommittedAt == "2026-12-01T09:00:00Z" && pr.additions == 10 && pr.deletions == 2 && pr.changedFiles == 3 && pr.commentCount == 5 && pr.commitCount == 4)
        #expect(pr.headAuthor == "mkato" && pr.labels == [PrLabel(name: "bug", color: "d73a4a")])
        #expect(pr.requestedReviewers == [PrRequestedReviewer(login: "jrocha", team: nil), PrRequestedReviewer(login: nil, team: "acme/core")])
        #expect(pr.requestedTeam == "acme/core" && pr.reviewRequestedBy == "mkato")
        #expect(pr.latestReviews?.map(\.state) == [.approved, .changesRequested] && pr.latestReviews?[1].at == nil)
        #expect(pr.lastComment == PrLastComment(author: "lee", at: "2026-12-01T09:40:00Z", excerpt: "please check"))
        #expect(pr.blocker?.kind == .changesRequested && pr.blocker?.reason == "lee asked for changes" && pr.blocker?.who == ["lee"] && pr.blocker?.checks == [])
    }

    @Test func anOlderRowReads() throws {
        let pr: MachinePullRequest = try read(base + "}")
        #expect(pr.headCommittedAt == nil && pr.additions == nil && pr.deletions == nil && pr.changedFiles == nil && pr.commentCount == nil && pr.commitCount == nil)
        #expect(pr.headAuthor == nil && pr.labels == nil && pr.requestedReviewers == nil && pr.requestedTeam == nil && pr.reviewRequestedBy == nil)
        #expect(pr.latestReviews == nil && pr.lastComment == nil && pr.blocker == nil)
        #expect(pr.checks.all.first?.required == nil)
    }

    @Test func aBlockerOfAKindThisBuildDoesNotKnowIsUnknown() throws {
        let b: PrBlocker = try read(#"{"kind":"teleported","reason":"r"}"#)
        #expect(b.kind == .unknown && b.reason == "r" && b.checks.isEmpty && b.who.isEmpty)
        let bare: PrBlocker = try read(#"{"kind":"review_missing"}"#)
        #expect(bare.kind == .reviewMissing && bare.reason == "")
        let kinds = ["draft", "review_asked", "check_failed", "changes_requested", "threads_open", "conflicts", "behind", "checks_running", "review_missing", "blocked"]
        #expect(try kinds.map { try read(#"{"kind":"\#($0)"}"#, as: PrBlocker.self).kind != .unknown } == Array(repeating: true, count: kinds.count))
    }

    @Test func aCheckSaysWhetherItIsRequired() throws {
        #expect(try read(#"{"name":"a","state":"FAILURE","url":null,"required":true}"#, as: PrCheck.self).required == true)
        #expect(try read(#"{"name":"a","state":"FAILURE","url":null,"required":null}"#, as: PrCheck.self).required == nil)
        #expect(try read(#"{"name":"a","state":"FAILURE","url":null}"#, as: PrCheck.self).required == nil)
    }

    @Test func aFeedPageReads() throws {
        let page: MachineGitHubActivityPage = try read(#"{"items":[\#(item),{"id":"opened","at":"x","kind":"opened","repo":"acme/web","number":4,"title":"t","url":"u","actor":null,"mine":true,"text":"You opened","tone":"good"}],"cursor":"c2","seenAt":"2026-12-01T08:00:00.000Z"}"#)
        #expect(page.cursor == "c2" && page.seenAt == "2026-12-01T08:00:00.000Z" && page.items.map(\.id) == ["comment:9", "opened"])
        let first = page.items[0]
        #expect(first.kind == .commented && first.tone == .warn && first.actor == "mkato" && first.mine == false && first.path == "hooks.ts" && first.line == 88)
        #expect(first.strong == "mkato" && first.detail == "d" && first.quote == "q" && first.number == 4 && first.repo == "acme/web")
        #expect(page.items[1].kind == .opened && page.items[1].mine && page.items[1].actor == nil && page.items[1].path == nil)
    }

    @Test func anItemThatCannotBeReadIsDropped() throws {
        let page: MachineGitHubActivityPage = try read(#"{"items":[\#(item),{"oops":1}],"cursor":null,"seenAt":null}"#)
        #expect(page.items.count == 1 && page.cursor == nil && page.seenAt == nil)
        #expect(try read("{}", as: MachineGitHubActivityPage.self).items.isEmpty)
        let odd: MachineGitHubActivity = try read(#"{"id":"x","at":"y","kind":"teleported","tone":"loud","number":"four"}"#)
        #expect(odd.kind == .unknown && odd.tone == .unknown && odd.number == 0)
    }

    @Test func aShortMissingIsTheText() throws {
        let i: MachineGitHubActivity = try read(#"{"id":"x","at":"y","kind":"pushed","text":"mkato pushed"}"#)
        #expect(i.short == "mkato pushed" && i.tone == .plain && i.mine == false)
    }

    @Test func aTimelineAndChecksRead() throws {
        let timeline: PrTimeline = try read(#"{"items":[\#(item),{"oops":1}]}"#)
        #expect(timeline.items.map(\.id) == ["comment:9"])
        let view: PrChecksView = try read(#"""
        {"head":"abc","checks":[{"name":"test","state":"FAILURE","verdict":"failed","url":"u","runId":"77","startedAt":"a","completedAt":"b"},
         {"name":"lint","state":"SUCCESS","verdict":"passed","url":null,"runId":null,"startedAt":null,"completedAt":null},{"name":"odd","verdict":"mystery"},{"oops":1}],
         "failures":[{"runId":"77","checks":["test"],"gist":"1 failed"}]}
        """#)
        #expect(view.head == "abc" && view.checks.map(\.name) == ["test", "lint", "odd"] && view.checks.map(\.verdict) == [.failed, .passed, .unknown])
        #expect(view.checks[0].runId == "77" && view.checks[0].id == "test" && view.checks[1].startedAt == nil)
        #expect(view.failures == [PrChecksView.Failure(runId: "77", checks: ["test"], gist: "1 failed")])
    }

    @Test func aDetailCarriesItsComments() throws {
        let c: PrDetail.Conversation = try read(#"{"id":"c1","author":null,"body":"hi","at":null,"url":"u"}"#)
        #expect(c.author == nil && c.body == "hi" && c.at == nil)
    }

    @Test func theStreamSaysGitHubFeed() {
        let data = #"{"type":"github.feed","items":[\#(item.replacingOccurrences(of: "\n", with: "")),{"oops":1}]}"#
        let message = StreamMessage.read(ServerSentEvent(event: "github.feed", data: data))
        guard case .githubFeed(let items) = message else { Issue.record("\(message)"); return }
        #expect(items.map(\.id) == ["comment:9"])
    }

    @Test func theWritesAreSent() async throws {
        let wire = FeedWire()
        wire.answers["GET /github/activity"] = (200, #"{"items":[],"cursor":null,"seenAt":null}"#)
        wire.answers["POST /github/prs/acme/web/4/update-branch"] = (202, "{}")
        wire.answers["POST /github/prs/acme/web/4/threads"] = (201, #"{"id":5,"url":"u"}"#)
        wire.answers["POST /github/prs/acme/web/4/threads/PRRT_x/resolve"] = (200, #"{"resolved":false}"#)
        wire.answers["POST /github/seen"] = (204, "")
        wire.answers["GET /github/prs/acme/web/4/activity"] = (200, #"{"items":[]}"#)
        wire.answers["GET /github/prs/acme/web/4/checks"] = (200, #"{"head":"h","checks":[],"failures":[]}"#)
        let c = wire.client
        _ = try await c.githubActivity(since: "s", limit: 20, cursor: nil)
        #expect(wire.route == "GET /github/activity" && wire.last.url?.query()?.contains("limit=20") == true && wire.last.url?.query()?.contains("cursor") == false)
        _ = try await c.prTimeline(repo: "acme/web", number: 4)
        #expect(wire.route == "GET /github/prs/acme/web/4/activity")
        _ = try await c.prChecks(repo: "acme/web", number: 4)
        #expect(wire.route == "GET /github/prs/acme/web/4/checks")
        let head = String(repeating: "a", count: 40)
        try await c.updateBranch(repo: "acme/web", number: 4, expectedHead: head)
        #expect(wire.route == "POST /github/prs/acme/web/4/update-branch" && wire.sent == .object(["expectedHead": .string(head)]))
        let posted = try await c.lineComment(repo: "acme/web", number: 4, GitHubLineComment(commitId: head, path: "a.ts", line: 3, body: "hm"), key: "k1")
        #expect(posted.url == "u" && wire.last.value(forHTTPHeaderField: "Idempotency-Key") == "k1" && wire.last.timeoutInterval == MachineClient.writeTimeout)
        #expect(wire.sent == .object(["commitId": .string(head), "path": "a.ts", "line": 3, "side": "RIGHT", "body": "hm"]))
        try await c.resolve(repo: "acme/web", number: 4, thread: "PRRT_x", resolved: false)
        #expect(wire.sent == .object(["resolved": false]))
        try await c.githubSeen(at: Date(timeIntervalSince1970: 1_700_000_000.25))
        #expect(wire.route == "POST /github/seen" && wire.sent == .object(["at": "2023-11-14T22:13:20.250Z"]))
    }
}
