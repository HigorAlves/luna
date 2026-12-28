import CryptoKit
import Foundation

/// The Harness's own MCP server (`POST /agent/mcp`, RFC 0018) as one session reaches it: its address and that
/// session's limited token, which opens nothing else there. Its tools read, and propose sets of changes; what a set
/// would do waits for the user's click (`ChangeDesk`). A machine that says so has the tools for the ticket that the session
/// holds there too. Nothing that prints it prints the token.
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
        "backlog_list", propose, "changes_status", "task_read", "task_comment", "task_status", "task_check", "task_update",
        // The setup tools (RFC 0019): they read, and a proof runs in the Harness's sandbox. Every token lists them.
        "repo_health", "config_check", "config_prove",
    ]
    /// As Claude Code names them.
    nonisolated static let claudeNames = Set(names.map { "mcp__\(server)__\($0)" })

    let url: String
    let token: String
    /// It has the tools for the session's own ticket, its hand-off and what it writes on GitHub (`MachineCapabilities.Area`).
    var ownTicket = false

    /// What leaves Luna's own list in a run that has this server.
    var serves: Set<String> { ownTicket ? SessionToolList.moved.union(SessionToolList.movedOwn) : SessionToolList.moved }

    /// The servers a run goes without: those you switched off, and the terminals' while it has its own, or what it
    /// proposes would be a terminal's.
    nonisolated static func off(_ yours: Set<String>, with harness: HarnessTools?) -> Set<String> {
        harness == nil ? yours : yours.union([terminalServer])
    }

    /// Which server, which token and which tools, without the token: what a warm spare is matched on.
    var fingerprint: String { SHA256.hash(data: Data("\(url)\n\(token)\n\(ownTicket)".utf8)).prefix(8).map { String(format: "%02x", $0) }.joined() }

    var description: String { "the Harness's tools at \(url)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(reflecting: description) }
}

/// What a session said of its own ticket on the Harness's server. The ticket has it already; the run on this Mac follows it.
enum TicketSaid: Equatable, Sendable {
    case comment
    case status(RunState, reason: String?, phase: String?)

    /// Nil for a call that says nothing of the kind, or that this build can't read.
    nonisolated init?(_ tool: String, _ text: (String) -> String?) {
        switch tool {
        case "task_comment": self = .comment
        case "task_status":
            guard let state = text("state").flatMap(RunState.init(rawValue:)) else { return nil }
            self = .status(state, reason: text("reason"), phase: text("phase"))
        default: return nil
        }
    }

    /// The same, of a tool as Claude Code names it.
    nonisolated init?(claude tool: String, _ text: (String) -> String?) {
        let its = "mcp__\(HarnessTools.server)__"
        guard tool.hasPrefix(its) else { return nil }
        self.init(String(tool.dropFirst(its.count)), text)
    }
}

extension ToolRecord {
    /// A call of `changes_propose` in the thread: how the desk finds the one that waits for the user.
    nonisolated static func changesProposal(id: String, title: String) -> ToolRecord {
        ToolRecord(id: id, kind: .other, label: proposalLabel + title.prefix(60), detail: title)
    }
    nonisolated var isChangesProposal: Bool { label.hasPrefix(Self.proposalLabel) }
    private nonisolated static let proposalLabel = "Proposal · "
}
