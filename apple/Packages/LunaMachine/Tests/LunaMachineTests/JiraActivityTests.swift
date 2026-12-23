import Foundation
import Testing
@testable import LunaMachine

private func read<T: Decodable>(_ json: String, as type: T.Type = T.self) throws -> T { try JSONDecoder().decode(T.self, from: Data(json.utf8)) }

private final class Sent: MachineTransport, @unchecked Sendable {
    let status: Int, body: String
    private(set) var last: URLRequest?
    init(_ status: Int, _ body: String) { (self.status, self.body) = (status, body) }
    var client: MachineClient { MachineClient(transport: self, tokenPath: "/tmp/t", token: { "t" }) }
    var json: WireValue? { last?.httpBody.flatMap { try? JSONDecoder().decode(WireValue.self, from: $0) } }
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        last = request
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
    func lines(for request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<String, Error>) { throw URLError(.badURL) }
}

private let moved = #"""
{"id":"e41","at":"2026-12-01T10:00:00.000Z","site":"acme.atlassian.net","key":"PLAT-412","taskId":"t1","kind":"moved","by":"machine",
 "text":"Luna moved PLAT-412 from In progress to In review","short":"Luna moved it from In progress to In review","strong":"In review",
 "detail":"The PR is open.","quote":"looks fine","tone":"plain"}
"""#
private let outcome = #"""
{"id":"o7","at":"2026-12-01T09:00:00.000Z","site":null,"key":null,"taskId":null,"kind":"site_failed","by":"site","text":"acme.atlassian.net stopped answering",
 "short":"acme.atlassian.net stopped answering","strong":null,"detail":null,"quote":null,"tone":"bad"}
"""#
private let row = #"""
{"site":"acme.atlassian.net","key":"PLAT-412","url":"https://acme.atlassian.net/browse/PLAT-412","summary":"s","status":"In review","labels":[]
"""#

@Suite struct JiraActivityTests {
    @Test func anActivityPageReads() throws {
        let page: MachineJiraActivityPage = try read(#"{"items":[\#(moved),\#(outcome)],"cursor":"c2","seenAt":"2026-12-01T08:00:00.000Z"}"#)
        #expect(page.cursor == "c2" && page.seenAt == "2026-12-01T08:00:00.000Z" && page.items.map(\.id) == ["e41", "o7"])
        let first = page.items[0]
        #expect(first.kind == .moved && first.by == .machine && first.tone == .plain && first.taskId == "t1" && first.site == "acme.atlassian.net" && first.key == "PLAT-412")
        #expect(first.strong == "In review" && first.detail == "The PR is open." && first.quote == "looks fine" && first.short.hasPrefix("Luna moved it"))
        let second = page.items[1]
        #expect(second.kind == .siteFailed && second.by == .site && second.tone == .bad)
        #expect(second.site == nil && second.key == nil && second.taskId == nil && second.strong == nil && second.detail == nil && second.quote == nil)
    }

    @Test func aKindThisBuildDoesNotKnowIsUnknown() throws {
        let item: MachineJiraActivity = try read(#"{"id":"e1","at":"x","kind":"teleported","by":"aliens","text":"t","tone":"loud"}"#)
        #expect(item.kind == .unknown && item.by == .unknown && item.tone == .unknown)
        // A missing `short` is the text; a missing tone is plain.
        let bare: MachineJiraActivity = try read(#"{"id":"e1","at":"x","kind":"moved","by":"person","text":"t"}"#)
        #expect(bare.short == "t" && bare.tone == .plain)
    }

    @Test func anItemThatCannotBeReadIsDropped() throws {
        let page: MachineJiraActivityPage = try read(#"{"items":[\#(moved),{"oops":1}],"cursor":null,"seenAt":null}"#)
        #expect(page.items.count == 1 && page.cursor == nil && page.seenAt == nil)
        let empty: MachineJiraActivityPage = try read("{}")
        #expect(empty.items.isEmpty)
    }

    @Test func aRowCarriesItsTicketItsLastEventAndItsComments() throws {
        let json = row + #"""
        ,"assignee":{"id":"A1","name":"Higor"},"reporter":{"id":"A2"},
        "ticket":{"id":"t1","state":"running","stage":"Build","blocked":{"wanted":"Done","current":"In review","why":"No resolution","at":"2026-12-01T10:00:00.000Z"},"syncedAt":"2026-12-01T10:01:00.000Z"},
        "lastEvent":{"kind":"moved","by":"machine","text":"Luna moved it","strong":"In review","at":"2026-12-01T10:00:00.000Z","tone":"plain"},
        "commentCount":12,
        "lastComment":{"author":"Marta","authorId":"A3","at":"2026-12-01T09:00:00.000Z","mine":false,"excerpt":"Please check"}}
        """#
        let r: MachineJiraRow = try read(json)
        #expect(r.assignee == MachineJiraPerson(id: "A1", name: "Higor") && r.reporter?.id == "A2" && r.reporter?.name == nil)
        #expect(r.ticket?.id == "t1" && r.ticket?.state == "running" && r.ticket?.stage == "Build" && r.ticket?.syncedAt == "2026-12-01T10:01:00.000Z")
        #expect(r.ticket?.blocked?.wanted == "Done" && r.ticket?.blocked?.at == "2026-12-01T10:00:00.000Z")
        #expect(r.lastEvent?.kind == .moved && r.lastEvent?.strong == "In review" && r.lastEvent?.tone == .plain)
        #expect(r.commentCount == 12 && r.lastComment?.author == "Marta" && r.lastComment?.mine == false && r.lastComment?.excerpt == "Please check")
    }

    @Test func aRowOfAnOlderMachineReads() throws {
        let r: MachineJiraRow = try read(row + "}")
        #expect(r.assignee == nil && r.reporter == nil && r.ticket == nil && r.lastEvent == nil && r.commentCount == nil && r.lastComment == nil)
    }

    @Test func anIssueCarriesItsHistoryAndActivity() throws {
        let issue: MachineJiraIssue = try read(row + #"""
        ,"description":"d","comments":[],"components":["Notch"],
        "history":[{"at":"2026-12-01T09:00:00.000Z","author":"Marta Kato","authorId":"A3","field":"priority","from":"Low","to":"High","text":"Marta Kato set the priority to High","strong":"Marta Kato"},{"nope":1}],
        "activity":[\#(moved),{"oops":1}]}
        """#)
        #expect(issue.components == ["Notch"] && issue.history.count == 1 && issue.history[0].to == "High" && issue.history[0].strong == "Marta Kato")
        #expect(issue.activity.map(\.id) == ["e41"])
        let old: MachineJiraIssue = try read(row + #","description":"d","comments":[]}"#)
        #expect(old.components.isEmpty && old.history.isEmpty && old.activity.isEmpty)
    }

    @Test func aListSaysWhySiteFailed() throws {
        let failed: MachineJiraRead = try read(#"{"site":"acme.atlassian.net","error":"refused","problem":{"code":"unauthorized","message":"refused"},"readAt":null,"stale":true}"#)
        #expect(failed.problem?.message == "refused" && failed.problem?.code.rawValue == "unauthorized")
        let old: MachineJiraRead = try read(#"{"site":"a","error":null,"readAt":null,"stale":false}"#)
        #expect(old.problem == nil)
        let site: MachineJiraSite = try read(#"{"site":"acme.atlassian.net","url":"https://acme.atlassian.net"}"#)
        #expect(site.url == "https://acme.atlassian.net")
    }

    @Test func theMappingCarriesTheIntakesLastPoll() throws {
        let map: MachineJiraRepoMap = try read(#"""
        {"repo":"github.com/acme/app","site":"acme.atlassian.net","project":"PLAT","mapped":true,"problem":"no project","comments":"all",
         "intake":{"jql":"project = PLAT","everySecs":300,"lastPolledAt":"2026-12-01T10:00:00.000Z","error":"refused"},"on":{"done":"Done"}}
        """#)
        #expect(map.mapped && map.problem == "no project" && map.comments == "all" && map.on == ["done": "Done"])
        #expect(map.intake == MachineJiraRepoMap.Intake(jql: "project = PLAT", everySecs: 300, lastPolledAt: "2026-12-01T10:00:00.000Z", error: "refused"))
        let old: MachineJiraRepoMap = try read(#"{"repo":"r","site":null,"project":null}"#)
        #expect(!old.mapped && old.intake == nil && old.on.isEmpty && old.comments == nil && old.problem == nil)
        #expect(MachineJiraRepoMap(repo: "r", site: "s", project: "p").mapped == false)
    }

    @Test func theStreamSaysJiraActivity() {
        let data = #"{"type":"jira.activity","items":[\#(moved.replacingOccurrences(of: "\n", with: "")),{"oops":1}]}"#
        let message = StreamMessage.read(ServerSentEvent(event: "jira.activity", data: data))
        guard case .jiraActivity(let items) = message else { Issue.record("\(message)"); return }
        #expect(items.map(\.id) == ["e41"])
    }

    @Test func aBlockedLinkKeepsItsTime() throws {
        let jira: TicketCard.Jira = try read(#"{"key":"PLAT-1","syncedAt":"s","blocked":{"wanted":"Done","current":null,"why":"w","at":"a"}}"#)
        #expect(jira.syncedAt == "s" && jira.blocked?.at == "a")
        let old: TicketCard.Jira = try read(#"{"key":"PLAT-1","blocked":{"wanted":"Done","why":"w"}}"#)
        #expect(old.syncedAt == nil && old.blocked?.at == nil)
    }

    @Test func theSeenMarkIsPosted() async throws {
        let wire = Sent(204, "")
        try await wire.client.jiraSeen(at: Date(timeIntervalSince1970: 1_700_000_000.25))
        #expect(wire.last?.httpMethod == "POST" && wire.last?.url?.path() == "/jira/seen")
        guard case .object(let body)? = wire.json, case .string(let at)? = body["at"] else { Issue.record("no body"); return }
        #expect(at == "2023-11-14T22:13:20.250Z" && body.count == 1)

        let page = Sent(200, #"{"items":[],"cursor":null,"seenAt":null}"#)
        _ = try await page.client.jiraActivity(site: "acme.atlassian.net", since: nil, limit: 50, cursor: "c")
        #expect(page.last?.url?.path() == "/jira/activity" && page.last?.url?.query() == "cursor=c&limit=50&site=acme.atlassian.net")
    }
}
