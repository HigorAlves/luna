import Foundation

/// What a session and a person agreed on about tickets, as one card (RFC 0018). The machine keeps it: what each
/// row would do, and what became of it. Nothing of it is written before a person applies it.
public struct ChangeSet: Decodable, Equatable, Sendable, Identifiable {
    public enum State: String, LenientEnum, CaseIterable { case open, applying, partial, applied, dismissed, replaced, unknown }

    /// Who proposed it: a session that Luna runs, by its id, or an agent in a terminal, by its token's.
    public struct Source: Decodable, Equatable, Sendable {
        public enum Kind: String, LenientEnum { case session, terminal, unknown }
        public let kind: Kind
        public let id: String
        public let label: String
    }

    /// A ticket of the board, an issue, or both when they are linked.
    public struct Ref: Decodable, Equatable, Sendable {
        public struct Ticket: Decodable, Equatable, Sendable {
            public let id, label, title, column: String
        }
        public struct Issue: Decodable, Equatable, Sendable {
            public let site, key, url, title: String
            public let status: String?
        }
        public let ticket: Ticket?
        public let issue: Issue?
    }

    /// A text or a list, as an edit holds it.
    public enum Text: Decodable, Equatable, Sendable {
        case text(String), list([String])
        public init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let text = try? c.decode(String.self) { self = .text(text) } else { self = .list(try c.decode([String].self)) }
        }
    }

    public struct Edit: Decodable, Equatable, Sendable {
        public struct Field: Decodable, Equatable, Sendable {
            /// One this build doesn't know fails the row: it would be written unseen.
            public enum Name: String, Decodable, Sendable { case title, description, criteria, labels, priority }
            public let field: Name
            /// Nil: there was none, or it is taken out.
            public let before, after: Text?
        }
        public let fields: [Field]
        /// The kinds of block of Jira's description that become plain words.
        public let loses: [String]
        /// The pictures of Jira's description, which stay.
        public let media: Int
    }

    public struct Create: Decodable, Equatable, Sendable {
        public struct Issue: Decodable, Equatable, Sendable {
            public let site, project, type: String
            public let parent: String?
            public let labels: [String]
            public let priority: String?
            /// The project's own, by field id.
            public let fields: [String: WireValue]
        }
        /// What the other rows name it by.
        public let ref, title, description: String
        public let criteria: [String]
        /// Nil: on the board alone.
        public let issue: Issue?
        public let after: [String]
        /// The issue it will be linked to.
        public let linkTo: String?
    }

    public struct Answer: Decodable, Equatable, Sendable {
        public let question, answer: String
    }

    public struct Plan: Decodable, Equatable, Sendable {
        public let brief: String
        public let steps: Int
        public let risk: String?
    }

    public enum Reason: String, Decodable, Sendable { case notNeeded = "not_needed", split }

    /// The session's own ticket, back to the machine's stages: the whole text that they start on.
    public struct HandOff: Decodable, Equatable, Sendable {
        /// A part of it that a session wrote, and nobody edited since.
        public struct Changed: Decodable, Equatable, Sendable {
            public enum Name: String, Decodable, Sendable { case title, description, criteria }
            public let field: Name
            /// Nil: the text before is not known.
            public let before: Text?
        }
        public let title, description: String
        public let criteria: [String]
        public let changed: [Changed]
        /// Context for the first stage.
        public let branch, note: String?
    }

    public struct Pull: Decodable, Equatable, Sendable {
        public let repo: String
        public let number: Int
        public let title, url: String
        /// "acme/app#42".
        public var name: String { "\(repo)#\(number)" }
    }

    /// A pull request for a branch that is on GitHub already.
    public struct NewPull: Decodable, Equatable, Sendable {
        public let repo, branch, base, title, body: String
        /// The account that opens it.
        public let writer: String
        private enum CodingKeys: String, CodingKey { case repo, branch, base, title, body, writer = "as" }
    }

    /// The review thread that a reply answers.
    public struct Thread: Decodable, Equatable, Sendable {
        public struct Said: Decodable, Equatable, Sendable { public let author, body: String }
        public let id: String
        public let path: String?
        public let line: Int?
        /// Its last words now.
        public let last: Said?
    }

    /// What a row would do.
    public enum What: Equatable, Sendable {
        case edit(Ref, Edit)
        case create(Create)
        /// `listsNew`: the machine adds the list of the tickets that the set made.
        case comment(Ref, body: String, listsNew: Bool)
        case move(Ref, from: String?, to: String, fields: [String: WireValue])
        case archive(Ref, Reason)
        case answer(Ref, [Answer])
        case sendBack(Ref, note: String)
        case approvePlan(Ref, Plan)
        case handOff(Ref, HandOff)
        case openPull(NewPull)
        /// `writer`: the GitHub account that it goes as.
        case pullComment(Pull, body: String, writer: String)
        case pullReply(Pull, Thread, body: String, writer: String)
        /// Something a newer machine proposes: this build can't show it, so it can't be applied from here.
        case unreadable
    }

    /// `held`: an earlier row failed. `unknown`: it was sent and nobody knows the outcome, so it is never sent
    /// again. `skipped`: the person unticked it.
    public enum RowState: String, LenientEnum, CaseIterable { case open, sending, applied, failed, held, unknown, skipped }

    /// A new ticket's issue and draft, or a new pull request as "owner/name#43".
    public struct Made: Decodable, Equatable, Sendable {
        public let key, url, ticket: String?
    }

    public struct Row: Decodable, Equatable, Sendable, Identifiable {
        public let id: String
        public let state: RowState
        /// Why it did not go through, or what to know of how it did.
        public let message: String?
        public let made: Made?
        public let what: What

        private enum CodingKeys: String, CodingKey { case id, state, message, made, kind, on, body, listNew, from, to, fields, reason, answers, note, plan, pr, thread, writer = "as" }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            state = c.lenient(.state) ?? .unknown
            message = c.lenient(.message)
            made = c.lenient(.made)
            what = (try? Self.what(c, decoder)) ?? .unreadable
        }

        private static func what(_ c: KeyedDecodingContainer<CodingKeys>, _ decoder: Decoder) throws -> What {
            let kind = try c.decode(String.self, forKey: .kind)
            func on() throws -> Ref { try c.decode(Ref.self, forKey: .on) }
            return switch kind {
            case "edit": .edit(try on(), try Edit(from: decoder))
            case "create": .create(try Create(from: decoder))
            case "comment": .comment(try on(), body: try c.decode(String.self, forKey: .body), listsNew: try c.decode(Bool.self, forKey: .listNew))
            case "move": .move(try on(), from: try c.decodeIfPresent(String.self, forKey: .from), to: try c.decode(String.self, forKey: .to),
                               fields: try c.decode([String: WireValue].self, forKey: .fields))
            case "archive": .archive(try on(), try c.decode(Reason.self, forKey: .reason))
            case "answer": .answer(try on(), try c.decode([Answer].self, forKey: .answers))
            case "send_back": .sendBack(try on(), note: try c.decode(String.self, forKey: .note))
            case "approve_plan": .approvePlan(try on(), try c.decode(Plan.self, forKey: .plan))
            case "hand_off": .handOff(try on(), try HandOff(from: decoder))
            case "pr_open": .openPull(try NewPull(from: decoder))
            case "pr_comment": .pullComment(try c.decode(Pull.self, forKey: .pr), body: try c.decode(String.self, forKey: .body), writer: try c.decode(String.self, forKey: .writer))
            case "pr_reply":
                .pullReply(try c.decode(Pull.self, forKey: .pr), try c.decode(Thread.self, forKey: .thread),
                           body: try c.decode(String.self, forKey: .body), writer: try c.decode(String.self, forKey: .writer))
            default: .unreadable
            }
        }
    }

    public let id: String
    public let title: String
    /// Why, in the session's words.
    public let why: String
    public let from: Source
    public let state: State
    /// Names what the rows say: an apply gives back the one it was shown.
    public let hash: String
    public let createdAt: String
    public let decidedAt: String?
    /// The open set of the same session that this one took the place of.
    public let replaces: String?
    public let rows: [Row]
    /// Every row was read, so what is drawn is all there is.
    public let isWhole: Bool

    private enum CodingKeys: String, CodingKey { case id, title, why, from, state, hash, createdAt, decidedAt, replaces, rows }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        why = try c.decode(String.self, forKey: .why)
        from = try c.decode(Source.self, forKey: .from)
        state = c.lenient(.state) ?? .unknown
        hash = try c.decode(String.self, forKey: .hash)
        createdAt = try c.decode(String.self, forKey: .createdAt)
        decidedAt = c.lenient(.decidedAt)
        replaces = c.lenient(.replaces)
        let read = try c.decode(Lossy<Row>.self, forKey: .rows)
        rows = read.elements
        isWhole = read.unreadable == 0 && !read.elements.contains { $0.what == .unreadable }
    }
}

extension ChangeSet {
    /// It is not over: a person has something to say to it, or it is being applied.
    public var waits: Bool { [.open, .applying, .partial].contains(state) }

    /// The rows one more click may send: never sent, or not gone through. None of a set that this build can't
    /// show whole.
    public var tickable: Set<String> {
        guard isWhole, state == .open || state == .partial else { return [] }
        return Set(rows.filter { [.open, .failed, .held].contains($0.state) }.map(\.id))
    }

    /// The machine refuses to archive a ticket as split when nothing it was split into is made.
    public func splitsIntoNothing(_ ticked: Set<String>) -> Bool {
        let splits = rows.contains { if case .archive(_, .split) = $0.what { ticked.contains($0.id) } else { false } }
        return splits && !rows.contains { if case .create = $0.what { ticked.contains($0.id) || $0.state == .applied } else { false } }
    }
}

/// `GET /changes`.
public struct ChangeSets: Decodable, Equatable, Sendable {
    public let sets: [ChangeSet]
    /// Sets this build couldn't read: said, never guessed.
    public let unreadable: Int

    private enum CodingKeys: String, CodingKey { case sets }
    public init(from decoder: Decoder) throws {
        let read = try decoder.container(keyedBy: CodingKeys.self).decode(Lossy<ChangeSet>.self, forKey: .sets)
        sets = read.elements
        unreadable = read.unreadable
    }
}

/// What a limited token opens on the machine's MCP server (RFC 0019): every tool, or the setup tools alone
/// (`repo_health`, `config_check`, `config_prove`).
public enum AgentTokenScope: String, LenientEnum { case full, setup, unknown }

/// A limited token that works, as `GET /agent/tokens` lists it: never its value.
public struct AgentTokenEntry: Decodable, Equatable, Sendable, Identifiable {
    public let id, label, createdAt, expiresAt: String
    /// The session it is for; nil for one of a terminal.
    public let session: String?
    public let lastUsedAt: String?
    /// Nil from a machine that knows no scope: its tokens open every tool.
    public let scope: AgentTokenScope?
}

struct AgentTokenEntries: Decodable {
    let tokens: [AgentTokenEntry]
    private enum CodingKeys: String, CodingKey { case tokens }
    init(from decoder: Decoder) throws { tokens = try decoder.container(keyedBy: CodingKeys.self).decode(Lossy<AgentTokenEntry>.self, forKey: .tokens).elements }
}

/// A limited token for an agent: it opens the machine's MCP server and no other route. Nothing that prints it
/// prints the token.
public struct AgentToken: Decodable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public let id: String
    public let expiresAt: Date
    public let token: String
    /// What the machine says it opens. Nil from a machine that knows no scope: the token opens every tool, whatever was asked.
    public let scope: AgentTokenScope?

    public var description: String { "agent token \(id)" }
    public var debugDescription: String { description }
    public var customMirror: Swift.Mirror { Swift.Mirror(reflecting: description) }

    private enum CodingKeys: String, CodingKey { case id, expiresAt, token, scope }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        token = try c.decode(String.self, forKey: .token)
        scope = c.lenient(.scope)
        let ends = try c.decode(String.self, forKey: .expiresAt)
        guard let date = MachineDate.read(ends) else { throw DecodingError.dataCorruptedError(forKey: .expiresAt, in: c, debugDescription: "no date") }
        expiresAt = date
    }
}
