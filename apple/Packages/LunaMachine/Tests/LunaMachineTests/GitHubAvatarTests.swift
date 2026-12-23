import Foundation
import Testing
@testable import LunaMachine

@Suite struct GitHubAvatarTests {
    @Test func theRequestIsAGetOnTheAvatarPath() async throws {
        let wire = Wire(200, "png")
        _ = try await wire.client.githubAvatar(login: "octocat")
        #expect(wire.last?.httpMethod == "GET")
        #expect(wire.last?.url?.absoluteString == "http://127.0.0.1:4318/github/people/octocat/avatar")
    }

    @Test func aBotLoginIsEncodedInThePath() {
        #expect(MachineClient.GitHubPaths.avatar(login: "dependabot[bot]").encoded == "/github/people/dependabot%5Bbot%5D/avatar")
    }

    @Test func aPhotoAnswersItsBytes() async throws {
        let data = try await Wire(200, "png").client.githubAvatar(login: "octocat")
        #expect(data == Data("png".utf8))
    }

    @Test func aPersonWithNoPhotoAnswersNil() async throws {
        let data = try await Wire(404, #"{"error":"no_avatar","message":"No photo."}"#).client.githubAvatar(login: "octocat")
        #expect(data == nil)
    }

    @Test func aFailureThrows() async {
        await #expect(throws: MachineError.self) {
            _ = try await Wire(502, #"{"error":"bad_gateway","message":"GitHub did not answer."}"#).client.githubAvatar(login: "octocat")
        }
    }
}
