import Foundation
import LunaMachine
import Testing
@testable import Luna
import LunaCore
import LunaDesign

/// Jira read and written by the machine, over `FakeMachine` speaking luna's shapes.
@MainActor
struct MachineJiraDomainTests {
    private let machine = FakeMachine()
    private let fake = FakeHost()
    private let acme = JiraRef(site: "acme.atlassian.net", key: "PLAT-412")

    private nonisolated static func row(_ key: String, site: String = "acme.atlassian.net", task: String? = nil, refused: String? = nil, assignee: String? = nil, extra: String = "") -> String {
        let reason = refused.map { "\"\($0)\"" } ?? "null"
        let who = assignee.map { "{\"id\":\"A1\",\"name\":\"\($0)\"}" } ?? "null"
        return #"{"id":"\#(site)/\#(key)","site":"\#(site)","key":"\#(key)","url":"https://\#(site)/browse/\#(key)","project":"PLAT","summary":"\#(key) words","status":"To Do","statusCategory":"new","issueType":"Bug","priority":"High","dueAt":null,"labels":["a"],"updated":"x","assignee":\#(who),"reporter":null,"taskId":\#(task.map { "\"\($0)\"" } ?? "null"),"actions":[{"id":"comment","allowed":\#(refused == nil),"reason":\#(reason),"confirm":null}]\#(extra)}"#
    }
    private nonisolated static func page(_ rows: [String], _ sites: String = #"{"site":"acme.atlassian.net","error":null,"problem":null,"readAt":"2026-12-01T10:00:00Z","stale":false}"#) -> String {
        #"{"issues":[\#(rows.joined(separator: ","))],"sites":[\#(sites)],"cursor":null}"#
    }
    private nonisolated static func site(_ name: String, problem: String = "null", backoff: String = "null") -> String {
        #"{"site":"\#(name)","url":"https://\#(name)","credential":"c-\#(name)","identity":{"accountId":"A1","displayName":"Higor","timeZone":"America/Sao_Paulo"},"tokenExpiresAt":"2026-12-12T00:00:00Z","polledAt":null,"error":null,"problem":\#(problem),"backoffUntil":\#(backoff)}"#
    }

    private nonisolated static let ticketId = "6f1b7e10-0000-4000-8000-000000000001"
    /// A row's ticket, its last event and its comments, as the machine writes them.
    private nonisolated static let rowFacts = ##","ticket":{"id":"6f1b7e10-0000-4000-8000-000000000001","state":"implementing","stage":"Build","blocked":{"wanted":"Done","current":"In review","why":"Jira refused","at":"2026-12-01T10:00:00Z"},"syncedAt":"2026-12-01T10:01:00Z"},"lastEvent":{"kind":"moved","by":"machine","text":"Luna moved it to In review","strong":"In review","at":"2026-12-01T10:02:00Z","tone":"plain"},"commentCount":3,"lastComment":{"author":"Jordan Reyes","authorId":"J1","at":"2026-12-01T10:03:00Z","mine":false,"excerpt":"Looks good"}"##
    private nonisolated static func activity(_ id: String, _ at: String, key: String? = "PLAT-412", short: String = "Luna moved it to In review") -> String {
        #"{"id":"\#(id)","at":"\#(at)","site":"acme.atlassian.net","key":\#(key.map { "\"\($0)\"" } ?? "null"),"taskId":null,"kind":"moved","by":"machine","text":"Luna moved \#(key ?? "it")","short":"\#(short)","strong":"In review","detail":null,"quote":null,"tone":"plain"}"#
    }
    private nonisolated static func entries(_ items: [String]) throws -> [MachineJiraActivity] {
        try JSONDecoder().decode([MachineJiraActivity].self, from: Data("[\(items.joined(separator: ","))]".utf8))
    }
    private nonisolated static func status(_ sites: String...) -> String { #"{"configured":true,"site":null,"tokenExpiresAt":null,"error":null,"sites":[\#(sites.joined(separator: ","))]}"# }

    /// `activity: false` is an older machine: it has neither route and answers 404.
    private func script(sites: String = status(site("acme.atlassian.net")), activity: Bool = true) {
        if activity {
            machine.answer("GET /jira/activity", 200, #"{"items":[\#(Self.activity("e2", "2026-12-01T10:02:00.000Z")),\#(Self.activity("e1", "2026-12-01T09:50:00.000Z", key: nil, short: "acme is back"))],"cursor":null,"seenAt":"2026-12-01T09:00:00.000Z"}"#)
            machine.answer("GET /jira/mapping", 200, #"{"items":[{"repo":"github.com/acme/app","site":"acme.atlassian.net","project":"PLAT","mapped":true,"intake":{"jql":"project = PLAT","everySecs":900,"lastPolledAt":"2026-12-01T09:55:00Z","error":"The JQL was refused"},"on":{},"comments":"gates"}]}"#)
        }
        machine.answer("GET /health", 200, #"{"ok":true,"instanceId":"i1"}"#)
        machine.answer("GET /tasks", 200, "[]")
                machine.answer("GET /jira/status", 200, sites)
        machine.respond("GET /jira/issues") { call in
            switch call.query["view"] {
            case "mine": (200, Self.page([Self.row("PLAT-412", task: "6F1B7E10-0000-4000-8000-000000000001"), Self.row("PLAT-1", refused: "acme is limiting")]))
            case "done": (200, Self.page([Self.row("PLAT-9")]))
            default: (200, Self.page([Self.row("PLAT-50")]))
            }
        }
        machine.answer("GET /projects/6f1b7e10-0000-4000-8000-0000000000aa/settings", 200, #"{"rev":1,"source":"person","importedAt":null,"values":{},"effective":{"jira":{"site":"acme.atlassian.net","project":"PLAT","intake":{"jql":"project = PLAT"},"on":{"implementing":"In Progress","awaiting_approval":"Ready"},"comments":"gates","branch":"{type}/{key}-{slug}"}},"secrets":[]}"#)
        machine.answer("GET /planner/project", 200, #"{"items":[{"id":"6f1b7e10-0000-4000-8000-0000000000aa","seq":1,"name":"app","prefix":"LUNA","repo":"github.com/acme/app"}],"seq":1}"#)
    }

    private func make() -> (MachineConnection, MachineJiraDomain) {
        let c = MachineConnection(client: MachineClient(transport: machine, tokens: fake.tokens), isTestHost: false, host: fake.host, running: { _ in [] },
                                  workspace: NotificationCenter(), now: { [fake] in fake.now }, pause: { _ in try await Task.sleep(for: .milliseconds(5)) })
        let d = MachineJiraDomain(link: c.link, now: { [fake] in fake.now }, pause: { _ in })
        c.register(d)
        return (c, d)
    }

    private func started(_ what: (MachineConnection, MachineJiraDomain) async throws -> Void) async rethrows {
        let (c, d) = make()
        c.configurationChanged()
        await eventually("live") { d.status == .live }
        try await what(c, d)
        fake.on = false
        c.configurationChanged()
    }

    // MARK: Reading

    @Test func everySiteIsReadAndEachIssueSaysWhoseItIs() async {
        script()
        await started { _, d in
            let r = d.reads
            #expect(r.assigned.map(\.id) == ["acme.atlassian.net/PLAT-412", "acme.atlassian.net/PLAT-1"] && r.doneThisWeek.count == 1 && r.intake.count == 1)
            #expect(r.assigned[0].ticketId == UUID(uuidString: "6F1B7E10-0000-4000-8000-000000000001") && r.assigned[1].off["comment"] == "acme is limiting")
            #expect(r.sites.map(\.site) == ["acme.atlassian.net"] && r.sites[0].account?.timeZone == "America/Sao_Paulo" && r.sites[0].tokenExpires != nil)
            let p = try? #require(r.projects[UUID(uuidString: "6f1b7e10-0000-4000-8000-0000000000aa")!])
            #expect(p?.projectKey == "PLAT" && p?.site == "acme.atlassian.net" && p?.status(for: .build) == "In Progress" && p?.status(for: .approved) == "Ready" && p?.intakeJQL == "project = PLAT" && p?.branch == "{type}/{key}-{slug}")
        }
    }

    @Test func whatItReadsIsTheStores() async {
        script()
        let store = JiraStore()
        let (c, d) = make()
        d.onReads = { store.take($0) }
        c.configurationChanged()
        await eventually("connected") { store.state == .connected && store.assigned.count == 2 }
        #expect(store.lastRead == fake.now && store.canRead)
        machine.fail("GET /health", .cannotConnectToHost)
        machine.drop()
        await eventually("down") { if case .failed(let why) = store.state { why.contains("isn't running") } else { false } }
        #expect(store.assigned.count == 2, "what was read stays")
        machine.fail("GET /health", nil)
        fake.on = false
        c.configurationChanged()
        store.forget()
        #expect(store.assigned.isEmpty && !store.canRead, "off, nothing of it is kept")
    }

    /// One that fails says so, and its rows and the other's stay.
    @Test func aSiteThatFailsBlanksNoOther() async {
        script(sites: Self.status(Self.site("acme.atlassian.net"), Self.site("home.atlassian.net", problem: #"{"code":"unauthorized","message":"home refused the token"}"#)))
        machine.respond("GET /jira/issues") { _ in
            (200, Self.page([Self.row("PLAT-412"), Self.row("PLAT-412", site: "home.atlassian.net")],
                            #"{"site":"acme.atlassian.net","error":null,"problem":null,"readAt":"x","stale":false},{"site":"home.atlassian.net","error":"home refused the token","problem":null,"readAt":null,"stale":true}"#))
        }
        await started { _, d in
            #expect(Set(d.reads.assigned.map(\.id)).count == 2 && d.reads.mixes)
            #expect(d.reads.sites.map(\.problem) == [nil, "home refused the token"] && d.reads.sites[1].isRefused)
        }
    }

    @Test func noSiteIsNotSetUpAndAsksForNoList() async {
        script(sites: #"{"configured":false,"site":null,"tokenExpiresAt":null,"error":null,"sites":[]}"#)
        var last: JiraMachineReads?
        let (c, d) = make()
        d.onReads = { last = $0 }
        c.configurationChanged()
        await eventually("live") { d.status == .live }
        #expect(last?.state == .notSetUp && machine.count("GET /jira/issues") == 0)
        fake.on = false
        c.configurationChanged()
    }

    @Test func aWordOfTheMachinesReadsItAgainOnce() async {
        script()
        await started { _, d in
            let before = machine.count("GET /jira/status")
            machine.changed(.jira, #""site":"acme.atlassian.net""#)
            machine.changed(.settings, #""area":"jira","rev":2"#)
            machine.changed(.settings, #""area":"inbox","rev":2"#)
            await eventually("again") { machine.count("GET /jira/status") > before }
            try? await Task.sleep(for: .milliseconds(80))
            #expect(machine.count("GET /jira/status") <= before + 2)
        }
    }

    @Test func aPingReadsYourIssuesOnceTheyAreFiveMinutesOld() async {
        script()
        await started { _, d in
            let before = machine.count("GET /jira/status")
            await d.pinged()
            #expect(machine.count("GET /jira/status") == before)
            fake.now += 301
            await d.pinged()
            #expect(machine.count("GET /jira/status") == before + 1 && d.reads.readAt == fake.now)
        }
    }

    /// A read again that fails leaves the list and says why.
    @Test func aReadAgainThatFailsKeepsTheList() async {
        script()
        await started { _, d in
            var last: JiraMachineReads?
            d.onReads = { last = $0 }
            machine.answer("GET /jira/status", 502, #"{"error":"jira_failed","message":"Jira answered 500"}"#)
            await d.refresh()
            #expect(d.reads.assigned.count == 2 && last?.state == .failed("Jira answered 500"))
            script()
            await d.refresh()
            #expect(last?.state == .connected)
        }
    }

    @Test func aProjectsWordChangedReadsItsJiraAgain() async {
        script()
        await started { _, d in
            let before = machine.count("GET /projects/6f1b7e10-0000-4000-8000-0000000000aa/settings")
            machine.changed(.project, #""id":"6f1b7e10-0000-4000-8000-0000000000aa""#)
            await eventually("again") { machine.count("GET /projects/6f1b7e10-0000-4000-8000-0000000000aa/settings") > before }
        }
    }

    private static let seen = JiraLink.date("2026-12-01T09:00:00.000Z")

    @Test func theActivityAndTheSeenMarkAreRead() async {
        script()
        await started { _, d in
            let r = d.reads
            #expect(r.keepsActivity && r.activity.map(\.id) == ["e2", "e1"] && r.seenAt == Self.seen)
            #expect(r.activity[0].issueId == "acme.atlassian.net/PLAT-412" && r.activity[0].kind == .moved && r.activity[0].by == .machine)
            #expect(r.activity[0].short == "Luna moved it to In review" && r.activity[0].strong == "In review" && r.activity[1].issueId == nil)
            #expect(machine.last("GET /jira/activity")?.query["limit"] == "100")
        }
    }

    @Test func anOlderMachineHasNoActivityAndNothingElseChanges() async {
        script(activity: false)
        await started { _, d in
            let r = d.reads
            #expect(!r.keepsActivity && r.activity.isEmpty && r.seenAt == nil)
            #expect(r.assigned.count == 2)
            #expect(r.doneThisWeek.count == 1)
            #expect(r.intake.count == 1)
            let p = r.projects[UUID(uuidString: "6f1b7e10-0000-4000-8000-0000000000aa")!]
            #expect(p?.projectKey == "PLAT" && p?.intakeEverySecs == nil && p?.intakePolledAt == nil && p?.intakeError == nil && p?.comments == "gates")
        }
    }

    @Test func aRowCarriesItsTicketItsLastEventAndItsComments() async throws {
        script()
        machine.respond("GET /jira/issues") { _ in (200, Self.page([Self.row("PLAT-412", task: Self.ticketId, assignee: "Higor", extra: Self.rowFacts), Self.row("PLAT-1")])) }
        let whole = String(Self.row("PLAT-412", extra: Self.rowFacts).dropLast())
            + #","description":"d","components":["api"],"comments":[],"history":[{"at":"2026-12-01T09:30:00Z","author":"Jordan","authorId":"J1","field":"status","from":"To Do","to":"In Progress","text":"Jordan moved it from To Do to In Progress","strong":"In Progress"},{"at":"nope","author":"x","field":"status","text":"x"}],"activity":[\#(Self.activity("e2", "2026-12-01T10:02:00.000Z"))]}"#
        machine.answer("GET /jira/issues/acme.atlassian.net/PLAT-412", 200, whole)
        try await started { _, d in
            let row = d.reads.assigned[0]
            #expect(row.assignee == "Higor" && d.reads.assigned[1].assignee == nil && d.reads.assigned[1].ticketFacts == nil && d.reads.assigned[1].lastEvent == nil)
            #expect(row.ticketFacts == JiraTicketFacts(taskId: UUID(uuidString: Self.ticketId), state: "implementing", stage: .build,
                                                       blocked: JiraLink.Block(wanted: "Done", current: "In review", why: "Jira refused", at: "2026-12-01T10:00:00Z"),
                                                       syncedAt: JiraLink.date("2026-12-01T10:01:00Z")))
            #expect(row.lastEvent == JiraEventFact(kind: .moved, by: .machine, text: "Luna moved it to In review", strong: "In review", at: JiraLink.date("2026-12-01T10:02:00Z")!, tone: .plain))
            #expect(row.commentFacts == JiraCommentFacts(count: 3, last: .init(author: "Jordan Reyes", authorId: "J1", at: JiraLink.date("2026-12-01T10:03:00Z")!, mine: false, excerpt: "Looks good")))
            let read = try await d.issue(acme)
            #expect(read.history.map(\.text) == ["Jordan moved it from To Do to In Progress"] && read.history[0].strong == "In Progress" && read.activity.map(\.id) == ["e2"])
        }
    }

    @Test func aSitesProblemCodeAndBackoffAreKept() async {
        let limited = #"{"code":"rate_limited","message":"acme is limiting"}"#
        script(sites: Self.status(Self.site("acme.atlassian.net", problem: limited, backoff: #""2026-12-01T10:30:00Z""#), Self.site("home.atlassian.net")))
        machine.respond("GET /jira/issues") { _ in
            (200, Self.page([Self.row("PLAT-412")],
                            #"{"site":"acme.atlassian.net","error":null,"problem":null,"readAt":"2026-12-01T10:00:00Z","stale":false},{"site":"home.atlassian.net","error":"home refused the token","problem":{"code":"unauthorized","message":"home refused the token"},"readAt":null,"stale":true}"#))
        }
        await started { _, d in
            let acme = d.reads.sites[0], home = d.reads.sites[1]
            #expect(acme.url == "https://acme.atlassian.net" && acme.problemCode == "rate_limited" && acme.backoffUntil == JiraLink.date("2026-12-01T10:30:00Z"))
            #expect(home.problemCode == "unauthorized" && home.problem == "home refused the token" && home.backoffUntil == nil)
        }
    }

    @Test func theMappingsIntakeLandsOnItsProject() async {
        script()
        await started { _, d in
            let p = d.reads.projects[UUID(uuidString: "6f1b7e10-0000-4000-8000-0000000000aa")!]
            #expect(p?.intakeEverySecs == 900 && p?.intakePolledAt == JiraLink.date("2026-12-01T09:55:00Z") && p?.intakeError == "The JQL was refused" && p?.comments == "gates")
        }
    }

    @Test func anActivityMessageComesFirstAndMovesTheRowsLine() async throws {
        script()
        machine.respond("GET /jira/issues") { _ in (200, Self.page([Self.row("PLAT-412", extra: Self.rowFacts), Self.row("PLAT-1")])) }
        let news = try Self.entries([
            Self.activity("e3", "2026-12-01T08:00:00.000Z", short: "Luna moved it long ago"),
            Self.activity("e2", "2026-12-01T10:02:00.000Z"),
            Self.activity("e4", "2026-12-01T10:30:00.000Z", short: "Luna moved it to Done"),
            Self.activity("e5", "2026-12-01T10:31:00.000Z", key: "PLAT-1", short: "Luna linked it"),
            Self.activity("e6", "2026-12-01T10:32:00.000Z", key: nil, short: "acme failed"),
        ])
        try await started { _, d in
            var told: JiraMachineReads?
            d.onReads = { told = $0 }
            d.heard(.jiraActivity(news))
            #expect(d.reads.activity.map(\.id) == ["e3", "e2", "e4", "e5", "e6", "e1"] && d.reads.keepsActivity && told?.activity.count == 6)
            #expect(d.reads.assigned[0].lastEvent?.text == "Luna moved it to Done", "the newest of them, not the last in the message")
            #expect(d.reads.assigned[1].lastEvent?.text == "Luna linked it")
            let many = try Self.entries((0..<250).map { Self.activity("n\($0)", "2026-12-02T10:00:00.000Z") })
            d.heard(.jiraActivity(many))
            #expect(d.reads.activity.count == 200 && d.reads.activity[0].id == "n0")
        }
    }

    @Test func markSeenPostsAndNeverMovesBack() async throws {
        script()
        machine.answer("POST /jira/seen", 204, "")
        try await started { _, d in
            let later = try #require(JiraLink.date("2026-12-02T10:00:00.000Z"))
            try await d.markSeen(later)
            #expect(machine.last("POST /jira/seen")?.json == ["at": "2026-12-02T10:00:00.000Z"] && d.reads.seenAt == later)
            try await d.markSeen(later - 3600)
            #expect(machine.count("POST /jira/seen") == 2 && d.reads.seenAt == later)
        }
    }

    @Test func markSeenOfflineIsRefusedInWords() async {
        script()
        machine.answer("POST /jira/seen", 204, "")
        let (c, d) = make()
        c.configurationChanged()
        await eventually("live") { d.status == .live }
        machine.fail("GET /health", .cannotConnectToHost)
        machine.drop()
        await eventually("down") { if case .down = d.status { true } else { false } }
        await #expect(throws: JiraMachineRefusal.self) { try await d.markSeen(Date()) }
        #expect(machine.count("POST /jira/seen") == 0 && d.offline?.contains("isn't running") == true)
        machine.fail("GET /health", nil)
        fake.on = false
        c.configurationChanged()
    }

    @Test func gatedWhenDownOrTryingAgainAfterAFailure() {
        let (c, d) = make()
        d.statusChanged(.connecting)
        #expect(!d.gated, "the first try is not a failure")
        d.statusChanged(.down("The Harness isn't running."))
        #expect(d.gated)
        d.statusChanged(.connecting)
        #expect(d.gated, "trying again keeps the page")
        d.statusChanged(.live)
        #expect(!d.gated)
        withExtendedLifetime(c) {}
    }

    @Test func aMoveIsOnTheRowAtOnce() {
        func issue(_ key: String, status: String, facts: Bool) -> JiraIssue {
            var i = JiraIssue(key: key, url: "u", summary: "s", description: "", status: status, site: "acme.atlassian.net", isWhole: false)
            if facts {
                i.ticketFacts = JiraTicketFacts(taskId: nil, state: "implementing", stage: .build, blocked: nil, syncedAt: nil)
                i.lastEvent = JiraEventFact(kind: .moved, by: .machine, text: "t", strong: nil, at: Date(timeIntervalSince1970: 1), tone: .plain)
                i.commentFacts = JiraCommentFacts(count: 2, last: nil)
            }
            return i
        }
        let store = JiraStore()
        store.preview(JiraMachineReads(assigned: [issue("PLAT-1", status: "To Do", facts: true), issue("PLAT-2", status: "To Do", facts: false)],
                                       doneThisWeek: [issue("PLAT-1", status: "To Do", facts: true)], intake: [issue("PLAT-1", status: "To Do", facts: true)], state: .connected))
        store.took(issue("PLAT-1", status: "In review", facts: false))
        #expect(store.assigned.map(\.status) == ["In review", "To Do"] && store.doneThisWeek[0].status == "In review" && store.machineReads?.intake[0].status == "In review")
        #expect(store.assigned[0].ticketFacts?.state == "implementing" && store.assigned[0].lastEvent?.text == "t" && store.assigned[0].commentFacts?.count == 2, "the row's facts stay")
        #expect(store.machineReads?.assigned[0].status == "In review")
        var own = issue("PLAT-1", status: "Done", facts: true)
        own.commentFacts = JiraCommentFacts(count: 5, last: nil)
        store.took(own)
        #expect(store.assigned[0].commentFacts?.count == 5, "its own facts win")
        store.took(issue("PLAT-9", status: "Done", facts: false))
        #expect(store.assigned.count == 2 && store.doneThisWeek.count == 1)
    }

    // MARK: Writing

    @Test func eachWriteNamesItsSiteAndCarriesItsKey() async throws {
        script()
        machine.answer("POST /jira/issues/acme.atlassian.net/PLAT-412/comments", 201, #"{"id":"1","url":"u"}"#)
        machine.answer("POST /jira/issues/acme.atlassian.net/PLAT-412/transitions", 200, String(Self.row("PLAT-412").dropLast()) + #","description":"d","components":[],"comments":[]}"#)
        machine.answer("POST /tasks/6f1b7e10-0000-4000-8000-000000000001/jira", 200, #"{"id":"t","title":"x","state":"draft"}"#)
        try await started { _, d in
            try await d.comment("seen", on: acme, key: "k1")
            #expect(machine.last("POST /jira/issues/acme.atlassian.net/PLAT-412/comments")?.headers["Idempotency-Key"] == "k1")
            let moved = try await d.move(acme, transition: "31", fields: ["resolution": "Fixed"], key: "k2")
            #expect(moved.id == acme.id && moved.description == "d")
            try await d.link(acme, ticket: UUID(uuidString: "6F1B7E10-0000-4000-8000-000000000001")!)
            #expect(machine.last("POST /tasks/6f1b7e10-0000-4000-8000-000000000001/jira")?.json == ["key": "PLAT-412", "site": "acme.atlassian.net"])
        }
    }

    /// Nothing is queued: what can't be sent is refused in words, and nothing goes when the machine is back.
    @Test func offlineNothingIsSentNorKept() async {
        script()
        let (c, d) = make()
        c.configurationChanged()
        await eventually("live") { d.status == .live }
        machine.fail("GET /health", .cannotConnectToHost)
        machine.drop()
        await eventually("down") { if case .down = d.status { true } else { false } }
        let sent = machine.count("POST /jira/issues/acme.atlassian.net/PLAT-412/comments")
        await #expect(throws: JiraMachineRefusal.self) { try await d.comment("late", on: acme, key: "k") }
        #expect(d.offline?.contains("isn't running") == true)
        machine.fail("GET /health", nil)
        await eventually("back") { d.status == .live }
        #expect(machine.count("POST /jira/issues/acme.atlassian.net/PLAT-412/comments") == sent)
        fake.on = false
        c.configurationChanged()
    }

    @Test func theMachinesRefusalsAreSaidInItsWords() async {
        script()
        machine.refuse("POST /jira/issues", 409, "site_required", message: "several Jira sites are configured: name one")
        machine.refuse("POST /jira/issues/acme.atlassian.net/PLAT-412/comments", 409, "idempotency_pending", message: "it may have been sent")
        await started { _, d in
            do { _ = try await d.create(MachineJiraNewIssue(site: "a", project: "P", issueType: "Task", summary: "s", description: ""), key: "k"); Issue.record("made") }
            catch { #expect(JiraMachineWords.words(error) == "several Jira sites are configured: name one") }
            do { try await d.comment("x", on: acme, key: "k"); Issue.record("sent") } catch { #expect(JiraMachineWords.mayHaveGone(error)) }
        }
    }

    // MARK: Import

    private let edit = JiraImportEdit(title: "Mine", description: "d", criteria: [])

    @Test func anImportMakesTheTicketThenPutsTheSheetOnItThenStarts() async throws {
        script()
        machine.answer("POST /jira/import", 201, #"{"results":[{"site":"acme.atlassian.net","key":"PLAT-412","ok":true,"taskId":"6f1b7e10-0000-4000-8000-000000000001","created":true,"start":null}]}"#)
        let at = "/tasks/6f1b7e10-0000-4000-8000-000000000001"
        machine.answer("GET \(at)", 200, #"{"task":{"id":"t","title":"PLAT-412 words","description":"d","state":"draft","column":"Intake","number":52,"projectId":"6f1b7e10-0000-4000-8000-0000000000aa","seq":3}}"#)
        machine.answer("PATCH \(at)", 200, #"{"id":"t","title":"Mine","description":"d","state":"draft","column":"Intake","number":52,"projectId":"6f1b7e10-0000-4000-8000-0000000000aa","seq":4}"#)
        machine.answer("POST \(at)/start", 200, #"{"id":"t","title":"Mine","state":"triage","column":"Triage","number":52,"projectId":"6f1b7e10-0000-4000-8000-0000000000aa","seq":5}"#)
        try await started { _, d in
            let made = try await d.importIssue(acme, edit: edit, start: true, key: "k")
            #expect(made.created && made.started && made.name == "LUNA-52" && made.column == "Triage" && made.problem == nil)
            #expect(machine.last("PATCH \(at)")?.json == ["title": "Mine"] && machine.last("POST /jira/import")?.headers["Idempotency-Key"] == "k")
        }
    }

    /// The ticket is there: what didn't go is said, and only that is tried again.
    @Test func editsTheMachineRefusedAreSaidAndTriedAgainAlone() async throws {
        script()
        machine.answer("POST /jira/import", 201, #"{"results":[{"site":"acme.atlassian.net","key":"PLAT-412","ok":true,"taskId":"6f1b7e10-0000-4000-8000-000000000001","created":true,"start":null}]}"#)
        let at = "/tasks/6f1b7e10-0000-4000-8000-000000000001"
        machine.answer("GET \(at)", 200, #"{"task":{"id":"t","title":"PLAT-412 words","description":"d","state":"draft","column":"Intake","number":52,"seq":3}}"#)
        machine.refuse("PATCH \(at)", 409, "stale_seq", message: "the title changed")
        try await started { _, d in
            let made = try await d.importIssue(acme, edit: edit, start: true, key: "k")
            #expect(made.problem == "the title changed" && !made.started)
            machine.answer("PATCH \(at)", 200, #"{"id":"t","title":"Mine","state":"draft","column":"Intake","number":52,"seq":4}"#)
            machine.answer("POST \(at)/start", 200, #"{"id":"t","title":"Mine","state":"triage","column":"Triage","number":52,"seq":5}"#)
            let again = await d.finish(made, edit: edit, start: true)
            #expect(again.problem == nil && again.started && machine.count("POST /jira/import") == 1)
        }
    }

    @Test func anIssueAnOpenTicketHoldsIsThatTicketsAndNothingOfTheSheetsIsPutOnIt() async throws {
        script()
        machine.answer("POST /jira/import", 201, #"{"results":[{"site":"acme.atlassian.net","key":"PLAT-412","ok":true,"taskId":"6f1b7e10-0000-4000-8000-000000000001","created":false,"start":null}]}"#)
        try await started { _, d in
            let made = try await d.importIssue(acme, edit: edit, start: true, key: "k")
            #expect(!made.created && !made.started && !machine.requests.contains { $0.hasPrefix("PATCH /tasks") || $0.hasSuffix("/start") })
        }
    }

    @Test func anIssueTheMachineCouldntImportIsSaid() async {
        script()
        machine.answer("POST /jira/import", 201, #"{"results":[{"site":"acme.atlassian.net","key":"PLAT-412","ok":false,"error":"no_issue","message":"Jira has no issue PLAT-412"}]}"#)
        await started { _, d in
            do { _ = try await d.importIssue(acme, edit: edit, start: false, key: "k"); Issue.record("made") }
            catch { #expect(JiraMachineWords.words(error) == "Jira has no issue PLAT-412") }
        }
    }
}

/// Why a comment can't be posted: no machine, the machine's reason, else the issue's own.
@MainActor
struct JiraCommentOffTests {
    @Test func noMachineTheMachinesReasonThenTheIssuesOwn() {
        #expect(JiraMachineWords.commentOff(machine: nil, issue: nil) == "Off: the Harness is offline")
        let machine = StubJiraMachine()
        #expect(JiraMachineWords.commentOff(machine: machine, issue: nil) == nil)
        #expect(JiraMachineWords.commentOff(machine: machine, issue: "Jira doesn't let you comment here.") == "Off: jira doesn't let you comment here")
        machine.offline = "The Harness isn't running."
        #expect(JiraMachineWords.commentOff(machine: machine, issue: "Jira doesn't let you comment here.") == "Off: the Harness isn't running")
    }
}
