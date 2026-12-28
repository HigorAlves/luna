import Foundation
import LunaMachine

/// What the card of a set of changes says, and what the session and the person hear of it, pure
/// (docs/design/plan/session-changes.html). The session never hears a row's words back: some are other people's.
enum ChangeWords {
    /// A row's line: "Move PLAT-12", from "To Do" to "Closed", and under it where.
    struct Line: Equatable, Sendable {
        var symbol, head: String
        var from: String? = nil
        var to: String? = nil
        var meta: String? = nil
    }

    /// What became of a row.
    enum Result: Equatable, Sendable { case going(String), done(String, URL?), failed(String), quiet(String) }

    // MARK: The rows

    nonisolated static func line(_ row: ChangeSet.Row, in set: ChangeSet) -> Line {
        switch row.what {
        case .edit(let ref, _): Line(symbol: "pencil", head: "Update \(name(ref))", meta: place(ref))
        case .create(let new): Line(symbol: "plus.square.on.square", head: "New \(new.issue?.type ?? "ticket"): \(new.title)", meta: place(new, in: set))
        case .comment(let ref, _, _): Line(symbol: "text.bubble", head: "Comment on \(name(ref))", meta: place(ref))
        case .move(let ref, let from, let to, _): Line(symbol: "arrow.right", head: "Move \(name(ref))", from: from, to: to, meta: ref.issue?.site ?? ref.ticket?.title)
        case .archive(let ref, let reason):
            Line(symbol: "archivebox", head: "Archive \(name(ref)) on the board", meta: reason == .split ? "Split into the new tickets" : "Not needed")
        case .answer(let ref, _): Line(symbol: "questionmark.bubble", head: "Answer triage on \(name(ref))", meta: place(ref))
        case .sendBack(let ref, _): Line(symbol: "arrow.uturn.backward", head: "Send \(name(ref)) back", meta: place(ref))
        case .approvePlan(let ref, let plan):
            Line(symbol: "checkmark.seal", head: "Approve the plan of \(name(ref))", meta: join([place(ref), count(plan.steps, "step"), plan.risk.map { "\($0) risk" }]))
        case .handOff(let ref, _): Line(symbol: "arrow.right.square", head: "Hand \(name(ref)) to the Harness", meta: place(ref))
        case .openPull(let new):
            Line(symbol: "arrow.triangle.pull", head: "Open a pull request in \(new.repo)", from: new.branch, to: new.base, meta: "As \(new.writer)")
        case .pullComment(let pull, _, let writer):
            Line(symbol: "arrow.triangle.pull", head: "Comment on \(pull.name)", meta: join([pull.title, "as \(writer)"]))
        case .pullReply(let pull, let thread, _, let writer):
            Line(symbol: "arrow.triangle.pull", head: "Reply on \(pull.name)",
                 meta: join([pull.title, thread.path.map { path in thread.line.map { "\(path):\($0)" } ?? path }, "as \(writer)"]))
        case .unreadable: Line(symbol: "questionmark.square.dashed", head: "A change that this Luna can't show")
        }
    }

    /// What a session wrote into a part of the ticket that it hands over, beside what was there.
    struct Changed: Equatable, Sendable {
        var words: String
        /// Nil: it is not known.
        var before: String?
    }

    nonisolated static func changed(_ hand: ChangeSet.HandOff, _ field: ChangeSet.HandOff.Changed.Name) -> Changed? {
        guard let change = hand.changed.first(where: { $0.field == field }) else { return nil }
        let before: String? = switch change.before {
        case .text(let text): text
        case .list(let all): all.map { "- \($0)" }.joined(separator: "\n")
        case nil: nil
        }
        return before.map { Changed(words: "This session changed its \(field.rawValue). Before:", before: $0.isEmpty ? "Nothing" : $0) }
            ?? Changed(words: "A session changed its \(field.rawValue)", before: nil)
    }

    /// "LUNA-14 · PLAT-12".
    nonisolated static func name(_ ref: ChangeSet.Ref) -> String { join([ref.ticket?.label, ref.issue?.key]) }

    private nonisolated static func place(_ ref: ChangeSet.Ref) -> String {
        if let issue = ref.issue { return join([issue.site, issue.status]) }
        return join([ref.ticket?.title, ref.ticket?.column])
    }

    private nonisolated static func place(_ new: ChangeSet.Create, in set: ChangeSet) -> String {
        let after = new.after.map { ref in
            set.rows.lazy.compactMap { if case .create(let other) = $0.what, other.ref == ref { other.title } else { nil } }.first ?? ref
        }
        let order = after.isEmpty ? nil : "after \(after.joined(separator: ", "))"
        guard let issue = new.issue else { return join(["On the board only", order]) }
        return join([issue.site, issue.project, issue.parent.map { "under \($0)" }, new.linkTo.map { "linked to \($0)" }, order,
                     issue.labels.isEmpty ? nil : issue.labels.joined(separator: ", "), issue.priority.map { "\($0) priority" }])
    }

    /// The project's own fields, as they go out: "resolution: Won't Do".
    nonisolated static func fields(_ fields: [String: WireValue]) -> [String] { fields.sorted { $0.key < $1.key }.map { "\($0.key): \(plain($0.value))" } }

    private nonisolated static func plain(_ value: WireValue) -> String {
        switch value {
        case .string(let text): return text
        case .array(let all): return all.map(plain).joined(separator: ", ")
        case .object(let one) where one.count == 1:
            if case .string(let name)? = one["name"] ?? one["value"] { return name }
        default: break
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "?"
    }

    /// What Jira's description can't keep of what it holds now.
    nonisolated static func losses(_ edit: ChangeSet.Edit) -> String? {
        let pictures = edit.media == 1 ? "Its picture stays" : "Its \(edit.media) pictures stay"
        guard !edit.loses.isEmpty else { return edit.media > 0 ? "\(pictures), at the end of Jira's description." : nil }
        // Jira's own names of them: "taskList".
        let kinds = edit.loses.map { "the " + $0.replacing(/[A-Z]/) { " " + $0.output.lowercased() } }
        return "In Jira's description, \(list(kinds)) \(kinds.count == 1 ? "becomes" : "become") plain words." + (edit.media > 0 ? " \(pictures), at the end." : "")
    }

    nonisolated static func result(_ row: ChangeSet.Row) -> Result? {
        switch row.state {
        case .open: return row.message.map { .failed($0) }
        case .sending: return .going("Sending…")
        case .applied:
            let what = row.made.flatMap { made in made.key.map { made.ticket == nil ? $0 : "\($0), a draft on the board" } ?? made.ticket.map { _ in "A draft on the board" } } ?? "Done"
            return .done(what + (row.message.map { ". \($0)" } ?? ""), row.made?.url.flatMap(page))
        case .failed: return .failed(row.message ?? "It did not go through")
        case .held: return .quiet("Not done: an earlier row failed")
        case .unknown: return .failed("It may have gone, so it is not sent again." + (row.message.map { " \($0)" } ?? ""))
        case .skipped: return .quiet("Left out")
        }
    }

    /// What the link of a row's result says.
    nonisolated static func open(_ page: URL) -> String { page.host() == "github.com" ? "Open it on GitHub" : "Open it in Jira" }

    private nonisolated static func page(_ url: String) -> URL? { URL(string: url).flatMap { $0.scheme == "https" && $0.host() != nil ? $0 : nil } }

    // MARK: The foot

    /// The button names its effect; that it starts work is said always.
    nonisolated static func button(_ rows: [ChangeSet.Row], retry: Bool) -> String {
        var changes = 0, answers = 0, back: [String] = [], plans = 0, over: [String] = []
        for row in rows {
            switch row.what {
            case .answer(_, let all): answers += all.count
            case .sendBack(let ref, _): back.append(name(ref))
            case .approvePlan: plans += 1
            case .handOff(let ref, _): over.append(name(ref))
            default: changes += 1
            }
        }
        let approve = plans == 0 ? nil : plans == 1 ? "approve the plan" : "approve \(plans) plans"
        let hand = over.isEmpty ? nil : "hand \(list(over)) over"
        let others = rows.count - plans - over.count
        let parts = retry ? [others > 0 ? "retry \(others)" : nil, approve, hand] : [
            changes > 0 ? "apply \(count(changes, "change"))" : nil, answers > 0 ? "send \(count(answers, "answer"))" : nil,
            back.isEmpty ? nil : back.count == 1 ? "send \(back[0]) back" : "send \(back.count) tickets back", approve, hand,
        ]
        let words = list(parts.compactMap { $0 })
        return words.isEmpty ? "Apply" : words.prefix(1).uppercased() + words.dropFirst()
    }

    /// Why no click can send it as it is; nil when one can.
    nonisolated static func blocked(_ set: ChangeSet, ticked: Set<String>) -> String? {
        if !set.isWhole { return "Update Luna to apply this." }
        if ticked.isEmpty { return "Nothing is ticked" }
        if set.rows.contains(where: { ticked.contains($0.id) && outgoing($0).contains(where: OutgoingText.hides) }) {
            return "A text holds characters that nobody can see. Ask for it again without them."
        }
        return set.splitsIntoNothing(ticked) ? "The archive as split needs one of the new tickets" : nil
    }

    /// Every text of a row that goes out.
    private nonisolated static func outgoing(_ row: ChangeSet.Row) -> [String] {
        switch row.what {
        case .edit(_, let edit):
            edit.fields.flatMap { field -> [String] in
                switch field.after {
                case .text(let text): [text]
                case .list(let all): all
                case nil: []
                }
            }
        case .create(let new): [new.title, new.description] + new.criteria + (new.issue.map { [$0.type] + $0.labels + fields($0.fields) } ?? [])
        case .comment(_, let body, _): [body]
        case .move(_, _, let to, let own): [to] + fields(own)
        case .answer(_, let all): all.map(\.answer)
        case .sendBack(_, let note): [note]
        case .handOff(_, let hand): [hand.title, hand.description] + hand.criteria + [hand.branch, hand.note].compactMap { $0 }
        case .openPull(let new): [new.branch, new.base, new.title, new.body]
        case .pullComment(_, let body, _), .pullReply(_, _, let body, _): [body]
        case .archive, .approvePlan, .unreadable: []
        }
    }

    nonisolated static func foot(_ set: ChangeSet) -> String {
        switch set.state {
        case .applying:
            let going = set.rows.filter { $0.state != .skipped }
            return "\(going.count { $0.state == .applied }) of \(going.count) done"
        case .partial: return "Only what did not go through is sent again"
        default:
            guard isStale(set) else { return "Nothing is written until you press it" }
            return "Nothing was sent. The \(set.from.kind == .session ? "session" : "agent") was told, and can revise it."
        }
    }

    /// What waits, in the Inbox's words.
    nonisolated static func waits(_ set: ChangeSet) -> String {
        let left = set.rows.count { [.open, .failed, .held].contains($0.state) }
        return set.state == .partial ? "\(left) of \(count(set.rows.count, "change")) did not go through" : "\(count(set.rows.count, "change")) to look at"
    }

    /// The machine looked again before the first write, and something had moved: nothing was sent.
    nonisolated static func isStale(_ set: ChangeSet) -> Bool { set.state == .open && set.rows.contains { $0.message != nil } }

    // MARK: What is told

    /// To the session, as a message: how many, the set's id and where the details are.
    nonisolated static func told(_ set: ChangeSet) -> String {
        let head = "“\(set.title)” (\(set.id)): ", details = "changes_status has the details."
        if set.state == .dismissed { return head + "the user put it away. Nothing was applied." }
        if set.state == .open {
            return head + "nothing was applied, because something changed after you proposed it. \(details) Read it again, and propose it anew with `replaces`."
        }
        let done = set.rows.count { $0.state == .applied }
        guard done < set.rows.count else { return head + "the user applied \(done == 1 ? "the change" : "all \(done) changes"). \(details)" }
        return head + (["the user applied \(done) of \(count(set.rows.count, "change"))."] + rest(set, left: "They left") + [details]).joined(separator: " ")
    }

    /// To the person, of one whose card is gone: a terminal's leaves the Inbox as it is applied.
    nonisolated static func said(_ set: ChangeSet) -> String {
        let done = set.rows.count { $0.state == .applied }
        guard done < set.rows.count else { return "“\(set.title)”: \(done == 1 ? "the change is" : "all \(done) changes are") done." }
        return (["“\(set.title)”: \(done) of \(count(set.rows.count, "change")) \(done == 1 ? "is" : "are") done."] + rest(set, left: "You left")).joined(separator: " ")
    }

    private nonisolated static func rest(_ set: ChangeSet, left: String) -> [String] {
        func rows(_ states: ChangeSet.RowState...) -> Int { set.rows.count { states.contains($0.state) } }
        let skipped = rows(.skipped), failed = rows(.failed, .held, .open), unknown = rows(.unknown, .sending)
        return [skipped > 0 ? "\(left) \(skipped) out." : nil, failed > 0 ? "\(failed) did not go through." : nil, unknown > 0 ? "\(unknown) may have gone." : nil].compactMap { $0 }
    }

    // MARK: Parts

    private nonisolated static func join(_ parts: [String?]) -> String { parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }
    private nonisolated static func count(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
    private nonisolated static func list(_ all: [String]) -> String {
        all.count < 2 ? all.joined() : all.dropLast().joined(separator: ", ") + " and " + all[all.count - 1]
    }
}
