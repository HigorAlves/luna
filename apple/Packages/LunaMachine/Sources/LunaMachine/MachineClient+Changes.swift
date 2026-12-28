import Foundation

// The change sets and the agents' tokens (RFC 0018). A set is proposed through the machine's own MCP server, by an
// agent; what is here is a person's: to read one, apply it, put it away.

extension MachineClient {
    public enum ChangePaths {
        public static let all = MachinePath("changes")
        public static func one(_ id: String) -> MachinePath { MachinePath("changes", id) }
        public static func apply(_ id: String) -> MachinePath { MachinePath("changes", id, "apply") }
        public static func dismiss(_ id: String) -> MachinePath { MachinePath("changes", id, "dismiss") }
        public static let tokens = MachinePath("agent", "tokens")
        public static func token(_ id: String) -> MachinePath { MachinePath("agent", "tokens", id) }
    }

    /// The sets that wait for a person, the newest first.
    public func changes() async throws -> ChangeSets { try await send("GET", ChangePaths.all) }

    public func change(_ id: String) async throws -> ChangeSet { try await send("GET", ChangePaths.one(id)) }

    /// The person's click: the ticked rows of the card whose `hash` was shown. 409 `changes_moved` and
    /// `changes_stale` sent nothing and carry the set as it is now.
    public func applyChanges(_ id: String, hash: String, rows: [String]) async throws -> ChangeSet {
        struct Body: Encodable { let hash: String, rows: [String] }
        return try await send("POST", ChangePaths.apply(id), body: Body(hash: hash, rows: rows), wait: Self.writeTimeout)
    }

    /// Puts it away; what it did already stays done.
    public func dismissChanges(_ id: String) async throws -> ChangeSet {
        try await send("POST", ChangePaths.dismiss(id), body: [String: String](), wait: Self.writeTimeout)
    }

    /// Where an agent that holds a limited token reaches the machine's MCP server.
    public var agentMcpURL: URL? { (try? endpoint.get())?.url.appending(path: "agent/mcp") }

    /// A token for one session. The answer is the one time it is shown.
    public func makeAgentToken(label: String, session: String, hours: Int) async throws -> AgentToken {
        struct Body: Encodable { let label, session: String, hours: Int }
        return try await send("POST", ChangePaths.tokens, body: Body(label: label, session: session, hours: hours), accept: [201])
    }

    /// A token for a terminal: no session holds it, and the machine says how long it lives.
    public func makeAgentToken(label: String) async throws -> AgentToken {
        try await send("POST", ChangePaths.tokens, body: ["label": label], accept: [201])
    }

    /// A token that no session holds and that opens the setup tools alone (RFC 0019): what the `luna` plugin's server
    /// sends. A machine that knows no scope refuses the request (400), or answers a token with no `scope`: read
    /// `scope` on the answer before the token is kept.
    public func makeAgentToken(label: String, scope: AgentTokenScope) async throws -> AgentToken {
        try await send("POST", ChangePaths.tokens, body: ["label": label, "scope": scope.rawValue], accept: [201])
    }

    /// The tokens that work now, a session's and a terminal's.
    public func agentTokens() async throws -> [AgentTokenEntry] {
        let read: AgentTokenEntries = try await send("GET", ChangePaths.tokens)
        return read.tokens
    }

    public func revokeAgentToken(_ id: String) async throws { try await perform("DELETE", ChangePaths.token(id)) }
}
