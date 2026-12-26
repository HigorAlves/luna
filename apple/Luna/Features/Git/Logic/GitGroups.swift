import Foundation

// MARK: - GitGroups
// One order for the list and the sidebar: the Harness's group first, then
// the GitHub groups. Pure: the pull requests, the view, the search and the
// Filter go in; the groups, their counts and the keys' views come out.

/// A group of the list and the sidebar, in the study's order.
enum GitGroupKind: String, CaseIterable, Hashable, Sendable {
    case harness, reviewRequested, updatedSinceReview, ciFailed, changesRequested, readyToMerge, ciRunning, mine

    init(_ split: GitSplit) {
        switch split {
        case .reviewRequested: self = .reviewRequested
        case .updatedSinceReview: self = .updatedSinceReview
        case .ciFailed: self = .ciFailed
        case .changesRequested: self = .changesRequested
        case .readyToMerge: self = .readyToMerge
        case .ciRunning: self = .ciRunning
        case .mine: self = .mine
        }
    }

    /// nil for the Harness's group: it is no GitHub group.
    var split: GitSplit? {
        switch self {
        case .harness: nil
        case .reviewRequested: .reviewRequested
        case .updatedSinceReview: .updatedSinceReview
        case .ciFailed: .ciFailed
        case .changesRequested: .changesRequested
        case .readyToMerge: .readyToMerge
        case .ciRunning: .ciRunning
        case .mine: .mine
        }
    }

    var label: String { split?.label ?? "The Harness needs you" }
    var sidebarLabel: String { split?.sidebarLabel ?? label }
    var sectionLabel: String { split?.sectionLabel ?? label }
    var symbol: String { split?.symbol ?? "server.rack" }
    var needsMe: Bool { split?.needsMe ?? true }

    /// After the count, faint.
    var why: String? { self == .harness ? "its reviews and tasks that wait for you" : nil }

    /// The view that shows this group alone.
    var view: GitView { split.map(GitView.split) ?? .harness }
}

enum GitSort: String, CaseIterable, Sendable {
    case waiting, updated

    var label: String { self == .waiting ? "Waiting longest" : "Updated" }
    var short: String { self == .waiting ? "Waiting" : "Updated" }
}

struct GitGroup: Identifiable, Equatable, Sendable {
    let kind: GitGroupKind
    let pulls: [GitPull]
    /// Not waiting on you: folded at the bottom of Needs you.
    let folded: Bool
    var id: GitGroupKind { kind }
}

enum GitGroups {
    /// A task that waits for you takes the pull request out of its GitHub group. A task that only watches does not.
    nonisolated static func kind(of p: GitPull) -> GitGroupKind {
        if let job = p.pr.machine?.job, job.waits, !job.isWatching { return .harness }
        return GitGroupKind(p.split)
    }

    /// Empty groups are left out. Needs you: all eight, the two that do not need you folded.
    /// What changed has no groups: the feed shows it.
    nonisolated static func groups(_ pulls: [GitPull], in view: GitView, query: String = "", repository: String? = nil,
                                   sort: GitSort = .waiting) -> [GitGroup] {
        let kept = pulls.filter { p in
            GitInbox.matches(p, query: query)
                && (repository.map { p.pr.repository.caseInsensitiveCompare($0) == .orderedSame } ?? true)
        }
        let shown: [GitPull]
        switch view {
        case .changed: return []
        case .harness, .split: shown = kept
        case .needsYou, .allRepos, .repository, .account: shown = GitInbox.pulls(kept, in: view)
        }
        let kinds: [GitGroupKind]
        switch view {
        case .harness: kinds = [.harness]
        case .split(let s): kinds = [GitGroupKind(s)]
        default: kinds = GitGroupKind.allCases
        }
        return kinds.compactMap { kind in
            let rows = shown.filter { self.kind(of: $0) == kind }
            guard !rows.isEmpty else { return nil }
            // All repos is for browsing what just opened, so it ignores the sort.
            let ordered = view == .allRepos || sort == .updated ? GitInbox.newestFirst(rows) : GitInbox.oldestFirst(rows)
            return GitGroup(kind: kind, pulls: ordered, folded: view == .needsYou && !kind.needsMe)
        }
    }

    nonisolated static func isOpen(_ g: GitGroup, toggled: Set<GitGroupKind>) -> Bool {
        g.folded ? toggled.contains(g.kind) : !toggled.contains(g.kind)
    }

    /// The rows the arrows walk: every open group's, top to bottom.
    nonisolated static func order(_ groups: [GitGroup], toggled: Set<GitGroupKind>) -> [String] {
        groups.filter { isOpen($0, toggled: toggled) }.flatMap { $0.pulls.map(\.id) }
    }

    nonisolated static func counts(_ pulls: [GitPull]) -> [GitGroupKind: Int] {
        var out = Dictionary(uniqueKeysWithValues: GitGroupKind.allCases.map { ($0, 0) })
        for p in pulls { out[kind(of: p), default: 0] += 1 }
        return out
    }

    /// The switch's badge and the sidebar's Needs you.
    nonisolated static func needsYou(_ pulls: [GitPull]) -> Int {
        pulls.filter { kind(of: $0).needsMe }.count
    }

    /// 1 to 9: Needs you, then the eight groups.
    nonisolated static let digits: [GitView] = [.needsYou] + GitGroupKind.allCases.map(\.view)

    /// h and l: Needs you, What changed, the eight groups, All repos when the machine listed every repository.
    nonisolated static func cycle(hasAll: Bool) -> [GitView] {
        [.needsYou, .changed] + GitGroupKind.allCases.map(\.view) + (hasAll ? [.allRepos] : [])
    }
}
