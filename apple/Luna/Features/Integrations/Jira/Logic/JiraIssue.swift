import Foundation

/// Where a Jira status sits, whatever the project calls it: Jira's own three
/// category keys. Another key, or none, reads as nil.
enum JiraStatusCategory: String, Codable, Sendable {
    case new, indeterminate, done
}

/// One comment on an issue, its body as markdown.
struct JiraComment: Equatable, Sendable {
    /// The author's display name; "someone" when Jira leaves it out.
    var author: String
    var authorId: String?
    var text: String
    /// Jira's stamp, as it wrote it.
    var created: String
}

/// What happened, one word each: the machine's `JiraActivityKind`. A kind this build does not know is `unknown`.
enum JiraActivityKind: String, Sendable {
    case moved, moveRefused, reached, commented, linked, unlinked, imported
    case intakeTook, intakeBrief, intakeDeclined, intakeHeld, intakeCompliance, intakeDrafted, siteFailed, siteBack, unknown
}

enum JiraActivityBy: String, Sendable { case machine, person, jira, intake, site, unknown }

enum JiraTone: String, Sendable { case plain, warn, bad }

/// One thing that happened to an issue or a site, as the machine worded it. Held in memory while shown, never stored.
struct JiraActivityEntry: Identifiable, Equatable, Sendable {
    let id: String
    let at: Date
    let site: String?
    let key: String?
    let taskId: UUID?
    let kind: JiraActivityKind
    let by: JiraActivityBy
    /// With the key: "Luna moved PLAT-412 from In progress to In review".
    let text: String
    /// About "it": "Luna moved it from In progress to In review".
    let short: String
    let strong: String?
    let detail: String?
    let quote: String?
    let tone: JiraTone
    /// `site/KEY`, as `JiraIssue.id`; nil for a site's own entry.
    var issueId: String? { guard let site, let key else { return nil }; return "\(site)/\(key)" }
}

/// The open ticket that carries an issue, as its row says it.
struct JiraTicketFacts: Equatable, Sendable {
    var taskId: UUID?
    var state: String
    var stage: BoardStage?
    var blocked: JiraLink.Block?
    var syncedAt: Date?
}

/// The newest thing that happened to an issue, in the machine's words about "it".
struct JiraEventFact: Equatable, Sendable {
    var kind: JiraActivityKind
    var by: JiraActivityBy
    var text: String
    var strong: String?
    var at: Date
    var tone: JiraTone
}

/// How many comments an issue has, and its newest.
struct JiraCommentFacts: Equatable, Sendable {
    struct Last: Equatable, Sendable {
        var author: String
        var authorId: String?
        var at: Date
        var mine: Bool
        var excerpt: String
    }
    var count: Int
    var last: Last?
}

/// One field Jira's own history says changed, in the machine's words.
struct JiraChange: Equatable, Sendable {
    var at: Date
    var author: String
    var authorId: String?
    var field: String
    var text: String
    var strong: String?
}

/// An issue as Luna reads it, the machine's shape: the description and the
/// comments as markdown. Held in memory while shown, never stored; a board
/// ticket keeps only its `JiraLink`.
struct JiraIssue: Identifiable, Equatable, Sendable {
    var key: String
    /// The issue's page on the site, `https://acme.atlassian.net/browse/PLAT-412`.
    var url: String
    var summary: String
    var description: String
    var status: String?
    var statusCategory: JiraStatusCategory?
    var issueType: String?
    var priority: String?
    /// `YYYY-MM-DD`, as Jira keeps it.
    var dueAt: String?
    var labels: [String] = []
    /// Jira's `updated` stamp, so a read can tell an issue that moved since the last.
    var updated: String?
    /// Oldest first.
    var comments: [JiraComment] = []
    /// The Luna machine's: the site it is on ("acme.atlassian.net"), since a
    /// key can be on two. Nil for what Luna reads itself, from its one site.
    var site: String? = nil
    /// Its description and comments came with it: a row of the machine's lists brings neither.
    var isWhole = true
    /// The open ticket linked to it, as the machine says.
    var ticketId: UUID? = nil
    /// Why an action can't be done now (`comment`, `transition`, `import`), in the machine's words.
    var off: [String: String] = [:]
    /// The assignee's name; nil when nobody, or not read.
    var assignee: String? = nil
    /// The assignee's account id on the issue's site, for their photo.
    var assigneeId: String? = nil
    var ticketFacts: JiraTicketFacts? = nil
    var lastEvent: JiraEventFact? = nil
    var commentFacts: JiraCommentFacts? = nil
    /// Its whole read only, newest first.
    var history: [JiraChange] = []
    /// Its whole read only, newest first.
    var activity: [JiraActivityEntry] = []

    var id: String { site.map { "\($0)/\(key)" } ?? key }
    /// PLAT, from PLAT-412: a key is its project's key and a number.
    var projectKey: String { JiraKey.project(of: key) ?? "" }
}

/// Who the token belongs to, from `myself`. Its time zone is the one a due
/// date's day ends in.
struct JiraAccount: Codable, Equatable, Sendable {
    var accountId: String
    var displayName: String
    var email: String?
    /// IANA, `America/Sao_Paulo`; nil when Jira leaves it out.
    var timeZone: String?
}

/// Jira's keys, the machine's rules: PLAT-412 is a project key, a dash and a number.
enum JiraKey {
    /// A key as a whole: `PLAT-412`, never `plat-412` or `PLAT`.
    static func isValid(_ key: String) -> Bool {
        key.wholeMatch(of: /[A-Z][A-Z0-9_]+-\d+/) != nil
    }

    /// A project's key as a whole: `PLAT`.
    static func isProjectKey(_ key: String) -> Bool {
        key.wholeMatch(of: /[A-Z][A-Z0-9_]+/) != nil
    }

    /// PLAT, from PLAT-412.
    static func project(of key: String) -> String? {
        guard isValid(key), let dash = key.lastIndex(of: "-") else { return nil }
        return String(key[..<dash])
    }
}
