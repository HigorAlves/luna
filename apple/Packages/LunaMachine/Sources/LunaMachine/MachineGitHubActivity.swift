import Foundation

// What the machine says happened on the PRs (`GET /github/activity`, `github.feed`), one PR's story and
// checks, and the body of a line comment. Each type decodes leniently: a field that is missing or of the
// wrong type takes its default, and an item that cannot be read is dropped.

/// One thing that happened on a PR, in the machine's words.
public struct MachineGitHubActivity: Decodable, Equatable, Sendable, Identifiable {
    public enum Kind: String, LenientEnum {
        case reviewRequested = "review_requested", checksFailed = "checks_failed", checksPassed = "checks_passed", readyToMerge = "ready_to_merge"
        case changesRequested = "changes_requested", pushed, approved, commented, conflict, behind, threads, opened, reviewed, unknown
    }
    public enum Tone: String, LenientEnum { case plain, warn, bad, good, unknown }

    /// `g<row id>` for a change the machine recorded; `comment:<id>`, `review:<id>`, `review_comment:<id>` for GitHub's own; `opened`.
    public let id: String
    public let at: String
    public let kind: Kind
    /// "owner/name".
    public let repo: String
    public let number: Int
    public let title: String
    public let url: String
    /// Nil when a poll cannot tell (a check, a conflict).
    public let actor: String?
    /// The actor is one of the machine's accounts.
    public let mine: Bool
    /// With the PR.
    public let text: String
    /// About "it"; `text` when the machine does not say.
    public let short: String
    /// A part of `text` and `short` to show in bold.
    public let strong: String?
    public let detail: String?
    public let quote: String?
    /// A review comment's file and line; nil for the rest.
    public let path: String?
    public let line: Int?
    public let tone: Tone

    enum CodingKeys: String, CodingKey { case id, at, kind, repo, number, title, url, actor, mine, text, short, strong, detail, quote, path, line, tone }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        at = try c.decode(String.self, forKey: .at)
        kind = c.lenient(.kind) ?? .unknown
        repo = c.lenient(.repo) ?? ""
        number = c.lenient(.number) ?? 0
        title = c.lenient(.title) ?? ""
        url = c.lenient(.url) ?? ""
        actor = c.lenient(.actor)
        mine = c.lenient(.mine) ?? false
        let text: String = c.lenient(.text) ?? ""
        self.text = text
        short = c.lenient(.short) ?? text
        strong = c.lenient(.strong)
        detail = c.lenient(.detail)
        quote = c.lenient(.quote)
        path = c.lenient(.path)
        line = c.lenient(.line)
        tone = c.lenient(.tone) ?? .plain
    }
}

/// `GET /github/activity`: newest first.
public struct MachineGitHubActivityPage: Decodable, Equatable, Sendable {
    public let items: [MachineGitHubActivity]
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

/// `GET /github/prs/{owner}/{name}/{number}/activity`: one PR's story, newest first.
public struct PrTimeline: Decodable, Equatable, Sendable {
    public let items: [MachineGitHubActivity]

    enum CodingKeys: String, CodingKey { case items }
    public init(from decoder: Decoder) throws { items = try decoder.container(keyedBy: CodingKeys.self).list(.items) }
}

/// One check on a PR's head, as the Checks tab shows it.
public struct PrCheckRun: Decodable, Equatable, Sendable, Identifiable {
    public enum Verdict: String, LenientEnum { case passed, failed, pending, unknown }
    public let name: String
    public let state: String
    public let verdict: Verdict
    public let url: String?
    /// The workflow run its Actions link names; nil for another check.
    public let runId: String?
    public let startedAt: String?
    public let completedAt: String?
    public var id: String { name }

    enum CodingKeys: String, CodingKey { case name, state, verdict, url, runId, startedAt, completedAt }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        state = c.lenient(.state) ?? ""
        verdict = c.lenient(.verdict) ?? .unknown
        url = c.lenient(.url)
        runId = c.lenient(.runId)
        startedAt = c.lenient(.startedAt)
        completedAt = c.lenient(.completedAt)
    }
}

/// `GET /github/prs/{owner}/{name}/{number}/checks`.
public struct PrChecksView: Decodable, Equatable, Sendable {
    /// The failing lines of one failed workflow run's log.
    public struct Failure: Decodable, Equatable, Sendable {
        public let runId: String
        public let checks: [String]
        public let gist: String

        public init(runId: String, checks: [String], gist: String) { (self.runId, self.checks, self.gist) = (runId, checks, gist) }
        enum CodingKeys: String, CodingKey { case runId, checks, gist }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            runId = try c.decode(String.self, forKey: .runId)
            checks = c.lenient(.checks) ?? []
            gist = c.lenient(.gist) ?? ""
        }
    }
    /// The head they are on.
    public let head: String
    /// Failed first, then the ones that run, then passed.
    public let checks: [PrCheckRun]
    public let failures: [Failure]

    enum CodingKeys: String, CodingKey { case head, checks, failures }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        head = try c.decode(String.self, forKey: .head)
        checks = c.list(.checks)
        failures = c.list(.failures)
    }
}

/// `POST …/threads`'s body.
public struct GitHubLineComment: Encodable, Equatable, Sendable {
    public let commitId: String
    public let path: String
    public let line: Int
    public let side: String
    public let startLine: Int?
    public let body: String

    public init(commitId: String, path: String, line: Int, side: String = "RIGHT", startLine: Int? = nil, body: String) {
        (self.commitId, self.path, self.line, self.side, self.startLine, self.body) = (commitId, path, line, side, startLine, body)
    }
}
