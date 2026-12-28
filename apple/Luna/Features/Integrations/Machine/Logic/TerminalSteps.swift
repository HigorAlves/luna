import Foundation
import LunaMachine

/// What a person runs to give the agents in their terminals the Harness's tools, pure (Settings → Harness → Terminals).
/// Luna runs none of it and writes no config of theirs. The token is a variable's value: neither CLI's config, nor an
/// agent's command line, holds it (verified on Claude Code 2.1.352 and Codex 0.180.0).
enum TerminalSteps {
    nonisolated static let variable = "LUNA_HARNESS_TOKEN"

    struct Step: Identifiable, Equatable, Sendable {
        let id: String
        let title: String
        let hint: String
        /// The command as it is drawn: of a token, its last four.
        let shown: String
        let copied: String
    }

    nonisolated static func steps(url: String, token: String) -> [Step] {
        func step(_ id: String, _ title: String, _ hint: String, _ command: String, shown: String? = nil) -> Step {
            Step(id: id, title: title, hint: hint, shown: shown ?? command, copied: command)
        }
        return [
            step("token", "The token", "In your shell's profile", "export \(variable)=\(token)", shown: "export \(variable)=••••\(token.suffix(4))"),
            step("claude", "Claude Code", "Once", MCPServers.shown(["mcp", "add", "--scope", "user", "--transport", "http", HarnessTools.terminalServer, url,
                                                                    "--header", "Authorization: Bearer ${\(variable)}"], tool: "claude")),
            step("codex", "Codex", "Once", MCPServers.shown(["mcp", "add", HarnessTools.terminalServer, "--url", url, "--bearer-token-env-var", variable], tool: "codex")),
            // A proposal's call waits four minutes for the user; Codex ends one after 60 seconds.
            step("wait", "Codex's wait", "In its config.toml, under [mcp_servers.\(HarnessTools.terminalServer)]", "tool_timeout_sec = 300"),
        ]
    }

    /// "Used 3h ago · ends 26 Mar 2027". A token that opens the setup tools alone (the `luna` plugin's) says so first.
    nonisolated static func line(_ entry: AgentTokenEntry, now: Date, timeZone: TimeZone = .current) -> String {
        let last = entry.lastUsedAt.flatMap(MachineDate.read).map { SessionMentions.ago($0, now: now) }.map { $0 == "now" ? "Used now" : "Used \($0) ago" } ?? "Not used yet"
        let used = entry.scope == .setup ? "Setup tools only · " + last : last
        guard let ends = MachineDate.read(entry.expiresAt) else { return used }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = timeZone
        day.dateFormat = "d MMM yyyy"
        return used + " · ends " + day.string(from: ends)
    }
}
