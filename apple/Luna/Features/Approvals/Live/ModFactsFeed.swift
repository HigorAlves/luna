import Foundation
import Observation

/// Sends each terminal session its facts (`ModFacts`) on its mod's poll: the whole set once after the mod's hello, and
/// again when the set changes. Nothing is read for it: what git said of each session's folder, the pull requests the
/// Harness read, the sessions' list and the focus timer are held already. Main actor only, like `SessionTasks`.
final class ModFactsFeed: @unchecked Sendable {
    private let commands: ModCommandQueue
    private let tasks: @MainActor @Sendable () -> [AgentTask]
    private let sessions: @MainActor @Sendable () -> [NotchSession]
    private let git: @MainActor @Sendable () -> SessionGitContext
    private let focusing: @MainActor @Sendable () -> Bool

    /// The sessions whose mod said hello, by the agent's session id: only those poll, so only those are sent to.
    private var known: Set<String> = []
    /// The set each one was last sent; none before its first.
    private var sent: [String: [ModFact]] = [:]
    /// Which watch is current: an older one's call is let go.
    private var generation = 0

    /// `tasks` is read apart from the watch: it changes at every event of every session. `sessions` is the notch's
    /// one list, which changes only when a row does.
    init(commands: ModCommandQueue, tasks: @escaping @MainActor @Sendable () -> [AgentTask],
         sessions: @escaping @MainActor @Sendable () -> [NotchSession],
         git: @escaping @MainActor @Sendable () -> SessionGitContext, focusing: @escaping @MainActor @Sendable () -> Bool) {
        self.commands = commands
        self.tasks = tasks
        self.sessions = sessions
        self.git = git
        self.focusing = focusing
    }

    /// A mod said hello, at its session's start or as it found Luna again. It holds no fact yet, so the whole set
    /// goes once, an empty one too.
    @MainActor
    func hello(_ session: String) {
        known.insert(session)
        sent[session] = nil
        update()
    }

    /// Works each known session's set out, sends those that changed, and watches the sources for the next change.
    /// With no session to send to, nothing is watched.
    @MainActor
    func update() {
        generation += 1
        let current = generation
        let rows = tasks()
        // A session goes with its row: closed, or swept up when its terminal went silent.
        for id in known where !rows.contains(where: { $0.id == HookServer.taskId(forSession: id) }) {
            known.remove(id)
            sent[id] = nil
        }
        guard !known.isEmpty else { return }
        let read = withObservationTracking {
            (sessions: sessions(), contexts: git().contexts, pulls: git().pullRequests, focusing: focusing())
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == current else { return }
                self.update()
            }
        }
        let all = read.sessions.map { s -> ModFacts.Session in
            let id = s.agentSessionId ?? s.id
            return ModFacts.Session(id: id, agent: s.kind.displayName, repository: read.contexts[id]?.repository, folder: s.cwd,
                                    branch: s.branch ?? read.contexts[id]?.branch)
        }
        for id in known.sorted() {
            // The list is worked out a beat after a session's row is made: until then, the row says who it is.
            let own = all.first { $0.id == id } ?? rows.first { $0.id == HookServer.taskId(forSession: id) }.map {
                ModFacts.Session(id: id, agent: $0.agentKind.displayName, repository: read.contexts[id]?.repository, folder: $0.sessionCwd,
                                 branch: read.contexts[id]?.branch)
            }
            guard let own else { continue }
            let facts = ModFacts.facts(for: own, pull: read.pulls[id].map { ModFacts.Pull($0) }, sessions: all, focusing: read.focusing)
            guard sent[id] != facts else { continue }
            sent[id] = facts
            commands.enqueue(.facts(facts), for: id)
        }
    }
}
