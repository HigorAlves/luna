import Foundation

// The planner's entities (contract: "The planner"). Paths and wire types; the calls are the tickets
// domain's to add here.

extension MachineClient {
    public enum PlannerPaths {
        /// `GET` (comments and subtasks with `?taskId=`) and `POST` (neither: they are written under their ticket).
        public static func list(_ entity: StreamEntity.Kind) -> MachinePath { MachinePath("planner", entity.rawValue) }
        public static func item(_ entity: StreamEntity.Kind, _ id: String) -> MachinePath { MachinePath("planner", entity.rawValue, id) }
        /// Plural, unlike the entity's `/planner/day/{id}`: this is the day's summary, not the `day` entity.
        public static func day(_ day: String) -> MachinePath { MachinePath("planner", "days", day) }
    }

    /// An older machine has no such route: it answers 404 (`MachineError.isUnsupported`).
    public func plannerDay(_ day: String) async throws -> PlannerDaySummary {
        try await send("GET", PlannerPaths.day(day))
    }
}

public struct PlannerProject: Decodable, Equatable, Sendable, Identifiable {
    public let id: String
    public let seq: Int?
    public internal(set) var name: String
    public internal(set) var prefix: String?
    public internal(set) var hue: Double?
    public internal(set) var repo: String?
    public internal(set) var recipeId: String?
    public internal(set) var archived: Bool
    /// A calendar month's; only `PUT /budgets/project/{id}` writes it.
    public let budgetUsd: Double?
    /// The client's own (Luna's session choices for it), kept whole and never read by the machine.
    public internal(set) var client: [String: WireValue]?
    /// Off, the machine starts no new work for it; a machine that doesn't say: on.
    public internal(set) var active: Bool = true

    enum CodingKeys: String, CodingKey { case id, seq, name, prefix, hue, repo, recipeId, archived, budgetUsd, client, active }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        seq = c.lenient(.seq)
        name = try c.decode(String.self, forKey: .name)
        prefix = c.lenient(.prefix)
        hue = c.lenient(.hue)
        repo = c.lenient(.repo)
        recipeId = c.lenient(.recipeId)
        archived = c.lenient(.archived) ?? false
        budgetUsd = c.lenient(.budgetUsd)
        client = c.lenient(.client)
        active = c.lenient(.active) ?? true
    }
}

public struct PlannerLabel: Decodable, Equatable, Sendable, Identifiable {
    public let id: String
    public let seq: Int?
    public internal(set) var name: String
    public internal(set) var hue: Double?
    public internal(set) var excludedFromCapacity: Bool

    enum CodingKeys: String, CodingKey { case id, seq, name, hue, excludedFromCapacity }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        seq = c.lenient(.seq)
        name = try c.decode(String.self, forKey: .name)
        hue = c.lenient(.hue)
        excludedFromCapacity = c.lenient(.excludedFromCapacity) ?? false
    }
}

public struct PlannerTemplate: Decodable, Equatable, Sendable, Identifiable {
    public let id: String
    public let seq: Int?
    public internal(set) var title: String
    public internal(set) var brief: String?
    public internal(set) var estimateMinutes: Int?
    public internal(set) var manualPriority: TicketPlan.Priority?
    public internal(set) var labels: [String]
    public internal(set) var subtasks: [String]
    public internal(set) var projectId: String?

    enum CodingKeys: String, CodingKey { case id, seq, title, brief, estimateMinutes, manualPriority, labels, subtasks, projectId }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        seq = c.lenient(.seq)
        title = try c.decode(String.self, forKey: .title)
        brief = c.lenient(.brief)
        estimateMinutes = c.lenient(.estimateMinutes)
        manualPriority = c.lenient(.manualPriority)
        labels = c.list(.labels)
        subtasks = c.list(.subtasks)
        projectId = c.lenient(.projectId)
    }
}

public struct PlannerRecurrence: Decodable, Equatable, Sendable, Identifiable {
    public struct Rule: Codable, Equatable, Sendable {
        public enum Kind: String, LenientEnum { case daily, weekdays, weekly, everyNDays, monthly, unknown }
        public let kind: Kind
        public let days: [Int]?
        public let n: Int?
        public let day: Int?
    }
    public let id: String
    public let seq: Int?
    /// Nil when this build can't read it: never taken for another rule.
    public internal(set) var rule: Rule?
    public internal(set) var startDay: String?
    public internal(set) var atMinute: Int?
    public internal(set) var templateId: String?
    public internal(set) var stoppedAfter: String?

    enum CodingKeys: String, CodingKey { case id, seq, rule, startDay, atMinute, templateId, stoppedAfter }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        seq = c.lenient(.seq)
        rule = c.lenient(.rule)
        startDay = c.lenient(.startDay)
        atMinute = c.lenient(.atMinute)
        templateId = c.lenient(.templateId)
        stoppedAfter = c.lenient(.stoppedAfter)
    }
}

/// `filter` and `options` are the client's own: the machine stores them and reads neither.
public struct PlannerView: Decodable, Equatable, Sendable, Identifiable {
    public let id: String
    public let seq: Int?
    public internal(set) var name: String
    public internal(set) var filter: WireValue?
    public internal(set) var options: WireValue?
}

/// Its id is the day, "yyyy-MM-dd".
public struct PlannerDay: Decodable, Equatable, Sendable, Identifiable {
    public let id: String
    public let seq: Int?
    public internal(set) var plannedAt: String?
    public internal(set) var shutDownAt: String?
}

/// Append only; the outbox's `focus` entries are its bodies.
public struct PlannerFocus: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let seq: Int?
    public let taskId: String?
    public let day: String
    public let seconds: Int
    public let at: String
    /// When the focus began. Nil from an older Luna or machine.
    public let startedAt: String?

    public init(id: String, taskId: String?, day: String, seconds: Int, at: String, startedAt: String? = nil) {
        (self.id, seq, self.taskId, self.day, self.seconds, self.at, self.startedAt) = (id, nil, taskId, day, seconds, at, startedAt)
    }
}

/// GET /planner/days/{day}: what happened on a planner day, in the planner's time zone. Decoded leniently:
/// a field that is missing or of the wrong type takes its default, and a ticket that cannot be read is dropped.
public struct PlannerDaySummary: Decodable, Equatable, Sendable {
    public struct Ticket: Decodable, Equatable, Sendable, Identifiable {
        public struct Ended: Decodable, Equatable, Sendable {
            public let state: String
            public let at: String
            public let archiveReason: String?

            public init(state: String, at: String, archiveReason: String? = nil) { (self.state, self.at, self.archiveReason) = (state, at, archiveReason) }
            enum CodingKeys: String, CodingKey { case state, at, archiveReason }
            public init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                state = try c.decode(String.self, forKey: .state)
                at = try c.decode(String.self, forKey: .at)
                archiveReason = c.lenient(.archiveReason)
            }
        }
        public struct RolledIn: Decodable, Equatable, Sendable {
            public let from: String
            public let at: String
            public init(from: String, at: String) { (self.from, self.at) = (from, at) }
        }
        public struct RolledOut: Decodable, Equatable, Sendable {
            public let onto: String
            public let at: String
            public init(onto: String, at: String) { (self.onto, self.at) = (onto, at) }
        }

        public let taskId: String
        public var id: String { taskId }
        public let title: String
        public let ended: Ended?
        public let created: Bool
        public let focusSeconds: Int
        public let agentMs: Double
        public let agentUsd: Double
        public let rolledIn: RolledIn?
        public let rolledOut: RolledOut?

        public init(taskId: String, title: String, ended: Ended? = nil, created: Bool = false, focusSeconds: Int = 0, agentMs: Double = 0,
                    agentUsd: Double = 0, rolledIn: RolledIn? = nil, rolledOut: RolledOut? = nil) {
            (self.taskId, self.title, self.ended, self.created, self.focusSeconds) = (taskId, title, ended, created, focusSeconds)
            (self.agentMs, self.agentUsd, self.rolledIn, self.rolledOut) = (agentMs, agentUsd, rolledIn, rolledOut)
        }

        enum CodingKeys: String, CodingKey { case taskId, title, ended, created, focusSeconds, agentMs, agentUsd, rolledIn, rolledOut }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            taskId = try c.decode(String.self, forKey: .taskId)
            title = c.lenient(.title) ?? ""
            ended = c.lenient(.ended)
            created = c.lenient(.created) ?? false
            focusSeconds = c.lenient(.focusSeconds) ?? 0
            agentMs = c.lenient(.agentMs) ?? 0
            agentUsd = c.lenient(.agentUsd) ?? 0
            rolledIn = c.lenient(.rolledIn)
            rolledOut = c.lenient(.rolledOut)
        }
    }

    public struct Totals: Decodable, Equatable, Sendable {
        public let closed: Int
        public let archived: Int
        public let focusSeconds: Int
        public let agentMs: Double
        public let agentUsd: Double

        public init(closed: Int, archived: Int, focusSeconds: Int, agentMs: Double, agentUsd: Double) {
            (self.closed, self.archived, self.focusSeconds, self.agentMs, self.agentUsd) = (closed, archived, focusSeconds, agentMs, agentUsd)
        }

        enum CodingKeys: String, CodingKey { case closed, archived, focusSeconds, agentMs, agentUsd }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            closed = c.lenient(.closed) ?? 0
            archived = c.lenient(.archived) ?? 0
            focusSeconds = c.lenient(.focusSeconds) ?? 0
            agentMs = c.lenient(.agentMs) ?? 0
            agentUsd = c.lenient(.agentUsd) ?? 0
        }
    }

    public let day: String
    public let timeZone: String
    public let from: String
    public let to: String
    public let plannedAt: String?
    public let shutDownAt: String?
    public let tickets: [Ticket]
    public let totals: Totals

    /// For tests and previews.
    public init(day: String, timeZone: String = "UTC", from: String = "", to: String = "", plannedAt: String? = nil, shutDownAt: String? = nil,
                tickets: [Ticket] = [], totals: Totals = .init(closed: 0, archived: 0, focusSeconds: 0, agentMs: 0, agentUsd: 0)) {
        (self.day, self.timeZone, self.from, self.to, self.plannedAt) = (day, timeZone, from, to, plannedAt)
        (self.shutDownAt, self.tickets, self.totals) = (shutDownAt, tickets, totals)
    }

    enum CodingKeys: String, CodingKey { case day, timeZone, from, to, plannedAt, shutDownAt, tickets, totals }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        day = c.lenient(.day) ?? ""
        timeZone = c.lenient(.timeZone) ?? "UTC"
        from = c.lenient(.from) ?? ""
        to = c.lenient(.to) ?? ""
        plannedAt = c.lenient(.plannedAt)
        shutDownAt = c.lenient(.shutDownAt)
        tickets = c.list(.tickets)
        totals = c.lenient(.totals) ?? .init(closed: 0, archived: 0, focusSeconds: 0, agentMs: 0, agentUsd: 0)
    }
}

/// A block of a day kept for focus, Luna's own: stored and streamed by the machine, read by nothing there.
public struct PlannerFocusBlock: Decodable, Equatable, Sendable, Identifiable {
    public let id: String
    public let seq: Int?
    public internal(set) var day: String
    public internal(set) var startMinute: Int
    public internal(set) var minutes: Int
    public internal(set) var taskId: String?
}

/// The manual order of the cards of one board column, for a project or (no `projectId`) for all: Luna's own, stored and
/// streamed by the machine, read by nothing there. One row per project and column.
public struct PlannerBoardOrder: Decodable, Equatable, Sendable, Identifiable {
    public let id: String
    public let seq: Int?
    public internal(set) var projectId: String?
    /// One of the machine's eight column names: "Intake", "Triage", "Plan"...
    public internal(set) var column: String
    /// The cards, first to last: up to 2000.
    public internal(set) var ids: [String]
    /// What a row holds at most.
    public static let limit = 2000
}

/// `luna-harness.json`'s fields (docs/notch/HARNESS.md); those a CLI alone reads are the client's.
public struct PlannerRecipe: Decodable, Equatable, Sendable, Identifiable {
    public let id: String
    public let seq: Int?
    public internal(set) var name: String
    public internal(set) var agent: String?
    public internal(set) var needsPlugin: WireValue?
    public internal(set) var start: WireValue?
    public internal(set) var reply: WireValue?
    public internal(set) var phases: WireValue?
    public internal(set) var doneWhen: WireValue?
    public internal(set) var model: String?
    public internal(set) var mode: String?

    enum CodingKeys: String, CodingKey { case id, seq, name, agent, needsPlugin, start, reply, phases, doneWhen, model, mode }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        seq = c.lenient(.seq)
        name = try c.decode(String.self, forKey: .name)
        agent = c.lenient(.agent)
        needsPlugin = c.lenient(.needsPlugin)
        start = c.lenient(.start)
        reply = c.lenient(.reply)
        phases = c.lenient(.phases)
        doneWhen = c.lenient(.doneWhen)
        model = c.lenient(.model)
        mode = c.lenient(.mode)
    }
}
