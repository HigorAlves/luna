import Foundation
import LunaCore
import LunaMachine
import BuddyEngine
import LunaDesign
import LunaMachine

// `Inbox`'s decisions fed with what Luna knows now: the runs, `HookServer`'s held requests, the queue, the GitHub poll.

extension Inbox {
    /// What Luna knows now: the runs' states and sessions, `HookServer`'s held
    /// requests (each matched to its ticket by its run's session), the queue,
    /// the GitHub poll's pull requests.
    @MainActor
    static func facts(board: Board, runs: RunController = .shared, held: HookServer.HeldRequests? = nil, hooks: HookServer = .shared) -> Facts {
        let held = held ?? hooks.held
        var f = Facts()
        for t in board.tasks where !t.isDone && !t.runs.isEmpty {
            if let s = runs.state(of: t) { f.states[t.id] = s }
            let live = runs.liveSession(for: t)
            if let live { f.sessions[t.id] = live.id }
            guard let sid = live?.agentSessionId ?? t.runs.last?.agentSessionId else { continue }
            if let a = held.approvals.first(where: { $0.sessionId == sid }) { f.approvals[t.id] = a }
            if let q = held.questions.first(where: { $0.sessionId == sid }) { f.questions[t.id] = q }
        }
        return f
    }

    /// The notch's Up next: how many need you, and the oldest of the board's.
    nonisolated static func upNext(items: [Item], board: Board) -> (count: Int, title: String, detail: String)? {
        guard let first = items.first else { return nil }
        let title = board.tasks.first { $0.id == first.taskId }?.title ?? first.ticket
        return (items.count, title, "Answer")
    }

    /// Up next's line, from the cache the band's badge reads (`InboxNeeds`).
    @MainActor
    static func needsYou(_ needs: InboxNeeds = .shared) -> (count: Int, title: String, detail: String)? {
        needs.upNext
    }
}
