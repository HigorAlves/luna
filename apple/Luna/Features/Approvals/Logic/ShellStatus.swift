import BuddyEngine
import Foundation
import LunaMachine

/// What the two read-only routes of `luna.sock` answer a `luna` shell command with (docs/notch/MODS.md §5.5), pure:
/// `GET /v1/status` and `GET /v1/sessions`, as JSON, or as lines for a shell that has no `jq`. They say what Luna
/// shows already. Nothing here approves, answers, sends or stops.
enum ShellStatus {
    struct Status: Equatable, Sendable {
        /// The app's version.
        var app: String
        /// The mod this build carries; nil when it carries none.
        var bundledMod: String?
        var sessions: Int
        /// The approvals and questions that wait for the person.
        var waiting: Int
        var focus: Bool
    }

    /// One session, as the Sessions tab lists it.
    struct Row: Equatable, Sendable {
        /// The agent's own session id; Luna's own for a session that has none yet.
        var id: String
        var name: String
        /// `BotState`'s word: `working`, `approval`, `finished`.
        var state: String
        var folder: String?
        var model: String?
        var contextPercent: Int?
        var costUSD: Double?

        init(id: String, name: String, state: String, folder: String? = nil, model: String? = nil, contextPercent: Int? = nil, costUSD: Double? = nil) {
            (self.id, self.name, self.state, self.folder, self.model, self.contextPercent, self.costUSD) = (id, name, state, folder, model, contextPercent, costUSD)
        }

        init(_ session: NotchSession) {
            self.init(id: session.agentSessionId ?? session.id, name: session.title, state: session.state.rawValue, folder: session.cwd,
                      model: session.model, contextPercent: session.context?.percent, costUSD: session.costUSD)
        }
    }

    // MARK: Status

    static func json(_ status: Status) -> String {
        write(["app": status.app, "bundledMod": status.bundledMod ?? NSNull(), "sessions": status.sessions,
               "waiting": status.waiting, "focus": status.focus])
    }

    static func text(_ status: Status) -> String {
        ["Luna: \(status.app)", "Bundled mod: \(status.bundledMod ?? none)", "Sessions: \(status.sessions)",
         "Waiting for you: \(status.waiting)", "Focus: \(status.focus ? "on" : "off")"].joined(separator: "\n") + "\n"
    }

    // MARK: Sessions

    static func json(_ rows: [Row]) -> String {
        write(["sessions": rows.map { row -> [String: Any] in
            ["id": row.id, "name": row.name, "state": row.state, "folder": row.folder ?? NSNull(), "model": row.model ?? NSNull(),
             "contextPercent": row.contextPercent ?? NSNull(), "costUsd": row.costUSD.map(cents) ?? NSNull()]
        }])
    }

    /// One line a session, its fields between tabs in the JSON's order; `-` for one Luna does not know. No session, no line.
    static func text(_ rows: [Row]) -> String {
        rows.map { row in
            [row.id, row.name, row.state, row.folder ?? none, row.model ?? none, row.contextPercent.map { "\($0)%" } ?? none,
             row.costUSD.map { "$" + String(format: "%.2f", $0) } ?? none].map(cell).joined(separator: "\t") + "\n"
        }.joined()
    }

    private static let none = "-"

    /// A tab or a line break in a name would break the line's shape.
    private static func cell(_ text: String) -> String { OpsText.line(text) }

    /// To the cent, written as it is read: a `Double` would print as 1.4199999999999999.
    private static func cents(_ usd: Double) -> NSDecimalNumber { NSDecimalNumber(string: String(format: "%.2f", usd)) }

    /// Keys in order, so the same state reads the same; a folder's slashes as they are.
    private static func write(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}
