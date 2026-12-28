import Foundation
import LunaMachine

/// One thing Luna knows that a terminal session may want with its next prompt (docs/notch/MODS.md §5.4). A statement
/// of what is so, never an instruction: the mod adds it as context, and the agent decides what it means.
struct ModFact: Codable, Equatable, Sendable {
    /// The mod switches each on or off by this id.
    enum ID: String, Codable, Sendable, CaseIterable {
        case prChecks = "pr_checks", otherSession = "other_session", focus
    }

    var id: ID
    var text: String
}

/// A session's facts from what Luna holds already, pure: state in, facts out, and their words.
enum ModFacts {
    /// A session as the facts see it.
    struct Session: Equatable, Sendable {
        /// The agent's own session id.
        var id: String
        /// "Claude Code", "Codex".
        var agent: String
        /// `owner/name`, as git's remote says; nil when git was not asked or has none.
        var repository: String? = nil
        var folder: String? = nil
        var branch: String? = nil
    }

    /// The pull request of a session's branch, as far as its checks.
    struct Pull: Equatable, Sendable {
        var number: Int
        var checks: GitHubPullRequest.Checks
        /// The checks that failed, by name, in GitHub's order.
        var failing: [String] = []

        init(number: Int, checks: GitHubPullRequest.Checks, failing: [String] = []) {
            (self.number, self.checks, self.failing) = (number, checks, failing)
        }

        init(_ pull: GitHubPullRequest) {
            self.init(number: pull.number, checks: pull.checks, failing: pull.checkList.filter { $0.verdict == .failed }.map(\.name))
        }
    }

    /// How many checks or sessions a sentence names before it counts the rest.
    static let namedAtMost = 3
    /// A name from outside (a check, a branch) is cut to this.
    static let nameAtMost = 60

    /// The session's whole set, in the ids' order. A fact that has nothing to say is left out.
    static func facts(for session: Session, pull: Pull?, sessions: [Session], focusing: Bool) -> [ModFact] {
        var out: [ModFact] = []
        if let text = pull.flatMap(checks) { out.append(ModFact(id: .prChecks, text: text)) }
        if let text = others(session, among: sessions) { out.append(ModFact(id: .otherSession, text: text)) }
        if focusing { out.append(ModFact(id: .focus, text: focus)) }
        return out
    }

    static let focus = "A focus session runs in Luna."

    /// "The pull request #12 of this branch has 2 failing checks: lint, unit."
    static func checks(_ pull: Pull) -> String? {
        let named = "The pull request #\(pull.number) of this branch"
        switch pull.checks {
        case .none: return nil
        case .passing: return "The checks of the pull request #\(pull.number) of this branch pass."
        case .running: return "The checks of the pull request #\(pull.number) of this branch still run."
        case .failing:
            let names = pull.failing.map(name).filter { !$0.isEmpty }
            guard !names.isEmpty else { return "\(named) has failing checks." }
            return "\(named) has \(names.count) failing check\(names.count == 1 ? "" : "s"): \(listed(names))."
        }
    }

    /// "Another session is open in this repository: Codex on the branch fix/y."
    static func others(_ session: Session, among sessions: [Session]) -> String? {
        // In a fixed order: the list's own order moves as sessions work and wait, and the fact must not.
        let others = sessions.filter { $0.id != session.id && sameRepository($0, session) }
            .sorted { ($0.agent, $0.branch ?? "", $0.id) < ($1.agent, $1.branch ?? "", $1.id) }
        guard !others.isEmpty else { return nil }
        let words = others.map { other -> String in
            guard let branch = other.branch.map(name), !branch.isEmpty else { return other.agent }
            return branch == session.branch.map(name) ? "\(other.agent) on this same branch" : "\(other.agent) on the branch \(branch)"
        }
        let head = others.count == 1 ? "Another session is open in this repository" : "\(others.count) other sessions are open in this repository"
        return "\(head): \(listed(words))."
    }

    /// The same remote; with no remote read on a side, the same folder.
    static func sameRepository(_ a: Session, _ b: Session) -> Bool {
        if let one = a.repository, let two = b.repository { return one.caseInsensitiveCompare(two) == .orderedSame }
        guard let one = a.folder, let two = b.folder, !one.isEmpty, !two.isEmpty else { return false }
        return URL(fileURLWithPath: one).standardizedFileURL.path == URL(fileURLWithPath: two).standardizedFileURL.path
    }

    /// "a, b, c, and 2 more".
    private static func listed(_ names: [String]) -> String {
        let shown = names.prefix(namedAtMost), rest = names.count - shown.count
        return shown.joined(separator: ", ") + (rest > 0 ? ", and \(rest) more" : "")
    }

    /// On one line and short: it came from a repository, and it goes to a model.
    private static func name(_ text: String) -> String { OpsText.line(text, max: nameAtMost) }
}
