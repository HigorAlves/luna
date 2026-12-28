import Foundation
import LunaMachine

/// A set of changes as the machine answers it (RFC 0018).
enum ChangeJSON {
    static let ticket = #"{"id":"t1","label":"LUNA-14","title":"Checkout","column":"Triage"}"#
    static let issue = #"{"site":"acme.atlassian.net","key":"PLAT-12","url":"https://acme.atlassian.net/browse/PLAT-12","title":"Checkout","status":"To Do"}"#
    static let both = #"{"ticket":\#(ticket),"issue":\#(issue)}"#
    static let onBoard = #"{"ticket":\#(ticket),"issue":null}"#
    static let inJira = #"{"ticket":null,"issue":\#(issue)}"#

    static func row(_ id: String, _ kind: String, _ body: String, state: String = "open", message: String? = nil, made: String = "null") -> String {
        #"{"id":"\#(id)","state":"\#(state)","message":\#(message.map { "\"\($0)\"" } ?? "null"),"made":\#(made),"kind":"\#(kind)",\#(body)}"#
    }
    static func comment(_ id: String = "r1", state: String = "open", message: String? = nil, text: String = "Split into smaller stories.", new: Bool = false) -> String {
        row(id, "comment", #""on":\#(inJira),"body":"\#(text)","listNew":\#(new)"#, state: state, message: message)
    }
    static func move(_ id: String = "r2", state: String = "open", message: String? = nil) -> String {
        row(id, "move", #""on":\#(inJira),"from":"To Do","to":"Closed","fields":{}"#, state: state, message: message)
    }
    static func archive(_ id: String = "r3", state: String = "open", reason: String = "split") -> String {
        row(id, "archive", #""on":\#(onBoard),"reason":"\#(reason)""#, state: state)
    }
    static func create(_ id: String, _ title: String, state: String = "open", inJira: Bool = true, after: [String] = [], made: String = "null") -> String {
        let issue = inJira ? #"{"site":"acme.atlassian.net","project":"PLAT","type":"Story","parent":"PLAT-9","labels":["checkout"],"priority":"High","fields":{}}"# : "null"
        return row(id, "create", #""ref":"\#(id)","title":"\#(title)","description":"What it does.","criteria":["It works"],"issue":\#(issue),"after":[\#(after.map { "\"\($0)\"" }.joined(separator: ","))],"linkTo":"PLAT-12""#, state: state, made: made)
    }
    static let pull = #"{"repo":"acme/app","number":42,"title":"Export","url":"https://github.com/acme/app/pull/42"}"#
    static func handOff(_ id: String = "h", ticket: UUID? = nil, state: String = "open", note: String = "The parser is done.") -> String {
        let on = #"{"ticket":{"id":"\#(ticket?.uuidString.lowercased() ?? "t1")","label":"LUNA-14","title":"Checkout","column":"Build"},"issue":null}"#
        return row(id, "hand_off", #""on":\#(on),"title":"Import a file","description":"CSV only, for now.","criteria":["Reads a CSV of 10 MB"],"changed":[{"field":"description","before":"Any file."},{"field":"criteria","before":null}],"branch":"feat/import","note":"\#(note)""#, state: state)
    }
    static func newPull(_ id: String = "o", state: String = "open", made: String = "null") -> String {
        row(id, "pr_open", #""repo":"acme/app","branch":"feat/import","base":"main","title":"feat: import a file","body":"Reads a CSV.","as":"octo""#, state: state, made: made)
    }
    static func pullComment(_ id: String = "q", state: String = "open", text: String = "The export is ready.") -> String {
        row(id, "pr_comment", #""pr":\#(pull),"body":"\#(text)","as":"octo""#, state: state)
    }
    static func pullReply(_ id: String = "y", line: String = "12", last: String = #"{"author":"ana","body":"Why a loop?"}"#) -> String {
        row(id, "pr_reply", #""pr":\#(pull),"thread":{"id":"PRRT_1","path":"src/export.ts","line":\#(line),"last":\#(last)},"body":"It streams, so the file never sits in memory.","as":"octo""#)
    }

    static func set(_ id: String = "c1", session: UUID? = nil, state: String = "open", title: String = "Split the checkout story", hash: String = "h1",
                    replaces: String? = nil, at: String = "2026-12-26T10:00:00.000Z", rows: [String] = [comment(), move()]) -> String {
        let from = session.map { #"{"kind":"session","id":"\#($0.uuidString.lowercased())","label":"Claude Code in Checkout"}"# } ?? #"{"kind":"terminal","id":"k1","label":"Codex on this Mac"}"#
        return #"{"id":"\#(id)","title":"\#(title)","why":"One story holds three things.","from":\#(from),"state":"\#(state)","hash":"\#(hash)","createdAt":"\#(at)","decidedAt":null,"replaces":\#(replaces.map { "\"\($0)\"" } ?? "null"),"rows":[\#(rows.joined(separator: ","))]}"#
    }
    static func list(_ sets: [String]) -> String { #"{"sets":[\#(sets.joined(separator: ","))]}"# }
    static func read(_ json: String) -> ChangeSet { try! JSONDecoder().decode(ChangeSet.self, from: Data(json.utf8)) }
}
