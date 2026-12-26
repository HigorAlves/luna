import Testing
import AppKit
@testable import Luna

@MainActor
private final class AvatarMachine: GitAvatarMachine {
    var gated = false
    var photo: Data?
    /// Makes the read fail, as a machine that changed under it does.
    var failing = false
    var asked: [String] = []
    /// Lets a test hold an answer back so a second load meets the first.
    var pause = false

    func avatar(login: String) async throws -> Data? {
        asked.append(login)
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
@Suite struct GitAvatarsTests {
    static var png: Data {
        let image = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { rect in
            NSColor.red.setFill()
            rect.fill()
            return true
        }
        let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
        return rep.representation(using: .png, properties: [:])!
    }

    private func make(_ machine: AvatarMachine, now: @escaping @MainActor () -> Date = { Date() }) -> GitAvatars {
        GitAvatars(machine: { machine }, now: now)
    }

    @Test func aLoadedPhotoIsKeptAndAskedOnceWhateverTheCase() async {
        let machine = AvatarMachine()
        machine.photo = Self.png
        let avatars = make(machine)
        await avatars.load(login: "Octocat")
        await avatars.load(login: "octocat")
        #expect(avatars.image(login: "OCTOCAT") != nil)
        #expect(machine.asked == ["Octocat"])
    }

    @Test func twoLoadsAtOnceAskOnce() async {
        let machine = AvatarMachine()
        machine.photo = Self.png
        machine.pause = true
        let avatars = make(machine)
        async let first: Void = avatars.load(login: "octocat")
        async let second: Void = avatars.load(login: "octocat")
        _ = await (first, second)
        #expect(machine.asked.count == 1)
        #expect(avatars.image(login: "octocat") != nil)
    }

    @Test func aFailedReadIsAskedAgainAfterThirtySecondsAndRestsAfterThreeTries() async {
        let machine = AvatarMachine()
        machine.failing = true
        let clock = Clock()
        let avatars = make(machine, now: { clock.now })
        await avatars.load(login: "octocat")
        clock.now += 29
        await avatars.load(login: "octocat")
        #expect(machine.asked.count == 1)
        clock.now += 2
        await avatars.load(login: "octocat")
        clock.now += 31
        await avatars.load(login: "octocat")
        #expect(machine.asked.count == 3)
        clock.now += 31
        await avatars.load(login: "octocat")
        #expect(machine.asked.count == 3, "three failed reads in a row rest ten minutes")
        clock.now += 600
        machine.failing = false
        machine.photo = Self.png
        await avatars.load(login: "octocat")
        #expect(avatars.image(login: "octocat") != nil)
    }

    @Test func aRowThatStopsWaitingLeavesTheReadToFinish() async {
        let machine = AvatarMachine()
        machine.photo = Self.png
        machine.pause = true
        let avatars = make(machine)
        let row = Task { await avatars.load(login: "octocat") }
        await Task.yield()
        row.cancel()
        await avatars.load(login: "octocat")
        #expect(machine.asked.count == 1)
        #expect(avatars.image(login: "octocat") != nil)
    }

    @Test func aPersonWithNoPhotoIsNotAskedAgainForTenMinutes() async {
        let machine = AvatarMachine()
        let clock = Clock()
        let avatars = make(machine, now: { clock.now })
        await avatars.load(login: "octocat")
        clock.now += 599
        await avatars.load(login: "octocat")
        #expect(machine.asked.count == 1)
        #expect(avatars.image(login: "octocat") == nil)
        clock.now += 2
        machine.photo = Self.png
        await avatars.load(login: "octocat")
        #expect(machine.asked.count == 2)
        #expect(avatars.image(login: "octocat") != nil)
    }

    @Test func bytesThatAreNoImageCountAsNoPhoto() async {
        let machine = AvatarMachine()
        machine.photo = Data("not an image".utf8)
        let avatars = make(machine)
        await avatars.load(login: "octocat")
        await avatars.load(login: "octocat")
        #expect(machine.asked.count == 1)
        #expect(avatars.image(login: "octocat") == nil)
    }

    @Test func nothingIsAskedWhileTheMachineIsGated() async {
        let machine = AvatarMachine()
        machine.photo = Self.png
        machine.gated = true
        let avatars = make(machine)
        await avatars.load(login: "octocat")
        #expect(machine.asked.isEmpty)
        machine.gated = false
        await avatars.load(login: "octocat")
        #expect(machine.asked.count == 1)
    }

    @Test func nothingIsAskedWithNoMachine() async {
        let avatars = GitAvatars(machine: { nil })
        await avatars.load(login: "octocat")
        #expect(avatars.image(login: "octocat") == nil)
    }

    @Test func onlyTheNewestTwoHundredStay() async {
        let machine = AvatarMachine()
        machine.photo = Self.png
        let avatars = make(machine)
        for i in 0...GitAvatars.kept {
            await avatars.load(login: "p\(i)")
        }
        #expect(avatars.images.count == GitAvatars.kept)
        #expect(avatars.image(login: "p0") == nil)
        #expect(avatars.image(login: "p\(GitAvatars.kept)") != nil)
    }
}
