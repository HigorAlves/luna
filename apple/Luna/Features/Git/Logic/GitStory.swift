import Foundation

// MARK: - GitStory
// What a row says of its pull request: why it waits, what changed since you looked,
// its tag, its button. Pure: the pull request and the facts beside it go in, words come out.

/// What a row's story is worked out from, beside the row.
struct GitStoryFacts: Sendable {
    var now: Date
    /// Where you last looked; nil before the first time (then "since you looked" is the last 24 hours).
    var seenAt: Date? = nil
    /// Your logins, the first account's first.
    var logins: [String] = []
    /// Newest first.
    var events: [GitEvent] = []
    /// By pull request id.
    var harness: [String: GitHarnessNote] = [:]
}

/// A row's second line: one sentence made of parts, so VoiceOver reads it as one.
struct GitLine: Equatable, Sendable {
    enum Tone: Sendable { case plain, warn, bad, good }

    var text: String
    /// A part of `text` in bold.
    var strong: String? = nil
    var tone: Tone = .plain
}

enum GitButtonStyle: Sendable { case primary, tinted, warn }

/// The button on a row's second line.
enum GitRowButton: Equatable, Sendable {
    case review, reviewAgain, readReview, answerThreads, merge

    var title: String {
        switch self {
        case .review: "Review"
        case .reviewAgain: "Review again"
        case .readReview: "Read the review"
        case .answerThreads: "Answer threads"
        case .merge: "Merge…"
        }
    }
}

/// The tag on a row: the Harness's task, Watching, Cloning, or No checkout. Checked out has none.
enum GitRowTag: Equatable, Sendable {
    case harness(String, waits: Bool)
    case watching, cloning, noCheckout
}

struct GitRowStory: Equatable, Sendable {
    var line: GitLine
    /// "2 new commits · 12 m", "updated 12 m": only when it changed since you looked.
    var change: String?
    /// The dot.
    var changed: Bool
    var tag: GitRowTag?
    var button: GitRowButton?
    var style: GitButtonStyle
}

enum GitStory {
    nonisolated static func story(_ p: GitPull, _ facts: GitStoryFacts) -> GitRowStory {
        let changed = changed(p, facts)
        let action = button(p, facts)
        return GitRowStory(line: line(p, facts), change: changed ? change(p, facts) : nil, changed: changed,
                           tag: tag(p), button: action?.button, style: action?.style ?? .tinted)
    }

    // MARK: Line

    /// The first that holds: the Harness's note, the group Updated since your review, the machine's blocker.
    nonisolated static func line(_ p: GitPull, _ facts: GitStoryFacts) -> GitLine {
        if let note = facts.harness[p.id], let line = harnessLine(note) { return line }
        if p.split == .updatedSinceReview { return reviewedLine(p, facts) }
        let machine = p.pr.machine
        if let blocker = machine?.blocker, let line = blockerLine(p, blocker, facts) { return line }
        // Without a blocker, only your own ready pull request has the good words; an older machine says no blocker at all.
        if p.mine, machine?.blocker == nil, GitInbox.readyToMerge(p) { return readyLine(p) }
        let reason = GitInbox.reason(p, now: facts.now)
        return GitLine(text: reason.text, tone: reason.tone == .red ? .bad : reason.tone == .green ? .good : .plain)
    }

    private nonisolated static func join(_ strong: String?, _ rest: [String]) -> String {
        ([strong].compactMap { $0 } + rest).joined(separator: " · ")
    }

    private nonisolated static func harnessLine(_ note: GitHarnessNote) -> GitLine? {
        switch note.stage {
        case .reviewReady:
            let strong = "The Harness reviewed it"
            let comments = note.comments > 0 ? "\(note.comments) line comment\(note.comments == 1 ? "" : "s")" : nil
            let detail = [note.verdict, comments].compactMap { $0 }.joined(separator: ", ")
            return GitLine(text: join(strong, detail.isEmpty ? [] : [detail]), strong: strong, tone: .warn)
        case .waits:
            let strong = "The Harness waits for you"
            return GitLine(text: join(strong, note.why.map { [$0] } ?? []), strong: strong, tone: .warn)
        case .stuck:
            let strong = "The Harness stopped"
            return GitLine(text: join(strong, note.why.map { [$0] } ?? []), strong: strong, tone: .bad)
        case .working:
            return nil
        }
    }

    /// "You asked for changes 2 d ago": what you did on it, and when.
    private nonisolated static func reviewedLine(_ p: GitPull, _ facts: GitStoryFacts) -> GitLine {
        guard let review = p.pr.machine?.myReview else { return GitLine(text: "New commits since your review") }
        let did = switch review.verdict {
        case .changesRequested: "asked for changes"
        case .approved: "approved"
        case .commented: "commented"
        case .dismissed, .unknown: "reviewed"
        }
        let when = review.at.map { " \(GitInbox.age($0, now: facts.now)) ago" } ?? ""
        return GitLine(text: "You \(did)\(when)")
    }

    private nonisolated static func approvers(_ p: GitPull) -> [String] {
        p.pr.reviews.filter { $0.verdict == .approved }.map(\.author)
    }

    /// "1 of 2": the checks that passed, of all of them; nil with no checks.
    private nonisolated static func tally(_ c: GitChecks) -> String? {
        c.total > 0 ? "\(c.passed) of \(c.total)" : nil
    }

    private nonisolated static func pendingNames(_ c: GitChecks) -> String {
        c.all.filter { $0.verdict == .pending }.map(\.name).joined(separator: ", ")
    }

    private nonisolated static func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }

    private nonisolated static func blockerLine(_ p: GitPull, _ b: GitBlocker, _ facts: GitStoryFacts) -> GitLine? {
        let c = p.checks
        switch b.kind {
        case .reviewAsked:
            var rest: [String] = []
            let team = p.pr.requestedTeam.map { "@" + $0 }
            if team == nil, let at = p.pr.reviewRequestedAt { rest.append("asked \(GitInbox.age(at, now: facts.now)) ago") }
            let approved = approvers(p)
            if !approved.isEmpty { rest.append(approved.joined(separator: ", ") + " approved") }
            if c.state == .pending { rest.append(["checks running", tally(c)].compactMap { $0 }.joined(separator: ", ")) }
            if let team {
                return GitLine(text: "Asked of \(team)" + (rest.isEmpty ? "" : " · " + rest.joined(separator: " · ")), strong: team)
            }
            let strong = "Waiting on your review"
            return GitLine(text: join(strong, rest), strong: strong)
        case .checkFailed:
            let strong = b.reason.isEmpty ? "Checks failed" : b.reason
            var text = strong
            if !c.failed.isEmpty, c.total > 0 { text += " (\(c.failed.count) of \(c.total))" }
            if let job = p.pr.machine?.job, job.action == .fixCI, job.isWorking { text += " · the Harness is fixing it" }
            return GitLine(text: text, strong: strong, tone: .bad)
        case .changesRequested:
            let who = b.who.first ?? p.pr.reviews.first { $0.verdict == .changesRequested }?.author
            let strong = who.map { "\($0) asked for changes" } ?? "Changes requested"
            let n = p.pr.unresolvedThreads
            return GitLine(text: join(strong, n > 0 ? [plural(n, "open thread")] : []), strong: strong, tone: .warn)
        case .threadsOpen:
            let n = p.pr.unresolvedThreads
            return GitLine(text: n > 0 ? plural(n, "open thread") : "Open threads", tone: .warn)
        case .conflicts:
            return GitLine(text: "Has conflicts with \(p.pr.base.isEmpty ? "its base" : p.pr.base)", tone: .warn)
        case .behind:
            return GitLine(text: "Behind \(p.pr.base.isEmpty ? "its base" : p.pr.base)")
        case .checksRunning:
            let names = b.checks.isEmpty ? pendingNames(c) : b.checks.joined(separator: ", ")
            let head = ["Checks running", tally(c)].compactMap { $0 }.joined(separator: ", ")
            return GitLine(text: join(head, names.isEmpty ? [] : [names]))
        case .reviewMissing:
            let names = b.who.isEmpty ? p.pr.requested.map(\.name) : b.who
            return GitLine(text: join("Waiting on a review", names.isEmpty ? [] : ["asked of " + names.joined(separator: ", ")]))
        case .draft:
            return GitLine(text: "Draft")
        case .blocked:
            return GitLine(text: "Blocked · a rule of the repository still waits")
        case .unknown:
            return nil
        }
    }

    private nonisolated static func readyLine(_ p: GitPull) -> GitLine {
        let green = p.checks.total > 0 ? tally(p.checks).map { "\($0) green" } : nil
        let approved = approvers(p)
        if p.pr.review == .approved || !approved.isEmpty {
            let strong = approved.isEmpty ? "Approved" : "Approved by " + approved.joined(separator: ", ")
            let upToDate = p.pr.mergeState == .clean ? "up to date" : nil
            return GitLine(text: join(strong, [green, upToDate].compactMap { $0 }), strong: strong, tone: .good)
        }
        return GitLine(text: join("Mergeable", [green].compactMap { $0 }), tone: .good)
    }

    // MARK: Change

    /// The mark: where you last looked, else the last 24 hours.
    private nonisolated static func mark(_ facts: GitStoryFacts) -> Date {
        facts.seenAt ?? facts.now.addingTimeInterval(-86_400)
    }

    nonisolated static func isYours(_ login: String?, _ facts: GitStoryFacts) -> Bool {
        guard let login else { return false }
        return facts.logins.contains { $0.caseInsensitiveCompare(login) == .orderedSame }
    }

    /// The newest event of the pull request that is not yours. `onlyYours` with events that are all yours, so your own push is no change.
    private enum Latest { case event(GitEvent), onlyYours, noEvents }

    private nonisolated static func latest(_ p: GitPull, _ facts: GitStoryFacts) -> Latest {
        let events = facts.events.filter { $0.pullID == p.id }
        if events.isEmpty { return .noEvents }
        let theirs = events.filter { !$0.mine && !isYours($0.actor, facts) }
        guard let newest = theirs.max(by: { $0.at < $1.at }) else { return .onlyYours }
        return .event(newest)
    }

    /// The dot: something happened that is not yours, later than the mark.
    nonisolated static func changed(_ p: GitPull, _ facts: GitStoryFacts) -> Bool {
        switch latest(p, facts) {
        case .event(let e): e.at > mark(facts)
        case .onlyYours: false
        case .noEvents: p.pr.updatedAt > mark(facts)
        }
    }

    /// "2 new commits · 12 m", "new comment · 25 m", "failed 40 m ago", "approved · 2 m", "updated 12 m"; nil when nothing changed.
    nonisolated static func change(_ p: GitPull, _ facts: GitStoryFacts) -> String? {
        guard changed(p, facts) else { return nil }
        switch latest(p, facts) {
        case .event(let e):
            let age = GitInbox.age(e.at, now: facts.now)
            switch e.kind {
            case .pushed:
                guard let n = commitCount(e) else { return "new commits · \(age)" }
                return "\(n) new commit\(n == 1 ? "" : "s") · \(age)"
            case .commented: return "new comment · \(age)"
            case .checksFailed: return "failed \(age) ago"
            case .approved: return "approved · \(age)"
            default: return "updated \(age)"
            }
        case .onlyYours: return nil
        case .noEvents:
            if p.split == .updatedSinceReview { return "new commits since" }
            return "updated \(GitInbox.age(p.pr.updatedAt, now: facts.now))"
        }
    }

    /// The count in "mkato pushed 2 commits": the machine sends no number apart from its words.
    private nonisolated static func commitCount(_ e: GitEvent) -> Int? {
        let words = e.short.split(separator: " ")
        guard let i = words.firstIndex(where: { $0.hasPrefix("commit") }), i > 0 else { return nil }
        return Int(words[i - 1])
    }

    // MARK: Tag

    /// The Harness's task, Watching, Cloning, No checkout; nil when checked out.
    nonisolated static func tag(_ p: GitPull) -> GitRowTag? {
        if let job = p.pr.machine?.job {
            if job.isWatching { return .watching }
            let words = job.waits ? (job.action == .review && job.state == "awaiting_ship" ? "Review ready" : "Waits for you") : job.action.working
            return .harness(words, waits: job.waits)
        }
        if p.pr.machine?.cloning == true { return .cloning }
        return p.checkout == nil ? .noCheckout : nil
    }

    // MARK: Button

    /// A primary or warn button shows always; a tinted one on hover or when picked.
    nonisolated static func button(_ p: GitPull, _ facts: GitStoryFacts) -> (button: GitRowButton, style: GitButtonStyle)? {
        if facts.harness[p.id]?.stage == .reviewReady { return (.readReview, .warn) }
        if p.reviewRequested, !p.mine {
            return (.review, p.checks.state == .success || p.checks.state == .none ? .primary : .tinted)
        }
        if p.split == .updatedSinceReview { return (.reviewAgain, .tinted) }
        if p.mine, p.pr.review == .changesRequested || p.pr.threadsMayBeOpen,
           GitInbox.blocker(p, .answerThreads, directBuild: true) == nil {
            return (.answerThreads, .tinted)
        }
        if p.split == .readyToMerge, GitInbox.blocker(p, .merge) == nil { return (.merge, .primary) }
        return nil
    }

    /// The one wording for the sidebar and the row.
    nonisolated static func noCheckout(_ repository: String) -> String {
        "No checkout on the Harness: it clones \(repository) first"
    }
}
