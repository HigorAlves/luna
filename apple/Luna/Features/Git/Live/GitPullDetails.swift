#if !APPSTORE
import Foundation
import LunaMachine
import Observation

// MARK: - GitPullDetails
// The picked pull request read whole through the Luna machine (its threads and
// files), and what a person does to it there: a comment, a reply, a resolve,
// the failed checks run again. Read when it is picked and after a write, never
// polled; each write is a click that asked first, under a key that can't post
// twice. Off, it is never asked and holds nothing.

@MainActor
@Observable
final class GitPullDetails {
    /// A snapshot hands in its own.
    static var shared = GitPullDetails()

    /// What a person does, and where its words are kept.
    enum Part: Hashable, Sendable {
        case comment, rerun
        case reply(String), resolve(String), unresolve(String)
        case lineComment(GitLineAnchor)

        /// As the desk names its slot.
        var name: String {
            switch self {
            case .comment: "comment"
            case .rerun: "rerun"
            case .reply(let thread): "reply:" + thread
            case .resolve(let thread): "resolve:" + thread
            case .unresolve(let thread): "unresolve:" + thread
            case .lineComment(let anchor): "line:\(anchor.path):\(anchor.line)"
            }
        }
    }

    struct File: Equatable, Identifiable, Sendable {
        let path: String
        let additions: Int
        let deletions: Int
        let previousPath: String?
        var id: String { path }
    }

    struct Detail: Equatable, Sendable {
        /// What it was read at: read again once the list says another.
        let stamp: String
        var threads: [GitThread]
        let files: [File]
        /// The conversation, oldest first; none from a machine that doesn't send it.
        var comments: [GitComment] = []
        /// "open", "closed" or "merged"; nil when the machine didn't say.
        var state: String? = nil
        var open: [GitThread] { threads.filter { !$0.resolved } }
        var settled: [GitThread] { threads.filter(\.resolved) }
    }

    enum PatchState: Equatable, Sendable {
        case reading
        case read(GitPatch)
        case failed(String)
    }

    private struct PatchKey: Hashable { let pull: String; let head: String; let path: String }
    private struct Draft { var words = ""; var key = SendKey() }

    private var details: [String: Detail] = [:]
    private var problems: [String: String] = [:]
    private var reading: Set<String> = []
    private var patches: [PatchKey: PatchState] = [:]
    private var drafts: [GitDesk.Slot: Draft] = [:]
    /// What the last re-run started, by pull request.
    private var rerun: [String: String] = [:]
    // Each is kept by pull request, never as "the" timeline or checks of whatever is picked: an answer
    // for a pull request that the panel has left lands under its own id and is never shown for another.
    private var timelines: [String: [GitEvent]] = [:]
    private var timelineStamps: [String: String] = [:]
    private var readingTimelines: Set<String> = []
    private var checkReads: [String: GitChecksRead] = [:]
    private var checkStamps: [String: String] = [:]
    private var readingChecks: Set<String> = []
    /// False once the machine answered 404: it has no timeline route, which is no failure.
    private(set) var keepsTimeline = true

    @ObservationIgnored private let desk: GitDesk
    @ObservationIgnored private let isOn: @MainActor () -> Bool
    @ObservationIgnored private let client: @MainActor () -> MachineClient
    /// Bumped when it forgets: an answer asked before it is dropped.
    @ObservationIgnored private var forgotten = 0

    init(desk: GitDesk = .shared, machine: MachineConnection = .shared,
         isOn: (@MainActor () -> Bool)? = nil, client: (@MainActor () -> MachineClient)? = nil) {
        self.desk = desk
        self.isOn = isOn ?? { machine.isSetUp }
        self.client = client ?? { machine.client }
    }

    /// Off, or the machine is another one.
    func forget() {
        forgotten += 1
        details = [:]; problems = [:]; reading = []; patches = [:]; drafts = [:]; rerun = [:]
        timelines = [:]; timelineStamps = [:]; readingTimelines = []; checkReads = [:]; checkStamps = [:]; readingChecks = []
        keepsTimeline = true
    }

    // MARK: Reading

    func detail(_ pull: GitPull) -> Detail? { details[pull.id] }
    func problem(_ pull: GitPull) -> String? { problems[pull.id] }
    func isReading(_ pull: GitPull) -> Bool { reading.contains(pull.id) }

    private func stamp(_ pull: GitPull) -> String { "\(pull.pr.updatedAt.timeIntervalSince1970) \(pull.pr.machine?.head ?? "") \(pull.pr.unresolvedThreads)" }

    /// Reads it as it is picked; again only when the list's word of it changed, or it is asked.
    func read(_ pull: GitPull, again: Bool = false) async {
        let stamp = stamp(pull)
        guard isOn(), !reading.contains(pull.id), again || details[pull.id]?.stamp != stamp else { return }
        let asked = forgotten
        reading.insert(pull.id)
        do {
            let d = try await client().detail(repo: pull.pr.repository, number: pull.pr.number)
            guard asked == forgotten else { return }
            details[pull.id] = Detail(stamp: stamp, threads: d.threads.map(Self.thread),
                                      files: d.files.map { File(path: $0.path, additions: $0.additions, deletions: $0.deletions, previousPath: $0.previousPath) },
                                      comments: (d.comments ?? []).map(Self.comment), state: d.state == .unknown ? nil : d.state.rawValue)
            problems[pull.id] = nil
        } catch {
            guard asked == forgotten else { return }
            if !Task.isCancelled { problems[pull.id] = MachineGitHubDomain.words(error) }
        }
        reading.remove(pull.id)
    }

    nonisolated static func thread(_ t: PrDetail.Thread) -> GitThread {
        GitThread(id: t.id, path: t.path, line: t.line, resolved: t.resolved, outdated: t.outdated, comments: t.comments.map {
            .init(author: $0.author, body: $0.body.trimmingCharacters(in: .whitespacesAndNewlines), at: MachineGitHub.date($0.at))
        })
    }

    nonisolated static func comment(_ c: PrDetail.Conversation) -> GitComment {
        GitComment(id: c.id, author: c.author ?? "someone", body: c.body.trimmingCharacters(in: .whitespacesAndNewlines),
                   at: c.at.flatMap(MachineGitHub.date), url: URL(string: c.url))
    }

    // MARK: Its story and its checks

    /// Nil before a read, and from an older machine.
    func timeline(_ pull: GitPull) -> [GitEvent]? { timelines[pull.id] }
    func isReadingTimeline(_ pull: GitPull) -> Bool { readingTimelines.contains(pull.id) }

    /// Reads what happened on it, as `read` does: on a pick, when the list's word of it changed, after a write.
    func readTimeline(_ pull: GitPull, again: Bool = false) async {
        let stamp = stamp(pull)
        guard isOn(), keepsTimeline || again, !readingTimelines.contains(pull.id), again || timelineStamps[pull.id] != stamp else { return }
        let asked = forgotten
        readingTimelines.insert(pull.id)
        defer { if asked == forgotten { readingTimelines.remove(pull.id) } }
        do {
            let read = try await client().prTimeline(repo: pull.pr.repository, number: pull.pr.number)
            guard asked == forgotten else { return }
            timelines[pull.id] = read.items.compactMap(MachineGitHub.event)
            timelineStamps[pull.id] = stamp
            keepsTimeline = true
        } catch let error as MachineError where error.isUnsupported {
            guard asked == forgotten else { return }
            timelines[pull.id] = nil
            keepsTimeline = false
        } catch {
            // What was read stays; the next pick or write asks again.
            guard asked == forgotten else { return }
            timelineStamps[pull.id] = nil
        }
    }

    /// What was read for the head the pull request has now: one read for an older head is not its checks.
    func checks(_ pull: GitPull) -> GitChecksRead? {
        guard let read = checkReads[pull.id] else { return nil }
        if let head = pull.pr.machine?.head, !head.isEmpty, read.head != head { return nil }
        return read
    }
    func isReadingChecks(_ pull: GitPull) -> Bool { readingChecks.contains(pull.id) }

    /// Reads its checks with the failing lines: once for a head, and again when the checks' state moves.
    func readChecks(_ pull: GitPull, again: Bool = false) async {
        let stamp = "\(pull.pr.machine?.head ?? "") \(pull.checks.state) \(pull.checks.passed)/\(pull.checks.total)"
        guard isOn(), !readingChecks.contains(pull.id), again || checkStamps[pull.id] != stamp else { return }
        let asked = forgotten
        readingChecks.insert(pull.id)
        defer { if asked == forgotten { readingChecks.remove(pull.id) } }
        do {
            let read = try await client().prChecks(repo: pull.pr.repository, number: pull.pr.number)
            guard asked == forgotten else { return }
            checkReads[pull.id] = Self.checksRead(read)
            checkStamps[pull.id] = stamp
        } catch {
            // An older machine has no such route; any other failure leaves what was read, to be asked again.
            guard asked == forgotten else { return }
            checkStamps[pull.id] = nil
            if let error = error as? MachineError, error.isUnsupported { checkReads[pull.id] = nil }
        }
    }

    nonisolated static func checksRead(_ v: PrChecksView) -> GitChecksRead {
        GitChecksRead(head: v.head, checks: v.checks.map { run in
            let verdict: GitHubCheck.Verdict = switch run.verdict {
            case .passed: .passed
            case .failed: .failed
            case .pending, .unknown: .pending
            }
            return GitCheckRun(name: run.name, state: run.state, verdict: verdict, url: run.url.flatMap(URL.init(string:)), runId: run.runId,
                               startedAt: run.startedAt.flatMap(MachineGitHub.date), completedAt: run.completedAt.flatMap(MachineGitHub.date))
        }, failures: v.failures.map { .init(runId: $0.runId, checks: $0.checks, gist: $0.gist) })
    }

    // MARK: A file's change

    private func key(_ path: String, _ pull: GitPull) -> PatchKey { PatchKey(pull: pull.id, head: pull.pr.machine?.head ?? "", path: path) }

    func patch(_ path: String, of pull: GitPull) -> PatchState? { patches[key(path, pull)] }

    /// Reads one file's change; kept for the head it was read at.
    func readPatch(_ path: String, of pull: GitPull) async {
        let key = key(path, pull)
        switch patches[key] {
        case .reading, .read: return
        case .failed, nil: break
        }
        guard isOn() else { return }
        let asked = forgotten
        patches[key] = .reading
        let came: PatchState
        do {
            let p = try await client().patch(repo: pull.pr.repository, number: pull.pr.number, path: path)
            came = .read(GitPatch(patch: p.patch, truncated: p.truncated))
        } catch { came = .failed(MachineGitHubDomain.words(error)) }
        guard asked == forgotten else { return }
        // Put away before it came: asked again when it is opened again.
        patches[key] = Task.isCancelled ? nil : came
    }

    // MARK: Words

    private func slot(_ part: Part, _ pull: GitPull) -> GitDesk.Slot { .init(pull.id, part.name) }

    func words(_ part: Part, on pull: GitPull) -> String { drafts[slot(part, pull)]?.words ?? "" }

    func say(_ words: String, _ part: Part, on pull: GitPull) {
        guard words != self.words(part, on: pull) else { return }
        drafts[slot(part, pull), default: Draft()].words = words
    }

    private func trimmed(_ part: Part, _ pull: GitPull) -> String { words(part, on: pull).trimmingCharacters(in: .whitespacesAndNewlines) }

    func saidOfChecks(_ pull: GitPull) -> String? { rerun[pull.id] }

    // MARK: Asking and sending

    /// What a click on it asks; nil when there is nothing to send, or no account to send it as.
    func prompt(_ part: Part, on pull: GitPull) -> KeyPrompt? {
        let writer = desk.writer(pull)
        guard desk.off(pull) == nil else { return nil }
        let still: @MainActor (GitPrompts.Target) -> Bool = { [weak self] in self?.desk.holds($0, pull.id) ?? false }
        let answer: @MainActor () -> Void = { [weak self] in self?.send(part, on: pull) }
        let again = drafts[slot(part, pull)]?.key.mayBeThere ?? false
        switch part {
        case .comment:
            let body = trimmed(part, pull)
            return body.isEmpty ? nil : GitPrompts.comment(body, on: pull, as: writer, again: again, stillValid: still, answer: answer)
        case .reply(let id):
            let body = trimmed(part, pull)
            guard !body.isEmpty, let thread = thread(id, pull) else { return nil }
            return GitPrompts.reply(body, to: thread, on: pull, as: writer, again: again, stillValid: still, answer: answer)
        case .resolve(let id):
            return thread(id, pull).map { GitPrompts.resolve($0, on: pull, as: writer, stillValid: still, answer: answer) }
        case .unresolve(let id):
            guard let thread = thread(id, pull), thread.resolved else { return nil }
            return GitPrompts.unresolve(thread, on: pull, as: writer, stillValid: still, answer: answer)
        case .lineComment(let anchor):
            let body = trimmed(part, pull)
            guard !body.isEmpty, pull.pr.machine?.head?.isEmpty == false else { return nil }
            return GitPrompts.lineComment(body, at: anchor, on: pull, as: writer, again: again, stillValid: still, answer: answer)
        case .rerun:
            let failed = pull.checks.failed.map(\.name)
            return failed.isEmpty ? nil : GitPrompts.rerun(failed, on: pull, as: writer, stillValid: still, answer: answer)
        }
    }

    private func thread(_ id: String, _ pull: GitPull) -> GitThread? { details[pull.id]?.threads.first { $0.id == id } }

    /// The answered prompt's: sends it, as the account the machine routes the repository to.
    func send(_ part: Part, on pull: GitPull) {
        let slot = slot(part, pull), repo = pull.pr.repository, number = pull.pr.number, asked = forgotten
        guard isOn() else { return }
        if let why = desk.off(pull) {
            desk.refuse(slot, why.sentence + ".")
            return
        }
        // The comment names the commit it is about: with no head there is none to name.
        let head = pull.pr.machine?.head ?? ""
        if case .lineComment = part, head.isEmpty {
            desk.refuse(slot, GitActions.noHead)
            return
        }
        guard !desk.isWorking(slot) else { return }
        let client = client(), body = trimmed(part, pull)
        // Said yes to once more: a post that may be there goes under a key of its own.
        if drafts[slot]?.key.mayBeThere == true { drafts[slot]?.key.again() }
        // A re-run's words are its head's: the same press again can't start it twice, another push's can.
        let key = drafts[slot, default: Draft()].key.key(for: part == .rerun ? pull.pr.machine?.head ?? "" : body)
        desk.send(slot, then: { [weak self] in
            guard let self, asked == self.forgotten else { return }
            switch part {
            case .resolve(let id):
                if let i = self.details[pull.id]?.threads.firstIndex(where: { $0.id == id }) { self.details[pull.id]?.threads[i].resolved = true }
            case .unresolve(let id):
                if let i = self.details[pull.id]?.threads.firstIndex(where: { $0.id == id }) { self.details[pull.id]?.threads[i].resolved = false }
            case .comment, .reply, .lineComment:
                // What was typed while it went is another comment's.
                let more = self.trimmed(part, pull) != body
                self.drafts[slot]?.key.sent()
                if !more { self.drafts[slot] = nil }
            case .rerun:
                self.drafts[slot] = nil
            }
            Task {
                await self.read(pull, again: true)
                await self.readTimeline(pull, again: true)
            }
        }, failed: { [weak self] error in
            if let error = error as? MachineError { self?.drafts[slot]?.key.failed(error) }
        }) { [weak self] in
            switch part {
            case .comment: _ = try await client.comment(repo: repo, number: number, body: body, key: key)
            case .reply(let thread): _ = try await client.reply(repo: repo, number: number, thread: thread, body: body, key: key)
            case .resolve(let thread): try await client.resolve(repo: repo, number: number, thread: thread)
            case .unresolve(let thread): try await client.resolve(repo: repo, number: number, thread: thread, resolved: false)
            case .lineComment(let anchor):
                let line = GitHubLineComment(commitId: head, path: anchor.path, line: anchor.line, side: anchor.side.rawValue, body: body)
                _ = try await client.lineComment(repo: repo, number: number, line, key: key)
            case .rerun:
                let runs = try await client.rerunChecks(repo: repo, number: number, key: key)
                if asked == self?.forgotten { self?.rerun[pull.id] = Self.started(runs.count) }
            }
        }
    }

    nonisolated static func started(_ runs: Int) -> String {
        runs == 0 ? "Nothing to run again: none of them is a workflow's" : runs == 1 ? "1 run started again" : "\(runs) runs started again"
    }
}

/// One file's change, as its lines. GitHub's patch has no file header: a line is what its first character says.
struct GitPatch: Equatable, Sendable {
    let lines: [DiffLine]
    /// Why there is nothing to show.
    let why: String?

    nonisolated init(patch: String?, truncated: Bool) {
        lines = (patch ?? "").split(separator: "\n", omittingEmptySubsequences: false).compactMap { line in
            let text = String(line.dropFirst())
            return switch line.first {
            case "+": DiffLine(mark: .added, text: text)
            case "-": DiffLine(mark: .removed, text: text)
            case " ": DiffLine(mark: .same, text: text)
            case "@": DiffLine(mark: .hunk, text: String(line))
            default: nil
            }
        }
        why = patch != nil ? nil : truncated ? "GitHub left this change out: it is too large. Open it on GitHub."
            : "No text changed here: a binary file, or a new name."
    }
}
#endif
