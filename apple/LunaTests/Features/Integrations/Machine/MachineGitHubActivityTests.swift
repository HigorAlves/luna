import Foundation
import LunaMachine
import Testing
@testable import Luna
import LunaCore
import LunaDesign

/// What happened on the pull requests, and where the person last looked, read from the machine over `FakeMachine`.
@MainActor
struct MachineGitHubActivityTests {
    private let machine = FakeMachine()
    private let fake = FakeHost()

    private nonisolated static func item(_ id: String, _ at: String, kind: String = "pushed", short: String = "mkato pushed 2 commits") -> String {
        #"{"id":"\#(id)","at":"\#(at)","kind":"\#(kind)","repo":"acme/web","number":28,"title":"PR 28","url":"https://github.com/acme/web/pull/28","actor":"mkato","mine":false,"text":"\#(short) to web #28","short":"\#(short)","strong":"2 commits","detail":null,"quote":null,"path":null,"line":null,"tone":"warn"}"#
    }
    private nonisolated static func page(_ items: [String], seenAt: String? = "2026-12-01T09:00:00.000Z") -> String {
        #"{"items":[\#(items.joined(separator: ","))],"cursor":null,"seenAt":\#(seenAt.map { "\"\($0)\"" } ?? "null")}"#
    }
    private nonisolated static func entries(_ items: [String]) throws -> [MachineGitHubActivity] {
        try JSONDecoder().decode([MachineGitHubActivity].self, from: Data("[\(items.joined(separator: ","))]".utf8))
    }

    private func script(activity: String? = page([item("g2", "2026-12-01T10:02:00.000Z"), item("g1", "2026-12-01T09:50:00.000Z", kind: "commented", short: "bo commented")])) {
        machine.answer("GET /health", 200, #"{"ok":true,"reposDir":"/Users/me/Developer"}"#)
        machine.answer("GET /github/prs", 200, #"{"prs":[],"polledAt":"2026-12-01T10:00:00Z","error":null}"#)
        machine.answer("GET /github/prs/all", 200, #"{"prs":[],"polledAt":"2026-12-01T10:00:00Z","error":null}"#)
        machine.answer("GET /tasks", 200, "[]")
        if let activity { machine.answer("GET /github/activity", 200, activity) }
    }

    private func make() -> (MachineConnection, MachineGitHubDomain) {
        let c = MachineConnection(client: MachineClient(transport: machine, tokens: fake.tokens), isTestHost: false, host: fake.host, running: { [$0.github] },
                                  workspace: NotificationCenter(), now: { [fake] in fake.now }, pause: { _ in try await Task.sleep(for: .milliseconds(5)) })
        return (c, c.github)
    }

    private func started(_ what: (MachineConnection, MachineGitHubDomain) async throws -> Void) async rethrows {
        let (c, d) = make()
        c.configurationChanged()
        await eventually("live") { d.status == .live }
        try await what(c, d)
        fake.on = false
        c.configurationChanged()
    }

    @Test func theFeedAndTheSeenMarkAreRead() async {
        script()
        await started { _, d in
            #expect(machine.last("GET /github/activity")?.query["limit"] == "100")
            #expect(d.events.map(\.id) == ["g2", "g1"] && d.keepsActivity)
            #expect(d.events.first?.kind == .pushed && d.events.first?.tone == .warn && d.events.first?.pullID == "acme/web#28")
            #expect(d.seenAt == MachineGitHub.date("2026-12-01T09:00:00.000Z"))
            // The feed is read last, after the tasks.
            let requests = machine.requests
            #expect(requests.firstIndex(of: "GET /tasks").map { $0 < (requests.firstIndex(of: "GET /github/activity") ?? 0) } == true)
        }
    }

    @Test func anOlderMachineHasNoFeedAndNothingElseChanges() async {
        script(activity: nil)
        await started { _, d in
            #expect(machine.count("GET /github/activity") == 1)
            #expect(d.events.isEmpty && d.seenAt == nil && !d.keepsActivity)
            #expect(d.status == .live && d.inbox != nil)
        }
    }

    @Test func aFeedMessageComesFirstOncePerId() async throws {
        script()
        try await started { _, d in
            let news = try Self.entries([
                Self.item("g3", "2026-12-01T10:10:00.000Z", short: "ana pushed"),
                Self.item("g3", "2026-12-01T10:10:00.000Z", short: "ana pushed again"),
                // Held already: it replaces nothing.
                Self.item("g1", "2026-12-01T09:50:00.000Z", short: "changed words"),
            ])
            d.heard(.githubFeed(news))
            #expect(d.events.map(\.id) == ["g3", "g2", "g1"])
            #expect(d.events[0].short == "ana pushed" && d.events[2].short == "bo commented")
            let many = try Self.entries((0..<250).map { Self.item("n\($0)", "2026-12-02T10:00:00.000Z") })
            d.heard(.githubFeed(many))
            #expect(d.events.count == 200 && d.events[0].id == "n0")
            // An item whose time can't be read is dropped.
            let bad = try Self.entries([Self.item("bad", "not a time")])
            d.heard(.githubFeed(bad))
            #expect(!d.events.contains { $0.id == "bad" })
        }
    }

    @Test func markSeenPostsAndNeverMovesBack() async throws {
        script()
        machine.answer("POST /github/seen", 204, "")
        try await started { _, d in
            let later = try #require(MachineGitHub.date("2026-12-02T10:00:00.000Z"))
            #expect(await d.markSeen(later) == nil)
            #expect(machine.last("POST /github/seen")?.json == ["at": "2026-12-02T10:00:00.000Z"] && d.seenAt == later)
            #expect(await d.markSeen(later - 3600) == nil)
            #expect(machine.count("POST /github/seen") == 2 && d.seenAt == later)
        }
    }

    @Test func markSeenOfflineIsRefusedInWords() async {
        script()
        machine.answer("POST /github/seen", 204, "")
        let (c, d) = make()
        c.configurationChanged()
        await eventually("live") { d.status == .live }
        machine.fail("GET /health", .cannotConnectToHost)
        machine.drop()
        await eventually("down") { if case .down = d.status { true } else { false } }
        let why = await d.markSeen(Date())
        #expect(why?.contains("can't be reached") == true && machine.count("POST /github/seen") == 0)
        machine.fail("GET /health", nil)
        fake.on = false
        c.configurationChanged()
    }

    @Test func turningTheMachineOffForgetsTheFeed() async {
        script()
        await started { c, d in
            #expect(!d.events.isEmpty && d.seenAt != nil)
            fake.on = false
            c.configurationChanged()
            await eventually("forgotten") { d.status == .off }
            #expect(d.events.isEmpty && d.seenAt == nil && !d.keepsActivity)
        }
    }
}
