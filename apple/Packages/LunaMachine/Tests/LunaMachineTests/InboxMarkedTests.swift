import Foundation
import Testing
@testable import LunaMachine

private func read<T: Decodable>(_ json: String, as type: T.Type = T.self) throws -> T { try JSONDecoder().decode(T.self, from: Data(json.utf8)) }

private func item(_ key: String, since: String = "2026-12-01T10:00:00Z", extra: String = "") -> String {
    #"{"key":"\#(key)","kind":"pr","split":"pr","title":"\#(key)","why":"w","since":"\#(since)","rev":2\#(extra)}"#
}

private func list(_ items: [String], state: String? = nil) throws -> MachineInbox {
    try read(#"{"items":[\#(items.joined(separator: ","))],"counts":{}\#(state.map { #","state":"\#($0)""# } ?? "")}"#)
}

@Suite struct InboxFactsTests {
    @Test func anItemCarriesItsFacts() throws {
        let extra = #","ref":{"label":"pandacode #212","repo":"acme/app","number":212,"url":"https://github.com/acme/app/pull/212","host":"github.com"},"state":"awaiting_approval","project":{"name":"Pandacode","hue":210.5},"who":{"login":"mia","host":"github.com"},"lastRun":{"stage":"build","outcome":"failed","summary":"two tests","at":"2026-12-01T11:00:00.000Z"},"tries":2,"pr":{"repo":"acme/app","number":212,"url":"u","host":null,"checks":{"state":"failed","passed":3,"total":4,"failed":["lint"]}},"episode":"h1""#
        let i: MachineInbox.Item = try read(item("pr:acme/app#212", extra: extra))
        #expect(i.ref?.label == "pandacode #212" && i.ref?.number == 212 && i.ref?.host == "github.com")
        #expect(i.state == "awaiting_approval" && i.project?.name == "Pandacode" && i.project?.hue == 210.5)
        #expect(i.who?.login == "mia" && i.tries == 2 && i.episode == "h1")
        #expect(i.lastRun?.stage == "build" && i.lastRun?.outcome == "failed" && i.lastRun?.at == MachineDate.read("2026-12-01T11:00:00.000Z"))
        #expect(i.pr?.number == 212 && i.pr?.host == nil && i.pr?.checks?.failed == ["lint"] && i.pr?.checks?.total == 4)
    }

    @Test func aWrongFactIsNilAndTheItemStillReads() throws {
        let i: MachineInbox.Item = try read(item("k", extra: #","ref":5,"tries":"x","pr":{"repo":1},"project":null"#))
        #expect(i.ref == nil && i.tries == nil && i.pr == nil && i.project == nil)
    }

    @Test func anOlderItemReads() throws {
        let i: MachineInbox.Item = try read(InboxFixture.pr)
        #expect(i.ref == nil && i.state == nil && i.project == nil && i.who == nil && i.lastRun == nil && i.tries == nil && i.pr == nil && i.episode == nil)
    }

    @Test func aGateSaysHowItAnswersItself() throws {
        let gate: MachineInbox.Gate = try read(#"{"id":"g1","auto":{"at":"2026-12-01T12:00:00Z","action":"suggestion","attempt":1,"of":2,"suggestion":"Try the other branch"},"together":true}"#)
        #expect(gate.autoAction == .suggestion && gate.autoAttempt == 1 && gate.autoOf == 2 && gate.autoSuggestion == "Try the other branch")
        let retry: MachineInbox.Gate = try read(#"{"id":"g1","auto":{"at":"2026-12-01T12:00:00Z","action":"retry"}}"#)
        #expect(retry.autoAction == .retry && retry.autoAttempt == nil && retry.autoSuggestion == nil)
        let odd: MachineInbox.Gate = try read(#"{"id":"g1","auto":{"action":"dance"}}"#)
        #expect(odd.autoAction == .unknown)
        let plain: MachineInbox.Gate = try read(#"{"id":"g1"}"#)
        #expect(plain.autoAction == nil && plain.autoOf == nil)
    }

    @Test func aListSaysWhichStateItIs() throws {
        #expect(try list([], state: "snoozed").state == .snoozed)
        #expect(try list([], state: "done").state == .done)
        #expect(try list([], state: "needs").state == .needs)
        #expect(try list([], state: "later").state == .unknown)
    }

    @Test func anOlderListHasNoState() throws {
        #expect(try list([]).state == nil)
    }
}

@Suite struct InboxNoticeWordsTests {
    @Test func aNoticeCarriesItsWords() throws {
        let n: MachineNotice = try read(#"{"id":"n1","kind":"needs_you","ref":{"entity":"task","id":"t1"},"at":"x","seenAt":null,"title":"The plan for LUNA-41 is ready","key":"LUNA-41","line":"in Build","tone":"warn","actor":"mia"}"#)
        #expect(n.title == "The plan for LUNA-41 is ready" && n.key == "LUNA-41" && n.line == "in Build" && n.tone == .warn && n.actor == "mia")
        let old: MachineNotice = try read(#"{"id":"n1","kind":"pr","ref":{"entity":"pr","id":"a"}}"#)
        #expect(old.title == nil && old.key == nil && old.line == nil && old.tone == nil && old.actor == nil)
    }

    @Test func aKindThisBuildDoesNotKnowIsUnknown() throws {
        let n: MachineNotice = try read(#"{"id":"n1","kind":"mystery","ref":{"entity":"task","id":"t1"},"tone":"loud"}"#)
        #expect(n.kind == .unknown && n.tone == .unknown)
    }

    @Test func shippedAndClosedAreKnown() throws {
        let shipped: MachineNotice = try read(#"{"id":"n1","kind":"shipped","ref":{"entity":"task","id":"t1"}}"#)
        let closed: MachineNotice = try read(#"{"id":"n2","kind":"closed","ref":{"entity":"task","id":"t1"}}"#)
        #expect(shipped.kind == .shipped && closed.kind == .closed)
        #expect(MachineNotice.Kind.shipped.weight == 2 && MachineNotice.Kind.closed.weight == 1)
    }
}

@Suite struct InboxMarkedBookTests {
    private let now = MachineDate.read("2026-12-01T12:00:00Z")!
    private let later = MachineDate.read("2026-12-01T18:00:00Z")!
    private let soon = MachineDate.read("2026-12-01T14:00:00Z")!

    private func book() throws -> InboxBook {
        var book = InboxBook()
        let asked = book.mark
        book.adopt(try list([item("a"), item("b"), item("c")], state: "needs"), askedAt: asked)
        book.adoptMarked(
            snoozed: try list([item("s1", extra: #","snoozedUntil":"2026-12-01T18:00:00Z""#), item("s2", extra: #","snoozedUntil":"2026-12-01T14:00:00Z""#)], state: "snoozed"),
            done: try list([item("d1", extra: #","doneAt":"2026-12-01T09:00:00Z""#), item("d2", extra: #","doneAt":"2026-12-01T11:00:00Z""#)], state: "done"))
        return book
    }

    @Test func theBookListsWhatIsSnoozedAndDone() throws {
        var book = try book()
        #expect(book.keepsMarks)
        #expect(book.snoozed(now).map(\.key) == ["s2", "s1"])
        #expect(book.done(now).map(\.key) == ["d2", "d1"])
        // A snooze on its way moves an item in, and soonest to wake comes first.
        book.intend(.snooze(until: soon.addingTimeInterval(60)), on: "a", now: now)
        #expect(book.snoozed(now).map(\.key) == ["s2", "a", "s1"])
        #expect(!book.shown(now).contains { $0.key == "a" })
        // A wake on its way takes one out.
        book.intend(.wake, on: "s1", now: now)
        #expect(book.snoozed(now).map(\.key) == ["s2", "a"])
        // A done on its way moves an item in, newest first, and out of snoozed.
        book.intend(.done(true), on: "b", now: now)
        book.intend(.done(true), on: "s2", now: now.addingTimeInterval(-1800))
        #expect(book.done(now).map(\.key) == ["b", "s2", "d2", "d1"])
        #expect(!book.snoozed(now).contains { $0.key == "s2" })
        // An undo on its way takes one out of done.
        book.intend(.done(false), on: "d1", now: now)
        #expect(!book.done(now).contains { $0.key == "d1" })
    }

    @Test func anOlderMachinesAnswerKeepsBothEmpty() throws {
        var book = InboxBook()
        book.adoptMarked(snoozed: try list([item("x")]), done: try list([item("y")]))
        #expect(!book.keepsMarks && book.snoozed(now).isEmpty && book.done(now).isEmpty)
        book.adoptMarked(snoozed: nil, done: nil)
        #expect(!book.keepsMarks)
    }

    @Test func aWakeIsMadeOnTheMarkedItemsRev() throws {
        let book = try book()
        #expect(book.item("s1")?.rev == 2 && book.item("d2")?.rev == 2 && book.item("a")?.rev == 2)
        #expect(book.item("nope") == nil)
    }

    @Test func aKeptItemReplacesTheMarkedOne() throws {
        var book = try book()
        let woke: MachineInbox.Item = try read(item("s1"))
        var next = woke
        next.rev = 5
        book.intend(.wake, on: "s1", now: now)
        book.kept(next)
        #expect(book.item("s1")?.rev == 5 && !book.snoozed(now).contains { $0.key == "s1" })
    }
}

@Suite struct InboxCallsTests {
    @Test func theCallsAreSent() async throws {
        let wire = Wire(200, #"{"items":[],"counts":{},"state":"snoozed"}"#)
        let snoozed = try await wire.client.inbox(state: .snoozed)
        #expect(wire.last?.httpMethod == "GET" && wire.last?.url?.path == "/inbox" && wire.last?.url?.query == "state=snoozed" && snoozed.state == .snoozed)
        _ = try await wire.client.inbox(state: .done)
        #expect(wire.last?.url?.query == "state=done")
        _ = try await wire.client.inbox(state: .needs)
        #expect(wire.last?.url?.query == nil)
        _ = try await wire.client.inbox()
        #expect(wire.last?.url?.query == nil)

        let feed = Wire(200, #"{"notices":[]}"#)
        let since = MachineDate.read("2026-12-01T10:00:00Z")!
        _ = try await feed.client.notices(since: since)
        let query = URLComponents(url: feed.last!.url!, resolvingAgainstBaseURL: false)!.queryItems!
        #expect(feed.last?.url?.path == "/notices" && query.map(\.name) == ["since"] && query.first?.value == MachineDate.text(since))

        let act = Wire(200, #"{"item":null,"url":"https://example.com/login"}"#)
        let acted = try await act.client.actInbox("task:x", .approve, episode: "h1")
        #expect(act.last?.httpMethod == "POST" && act.last?.url?.absoluteString.hasSuffix("/inbox/task:x/act") == true)
        #expect(act.lastBody == ["action": "approve", "episode": "h1"])
        #expect(acted.item == nil && acted.url == "https://example.com/login")
        #expect(act.last?.value(forHTTPHeaderField: "Idempotency-Key") == nil)
    }

    @Test func anOlderMachineHasNoActRoute() async throws {
        let wire = Wire(404, #"{"error":"not_found","message":"no"}"#)
        await #expect(performing: { _ = try await wire.client.actInbox("task:x", .login, episode: "e") }, throws: { ($0 as? MachineError)?.isUnsupported == true })
    }
}
