import Foundation

// What the machine says happened to Jira's issues and sites (`GET /jira/activity`, `jira.activity`), and the
// facts a row and an issue carry beside it. Each type decodes leniently: a field that is missing or of the
// wrong type takes its default, and an item that cannot be read is dropped.

/// One thing that happened to an issue or to a site, in the machine's words.
public struct MachineJiraActivity: Decodable, Equatable, Sendable, Identifiable {
    public enum Kind: String, LenientEnum {
        case moved, moveRefused = "move_refused", reached, commented, linked, unlinked, imported
        case intakeTook = "intake_took", intakeBrief = "intake_brief", intakeDeclined = "intake_declined", intakeHeld = "intake_held"
        case intakeCompliance = "intake_compliance", intakeDrafted = "intake_drafted", siteFailed = "site_failed", siteBack = "site_back", unknown
    }
    public enum By: String, LenientEnum { case machine, person, jira, intake, site, unknown }
    public enum Tone: String, LenientEnum { case plain, warn, bad, unknown }

    /// `e<event id>` for a ticket's event, `o<outcome id>` for an outcome.
    public let id: String
    public let at: String
    public let site: String?
    /// Nil for a site's own item.
    public let key: String?
    /// The ticket it happened on; nil for an outcome.
    public let taskId: String?
    public let kind: Kind
    public let by: By
    /// The sentence, with the key.
    public let text: String
    /// The same sentence about "it"; `text` when the machine does not say.
    public let short: String
    /// A part of `text` and `short` to show in bold.
    public let strong: String?
    public let detail: String?
    public let quote: String?
    public let tone: Tone

    enum CodingKeys: String, CodingKey { case id, at, site, key, taskId, kind, by, text, short, strong, detail, quote, tone }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        at = try c.decode(String.self, forKey: .at)
        site = c.lenient(.site)
        key = c.lenient(.key)
        taskId = c.lenient(.taskId)
        kind = c.lenient(.kind) ?? .unknown
        by = c.lenient(.by) ?? .unknown
        let text: String = c.lenient(.text) ?? ""
        self.text = text
        short = c.lenient(.short) ?? text
        strong = c.lenient(.strong)
        detail = c.lenient(.detail)
        quote = c.lenient(.quote)
        tone = c.lenient(.tone) ?? .plain
    }
}

/// `GET /jira/activity`: newest first.
public struct MachineJiraActivityPage: Decodable, Equatable, Sendable {
    public let items: [MachineJiraActivity]
    /// For the older items; nil at the end.
    public let cursor: String?
    /// Where the person last looked; nil before the first time.
    public let seenAt: String?

    enum CodingKeys: String, CodingKey { case items, cursor, seenAt }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.list(.items)
        cursor = c.lenient(.cursor)
        seenAt = c.lenient(.seenAt)
    }
}

public struct MachineJiraPerson: Decodable, Equatable, Sendable {
    public let id: String
    public let name: String?
    enum CodingKeys: String, CodingKey { case id, name }
    public init(id: String, name: String?) { (self.id, self.name) = (id, name) }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.lenient(.name)
    }
}

/// The open ticket that carries an issue, on the issue's row.
public struct MachineJiraRowTicket: Decodable, Equatable, Sendable {
    public let id: String
    public let state: String
    /// "Build": the board column.
    public let stage: String?
    public let blocked: TicketCard.Jira.Blocked?
    public let syncedAt: String?

    enum CodingKeys: String, CodingKey { case id, state, stage, blocked, syncedAt }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        state = c.lenient(.state) ?? ""
        stage = c.lenient(.stage)
        blocked = c.lenient(.blocked)
        syncedAt = c.lenient(.syncedAt)
    }
}

/// The newest thing that happened to an issue, as its row says it.
public struct MachineJiraRowEvent: Decodable, Equatable, Sendable {
    public let kind: MachineJiraActivity.Kind
    public let by: MachineJiraActivity.By
    public let text: String
    public let strong: String?
    public let at: String
    public let tone: MachineJiraActivity.Tone

    enum CodingKeys: String, CodingKey { case kind, by, text, strong, at, tone }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decode(String.self, forKey: .text)
        at = try c.decode(String.self, forKey: .at)
        kind = c.lenient(.kind) ?? .unknown
        by = c.lenient(.by) ?? .unknown
        strong = c.lenient(.strong)
        tone = c.lenient(.tone) ?? .plain
    }
}

/// The newest comment on an issue.
public struct MachineJiraRowComment: Decodable, Equatable, Sendable {
    public let author: String
    public let authorId: String?
    public let at: String
    /// The site's own account wrote it.
    public let mine: Bool
    public let excerpt: String

    enum CodingKeys: String, CodingKey { case author, authorId, at, mine, excerpt }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at = try c.decode(String.self, forKey: .at)
        author = c.lenient(.author) ?? "someone"
        authorId = c.lenient(.authorId)
        mine = c.lenient(.mine) ?? false
        excerpt = c.lenient(.excerpt) ?? ""
    }
}

/// One field that changed in Jira's own history of an issue.
public struct MachineJiraHistory: Decodable, Equatable, Sendable {
    public let at: String
    public let author: String
    public let authorId: String?
    public let field: String
    public let from: String?
    public let to: String?
    public let text: String
    public let strong: String?

    enum CodingKeys: String, CodingKey { case at, author, authorId, field, from, to, text, strong }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at = try c.decode(String.self, forKey: .at)
        text = try c.decode(String.self, forKey: .text)
        author = c.lenient(.author) ?? "someone"
        authorId = c.lenient(.authorId)
        field = c.lenient(.field) ?? ""
        from = c.lenient(.from)
        to = c.lenient(.to)
        strong = c.lenient(.strong)
    }
}
