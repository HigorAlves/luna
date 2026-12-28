import Foundation

// The inbox, the digest and the notices (contract: "Inbox, digest and notices"; the bodies are hb-inbox's).

extension MachineClient {
    public enum InboxPaths {
        /// `?split=`.
        public static let inbox = MachinePath("inbox")
        public static func item(_ key: String) -> MachinePath { MachinePath("inbox", key) }
        public static func act(_ key: String) -> MachinePath { MachinePath("inbox", key, "act") }
        public static let approveAll = MachinePath("inbox", "approve-all")
        /// `?since=`.
        public static let digest = MachinePath("digest")
        public static let digestSeen = MachinePath("digest", "seen")
        /// `?since=` or `?since=&after=`.
        public static let notices = MachinePath("notices")
        public static let noticesSeen = MachinePath("notices", "seen")
    }

    public func inbox() async throws -> MachineInbox { try await inbox(state: .needs) }

    /// `?state=` only for snoozed and done. An older machine leaves it out of the answer (`MachineInbox.state` nil).
    public func inbox(state: InboxState) async throws -> MachineInbox {
        let wanted = state == .snoozed || state == .done
        return try await send("GET", InboxPaths.inbox, query: wanted ? ["state": state.rawValue] : [:])
    }

    /// Made on the item's `rev`; 409 `stale_rev` carries it as it is.
    public func markInbox(_ key: String, rev: Int, _ mark: InboxMark) async throws -> MachineInbox.Item {
        try await send("PATCH", InboxPaths.item(key), body: mark.body, .ifMatch(rev), wait: Self.writeTimeout)
    }

    /// Each gate in turn, as it was shown. One that isn't approved says why.
    public func approveAll(_ gates: InboxApproveAll) async throws -> InboxApproved {
        try await send("POST", InboxPaths.approveAll, body: gates, wait: Self.writeTimeout)
    }

    /// Since it was last marked seen.
    public func digest() async throws -> MachineDigest { try await send("GET", InboxPaths.digest) }
    public func digestSeen(_ seen: DigestSeen) async throws { try await perform("POST", InboxPaths.digestSeen, body: seen, wait: Self.writeTimeout) }

    /// What was made after the last one heard; everything kept when none was.
    public func notices(after cursor: NoticeLedger.Cursor?) async throws -> MachineList<MachineNotice> {
        try await send("GET", InboxPaths.notices, query: cursor.map { ["since": $0.at, "after": $0.id] } ?? [:])
    }
    /// `GET /notices?since=`: the notices made after `since`, oldest first, 500 at most.
    public func notices(since: Date) async throws -> MachineList<MachineNotice> {
        try await send("GET", InboxPaths.notices, query: ["since": MachineDate.text(since)])
    }

    /// `POST /inbox/{key}/act`. It has no idempotency key: the episode makes a second send a 409. An older machine answers 404 (`MachineError.isUnsupported`).
    public func actInbox(_ key: String, _ hint: InboxHint, episode: String) async throws -> InboxActed {
        try await send("POST", InboxPaths.act(key), body: InboxActing(action: hint.rawValue, episode: episode), wait: Self.writeTimeout)
    }

    public func noticesSeen(_ seen: NoticesSeen) async throws { try await perform("POST", InboxPaths.noticesSeen, body: seen, wait: Self.writeTimeout) }
}

/// Which list `GET /inbox` answers.
public enum InboxState: String, LenientEnum, CaseIterable { case needs, snoozed, done, unknown }

/// A hint `POST /inbox/{key}/act` runs.
public enum InboxHint: String, Sendable, CaseIterable { case approve, ignore, login }

/// The item as it stands after a hint (nil when it left the list), and the page a login opens.
public struct InboxActed: Decodable, Equatable, Sendable {
    public let item: MachineInbox.Item?
    public let url: String?

    enum CodingKeys: String, CodingKey { case item, url }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        item = c.lenient(.item)
        url = c.lenient(.url)
    }
}

private struct InboxActing: Encodable, Sendable {
    let action: String
    let episode: String
}

public struct MachineInbox: Decodable, Equatable, Sendable {
    /// What a person does about an item, in the order a client shows it.
    public enum Split: String, LenientEnum, CaseIterable { case approve, review, failed, stale, pr, machine, unknown }
    public enum Kind: String, LenientEnum, CaseIterable {
        case ticket, pr, ticketDraft = "ticket_draft", complianceDraft = "compliance_draft", base, budget, jira, mcp, changes, unknown
    }

    public struct Gate: Decodable, Equatable, Sendable {
        /// What a decision names.
        public let id: String
        /// When the machine answers it by itself; nil when a person has to.
        public let autoAt: Date?
        /// Why it doesn't, when it might have.
        public let autoOff: String?
        /// One yes answers it: it may be approved with others.
        public let together: Bool
        /// What the machine does when it answers: say what to try, or run the stage again.
        public let autoAction: AutoAction?
        /// Which try this is, and how many it makes.
        public let autoAttempt: Int?
        public let autoOf: Int?
        public let autoSuggestion: String?

        public enum AutoAction: String, LenientEnum { case suggestion, retry, unknown }

        enum CodingKeys: String, CodingKey { case id, auto, autoOff, together }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            let auto: WireValue? = c.lenient(.auto)
            autoAt = auto?["held"]?.bool == true ? nil : MachineDate.read(auto?["at"]?.string)
            autoOff = c.lenient(.autoOff)
            together = c.lenient(.together) ?? false
            autoAction = auto?["action"]?.string.map { AutoAction(rawValue: $0) ?? .unknown }
            autoAttempt = auto?["attempt"].flatMap { try? $0.decoded(as: Int.self) }
            autoOf = auto?["of"].flatMap { try? $0.decoded(as: Int.self) }
            autoSuggestion = auto?["suggestion"]?.string
        }
    }

    /// What a row names an item by, and where it lives.
    public struct Ref: Decodable, Equatable, Sendable {
        public let label: String
        public let repo: String?
        public let number: Int?
        public let url: String?
        public let host: String?
        /// A `base` item of a draft (RFC 0019): the branch or the commit whose Dockerfile waits. Nil for the default branch's.
        public let branch: String?

        enum CodingKeys: String, CodingKey { case label, repo, number, url, host, branch }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            label = try c.decode(String.self, forKey: .label)
            repo = c.lenient(.repo)
            number = c.lenient(.number)
            url = c.lenient(.url)
            host = c.lenient(.host)
            branch = c.lenient(String.self, .branch).map { OpsText.line($0, max: 120) }.flatMap { $0.isEmpty ? nil : $0 }
        }
    }

    public struct Person: Decodable, Equatable, Sendable {
        public let login: String
        public let host: String?

        enum CodingKeys: String, CodingKey { case login, host }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            login = try c.decode(String.self, forKey: .login)
            host = c.lenient(.host)
        }
    }

    /// A ticket's last stage run that ended.
    public struct LastRun: Decodable, Equatable, Sendable {
        public let stage: String
        public let outcome: String?
        public let summary: String?
        public let at: Date?

        enum CodingKeys: String, CodingKey { case stage, outcome, summary, at }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            stage = try c.decode(String.self, forKey: .stage)
            outcome = c.lenient(.outcome)
            summary = c.lenient(.summary)
            at = c.date(.at)
        }
    }

    public struct Checks: Decodable, Equatable, Sendable {
        public let state: String
        public let passed: Int
        public let total: Int
        public let failed: [String]

        enum CodingKeys: String, CodingKey { case state, passed, total, failed }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            state = try c.decode(String.self, forKey: .state)
            passed = c.lenient(.passed) ?? 0
            total = c.lenient(.total) ?? 0
            failed = c.lenient(.failed) ?? []
        }
    }

    /// The PR an item is about.
    public struct Pull: Decodable, Equatable, Sendable {
        public let repo: String
        public let number: Int
        public let url: String
        public let host: String?
        public let checks: Checks?

        enum CodingKeys: String, CodingKey { case repo, number, url, host, checks }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            repo = try c.decode(String.self, forKey: .repo)
            number = try c.decode(Int.self, forKey: .number)
            url = try c.decode(String.self, forKey: .url)
            host = c.lenient(.host)
            checks = c.lenient(.checks)
        }
    }

    public struct Project: Decodable, Equatable, Sendable {
        public let name: String
        public let hue: Double

        enum CodingKeys: String, CodingKey { case name, hue }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            hue = c.lenient(.hue) ?? 0
        }
    }

    public struct Item: Decodable, Equatable, Sendable, Identifiable {
        /// Stable while it is the same thing: `task:<id>`, `pr:<owner>/<name>#<n>`.
        public let key: String
        public let kind: Kind
        /// The ticket it is about; nil when it is about none.
        public let taskId: String?
        public let split: Split
        public let title: String
        /// What it waits for, in a few words.
        public var why: String
        public let since: Date?
        public let overdue: Bool
        public let priority: MachinePriority?
        public let gate: Gate?
        public let actions: [MachineAction]
        /// What a mark is made on; 0 before any.
        public var rev: Int
        public var seenAt: Date?
        public var snoozedUntil: Date?
        public var doneAt: Date?
        public let ref: Ref?
        /// A ticket's state (`awaiting_approval`, `escalated`); nil for another kind.
        public let state: String?
        public let project: Project?
        public let who: Person?
        public let lastRun: LastRun?
        public let tries: Int?
        public let pr: Pull?
        /// What the item stands at now: a mark holds for it, and `actInbox` acts only on it.
        public let episode: String?
        public var id: String { key }

        public func action(_ id: String) -> MachineAction? { actions.first { $0.id == id } }

        /// A `base` item of a draft (RFC 0019): the branch or the commit whose Dockerfile waits; nil for the default
        /// branch's. From `ref.branch`. A machine that sends none says it in its words alone ("… of the draft
        /// luna/setup waits for approval"), so those are read too.
        public var draftRef: String? {
            guard kind == .base else { return nil }
            if let branch = ref?.branch { return branch }
            guard let said = why.firstMatch(of: /\sof the draft (\S+) (?:waits for|changed since) approval$/) else { return nil }
            return OpsText.line(String(said.1), max: 120)
        }
        public func isHidden(_ now: Date) -> Bool { doneAt != nil || snoozedUntil.map { $0 > now } ?? false }

        enum CodingKeys: String, CodingKey { case key, kind, taskId, split, title, why, since, overdue, priority, gate, actions, rev, seenAt, snoozedUntil, doneAt, ref, state, project, who, lastRun, tries, pr, episode }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            key = try c.decode(String.self, forKey: .key)
            kind = c.lenient(.kind) ?? .unknown
            taskId = c.lenient(.taskId)
            split = c.lenient(.split) ?? .unknown
            title = c.lenient(.title) ?? key
            why = c.lenient(.why) ?? ""
            since = c.date(.since)
            overdue = c.lenient(.overdue) ?? false
            priority = c.lenient(.priority)
            gate = c.lenient(.gate)
            actions = c.list(.actions)
            rev = c.lenient(.rev) ?? 0
            seenAt = c.date(.seenAt)
            snoozedUntil = c.date(.snoozedUntil)
            doneAt = c.date(.doneAt)
            ref = c.lenient(.ref)
            state = c.lenient(.state)
            project = c.lenient(.project)
            who = c.lenient(.who)
            lastRun = c.lenient(.lastRun)
            tries = c.lenient(.tries)
            pr = c.lenient(.pr)
            episode = c.lenient(.episode)
        }
    }

    public let items: [Item]
    /// How many couldn't be read: the list isn't whole.
    public let unreadable: Int
    public let counts: [String: Int]
    public let seq: Int?
    /// The list answered; nil from an older machine, which answers only the needs list.
    public let state: InboxState?

    public func count(_ split: Split) -> Int { counts[split.rawValue] ?? 0 }

    enum CodingKeys: String, CodingKey { case items, counts, seq, state }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let list = try c.decode(Lossy<Item>.self, forKey: .items)
        items = list.elements
        unreadable = list.unreadable
        counts = c.lenient(.counts) ?? [:]
        seq = c.lenient(.seq)
        state = c.lenient(.state)
    }
}

/// What a person does to an item: `PATCH /inbox/{key}`. It holds for the item as it stands.
public enum InboxMark: Equatable, Sendable {
    case snooze(until: Date), wake, done(Bool), seen

    var body: WireValue {
        switch self {
        case .snooze(let until): ["snoozedUntil": .string(MachineDate.text(until))]
        case .wake: ["snoozedUntil": .null]
        case .done(let done): ["done": .bool(done)]
        case .seen: ["seen": .bool(true)]
        }
    }

    func apply(_ item: inout MachineInbox.Item, now: Date) {
        switch self {
        case .snooze(let until): item.snoozedUntil = until
        case .wake: item.snoozedUntil = nil
        case .done(let done): item.doneAt = done ? now : nil
        case .seen: item.seenAt = now
        }
    }
}

/// `POST /inbox/approve-all`: each gate as it was shown.
public struct InboxApproveAll: Encodable, Equatable, Sendable {
    public struct Gate: Encodable, Equatable, Sendable {
        public let taskId: String
        public let gate: String
        public init(taskId: String, gate: String) { (self.taskId, self.gate) = (taskId, gate) }
    }
    public let split: MachineInbox.Split
    public let gates: [Gate]
    public init(split: MachineInbox.Split, gates: [Gate]) { (self.split, self.gates) = (split, gates) }
}

public struct InboxApproved: Decodable, Equatable, Sendable {
    public struct Result: Decodable, Equatable, Sendable {
        public let taskId: String
        public let ok: Bool
        public let error: String?
        public let message: String?
    }
    public let results: [Result]
}

public struct MachineDigest: Decodable, Equatable, Sendable {
    public enum Name: String, LenientEnum, CaseIterable { case shipped, escalated, needsYou = "needs_you", closed, unknown }
    public struct Group: Decodable, Equatable, Sendable {
        public let group: Name
        public let taskIds: [String]
    }
    public let since: String?
    public let groups: [Group]
    public var sinceAt: Date? { MachineDate.read(since) }

    enum CodingKeys: String, CodingKey { case since, groups }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        since = c.lenient(.since)
        groups = c.list(.groups)
    }
}

/// `POST /digest/seen`.
public struct DigestSeen: Encodable, Equatable, Sendable {
    public let at: String
    public init(at: String) { self.at = at }
}

/// `POST /notices/seen`.
public struct NoticesSeen: Encodable, Equatable, Sendable {
    public let ids: [String]
    public init(ids: [String]) { self.ids = ids }
}

/// Something to say once: ids, a kind, and the machine's words for it as it stands now. An older machine sends no words.
public struct MachineNotice: Decodable, Equatable, Sendable, Identifiable {
    public enum Kind: String, LenientEnum, CaseIterable {
        case needsYou = "needs_you", escalated, paused, gateOverdue = "gate_overdue", stageOverdue = "stage_overdue", jiraMoved = "jira_moved", pr, shipped, closed, unknown
    }
    public enum Tone: String, LenientEnum { case plain, warn, bad, good, unknown }
    public struct Ref: Decodable, Equatable, Sendable {
        public let entity: String
        public let id: String
    }
    public let id: String
    public let kind: Kind
    public let ref: Ref
    public let at: String?
    public let seenAt: String?
    /// The sentence. Nil when what it is about is gone.
    public let title: String?
    /// The part of `title` a client draws as a chip.
    public let key: String?
    public let line: String?
    public let tone: Tone?
    /// The person who did it; nil when it is the machine.
    public let actor: String?

    enum CodingKeys: String, CodingKey { case id, kind, ref, at, seenAt, title, key, line, tone, actor }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = c.lenient(.kind) ?? .unknown
        ref = try c.decode(Ref.self, forKey: .ref)
        at = c.lenient(.at)
        seenAt = c.lenient(.seenAt)
        title = c.lenient(.title)
        key = c.lenient(.key)
        line = c.lenient(.line)
        tone = c.lenient(.tone)
        actor = c.lenient(.actor)
    }
}

public enum MachinePriority: String, LenientEnum, CaseIterable, CodingKeyRepresentable {
    case p0 = "P0", p1 = "P1", p2 = "P2", p3 = "P3", unknown
    public static let allCases: [MachinePriority] = [.p0, .p1, .p2, .p3]
}
