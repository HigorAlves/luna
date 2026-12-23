import AppKit
import Observation

/// People's Jira photos, asked of the machine and kept in memory only: the app stores nothing of Jira's people.
/// Each photo is asked once at a time; one that can't be read is not asked again for ten minutes.
@MainActor
@Observable
final class JiraAvatars {
    static let shared = JiraAvatars()

    /// The newest this many photos stay.
    static let kept = 200
    /// How long a failure is remembered, in seconds.
    static let retry: TimeInterval = 600

    private(set) var images: [String: NSImage] = [:]
    @ObservationIgnored private var order: [String] = []
    @ObservationIgnored private var asking: Set<String> = []
    @ObservationIgnored private var failed: [String: Date] = [:]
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

    func load(site: String, accountId: String) async {
        let key = Self.key(site: site, accountId: accountId)
        guard images[key] == nil, !asking.contains(key), let machine = machine(), !machine.gated else { return }
        if let at = failed[key], now().timeIntervalSince(at) < Self.retry { return }
        asking.insert(key)
        defer { asking.remove(key) }
        guard let data = await machine.avatar(site: site, accountId: accountId), let image = NSImage(data: data) else {
            let at = now()
            failed = failed.filter { at.timeIntervalSince($0.value) < Self.retry }
            failed[key] = at
            return
        }
        failed[key] = nil
        images[key] = image
        order.append(key)
        while order.count > Self.kept {
            images[order.removeFirst()] = nil
        }
    }
}
