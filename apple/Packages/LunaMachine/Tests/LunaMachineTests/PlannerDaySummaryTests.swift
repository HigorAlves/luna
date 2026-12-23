import Foundation
import Testing
@testable import LunaMachine

/// A day's summary and a focus's start, as the machine writes them and as an older machine does not.
struct PlannerDaySummaryTests {
    private static let full = #"""
    {"day":"2026-12-23","timeZone":"America/Sao_Paulo","from":"2026-12-23T03:00:00.000Z","to":"2026-12-24T03:00:00.000Z",
     "plannedAt":"2026-12-23T11:00:00.000Z","shutDownAt":"2026-12-23T21:00:00.000Z",
     "tickets":[
       {"taskId":"t1","title":"Ship it","ended":{"state":"closed","at":"2026-12-23T15:00:00.000Z","archiveReason":null},
        "created":false,"focusSeconds":1500,"agentMs":90000,"agentUsd":1.25,"rolledIn":{"from":"2026-12-22","at":"2026-12-23T03:00:00.000Z"},"rolledOut":null},
       {"taskId":"t2","title":"Twice","ended":{"state":"archived","at":"2026-12-23T16:00:00.000Z","archiveReason":"cancelled"},
        "created":true,"focusSeconds":0,"agentMs":0,"agentUsd":0,"rolledIn":null,"rolledOut":{"onto":"2026-12-24","at":"2026-12-23T22:00:00.000Z"}}],
     "totals":{"closed":1,"archived":1,"focusSeconds":1500,"agentMs":90000,"agentUsd":1.25}}
    """#

    private func read(_ json: String) throws -> PlannerDaySummary {
        try JSONDecoder().decode(PlannerDaySummary.self, from: Data(json.utf8))
    }

    @Test func aDaysSummaryIsRead() throws {
        let day = try read(Self.full)
        #expect(day.day == "2026-12-23" && day.timeZone == "America/Sao_Paulo")
        #expect(day.from == "2026-12-23T03:00:00.000Z" && day.to == "2026-12-24T03:00:00.000Z")
        #expect(day.plannedAt == "2026-12-23T11:00:00.000Z" && day.shutDownAt == "2026-12-23T21:00:00.000Z")
        #expect(day.tickets.map(\.id) == ["t1", "t2"])
        let closed = day.tickets[0], archived = day.tickets[1]
        #expect(closed.ended == .init(state: "closed", at: "2026-12-23T15:00:00.000Z", archiveReason: nil))
        #expect(closed.focusSeconds == 1500 && closed.agentMs == 90000 && closed.agentUsd == 1.25 && !closed.created)
        #expect(closed.rolledIn == .init(from: "2026-12-22", at: "2026-12-23T03:00:00.000Z") && closed.rolledOut == nil)
        #expect(archived.ended?.state == "archived" && archived.ended?.archiveReason == "cancelled" && archived.created)
        #expect(archived.rolledOut == .init(onto: "2026-12-24", at: "2026-12-23T22:00:00.000Z") && archived.rolledIn == nil)
        #expect(day.totals == .init(closed: 1, archived: 1, focusSeconds: 1500, agentMs: 90000, agentUsd: 1.25))
    }

    @Test func aTicketItCannotReadIsDroppedAndTheRestStays() throws {
        let day = try read(#"""
        {"day":"2026-12-23","tickets":[{"title":"No id"},"junk",{"taskId":"t1","title":"Kept"}]}
        """#)
        #expect(day.tickets.map(\.taskId) == ["t1"])
    }

    @Test func aMissingFieldTakesItsDefault() throws {
        let day = try read(#"""
        {"day":"2026-12-23","timeZone":"UTC","from":"a","to":"b","tickets":[{"taskId":"t1","title":"T","ended":{"state":"closed"},"focusSeconds":"many"}]}
        """#)
        #expect(day.totals == .init(closed: 0, archived: 0, focusSeconds: 0, agentMs: 0, agentUsd: 0))
        #expect(day.plannedAt == nil && day.shutDownAt == nil)
        let ticket = day.tickets[0]
        #expect(ticket.rolledIn == nil && ticket.rolledOut == nil && !ticket.created)
        #expect(ticket.ended == nil, "an end with no time is no end")
        #expect(ticket.focusSeconds == 0 && ticket.agentMs == 0 && ticket.agentUsd == 0)
        #expect(try read("{}").tickets.isEmpty)
    }

    @Test func aFocusCarriesItsStart() throws {
        let with: PlannerFocus = try JSONDecoder().decode(PlannerFocus.self, from: Data(
            #"{"id":"f1","taskId":null,"day":"2026-12-23","seconds":1500,"at":"2026-12-23T10:25:00.000Z","startedAt":"2026-12-23T10:00:00.000Z"}"#.utf8))
        #expect(with.startedAt == "2026-12-23T10:00:00.000Z")
        let without: PlannerFocus = try JSONDecoder().decode(PlannerFocus.self, from: Data(
            #"{"id":"f1","taskId":null,"day":"2026-12-23","seconds":1500,"at":"2026-12-23T10:25:00.000Z"}"#.utf8))
        #expect(without.startedAt == nil)
        let made = PlannerFocus(id: "f2", taskId: nil, day: "2026-12-23", seconds: 60, at: "a")
        #expect(made.startedAt == nil)
        #expect(PlannerFocus(id: "f3", taskId: nil, day: "d", seconds: 1, at: "a", startedAt: "s").startedAt == "s")
    }

    @Test func theDayRouteIsPlural() {
        #expect(MachineClient.PlannerPaths.day("2026-12-23").encoded == "/planner/days/2026-12-23")
        #expect(MachineClient.PlannerPaths.item(.day, "2026-12-23").encoded == "/planner/day/2026-12-23")
    }

    @Test func aDayIsReadFromItsRoute() async throws {
        let wire = Wire(200, Self.full)
        let day = try await wire.client.plannerDay("2026-12-23")
        #expect("\(wire.last?.httpMethod ?? "") \(wire.last?.url?.path ?? "")" == "GET /planner/days/2026-12-23")
        #expect(day.tickets.count == 2)
    }

    @Test func anOlderMachineSaysUnsupported() async throws {
        let wire = Wire(404, #"{"error":"not_found","message":"no route"}"#)
        do {
            _ = try await wire.client.plannerDay("2026-12-23")
            Issue.record("a 404 must throw")
        } catch let error as MachineError {
            #expect(error.isUnsupported)
        }
    }
}
