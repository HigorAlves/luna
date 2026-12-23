import Testing
import AppKit
import LunaMachine
@testable import Luna

@MainActor
private final class AvatarMachine: JiraMachine {
    var offline: String?
    var gated = false
    var photo: Data?
    /// Makes the read fail, as a machine that changed under it does.
    var failing = false
    var asked: [String] = []
    /// Lets a test hold an answer back so a second load meets the first.
    var pause = false

    func refresh() async {}
    func issue(_ ref: JiraRef) async throws -> JiraIssue { throw CancellationError() }
    func search(_ text: String, site: String?) async throws -> [JiraIssue] { [] }
    func transitions(_ ref: JiraRef) async throws -> [MachineJiraTransition] { [] }
    func move(_ ref: JiraRef, transition: String, fields: [String: String], key: String) async throws -> JiraIssue { throw CancellationError() }
    func comment(_ markdown: String, on ref: JiraRef, key: String) async throws {}
    func issueTypes(site: String, project: String) async throws -> [String] { [] }
    func create(_ issue: MachineJiraNewIssue, key: String) async throws -> JiraIssue { throw CancellationError() }
    func link(_ ref: JiraRef, ticket: UUID) async throws {}
    func unlink(ticket: UUID) async throws {}
    func importIssue(_ ref: JiraRef, edit: JiraImportEdit, start: Bool, key: String) async throws -> JiraImported { throw CancellationError() }
    func finish(_ made: JiraImported, edit: JiraImportEdit, start: Bool) async -> JiraImported { made }

    func avatar(site: String, accountId: String) async throws -> Data? {
        asked.append("\(site)/\(accountId)")
        if pause { for _ in 0..<5 { await Task.yield() } }
        // A network read throws when its task is cancelled, as this one does.
        try Task.checkCancellation()
        if failing { throw CancellationError() }
        return photo
    }
}

@MainActor
private final class Clock {
    var now = Date(timeIntervalSince1970: 1_000)
}

@MainActor
@Suite struct JiraAvatarsTests {
    static let site = "acme.atlassian.net"

    static var png: Data {
        let image = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { rect in
            NSColor.red.setFill()
            rect.fill()
            return true
        }
        let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
        return rep.representation(using: .png, properties: [:])!
    }

    private func make(_ machine: AvatarMachine, now: @escaping @MainActor () -> Date = { Date() }) -> JiraAvatars {
        JiraAvatars(machine: { machine }, now: now)
    }

    @Test func aLoadedPhotoIsKeptAndAskedOnce() async {
        let machine = AvatarMachine()
        machine.photo = Self.png
        let avatars = make(machine)
        await avatars.load(site: Self.site, accountId: "J1")
        await avatars.load(site: Self.site, accountId: "J1")
        #expect(avatars.image(site: Self.site, accountId: "J1") != nil)
        #expect(machine.asked == ["acme.atlassian.net/J1"])
    }

    @Test func twoLoadsAtOnceAskOnce() async {
        let machine = AvatarMachine()
        machine.photo = Self.png
        machine.pause = true
        let avatars = make(machine)
        async let first: Void = avatars.load(site: Self.site, accountId: "J1")
        async let second: Void = avatars.load(site: Self.site, accountId: "J1")
        _ = await (first, second)
        #expect(machine.asked.count == 1)
        #expect(avatars.image(site: Self.site, accountId: "J1") != nil)
    }

    @Test func aFailedReadIsAskedAgainAfterThirtySecondsAndRestsAfterThreeTries() async {
        let machine = AvatarMachine()
        machine.failing = true
        let clock = Clock()
        let avatars = make(machine, now: { clock.now })
        await avatars.load(site: Self.site, accountId: "J1")
        clock.now += 29
        await avatars.load(site: Self.site, accountId: "J1")
        #expect(machine.asked.count == 1)
        clock.now += 2
        await avatars.load(site: Self.site, accountId: "J1")
        clock.now += 31
        await avatars.load(site: Self.site, accountId: "J1")
        #expect(machine.asked.count == 3)
        clock.now += 31
        await avatars.load(site: Self.site, accountId: "J1")
        #expect(machine.asked.count == 3, "three failed reads in a row rest ten minutes")
        clock.now += 600
        machine.failing = false
        machine.photo = Self.png
        await avatars.load(site: Self.site, accountId: "J1")
        #expect(avatars.image(site: Self.site, accountId: "J1") != nil)
    }

    @Test func aRowThatStopsWaitingLeavesTheReadToFinish() async {
        let machine = AvatarMachine()
        machine.photo = Self.png
        machine.pause = true
        let avatars = make(machine)
        let row = Task { await avatars.load(site: Self.site, accountId: "J1") }
        await Task.yield()
        row.cancel()
        await avatars.load(site: Self.site, accountId: "J1")
        #expect(machine.asked.count == 1)
        #expect(avatars.image(site: Self.site, accountId: "J1") != nil)
    }

    @Test func aPersonWithNoPhotoIsNotAskedAgainForTenMinutes() async {
        let machine = AvatarMachine()
        let clock = Clock()
        let avatars = make(machine, now: { clock.now })
        await avatars.load(site: Self.site, accountId: "J1")
        clock.now += 599
        await avatars.load(site: Self.site, accountId: "J1")
        #expect(machine.asked.count == 1)
        #expect(avatars.image(site: Self.site, accountId: "J1") == nil)
        clock.now += 2
        machine.photo = Self.png
        await avatars.load(site: Self.site, accountId: "J1")
        #expect(machine.asked.count == 2)
        #expect(avatars.image(site: Self.site, accountId: "J1") != nil)
    }

    @Test func bytesThatAreNoImageCountAsAFailure() async {
        let machine = AvatarMachine()
        machine.photo = Data("not an image".utf8)
        let avatars = make(machine)
        await avatars.load(site: Self.site, accountId: "J1")
        await avatars.load(site: Self.site, accountId: "J1")
        #expect(machine.asked.count == 1)
        #expect(avatars.image(site: Self.site, accountId: "J1") == nil)
    }

    @Test func nothingIsAskedWhileTheMachineIsGated() async {
        let machine = AvatarMachine()
        machine.photo = Self.png
        machine.gated = true
        let avatars = make(machine)
        await avatars.load(site: Self.site, accountId: "J1")
        #expect(machine.asked.isEmpty)
        machine.gated = false
        await avatars.load(site: Self.site, accountId: "J1")
        #expect(machine.asked.count == 1)
    }

    @Test func onlyTheNewestTwoHundredStay() async {
        let machine = AvatarMachine()
        machine.photo = Self.png
        let avatars = make(machine)
        for i in 0...JiraAvatars.kept {
            await avatars.load(site: Self.site, accountId: "P\(i)")
        }
        #expect(avatars.images.count == JiraAvatars.kept)
        #expect(avatars.image(site: Self.site, accountId: "P0") == nil)
        #expect(avatars.image(site: Self.site, accountId: "P\(JiraAvatars.kept)") != nil)
    }
}
