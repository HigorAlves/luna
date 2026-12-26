#if !APPSTORE
import Foundation
import LunaMachine
import Observation

// MARK: - MachineJiraDomain
// Jira from the Luna machine, several sites: each is read by itself there, and
// one that fails keeps its rows as last read. What it reads is handed to
// `JiraStore` (`onReads`), so every reader draws only what the machine said.
// Your issues are read when the stream is ready, when the machine says Jira
// changed, and at a ping once they are five minutes old (the machine doesn't
// watch your list). A write is a click's, names its site and is refused while
// the machine can't be reached: nothing is queued. No issue's text is kept past
// the list that shows it, and none is logged.

@MainActor
@Observable
final class MachineJiraDomain: MachineDomain {
    /// How old your issues get before a ping reads them again.
    nonisolated static let stale: TimeInterval = 300
    /// How many entries of activity it holds.
    nonisolated static let keptActivity = 200

    private(set) var reads = JiraMachineReads()
    /// The planner's projects, for a made ticket's name.
    private(set) var projects: [PlannerProject] = []
    /// The connection as this domain sees it: live once it is read.
    private(set) var status: MachineConnection.Status = .off
    /// What every reader of Luna's reads.
    @ObservationIgnored var onReads: (JiraMachineReads) -> Void = { _ in }
    /// The area's credentials or settings changed: what a pane shows of them is read again.
    @ObservationIgnored var onSettings: () -> Void = {}
    /// It is off, or the machine is another one.
    @ObservationIgnored var onForget: () -> Void = {}

    @ObservationIgnored let link: MachineLink
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let pause: @Sendable (Duration) async -> Void
    @ObservationIgnored private var again: Task<Void, Never>?
    @ObservationIgnored private var askedAgain = false
    /// Bumped when it forgets: an answer asked before it is dropped.
    @ObservationIgnored private var forgotten = 0

    init(link: MachineLink, now: @escaping () -> Date = { Date() },
         pause: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.link = link
        self.now = now
        self.pause = pause
    }

    // MARK: MachineDomain

    func statusChanged(_ now: MachineConnection.Status) {
        if status != now { status = now }
        // Trying again is still down, until it is live.
        switch now {
        case .down(let why): down = why
        case .live, .off: down = nil
        case .connecting: break
        }
        tell()
    }

    func readAfterReady(_ listed: MachineClient.TaskList?) async throws {
        let asked = generation
        try await read(listed)
        try Task.checkCancellation()
        guard still(asked) else { return }
    }

    /// Asks the machine; nil when Luna stopped or forgot meanwhile, so the answer is nobody's.
    private func ask<T: Sendable>(_ ask: (MachineClient) async throws -> T) async throws -> T? {
        let asked = generation
        let answer = try await ask(link.client)
        try Task.checkCancellation()
        return still(asked) ? answer : nil
    }

    private var generation: Int { link.epoch + forgotten }
    private func still(_ asked: Int) -> Bool { asked == generation && status != .off }

    // MARK: Reading

    private func read(_ listed: MachineClient.TaskList?) async throws {
        reads.isReading = true
        tell()
        defer {
            reads.isReading = false
            tell()
        }
        guard let status = try await ask({ try await $0.jiraStatus() }) else { return }
        var next = JiraMachineReads(sites: status.sites.map(Self.facts))
        guard !next.sites.isEmpty else {
            next.isReading = true
            reads = next
            return
        }
        guard let got = try await ask({ client in
            async let mine = client.jiraIssues(.mine)
            async let done = client.jiraIssues(.done)
            async let intake = client.jiraIssues(.intake)
            async let projects = client.planner(PlannerProject.self)
            async let activity = client.jiraActivity(limit: 100)
            async let mapping = client.jiraRepoMapping()
            // The lists are what is read; the rest adds to them, and one that fails leaves what was held.
            // An older machine answers 404 to the activity and the mapping: they stay nil.
            return (try await mine, try await done, try? await intake, try? await projects, try? await activity, try? await mapping)
        }) else { return }
        if let read = got.3, projects != read { projects = read }
        next.assigned = got.0.issues.map(Self.issue)
        next.doneThisWeek = got.1.issues.map(Self.issue)
        next.intake = got.2?.issues.map(Self.issue) ?? reads.intake
        next.projects = await settings(of: projects, keeping: reads.projects, mapping: got.5)
        if let page = got.4 {
            next.activity = Array(page.items.compactMap(Self.activity).prefix(Self.keptActivity))
            next.keepsActivity = true
        } else {
            // A failed read keeps what was held.
            next.activity = reads.activity
        }
        next.seenAt = [got.4?.seenAt.flatMap(JiraLink.date), reads.seenAt].compactMap { $0 }.max()
        for read in got.0.sites {
            guard let i = next.sites.firstIndex(where: { $0.site == read.site }) else { continue }
            next.sites[i].readAt = read.readAt.flatMap(JiraLink.date)
            if read.stale {
                next.sites[i].problem = read.error ?? next.sites[i].problem
                next.sites[i].problemCode = Self.code(read.problem) ?? next.sites[i].problemCode
            }
        }
        next.readAt = now()
        next.isReading = true
        reads = next
    }

    func heard(_ message: StreamMessage) {
        switch message {
        case .changed(let change):
            switch change.area {
            case .jira, .project: readAgain()
            case .credentials:
                onSettings()
                readAgain()
            case .settings where change.settingsArea == MachineSettingsArea.Name.jira.rawValue:
                onSettings()
                readAgain()
            default: break
            }
        case .jiraActivity(let items): took(items)
        case .entityUpdated(let entity) where entity.kind == .project: readAgain()
        case .entityDeleted(.project, _, _): readAgain()
        default: break
        }
    }

    /// New entries come first, one per id; a row shows the newest of them as its last event.
    private func took(_ items: [MachineJiraActivity]) {
        var seen = Set<String>()
        let fresh = items.compactMap(Self.activity).filter { seen.insert($0.id).inserted }
        reads.activity = Array((fresh + reads.activity.filter { !seen.contains($0.id) }).prefix(Self.keptActivity))
        reads.keepsActivity = true
        for entry in fresh {
            guard let id = entry.issueId else { continue }
            let event = JiraEventFact(kind: entry.kind, by: entry.by, text: entry.short, strong: entry.strong, at: entry.at, tone: entry.tone)
            for path in [\JiraMachineReads.assigned, \.doneThisWeek, \.intake] {
                guard let i = reads[keyPath: path].firstIndex(where: { $0.id == id }) else { continue }
                if reads[keyPath: path][i].lastEvent.map({ $0.at < entry.at }) ?? true { reads[keyPath: path][i].lastEvent = event }
            }
        }
        tell()
    }

    func pinged() async {
        guard let readAt = reads.readAt, now().timeIntervalSince(readAt) >= Self.stale else { return }
        await refresh()
    }

    /// Several words in a row are one read, a moment after the first.
    private func readAgain() {
        askedAgain = true
        guard again == nil else { return }
        again = Task { [weak self, pause] in
            while let self, self.askedAgain, self.status == .live {
                await pause(.milliseconds(300))
                self.askedAgain = false
                await self.refresh()
            }
            self?.again = nil
        }
    }

    func refresh() async {
        guard status == .live else {
            _ = link.retry(self)
            return
        }
        // A list that can't be read again stays as it was; the next ping, or the user, asks again.
        do { try await read(nil) } catch {
            guard !(error is CancellationError) else { return }
            problem_ = JiraMachineWords.words(error)
            tell()
            return
        }
        if problem_ != nil { problem_ = nil; tell() }
    }
    /// Why the last read again failed.
    @ObservationIgnored private var problem_: String?
    /// Why it was last down, until it is live again.
    private var down: String?

    func forget() {
        forgotten += 1
        let wasThere = reads != JiraMachineReads() || !projects.isEmpty
        again?.cancel()
        again = nil
        askedAgain = false
        problem_ = nil
        onForget()
        guard wasThere else { return }
        reads = JiraMachineReads()
        projects = []
        tell()
    }

    /// What it holds and how it stands, to the store.
    private func tell() {
        guard status != .off else { return }
        var told = reads
        switch status {
        case .down(let why): told.state = .failed(why)
        case .off, .connecting: told.state = down.map(JiraStore.State.failed) ?? (reads.readAt == nil ? .checking : .connected)
        case .live:
            if let problem_ { told.state = .failed(problem_) }
            else if reads.sites.isEmpty { told.state = .notSetUp }
            else if reads.sites.allSatisfy({ $0.problem != nil }) { told.state = .failed(reads.sites[0].problem ?? "") }
            else { told.state = .connected }
        }
        onReads(told)
    }

    // MARK: As Luna reads them

    nonisolated static func issue(_ row: MachineJiraRow) -> JiraIssue {
        JiraIssue(key: row.ref.key, url: row.url, summary: row.summary, description: "", status: row.status,
                  statusCategory: row.statusCategory.flatMap(JiraStatusCategory.init), issueType: row.issueType, priority: row.priority,
                  dueAt: row.dueAt, labels: row.labels, updated: row.updated, site: row.ref.site, isWhole: false, ticketId: row.taskId.flatMap(UUID.init),
                  off: row.actions.reduce(into: [:]) { if let why = $1.reason { $0[$1.id] = why } },
                  assignee: row.assignee?.name, assigneeId: row.assignee?.id, ticketFacts: row.ticket.map(ticketFacts), lastEvent: row.lastEvent.flatMap(event),
                  commentFacts: row.commentCount.map { count in
                      JiraCommentFacts(count: count, last: row.lastComment.flatMap { c in
                          JiraLink.date(c.at).map { JiraCommentFacts.Last(author: c.author, authorId: c.authorId, at: $0, mine: c.mine, excerpt: c.excerpt) }
                      })
                  })
    }

    private nonisolated static func ticketFacts(_ t: MachineJiraRowTicket) -> JiraTicketFacts {
        JiraTicketFacts(taskId: UUID(uuidString: t.id), state: t.state, stage: t.stage.flatMap { BoardStage(rawValue: $0.lowercased()) },
                        blocked: t.blocked.map { JiraLink.Block(wanted: $0.wanted, current: $0.current, why: $0.why, at: $0.at) },
                        syncedAt: t.syncedAt.flatMap(JiraLink.date))
    }

    private nonisolated static func event(_ e: MachineJiraRowEvent) -> JiraEventFact? {
        JiraLink.date(e.at).map { JiraEventFact(kind: kind(e.kind), by: by(e.by), text: e.text, strong: e.strong, at: $0, tone: tone(e.tone)) }
    }

    /// Nil when its time can't be read.
    nonisolated static func activity(_ a: MachineJiraActivity) -> JiraActivityEntry? {
        guard let at = JiraLink.date(a.at) else { return nil }
        return JiraActivityEntry(id: a.id, at: at, site: a.site, key: a.key, taskId: a.taskId.flatMap { UUID(uuidString: $0) }, kind: kind(a.kind), by: by(a.by),
                                 text: a.text, short: a.short, strong: a.strong, detail: a.detail, quote: a.quote, tone: tone(a.tone))
    }

    private nonisolated static func kind(_ k: MachineJiraActivity.Kind) -> JiraActivityKind {
        switch k {
        case .moved: .moved
        case .moveRefused: .moveRefused
        case .reached: .reached
        case .commented: .commented
        case .linked: .linked
        case .unlinked: .unlinked
        case .imported: .imported
        case .intakeTook: .intakeTook
        case .intakeBrief: .intakeBrief
        case .intakeDeclined: .intakeDeclined
        case .intakeHeld: .intakeHeld
        case .intakeCompliance: .intakeCompliance
        case .intakeDrafted: .intakeDrafted
        case .siteFailed: .siteFailed
        case .siteBack: .siteBack
        case .unknown: .unknown
        }
    }

    private nonisolated static func by(_ b: MachineJiraActivity.By) -> JiraActivityBy {
        switch b {
        case .machine: .machine
        case .person: .person
        case .jira: .jira
        case .intake: .intake
        case .site: .site
        case .unknown: .unknown
        }
    }

    private nonisolated static func tone(_ t: MachineJiraActivity.Tone) -> JiraTone {
        switch t {
        case .warn: .warn
        case .bad: .bad
        case .plain, .unknown: .plain
        }
    }

    /// A code this build does not know says nothing.
    private nonisolated static func code(_ problem: MachineCredential.Problem?) -> String? {
        guard let code = problem?.code, code != .unknown else { return nil }
        return code.rawValue
    }

    nonisolated static func issue(_ whole: MachineJiraIssue) -> JiraIssue {
        var issue = issue(whole.row)
        issue.isWhole = true
        issue.description = whole.description
        issue.comments = whole.comments.map { JiraComment(author: $0.author, authorId: $0.authorId, text: $0.body, created: $0.created) }
        issue.history = whole.history.compactMap { h in
            JiraLink.date(h.at).map { JiraChange(at: $0, author: h.author, authorId: h.authorId, field: h.field, text: h.text, strong: h.strong) }
        }
        issue.activity = whole.activity.compactMap(activity)
        return issue
    }

    nonisolated static func issue(_ hit: MachineJiraHit) -> JiraIssue? {
        guard let site = hit.site else { return nil }
        return JiraIssue(key: hit.key, url: hit.url, summary: hit.summary, description: "", status: hit.status, issueType: hit.issueType, site: site, isWhole: false)
    }

    nonisolated static func facts(_ site: MachineJiraSite) -> JiraSiteFacts {
        JiraSiteFacts(site: site.site, credential: site.credential,
                      account: site.identity.map { JiraAccount(accountId: $0.accountId, displayName: $0.displayName, email: nil, timeZone: $0.timeZone) },
                      tokenExpires: site.tokenExpiresAt.flatMap { JiraLink.endOfDay($0, timeZone: site.identity?.timeZone) }, readAt: site.polledAt.flatMap(JiraLink.date),
                      problem: site.problem?.message ?? site.error,
                      isRefused: site.problem?.code == .unauthorized || site.problem?.code == .expired,
                      url: site.url, problemCode: code(site.problem), backoffUntil: site.backoffUntil.flatMap(JiraLink.date))
    }

    /// Each project's Jira as the machine has it in force (`GET /projects/{id}/settings`, `jira.*`), by the
    /// project's id. One that can't be read keeps what was held for it. The repo's mapping adds its intake's facts.
    private func settings(of projects: [PlannerProject], keeping held: [UUID: JiraProjectSettings], mapping: [MachineJiraRepoMap]?) async -> [UUID: JiraProjectSettings] {
        let open = projects.filter { !$0.archived && $0.repo != nil }.compactMap { p in UUID(uuidString: p.id).map { ($0, p.id, p.repo) } }
        let read: [UUID: ProjectSettings] = (try? await ask { client in
            await withTaskGroup(of: (UUID, ProjectSettings)?.self) { group in
                for (id, wire, _) in open { group.addTask { (try? await client.projectSettings(wire).effective).map { (id, $0) } } }
                var got: [UUID: ProjectSettings] = [:]
                for await one in group { if let one { got[one.0] = one.1 } }
                return got
            }
        }) ?? [:]
        return open.reduce(into: [:]) { out, project in
            var one: JiraProjectSettings?
            if let settings = read[project.0] { one = Self.settings(settings) } else { one = held[project.0] }
            if var s = one, let map = mapping?.first(where: { $0.repo == project.2 }) {
                if let intake = map.intake {
                    s.intakeEverySecs = intake.everySecs
                    s.intakePolledAt = intake.lastPolledAt.flatMap(JiraLink.date)
                    s.intakeError = intake.error
                }
                if s.comments == nil { s.comments = map.comments }
                one = s
            }
            out[project.0] = one
        }
    }

    /// A project's Jira from its settings; nil while it names no Jira project.
    nonisolated static func settings(_ project: ProjectSettings) -> JiraProjectSettings? {
        guard let key = project.string("jira", "project"), !key.isEmpty else { return nil }
        var s = JiraProjectSettings(projectKey: key)
        s.site = project.string("jira", "site")
        s.intakeJQL = project.string("jira", "intake", "jql") ?? ""
        s.branch = project.string("jira", "branch") ?? JiraProjectSettings.defaultBranch
        s.comments = project.string("jira", "comments")
        for stage in JiraStage.allCases {
            if let state = JiraMachineStage.state(stage), let status = project.string("jira", "on", state) { s.setStatus(status, for: stage) }
        }
        return s
    }
}

// MARK: - What is asked of it

extension MachineJiraDomain: JiraMachine {
    var offline: String? {
        switch status {
        case .live: nil
        case .down(let why): why
        case .off, .connecting: down ?? JiraMachineWords.unreachable
        }
    }

    var gated: Bool {
        switch status {
        case .down: true
        case .connecting: down != nil
        case .live, .off: false
        }
    }

    func markSeen(_ at: Date) async throws {
        try await request { try await $0.jiraSeen(at: at) }
        // A mark never moves back.
        guard reads.seenAt.map({ at > $0 }) ?? true else { return }
        reads.seenAt = at
        tell()
    }

    func avatar(site: String, accountId: String) async throws -> Data? {
        guard !gated else { throw CancellationError() }
        // `ask` gives nil for an answer that came after the machine changed: not "no photo", so it throws.
        guard let answer = try await ask({ try await $0.jiraAvatar(site: site, accountId: accountId) }) else { throw CancellationError() }
        return answer
    }

    /// A question of the user's: refused in words while the machine can't be reached.
    private func request<T: Sendable>(_ what: (MachineClient) async throws -> T) async throws -> T {
        if let offline { throw JiraMachineRefusal(words: offline) }
        guard let answer = try await ask(what) else { throw JiraMachineRefusal(words: "The Harness went away; nothing was kept.") }
        return answer
    }

    func issue(_ ref: JiraRef) async throws -> JiraIssue { Self.issue(try await request { try await $0.jiraIssue(ref) }) }

    func search(_ text: String, site: String?) async throws -> [JiraIssue] {
        try await request { try await $0.jiraSearch(text, site: site) }.compactMap(Self.issue)
    }

    func transitions(_ ref: JiraRef) async throws -> [MachineJiraTransition] { try await request { try await $0.jiraTransitions(ref) } }

    func move(_ ref: JiraRef, transition: String, fields: [String: String], key: String) async throws -> JiraIssue {
        Self.issue(try await request { try await $0.jiraMove(ref, transition: transition, fields: fields.mapValues(WireValue.string), key: key) })
    }

    func comment(_ markdown: String, on ref: JiraRef, key: String) async throws {
        try await request { try await $0.jiraComment(markdown, on: ref, key: key) }
    }

    func issueTypes(site: String, project: String) async throws -> [String] {
        try await request { try await $0.jiraIssueTypes(site: site, project: project) }.filter { !$0.subtask }.map(\.name)
    }

    func create(_ issue: MachineJiraNewIssue, key: String) async throws -> JiraIssue {
        Self.issue(try await request { try await $0.jiraCreate(issue, key: key) })
    }

    func link(_ ref: JiraRef, ticket: UUID) async throws {
        _ = try await request { try await $0.jiraLink(ref, ticket: ticket.machineId) }
    }

    func unlink(ticket: UUID) async throws {
        _ = try await request { try await $0.jiraUnlink(ticket: ticket.machineId) }
    }

    func importIssue(_ ref: JiraRef, edit: JiraImportEdit, start: Bool, key: String) async throws -> JiraImported {
        let results = try await request { try await $0.jiraImport([ref], project: edit.projectId, key: key) }
        guard let result = results.first(where: { $0.ref.key == ref.key }) ?? results.first else { throw JiraMachineRefusal(words: "The Harness answered nothing about \(ref.key).") }
        guard let ticket = result.taskId.flatMap(UUID.init) else { throw JiraMachineRefusal(words: result.message ?? "The Harness made no ticket.") }
        let made = JiraImported(ticket: ticket, created: result.created)
        // One an open ticket already held is that ticket's: nothing of the sheet's is put on it.
        guard made.created else { return made }
        return await finish(made, edit: edit, start: start)
    }

    func finish(_ made: JiraImported, edit: JiraImportEdit, start: Bool) async -> JiraImported {
        var out = made
        out.problem = nil
        do {
            var ticket = try await request { try await $0.jiraFinish(ticket: made.ticket.machineId, edit) }
            name(&out, ticket)
            if start, !out.started {
                ticket = try await request { try await $0.start(ticket: made.ticket.machineId) }
                out.started = true
                name(&out, ticket)
            }
        } catch {
            out.problem = JiraMachineWords.words(error)
        }
        return out
    }

    private func name(_ made: inout JiraImported, _ ticket: MachineTicket) {
        if let number = ticket.number, let prefix = projects.first(where: { $0.id == ticket.plan.projectId })?.prefix { made.name = "\(prefix)-\(number)" }
        if ticket.column != .unknown { made.column = ticket.column.rawValue }
    }
}

extension UUID {
    /// As the machine writes a ticket's id.
    var machineId: String { uuidString.lowercased() }
}
#endif
