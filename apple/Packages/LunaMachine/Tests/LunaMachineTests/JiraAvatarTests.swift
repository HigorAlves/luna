import Foundation
import Testing
@testable import LunaMachine

@Suite struct JiraAvatarTests {
    private let site = "acme.atlassian.net", person = "712020:ab/c"

    @Test func theRequestIsAGetOnTheEscapedPath() async throws {
        let wire = Wire(200, "png")
        _ = try await wire.client.jiraAvatar(site: site, accountId: person)
        #expect(wire.last?.httpMethod == "GET")
        #expect(wire.last?.url?.absoluteString == "http://127.0.0.1:4318/jira/sites/acme.atlassian.net/people/712020:ab%2Fc/avatar")
        #expect(MachineClient.JiraPaths.avatar(site: site, accountId: person).encoded == "/jira/sites/acme.atlassian.net/people/712020:ab%2Fc/avatar")
    }

    @Test func aPhotoAnswersItsBytes() async throws {
        let data = try await Wire(200, "png").client.jiraAvatar(site: site, accountId: person)
        #expect(data == Data("png".utf8))
    }

    @Test func aPersonWithNoPhotoAnswersNil() async throws {
        let data = try await Wire(404, #"{"error":"not_found","message":"No photo."}"#).client.jiraAvatar(site: site, accountId: person)
        #expect(data == nil)
    }

    @Test func aFailureThrows() async {
        await #expect(throws: MachineError.self) {
            _ = try await Wire(502, #"{"error":"bad_gateway","message":"Jira did not answer."}"#).client.jiraAvatar(site: site, accountId: person)
        }
    }
}
