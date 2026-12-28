import CryptoKit
import Foundation

/// The Harness's own MCP server (`POST /agent/mcp`, RFC 0018) as one session reaches it: its address and that
/// session's limited token, which opens nothing else there. Its tools read, and propose sets of changes; what a set
/// would do waits for the user's click (`ChangeDesk`). Nothing that prints it prints the token.
struct HarnessTools: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// Its name in a run's MCP config: one no server of the user's has. Codex merges two of one name key by key, so with
    /// a stdio server of the user's called the same no thread starts at all (verified on 0.180.0).
    nonisolated static let server = "luna_harness"
    /// The one that Settings → Harness has a person add for their terminals (`TerminalSteps`): the same tools, on a terminal's token.
    nonisolated static let terminalServer = "luna-terminal"
    nonisolated static let propose = "changes_propose"
    /// Every tool it serves, as this build knows them: these pass without a permission card, no other does.
    nonisolated static let names: Set<String> = [
        "luna_search", "ticket_list", "ticket_read", "work_status", "pr_list", "pr_read", "jira_search", "jira_read", "jira_options",
        "backlog_list", propose, "changes_status",
    ]
    /// As Claude Code names them.
    nonisolated static let claudeNames = Set(names.map { "mcp__\(server)__\($0)" })

    let url: String
    let token: String

    /// The servers a run goes without: those you switched off, and the terminals' while it has its own, or what it
    /// proposes would be a terminal's.
    nonisolated static func off(_ yours: Set<String>, with harness: HarnessTools?) -> Set<String> {
        harness == nil ? yours : yours.union([terminalServer])
    }

    /// Which server and which token, without the token: what a warm spare is matched on.
    var fingerprint: String { SHA256.hash(data: Data("\(url)\n\(token)".utf8)).prefix(8).map { String(format: "%02x", $0) }.joined() }

    var description: String { "the Harness's tools at \(url)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(reflecting: description) }
}

extension ToolRecord {
    /// A call of `changes_propose` in the thread: how the desk finds the one that waits for the user.
    nonisolated static func changesProposal(id: String, title: String) -> ToolRecord {
        ToolRecord(id: id, kind: .other, label: proposalLabel + title.prefix(60), detail: title)
    }
    nonisolated var isChangesProposal: Bool { label.hasPrefix(Self.proposalLabel) }
    private nonisolated static let proposalLabel = "Proposal · "
}
