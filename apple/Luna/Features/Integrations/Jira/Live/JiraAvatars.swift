import AppKit
import Observation

/// People's Jira photos, asked of the machine and kept in memory only: the app stores nothing of Jira's people.
/// Each photo is read once at a time, by the store itself: a row that scrolls away stops waiting, never the read.
/// A person with no photo is not asked again for ten minutes; a read that failed is asked again after 30 s, and
/// after three failed reads in a row it waits ten minutes too.
@MainActor
@Observable
final class JiraAvatars {
    static let shared = JiraAvatars()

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
    @ObservationIgnored private let machine: @MainActor () -> (any JiraMachine)?
    @ObservationIgnored private let now: @MainActor () -> Date

    init(machine: @escaping @MainActor () -> (any JiraMachine)?, now: @escaping @MainActor () -> Date = { Date() }) {
        self.machine = machine
        self.now = now
    }

    convenience init(jira: JiraStore = .shared) {
        self.init(machine: { jira.machine })
    }

    nonisolated static func key(site: String, accountId: String) -> String { "\(site)/\(accountId)" }

    func image(site: String, accountId: String) -> NSImage? {
        images[Self.key(site: site, accountId: accountId)]
    }

    /// Reads the photo unless it is here, under way, or waits; returns when the read is over.
    func load(site: String, accountId: String) async {
        let key = Self.key(site: site, accountId: accountId)
        guard images[key] == nil else { return }
        if let read = reads[key] { return await read.value }
        if let until = waits[key], now() < until { return }
        guard let machine = machine(), !machine.gated else { return }
        let read = Task { await self.read(key: key, site: site, accountId: accountId, from: machine) }
        reads[key] = read
        await read.value
    }

    private func read(key: String, site: String, accountId: String, from machine: any JiraMachine) async {
        defer { reads[key] = nil }
        do {
            guard let data = try await machine.avatar(site: site, accountId: accountId), let image = NSImage(data: data) else {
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
