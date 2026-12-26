import AppKit
import Foundation
import Observation
#if !APPSTORE
import LunaMachine
#endif

/// What `GitAvatars` asks a photo of: the Luna machine, or a fake in a test.
@MainActor
protocol GitAvatarMachine: AnyObject {
    var gated: Bool { get }
    /// The person's photo, as the machine fetched it; nil when they have none. A read that failed throws.
    func avatar(login: String) async throws -> Data?
}

/// GitHub people's photos, asked of the machine and kept in memory only: the app never calls GitHub.
/// Each photo is read once at a time, by the store itself: a row that scrolls away stops waiting, never the read.
/// A person with no photo is not asked again for ten minutes; a read that failed is asked again after 30 s, and
/// after three failed reads in a row it waits ten minutes too. The App Store build has no machine and never reads.
@MainActor
@Observable
final class GitAvatars {
    static let shared = GitAvatars()

    /// The newest this many photos stay.
    static let kept = 200
    /// How long a person with no photo is left, in seconds.
    static let retry: TimeInterval = 600
    /// How long a failed read waits before it is asked again, in seconds, and how many times it is.
    static let again: TimeInterval = 30
    static let tries = 3

    private(set) var images: [String: NSImage] = [:]
    @ObservationIgnored private var order: [String] = []
    @ObservationIgnored private var reads: [String: Task<Void, Never>] = [:]
    /// Not asked again before this time: no photo, or a read that failed.
    @ObservationIgnored private var waits: [String: Date] = [:]
    @ObservationIgnored private var failures: [String: Int] = [:]
    @ObservationIgnored private let machine: @MainActor () -> (any GitAvatarMachine)?
    @ObservationIgnored private let now: @MainActor () -> Date

    init(machine: @escaping @MainActor () -> (any GitAvatarMachine)?, now: @escaping @MainActor () -> Date = { Date() }) {
        self.machine = machine
        self.now = now
    }

    /// GitHub's logins have no case.
    nonisolated static func key(_ login: String) -> String { login.lowercased() }

    func image(login: String) -> NSImage? {
        images[Self.key(login)]
    }

    /// Reads the photo unless it is here, under way, or waits; returns when the read is over.
    func load(login: String) async {
        let key = Self.key(login)
        guard images[key] == nil else { return }
        if let read = reads[key] { return await read.value }
        if let until = waits[key], now() < until { return }
        guard let machine = machine(), !machine.gated else { return }
        let read = Task { await self.read(key: key, login: login, from: machine) }
        reads[key] = read
        await read.value
    }

    private func read(key: String, login: String, from machine: any GitAvatarMachine) async {
        defer { reads[key] = nil }
        do {
            guard let data = try await machine.avatar(login: login), let image = NSImage(data: data) else {
                waits[key] = now().addingTimeInterval(Self.retry)
                failures[key] = nil
                return
            }
            waits[key] = nil
            failures[key] = nil
            images[key] = image
            order.append(key)
            while order.count > Self.kept {
                images[order.removeFirst()] = nil
            }
        } catch {
            let at = now()
            waits = waits.filter { $0.value > at }
            let tried = failures[key, default: 0] + 1
            // After the last try the read rests as long as a person with no photo does.
            waits[key] = at.addingTimeInterval(tried >= Self.tries ? Self.retry : Self.again)
            failures[key] = tried >= Self.tries ? nil : tried
        }
    }
}

extension GitAvatars {
    convenience init() {
        #if APPSTORE
        self.init(machine: { nil })
        #else
        self.init(machine: { GitMachineAvatars.live })
        #endif
    }
}

#if !APPSTORE
/// The Luna machine's side of the photos: gated as Git's screen is, and a read that is cut short throws.
@MainActor
private final class GitMachineAvatars: GitAvatarMachine {
    static let live = GitMachineAvatars(connection: .shared)

    private let connection: MachineConnection

    init(connection: MachineConnection) { self.connection = connection }

    var gated: Bool {
        GitStore.gate(hasMachine: connection.isSetUp, status: connection.status, problem: connection.problem)
    }

    func avatar(login: String) async throws -> Data? {
        guard !gated else { throw CancellationError() }
        return try await connection.client.githubAvatar(login: login)
    }
}
#endif
