import Foundation

// What the Harness says happened on a pull request, and the facts a row, a box
// and the side panel show. Plain values: the app holds them in memory while
// shown and stores nothing of GitHub.

enum GitEventKind: String, Sendable {
    case reviewRequested, checksFailed, checksPassed, readyToMerge, changesRequested
    case pushed, approved, commented, conflict, behind, threads, opened, reviewed, unknown
}

enum GitEventTone: String, Sendable { case plain, warn, bad, good }

/// One thing that happened on a pull request, as the machine worded it. Held in memory while shown, never stored.
struct GitEvent: Identifiable, Equatable, Sendable {
    let id: String
    let at: Date
    let kind: GitEventKind
    /// "owner/name".
    let repository: String
    let number: Int
    let title: String
    let url: URL?
    let actor: String?
    /// One of the Harness's accounts did it.
    let mine: Bool
    /// With the pull request: "mkato pushed 2 commits to pandacode #212".
    let text: String
    /// About "it": "mkato pushed 2 commits".
    let short: String
    let strong: String?
    let detail: String?
    let quote: String?
    let path: String?
    let line: Int?
    let tone: GitEventTone

    /// `GitHubPullRequest.id`.
    var pullID: String { "\(repository)#\(number)" }
}

/// One conversation comment of a pull request.
struct GitComment: Identifiable, Equatable, Sendable {
    let id: String
    let author: String
    let body: String
    let at: Date?
    let url: URL?
}

/// One check on the head, as the Checks tab shows it.
struct GitCheckRun: Identifiable, Equatable, Sendable {
    let name: String
    let state: String
    let verdict: GitHubCheck.Verdict
    let url: URL?
    let runId: String?
    let startedAt: Date?
    let completedAt: Date?

    var id: String { name }
}

/// A pull request's checks read with their failing lines.
struct GitChecksRead: Equatable, Sendable {
    struct Failure: Equatable, Sendable {
        let runId: String
        let checks: [String]
        let gist: String
    }

    let head: String
    let checks: [GitCheckRun]
    let failures: [Failure]
}

/// The Harness's task on a pull request, in the words a row and the feed need. The store makes it from the task it holds.
struct GitHarnessNote: Equatable, Sendable {
    enum Stage: Sendable { case reviewReady, waits, stuck, working }

    var stage: Stage
    /// "request changes", "approve", "comment".
    var verdict: String? = nil
    var comments = 0
    /// Why it stopped or waits, in the machine's words.
    var why: String? = nil
    var spentUsd: Double? = nil
    /// The task's `updatedAt`.
    var at: Date? = nil
}

/// A line of a file's diff, where a line comment goes.
struct GitLineAnchor: Hashable, Sendable {
    enum Side: String, Sendable { case right = "RIGHT", left = "LEFT" }

    let path: String
    let line: Int
    var side: Side = .right

    /// "hooks.ts:88".
    var place: String { (path as NSString).lastPathComponent + ":\(line)" }
}
