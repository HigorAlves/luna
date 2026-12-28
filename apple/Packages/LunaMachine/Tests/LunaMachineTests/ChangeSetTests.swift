import Foundation
import Testing
@testable import LunaMachine

private func read<T: Decodable>(_ json: String, as type: T.Type = T.self) throws -> T { try JSONDecoder().decode(T.self, from: Data(json.utf8)) }

/// The same file the machine's contract reads (`ChangeSet` in packages/contracts/src/changes/changes.ts).
private func fixture() throws -> String {
    let url = try #require(Bundle.module.url(forResource: "change-set", withExtension: "json", subdirectory: "Fixtures"))
    return try String(contentsOf: url, encoding: .utf8)
}

private final class Script: MachineTransport, @unchecked Sendable {
    var status = 200, body = "{}"
    private(set) var requests: [URLRequest] = []
    var client: MachineClient { MachineClient(transport: self, tokenPath: "/tmp/t", token: { "t" }) }
    var sent: WireValue? { requests.last?.httpBody.flatMap { try? JSONDecoder().decode(WireValue.self, from: $0) } }
    var line: String { requests.last.map { "\($0.httpMethod ?? "") \($0.url!.path())\($0.url!.query().map { "?" + $0 } ?? "")" } ?? "" }
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
    func lines(for request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<String, Error>) { throw URLError(.badURL) }
}

@Suite struct ChangeSetTests {
    @Test func everyKindOfRowReads() throws {
        let set: ChangeSet = try read(fixture())
        #expect(set.title == "Split the checkout story" && set.state == .partial && set.hash == "h1" && set.replaces != nil && set.decidedAt != nil)
        #expect(set.from.kind == .session && set.from.label == "Claude Code in Checkout" && set.isWhole)
        #expect(set.rows.map(\.id) == (1...13).map { "r\($0)" })
        #expect(set.rows.map(\.state) == [.applied, .applied, .open, .failed, .held, .unknown, .skipped, .sending, .open, .open, .applied, .open, .open])

        guard case .edit(let on, let edit) = set.rows[0].what else { Issue.record("no edit"); return }
        #expect(on.ticket?.label == "LUNA-14" && on.issue?.key == "PLAT-12" && on.issue?.status == "To Do")
        #expect(edit.fields.map(\.field) == [.title, .criteria, .priority] && edit.loses == ["table"] && edit.media == 2)
        #expect(edit.fields[0].before == .text("Checkout") && edit.fields[1].after == .list(["Pays by card", "Shows a receipt"]) && edit.fields[2].before == nil)

        guard case .create(let ticket) = set.rows[1].what, case .create(let draft) = set.rows[2].what else { Issue.record("no create"); return }
        #expect(ticket.issue?.parent == "PLAT-9" && ticket.issue?.type == "Story" && ticket.linkTo == "PLAT-12" && ticket.criteria == ["Pays with Apple Pay"])
        #expect(ticket.issue?.fields["customfield_10010"] == .object(["value": .string("Web")]))
        #expect(set.rows[1].made?.key == "PLAT-31" && set.rows[1].message == "The draft waits in Intake")
        #expect(draft.issue == nil && draft.after == ["wallet"])

        guard case .comment(let commented, let body, let listsNew) = set.rows[3].what else { Issue.record("no comment"); return }
        #expect(commented.ticket == nil && commented.issue?.status == nil && body == "Split into smaller stories." && listsNew)
        guard case .move(_, let from, let to, let fields) = set.rows[4].what else { Issue.record("no move"); return }
        #expect(from == "To Do" && to == "Closed" && fields.isEmpty)
        guard case .archive(_, let reason) = set.rows[5].what else { Issue.record("no archive"); return }
        #expect(reason == .split)
        guard case .answer(_, let answers) = set.rows[6].what else { Issue.record("no answer"); return }
        #expect(answers.first?.question == "Which index?" && answers.first?.answer == "The product index.")
        guard case .sendBack(_, let note) = set.rows[7].what else { Issue.record("no send back"); return }
        #expect(note == "Use the product index.")
        guard case .approvePlan(let planned, let plan) = set.rows[8].what else { Issue.record("no plan"); return }
        #expect(planned.ticket?.label == "LUNA-16" && plan.brief == "Export as CSV" && plan.steps == 4 && plan.risk == "low")
    }

    /// A session's own ticket back to the machine's stages, and what it writes on GitHub.
    @Test func aHandOffAndTheGitHubRowsRead() throws {
        let set: ChangeSet = try read(fixture())
        guard case .handOff(let on, let hand) = set.rows[9].what else { Issue.record("no hand-off"); return }
        #expect(on.ticket?.label == "LUNA-17" && hand.title == "Import a file" && hand.description == "CSV only." && hand.criteria == ["Reads a CSV"])
        #expect(hand.changed.map(\.field) == [.description, .criteria] && hand.changed[0].before == .text("Any file.") && hand.changed[1].before == nil)
        #expect(hand.branch == "feat/import" && hand.note == "The parser is done.")

        guard case .openPull(let new) = set.rows[10].what else { Issue.record("no new pull request"); return }
        #expect(new.repo == "acme/app" && new.branch == "feat/import" && new.base == "main" && new.title == "feat: import a file" && new.body == "Reads a CSV." && new.writer == "octo")
        #expect(set.rows[10].made?.key == "acme/app#43" && set.rows[10].made?.url == "https://github.com/acme/app/pull/43")

        guard case .pullComment(let pull, let body, let writer) = set.rows[11].what else { Issue.record("no comment"); return }
        #expect(pull.name == "acme/app#42" && pull.title == "Export" && body == "The export is ready." && writer == "octo")
        guard case .pullReply(let replied, let thread, let words, let by) = set.rows[12].what else { Issue.record("no reply"); return }
        #expect(replied.number == 42 && thread.path == "src/export.ts" && thread.line == 12 && thread.last?.author == "ana" && thread.last?.body == "Why a loop?")
        #expect(words == "It streams." && by == "octo")
    }

    /// A hand-off with a part that this build can't read would start the machine on a text nobody saw.
    @Test func aHandOffThatCannotBeReadWholeIsNotOneClickAway() throws {
        let set: ChangeSet = try read(fixture().replacingOccurrences(of: #""changed": [{ "field": "description""#, with: #""changed": [{ "field": "estimate""#))
        #expect(set.rows[9].what == .unreadable && !set.isWhole && set.tickable.isEmpty)
        // An account left out: nobody would know who writes.
        let nobody: ChangeSet = try read(fixture().replacingOccurrences(of: #""body": "It streams.", "as": "octo""#, with: #""body": "It streams.""#))
        #expect(nobody.rows[12].what == .unreadable && nobody.tickable.isEmpty)
    }

    /// What a newer machine proposes and this build can't show is never one click away.
    @Test func aRowThisBuildCannotReadIsKeptAndSaysSo() throws {
        let set: ChangeSet = try read(#"{"id":"s","title":"t","why":"w","from":{"kind":"robot","id":"x","label":"l"},"state":"open","hash":"h","createdAt":"c","rows":[{"id":"r1","state":"open","kind":"merge","on":{}},{"id":"r2","state":"open","kind":"edit"},{"oops":1}]}"#)
        #expect(set.rows.map(\.id) == ["r1", "r2"] && set.rows.allSatisfy { $0.what == .unreadable } && !set.isWhole && set.from.kind == .unknown)
        #expect(set.tickable.isEmpty, "nothing of it can be sent")
        // A field of an edit that can't be read would be written unseen.
        let edit: ChangeSet = try read(#"{"id":"s","title":"t","why":"w","from":{"kind":"session","id":"x","label":"l"},"state":"open","hash":"h","createdAt":"c","rows":[{"id":"r1","state":"open","kind":"edit","on":{"ticket":null,"issue":null},"fields":[{"field":"assignee","before":null,"after":"me"}],"loses":[],"media":0}]}"#)
        #expect(edit.rows[0].what == .unreadable && edit.tickable.isEmpty)
    }

    /// What one more click may send: what was never sent, and what did not go through.
    @Test func whatMayBeTicked() throws {
        let partial: ChangeSet = try read(fixture())
        #expect(partial.tickable == ["r3", "r4", "r5", "r9", "r10", "r12", "r13"] && partial.waits)
        for (state, waits) in [("open", true), ("applying", true), ("applied", false), ("dismissed", false), ("replaced", false), ("folded", false)] {
            let set: ChangeSet = try read(fixture().replacingOccurrences(of: #""state": "partial""#, with: #""state": "\#(state)""#))
            #expect(set.waits == waits && set.tickable.isEmpty == (state != "open"), "\(state)")
        }
    }

    /// An archive as split with nothing it was split into is refused by the machine: the card says so first.
    @Test func aSplitNeedsANewTicket() throws {
        let open: ChangeSet = try read(#"{"id":"s","title":"t","why":"w","from":{"kind":"session","id":"x","label":"l"},"state":"open","hash":"h","createdAt":"c","rows":[{"id":"n","state":"open","kind":"create","ref":"a","title":"A","description":"","criteria":[],"issue":null,"after":[],"linkTo":null},{"id":"o","state":"open","kind":"archive","on":{"ticket":{"id":"t1","label":"LUNA-14","title":"x","column":"Triage"},"issue":null},"reason":"split"}]}"#)
        #expect(open.splitsIntoNothing(["o"]) && !open.splitsIntoNothing(["n", "o"]) && !open.splitsIntoNothing(["n"]))
        let made: ChangeSet = try read(#"{"id":"s","title":"t","why":"w","from":{"kind":"session","id":"x","label":"l"},"state":"partial","hash":"h","createdAt":"c","rows":[{"id":"n","state":"applied","kind":"create","ref":"a","title":"A","description":"","criteria":[],"issue":null,"after":[],"linkTo":null},{"id":"o","state":"held","kind":"archive","on":{"ticket":null,"issue":null},"reason":"split"}]}"#)
        #expect(!made.splitsIntoNothing(["o"]), "one was made before")
    }

    // MARK: The calls

    @Test func theSetsAreReadAppliedAndPutAway() async throws {
        let s = Script()
        s.body = #"{"sets":[\#(try fixture()),{"oops":1}]}"#
        let page = try await s.client.changes()
        #expect(s.line == "GET /changes" && page.sets.count == 1 && page.unreadable == 1)
        s.body = try fixture()
        #expect(try await s.client.change("a/b").title == "Split the checkout story")
        #expect(s.line == "GET /changes/a%2Fb")
        _ = try await s.client.applyChanges("s1", hash: "h1", rows: ["r3", "r4"])
        #expect(s.line == "POST /changes/s1/apply" && s.sent == .object(["hash": .string("h1"), "rows": .array([.string("r3"), .string("r4")])]))
        #expect(s.requests.last?.timeoutInterval == 180)
        _ = try await s.client.dismissChanges("s1")
        #expect(s.line == "POST /changes/s1/dismiss")
    }

    /// A card that moved on comes back as it is now.
    @Test func aRefusalCarriesTheSet() async throws {
        let s = Script()
        s.status = 409
        s.body = #"{"error":"changes_stale","message":"row r1: it changed","current":\#(try fixture())}"#
        do { _ = try await s.client.applyChanges("s1", hash: "h1", rows: ["r1"]); Issue.record("no error") } catch let error as MachineError {
            #expect(error.code == "changes_stale" && error.isRefusal && error.current(as: ChangeSet.self)?.id == "5b0c1f3a-7d1e-4c58-9a51-0f6f2f6f8a01")
        }
    }

    @Test func aTokenIsMadeAndRevoked() async throws {
        let s = Script()
        s.status = 201
        s.body = #"{"id":"k1","label":"Claude Code","session":"u1","createdAt":"2026-12-26T10:00:00.000Z","expiresAt":"2026-12-29T10:00:00.000Z","lastUsedAt":null,"token":"luna_agent_secret"}"#
        let made = try await s.client.makeAgentToken(label: "Claude Code", session: "u1", hours: 72)
        #expect(s.line == "POST /agent/tokens" && s.sent == .object(["label": .string("Claude Code"), "session": .string("u1"), "hours": .int(72)]))
        #expect(made.id == "k1" && made.expiresAt == MachineDate.read("2026-12-29T10:00:00.000Z") && made.token == "luna_agent_secret")
        for said in ["\(made)", String(reflecting: made), "\(Swift.Mirror(reflecting: made).children.map { "\($0)" })"] { #expect(!said.contains("luna_agent_secret"), "never printed") }
        s.status = 204
        s.body = ""
        try await s.client.revokeAgentToken("k1")
        #expect(s.line == "DELETE /agent/tokens/k1")
        #expect(s.client.agentMcpURL?.absoluteString == "http://127.0.0.1:4318/agent/mcp")
    }

    /// A terminal's has no session, and the machine says how long it lives.
    @Test func aTerminalsTokenNamesNoSession() async throws {
        let s = Script()
        s.status = 201
        s.body = #"{"id":"k2","label":"Terminal","session":null,"createdAt":"2026-12-26T10:00:00.000Z","expiresAt":"2027-03-26T10:00:00.000Z","lastUsedAt":null,"token":"luna_agent_secret"}"#
        let made = try await s.client.makeAgentToken(label: "Terminal")
        #expect(s.line == "POST /agent/tokens" && s.sent == .object(["label": .string("Terminal")]) && made.id == "k2")
    }

    /// RFC 0019: the plugin's token opens the setup tools alone. The answer says what the machine made of the scope.
    @Test func aSetupTokenAsksForItsScopeAndReadsTheAnswers() async throws {
        let s = Script()
        s.status = 201
        s.body = #"{"id":"k3","label":"Claude Code plugin","session":null,"scope":"setup","createdAt":"2026-12-28T10:00:00.000Z","expiresAt":"2027-03-28T10:00:00.000Z","lastUsedAt":null,"token":"luna_agent_secret"}"#
        let made = try await s.client.makeAgentToken(label: "Claude Code plugin", scope: .setup)
        #expect(s.line == "POST /agent/tokens" && s.sent == .object(["label": .string("Claude Code plugin"), "scope": .string("setup")]))
        #expect(made.scope == .setup && made.id == "k3" && !"\(made)".contains("luna_agent_secret"))
        // A machine that knows no scope and ignores it answers none: the caller must not take the token for a setup one.
        s.body = #"{"id":"k4","label":"Claude Code plugin","session":null,"createdAt":"2026-12-28T10:00:00.000Z","expiresAt":"2027-03-28T10:00:00.000Z","lastUsedAt":null,"token":"luna_agent_secret"}"#
        #expect(try await s.client.makeAgentToken(label: "Claude Code plugin", scope: .setup).scope == nil)
        s.body = #"{"id":"k5","label":"x","session":null,"scope":"full","createdAt":"2026-12-28T10:00:00.000Z","expiresAt":"2027-03-28T10:00:00.000Z","lastUsedAt":null,"token":"t"}"#
        #expect(try await s.client.makeAgentToken(label: "x", scope: .setup).scope == .full)
        // One that refuses an unknown key says so: nothing was made.
        s.status = 400
        s.body = #"{"error":"bad_request","message":"Unrecognized key: \"scope\""}"#
        await #expect(throws: MachineError.self) { _ = try await s.client.makeAgentToken(label: "x", scope: .setup) }
    }

    @Test func aListedTokenSaysItsScope() async throws {
        let s = Script()
        s.body = #"{"tokens":[{"id":"k1","label":"Claude Code plugin","session":null,"scope":"setup","createdAt":"2026-12-26T10:00:00.000Z","expiresAt":"2027-03-26T10:00:00.000Z","lastUsedAt":null},{"id":"k2","label":"Terminal","session":null,"createdAt":"2026-12-26T10:00:00.000Z","expiresAt":"2027-03-26T10:00:00.000Z","lastUsedAt":null}]}"#
        let all = try await s.client.agentTokens()
        #expect(all.map(\.scope) == [.setup, nil])
    }

    /// Which of them still work: one that a person revoked, or that a new machine never made, is not there.
    @Test func theTokensThatWorkAreListedWithoutTheirValues() async throws {
        let s = Script()
        s.body = #"{"tokens":[{"id":"k1","label":"Codex on this Mac","session":null,"createdAt":"2026-12-26T10:00:00.000Z","expiresAt":"2027-03-26T10:00:00.000Z","lastUsedAt":"2026-12-26T11:00:00.000Z"},{"oops":1}]}"#
        let all = try await s.client.agentTokens()
        #expect(s.line == "GET /agent/tokens" && all.map(\.id) == ["k1"])
        #expect(all.first?.label == "Codex on this Mac" && all.first?.session == nil && all.first?.expiresAt == "2027-03-26T10:00:00.000Z" && all.first?.lastUsedAt == "2026-12-26T11:00:00.000Z")
    }

    @Test func theStreamSaysWhichOneChanged() throws {
        let change = try #require(MachineChange.read("changes.changed", Data(#"{"type":"changes.changed","id":"s1"}"#.utf8), decoder: JSONDecoder()))
        #expect(change.area == .changes && change.id == "s1")
    }

    @Test func aProposalOfATerminalIsAnInboxItem() throws {
        #expect(try read(#""changes""#, as: MachineInbox.Kind.self) == .changes)
    }
}
