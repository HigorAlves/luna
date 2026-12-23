import Foundation

// MARK: - GitBox
// The side panel's box: what stands in the way of a merge, in four lines, and the words
// around it (the Merge button, the Harness's chips, More, the foot). Pure: the pull
// request and what was read of it go in, words come out.

/// A line of the box that says what stands in the way.
struct GitBoxLine: Identifiable, Equatable, Sendable {
    enum Part: String, Sendable { case checks, review, threads, branch }
    enum State: Sendable { case ok, bad, running, warn }

    let part: Part
    let state: State
    let text: String
    /// A part of `text` in bold.
    let strong: String?
    let step: GitBoxStep?

    var id: Part { part }

    /// "Checks", "Review", "Threads", "Branch".
    var label: String {
        switch part {
        case .checks: "Checks"
        case .review: "Review"
        case .threads: "Threads"
        case .branch: "Branch"
        }
    }
}

/// What a line offers to do about itself.
enum GitBoxStep: Equatable, Hashable, Sendable {
    case runAgain, startReview, openThreads, answerThreads, updateBranch

    /// "Run failed again…", "Start review", "Open", "Answer threads", "Update branch".
    var title: String {
        switch self {
        case .runAgain: "Run failed again…"
        case .startReview: "Start review"
        case .openThreads: "Open"
        case .answerThreads: "Answer threads"
        case .updateBranch: "Update branch"
        }
    }
}

struct GitBoxStory: Equatable, Sendable {
    enum Tone: Sendable { case good, warn, bad }

    let tone: Tone
    let symbol: String
    /// "Ready to merge", "Blocked: lint failed".
    let title: String
    /// "GitHub says" at the right, when GitHub gave its merge state.
    let githubSays: Bool
    let lines: [GitBoxLine]
}

/// The side panel's More: what is not a Harness's task.
enum GitMoreItem: String, CaseIterable, Sendable {
    case close, ready, updateBranch, copyBranch, clone

    /// "Close…", "Ready for review", "Update branch", "Copy the branch", "Clone…".
    var title: String {
        switch self {
        case .close: "Close…"
        case .ready: "Ready for review"
        case .updateBranch: "Update branch"
        case .copyBranch: "Copy the branch"
        case .clone: "Clone…"
        }
    }
}

/// The side panel's pinned foot.
enum GitFootAction: Equatable, Sendable { case merge, startReview, readReview, reviewOnGitHub, more }

enum GitBox {
    // MARK: The box

    nonisolated static func box(_ p: GitPull, threads: [GitThread]?, checks: GitChecksRead?, now: Date) -> GitBoxStory {
        let lines = [checksLine(p, checks), reviewLine(p, now: now), threadsLine(p, threads), branchLine(p)]
        let top = head(p, lines)
        return GitBoxStory(tone: top.tone, symbol: top.symbol, title: top.title, githubSays: p.pr.mergeState != .unknown, lines: lines)
    }

    private typealias Head = (tone: GitBoxStory.Tone, symbol: String, title: String)

    private nonisolated static func h(_ tone: GitBoxStory.Tone, _ symbol: String, _ title: String) -> Head {
        (tone: tone, symbol: symbol, title: title)
    }

    private nonisolated static func base(_ p: GitPull) -> String { p.pr.base.isEmpty ? "its base" : p.pr.base }

    // MARK: Head

    private nonisolated static func head(_ p: GitPull, _ lines: [GitBoxLine]) -> Head {
        if let blocker = p.pr.machine?.blocker, let named = head(p, blocker) { return named }
        if GitInbox.readyToMerge(p) { return h(.good, "arrow.triangle.pull", "Ready to merge") }
        if let line = lines.first(where: { $0.state != .ok }) { return head(p, line) }
        return h(.warn, "exclamationmark.triangle", "Blocked: a rule of the repository still waits")
    }

    /// The machine's word decides; `unknown` leaves it to the lines.
    private nonisolated static func head(_ p: GitPull, _ b: GitBlocker) -> Head? {
        switch b.kind {
        case .draft: h(.warn, "exclamationmark.triangle", "Blocked: still a draft")
        case .checkFailed: h(.bad, "xmark.circle", "Blocked: " + (b.reason.isEmpty ? "checks failed" : b.reason))
        case .changesRequested: h(.warn, "text.bubble", "Blocked: changes requested")
        case .threadsOpen: h(.warn, "text.bubble", "Blocked: open threads")
        case .conflicts: h(.bad, "exclamationmark.triangle", "Blocked: conflicts with \(base(p))")
        case .behind: h(.warn, "exclamationmark.triangle", "Blocked: behind \(base(p))")
        case .checksRunning: h(.warn, "circle.dashed", "Blocked: checks running")
        case .reviewAsked: h(.warn, "eye", "Blocked: " + (asksYou(p) ? "waiting on your review" : "waiting on a review"))
        case .reviewMissing: h(.warn, "eye", "Blocked: waiting on a review")
        case .blocked: h(.warn, "exclamationmark.triangle", "Blocked: a rule of the repository still waits")
        case .unknown: nil
        }
    }

    /// Without the machine's word, the first line that is not ok names it.
    private nonisolated static func head(_ p: GitPull, _ line: GitBoxLine) -> Head {
        switch line.part {
        case .checks:
            return line.state == .bad ? h(.bad, "xmark.circle", "Blocked: " + failedWords(p.checks)) : h(.warn, "circle.dashed", "Blocked: checks running")
        case .review:
            switch reviewKind(p) {
            case .asked: return h(.warn, "eye", "Blocked: waiting on your review")
            case .changes: return h(.warn, "text.bubble", "Blocked: changes requested")
            default: return h(.warn, "eye", "Blocked: waiting on a review")
            }
        case .threads:
            return h(.warn, "text.bubble", "Blocked: open threads")
        case .branch:
            switch branchKind(p) {
            case .draft: return h(.warn, "exclamationmark.triangle", "Blocked: still a draft")
            case .conflicts: return h(.bad, "exclamationmark.triangle", "Blocked: conflicts with \(base(p))")
            case .behind: return h(.warn, "exclamationmark.triangle", "Blocked: behind \(base(p))")
            case .unsaid, .current: return h(.warn, "exclamationmark.triangle", "Not ready: GitHub hasn't said yet")
            }
        }
    }

    // MARK: Checks

    private nonisolated static func failedWords(_ c: GitChecks) -> String {
        switch c.failed.count {
        case 0: "checks failed"
        case 1: "\(c.failed[0].name) failed"
        default: "\(c.failed.count) checks failed"
        }
    }

    /// The first line of the gist of the check that failed first, cut at 60 characters.
    private nonisolated static func gist(_ c: GitChecks, _ read: GitChecksRead?) -> String? {
        guard let failures = read?.failures else { return nil }
        let name = c.failed.first?.name
        let failure = failures.first { name != nil && $0.checks.contains(name!) } ?? failures.first
        guard let first = failure?.gist.split(whereSeparator: \.isNewline).first else { return nil }
        let line = first.trimmingCharacters(in: .whitespaces)
        if line.isEmpty { return nil }
        return line.count > 60 ? String(line.prefix(59)) + "…" : line
    }

    private nonisolated static func checksLine(_ p: GitPull, _ read: GitChecksRead?) -> GitBoxLine {
        let c = p.checks
        func line(_ state: GitBoxLine.State, _ text: String, strong: String? = nil, step: GitBoxStep? = nil) -> GitBoxLine {
            GitBoxLine(part: .checks, state: state, text: text, strong: strong, step: step)
        }
        switch c.state {
        case .none:
            return line(.ok, "no checks")
        case .success:
            return line(.ok, c.total > 0 ? "\(c.passed) of \(c.total) passed" : "checks passed")
        case .pending:
            let running = c.all.filter { $0.verdict == .pending }.count
            return line(.running, running > 0 && c.total > 0 ? "\(running) of \(c.total) running" : "checks running")
        case .failure:
            let strong = failedWords(c)
            let tally = c.total > 0 ? " · \(c.passed) of \(c.total) passed" : ""
            let why = gist(c, read).map { ": " + $0 } ?? ""
            return line(.bad, strong + why + tally, strong: strong, step: .runAgain)
        }
    }

    // MARK: Review

    private enum ReviewKind { case asked, changes, missing, approved, none }

    /// Your review is asked, on a pull request that is not yours.
    private nonisolated static func asksYou(_ p: GitPull) -> Bool { p.reviewRequested && !p.mine }

    private nonisolated static func approvals(_ p: GitPull) -> [GitLatestReview] {
        p.pr.reviews.filter { $0.verdict == .approved }
    }

    private nonisolated static func reviewKind(_ p: GitPull) -> ReviewKind {
        if asksYou(p) { return .asked }
        if p.pr.review == .changesRequested { return .changes }
        if p.pr.review == .required || p.pr.machine?.blocker?.kind == .reviewMissing { return .missing }
        if !approvals(p).isEmpty || p.pr.review == .approved { return .approved }
        return .none
    }

    private nonisolated static func reviewLine(_ p: GitPull, now: Date) -> GitBoxLine {
        let approved = approvals(p)
        let names = approved.map(\.author).joined(separator: ", ")
        func line(_ state: GitBoxLine.State, _ text: String, step: GitBoxStep? = nil) -> GitBoxLine {
            GitBoxLine(part: .review, state: state, text: text, strong: nil, step: step)
        }
        switch reviewKind(p) {
        case .asked:
            var parts = ["yours is asked"]
            if let at = p.pr.reviewRequestedAt { parts.append("\(GitInbox.age(at, now: now)) ago") }
            if !approved.isEmpty { parts.append(names + " approved") }
            return line(.warn, parts.joined(separator: " · "), step: .startReview)
        case .changes:
            let who = p.pr.machine?.blocker?.who.first ?? p.pr.reviews.first { $0.verdict == .changesRequested }?.author
            // Only your own pull request can be answered, and only where the machine lets an agent.
            let canAnswer = p.mine && GitInbox.blocker(p, .answerThreads, directBuild: true) == nil
            return line(.warn, who.map { "\($0) asked for changes" } ?? "changes were asked", step: canAnswer ? .answerThreads : nil)
        case .missing:
            let named = p.pr.machine?.blocker?.who ?? []
            let asked = named.isEmpty ? p.pr.requested.map(\.name) : named
            return line(.warn, "a review is still missing" + (asked.isEmpty ? "" : " · asked of " + asked.joined(separator: ", ")))
        case .approved:
            guard !approved.isEmpty else { return line(.ok, "approved") }
            let newest = approved.compactMap(\.at).max()
            return line(.ok, names + " approved" + (newest.map { " · " + GitInbox.age($0, now: now) } ?? ""))
        case .none:
            return line(.ok, "no review needed")
        }
    }

    // MARK: Threads

    private nonisolated static func threadsLine(_ p: GitPull, _ read: [GitThread]?) -> GitBoxLine {
        func line(_ state: GitBoxLine.State, _ text: String, step: GitBoxStep? = nil) -> GitBoxLine {
            GitBoxLine(part: .threads, state: state, text: text, strong: nil, step: step)
        }
        if let read {
            let open = read.filter { !$0.resolved }
            if open.isEmpty { return line(.ok, "none open") }
            var authors: [String] = []
            for thread in open where !authors.contains(thread.author) { authors.append(thread.author) }
            return line(.warn, "\(open.count) open from " + authors.joined(separator: ", "), step: .openThreads)
        }
        let n = p.pr.unresolvedThreads
        if n == 0 { return p.pr.threadsComplete ? line(.ok, "none open") : line(.warn, "not all read yet", step: .openThreads) }
        return line(.warn, "\(n)\(p.pr.threadsComplete ? "" : "+") open", step: .openThreads)
    }

    // MARK: Branch

    private enum BranchKind { case draft, conflicts, behind, unsaid, current }

    private nonisolated static func branchKind(_ p: GitPull) -> BranchKind {
        let pr = p.pr
        if pr.isDraft || pr.mergeState == .draft { return .draft }
        if pr.mergeState == .dirty || pr.hasConflicts || pr.mergeable == .conflicting { return .conflicts }
        if pr.mergeState == .behind { return .behind }
        if pr.mergeState == .unknown { return .unsaid }
        return .current
    }

    private nonisolated static func branchLine(_ p: GitPull) -> GitBoxLine {
        func line(_ state: GitBoxLine.State, _ text: String, step: GitBoxStep? = nil) -> GitBoxLine {
            GitBoxLine(part: .branch, state: state, text: text, strong: nil, step: step)
        }
        switch branchKind(p) {
        case .draft: return line(.warn, "still a draft")
        case .conflicts: return line(.bad, "conflicts with \(base(p))")
        // Nothing here can push to a fork's head.
        case .behind: return line(.warn, "behind \(base(p))", step: p.pr.fromFork ? nil : .updateBranch)
        case .unsaid: return line(.warn, "GitHub hasn't said yet")
        case .current: return line(.ok, "up to date with \(base(p))")
        }
    }

    // MARK: Merge, chips, More, foot

    /// "Merge…", "Merge · lint failed" (the blocker's reason, else the machine's).
    nonisolated static func mergeButton(_ p: GitPull) -> String {
        guard let off = GitInbox.blocker(p, .merge) else { return "Merge…" }
        let reason = p.pr.machine?.blocker?.reason ?? ""
        return "Merge · " + (reason.isEmpty ? off : reason)
    }

    /// The Harness's actions that can run now (or need only a clone), in the menu's order.
    nonisolated static func chips(_ p: GitPull, directBuild: Bool) -> [GitAction] {
        GitAction.menu.filter { $0.isAgent && GitInbox.blocker(p, $0, directBuild: directBuild) == nil }
    }

    /// The rest, each with why (More says it).
    nonisolated static func hidden(_ p: GitPull, directBuild: Bool) -> [(action: GitAction, why: String)] {
        GitAction.menu.filter(\.isAgent).compactMap { action in
            GitInbox.blocker(p, action, directBuild: directBuild).map { (action: action, why: $0) }
        }
    }

    /// More's items for this pull request, each with why it is off. close: yours; ready: your draft; updateBranch: BEHIND and not a fork;
    /// copyBranch: always; clone: no checkout and not cloning.
    nonisolated static func more(_ p: GitPull, cloneOff: String?, offline: String?) -> [(item: GitMoreItem, off: String?)] {
        func entry(_ item: GitMoreItem, _ off: String?) -> (item: GitMoreItem, off: String?) { (item: item, off: off) }
        return GitMoreItem.allCases.compactMap { item -> (item: GitMoreItem, off: String?)? in
            switch item {
            case .close:
                return p.mine ? entry(item, offline ?? GitInbox.blocker(p, .close)) : nil
            case .ready:
                return p.mine && branchKind(p) == .draft ? entry(item, offline) : nil
            case .updateBranch:
                return p.pr.mergeState == .behind && !p.pr.fromFork ? entry(item, offline) : nil
            case .copyBranch:
                return entry(item, nil)
            case .clone:
                return GitInbox.checkout(p, harnessOnThisMac: false) == .none ? entry(item, cloneOff ?? offline) : nil
            }
        }
    }

    /// reviewReady: readReview + reviewOnGitHub; your review asked: startReview + reviewOnGitHub; else merge + more.
    nonisolated static func foot(_ p: GitPull, harness: GitHarnessNote?) -> (primary: GitFootAction, secondary: GitFootAction) {
        if harness?.stage == .reviewReady { return (.readReview, .reviewOnGitHub) }
        if asksYou(p) { return (.startReview, .reviewOnGitHub) }
        return (.merge, .more)
    }
}
