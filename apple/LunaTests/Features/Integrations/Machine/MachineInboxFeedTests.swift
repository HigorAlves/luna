#if !APPSTORE
import Foundation
import LunaMachine
import Testing
@testable import Luna
import LunaCore
import LunaDesign

/// The snoozed and done lists, the feed, the seen mark and a hint, as the machine answers them.
@MainActor
struct MachineInboxFeedTests {
    private let machine = FakeMachine()
    private static let prKey = "pr:acme/app#7"
    private static let prPath = "PATCH /inbox/pr:acme%2Fapp%237"

    private func rig(snoozed: [WireValue]? = nil, done: [WireValue]? = nil, items: [WireValue] = [InboxJSON.item(InboxJSON.taskKey, episode: "e1")]) -> (domain: MachineInboxDomain, inbox: InboxMachine) {
        machine.answer("GET /settings/inbox", 200, #"{"area":"inbox","rev":2,"enabled":true,"values":{"muted":[]}}"#)
        // Without `snoozed` or `done` it answers as an older machine does: the needs list, with no `state`.
        machine.respond("GET /inbox") { call in
            switch call.query["state"] {
            case "snoozed": snoozed.map { (200, InboxJSON.marked("snoozed", $0)) } ?? (200, InboxJSON.view(items))
            case "done": done.map { (200, InboxJSON.marked("done", $0)) } ?? (200, InboxJSON.view(items))
            default: (200, InboxJSON.view(items))
            }
        }
        machine.answer("GET /digest", 200, #"{"since":"2026-12-01T10:00:00.000Z","groups":[]}"#)
        machine.answer("GET /notices", 200, InboxJSON.notices([]))
        machine.answer("POST /notices/seen", 204, "")
        machine.answer("POST /digest/seen", 204, "")
        let inbox = InboxMachine(reads: { .init(tickets: true, github: true) })
        let link = MachineLink(client: MachineClient(transport: machine, tokens: { _ in "t" }), isTestHost: false)
        let domain = MachineInboxDomain(link: link, ledgers: .init(defaults: nil), inbox: { inbox }, say: { $0.map(\.id) })
        return (domain, inbox)
    }

    private func live(_ domain: MachineInboxDomain) async throws {
        domain.statusChanged(.live)
        try await domain.readAfterReady(nil)
    }

    private func feedReads() -> Int { machine.calls.filter { $0.key == "GET /notices" && $0.query["since"] != nil && $0.query["after"] == nil }.count }
    private func needsReads() -> Int { machine.calls.filter { $0.key == "GET /inbox" && $0.query["state"] == nil }.count }
    private func changed(_ domain: MachineInboxDomain, _ name: String) { domain.heard(StreamMessage.read(ServerSentEvent(event: "\(name).changed", data: #"{"type":"\#(name).changed"}"#))) }

    private func snoozedPull(rev: Int = 3) -> WireValue {
        InboxJSON.item(Self.prKey, kind: "pr", split: "pr", task: nil, gate: nil, actions: [], rev: rev, snoozed: "2099-01-01T00:00:00.000Z")
    }
    private let donePull = InboxJSON.item("pr:acme/app#9", kind: "pr", split: "pr", task: nil, gate: nil, actions: [], rev: 2, done: "2026-12-01T11:00:00.000Z")

    @Test func theMarkedListsAreRead() async throws {
        let r = rig(snoozed: [snoozedPull()], done: [donePull])
        try await live(r.domain)
        #expect(r.inbox.snoozed.map(\.key) == [Self.prKey] && r.inbox.done.map(\.key) == ["pr:acme/app#9"] && r.inbox.keepsMarks)
        #expect(r.inbox.items?.map(\.key) == [InboxJSON.taskKey], "the needs list is read first and stays as it is")
        #expect(machine.calls.contains { $0.key == "GET /inbox" && $0.query["state"] == "snoozed" } && machine.calls.contains { $0.key == "GET /inbox" && $0.query["state"] == "done" })
    }

    @Test func anOlderMachineHasNoMarkedLists() async throws {
        let r = rig()
        try await live(r.domain)
        #expect(r.inbox.snoozed.isEmpty && r.inbox.done.isEmpty && !r.inbox.keepsMarks && r.inbox.items?.count == 1)
    }

    @Test func theFeedIsReadNewestFirst() async throws {
        let r = rig()
        machine.respond("GET /notices") { call in
            call.query["since"] != nil && call.query["after"] == nil
                ? (200, InboxJSON.notices([InboxJSON.notice("n1", at: "2026-12-01T10:00:00.000Z"), InboxJSON.notice("n2", at: "2026-12-01T11:00:00.000Z"), InboxJSON.notice("n3", at: "2026-12-01T09:00:00.000Z")]))
                : (200, InboxJSON.notices([]))
        }
        try await live(r.domain)
        await eventually("the feed") { r.inbox.keepsFeed }
        #expect(r.inbox.feed.map(\.id) == ["n2", "n1", "n3"])
        let since = machine.calls.first { $0.key == "GET /notices" && $0.query["since"] != nil }?.query["since"]
        #expect(MachineDate.read(since).map { abs(Date().timeIntervalSince($0) - 7 * 86_400) < 120 } == true, "the last 7 days")
    }

    @Test func anOlderMachineHasNoFeed() async throws {
        let r = rig()
        machine.answer("GET /notices", 404, #"{"error":"not_found","message":"no"}"#)
        try await live(r.domain)
        await eventually("asked") { feedReads() >= 1 || machine.count("GET /notices") >= 1 }
        for _ in 0..<5 { await Task.yield() }
        #expect(!r.inbox.keepsFeed && r.inbox.feed.isEmpty)
    }

    @Test func aNoticesChangedReadsTheFeedAgain() async throws {
        let r = rig()
        try await live(r.domain)
        await eventually("first") { r.inbox.keepsFeed }
        machine.respond("GET /notices") { call in (200, call.query["since"] != nil && call.query["after"] == nil ? InboxJSON.notices([InboxJSON.notice("n9")]) : InboxJSON.notices([])) }
        changed(r.domain, "notices")
        await eventually("again") { r.inbox.feed.map(\.id) == ["n9"] }
    }

    @Test func seenUpToPostsAndReadsTheDigest() async throws {
        let r = rig()
        try await live(r.domain)
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        machine.answer("GET /digest", 200, #"{"since":"2027-01-15T08:00:00.000Z","groups":[]}"#)
        #expect(await r.inbox.seenUpTo(at) == nil)
        #expect(machine.last("POST /digest/seen")?.json == ["at": .string(MachineDate.text(at))] && machine.count("GET /digest") == 2)
        #expect(r.inbox.feedSeenAt == MachineDate.read("2027-01-15T08:00:00.000Z"))
    }

    @Test func seenUpToOfflineIsRefusedInWords() async throws {
        let r = rig()
        try await live(r.domain)
        r.domain.statusChanged(.down("gone"))
        #expect(await r.inbox.seenUpTo(Date()) == "gone" && machine.count("POST /digest/seen") == 0)
    }

    @Test func actPostsTheEpisodeAndReadsAgain() async throws {
        let r = rig()
        try await live(r.domain)
        let reads = needsReads()
        machine.answer("POST /inbox/\(InboxJSON.taskKey)/act", 200, #"{"url":"https://example.test/login"}"#)
        let item = try #require(r.inbox.items?.first)
        let done = await r.inbox.act(item, .login)
        #expect(done.why == nil && done.url == URL(string: "https://example.test/login"))
        #expect(machine.last("POST /inbox/\(InboxJSON.taskKey)/act")?.json == ["action": "login", "episode": "e1"])
        await eventually("read again") { needsReads() > reads }
    }

    @Test func actOnAnOlderMachineSaysUpdateTheHarness() async throws {
        let r = rig()
        try await live(r.domain)
        let item = try #require(r.inbox.items?.first)
        let done = await r.inbox.act(item, .approve)
        #expect(done.url == nil && done.why == "Update the Harness to do this from here.")
    }

    @Test func downShowsNothingOfTheMachine() async throws {
        let r = rig(snoozed: [snoozedPull()], done: [donePull])
        try await live(r.domain)
        r.domain.statusChanged(.down("gone"))
        #expect(r.inbox.isDown && r.inbox.items == [] && r.inbox.snoozed.isEmpty && r.inbox.done.isEmpty && r.inbox.feed.isEmpty)
    }

    @Test func aPullRequestOpensOnItsOwnHost() {
        let own = InboxJSON.read(InboxJSON.item("pr:ghe.acme.test/acme/app#7", kind: "pr", split: "pr", task: nil, gate: nil, actions: [], refURL: "https://ghe.acme.test/acme/app/pull/7"))
        #expect(InboxMachine.place(own) == .pull(URL(string: "https://ghe.acme.test/acme/app/pull/7")!))
        #expect(InboxMachine.place(InboxJSON.read(InboxJSON.pr)) == .pull(URL(string: "https://github.com/acme/app/pull/7")!), "no ref: the key's own github.com")
    }

    @Test func aWakeIsMadeOnTheSnoozedItemsRev() async throws {
        let r = rig(snoozed: [snoozedPull(rev: 3)])
        try await live(r.domain)
        machine.answer(Self.prPath, 200, TicketJSON.text(InboxJSON.item(Self.prKey, kind: "pr", split: "pr", task: nil, gate: nil, actions: [], rev: 4)))
        let item = try #require(r.inbox.snoozed.first)
        #expect(await r.inbox.mark(item, .wake) == nil)
        #expect(machine.last(Self.prPath)?.headers["If-Match"] == "3" && machine.last(Self.prPath)?.json == ["snoozedUntil": .null])
        #expect(r.inbox.snoozed.isEmpty)
    }
}
#endif
