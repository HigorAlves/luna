import Foundation

/// What a card says, each fact once (the study's "One fact, one place"). What needs you is the foot (`needs`).
/// What the machine does is one line (`line`). Chips are properties only (`chips`). Pure.
enum BoardCardState {
    struct Needs: Equatable, Sendable {
        enum Tone: Equatable, Sendable { case warn, bad, good }
        /// Where a click on the band goes.
        enum Opens: Equatable, Sendable { case ticket, edit, pullRequest }
        let tone: Tone
        let symbol: String
        let text: String
        let verb: String
        var clock: String? = nil
        /// Compact's word at the right of its key row.
        let mini: String
        var opens: Opens = .ticket
    }

    /// The first case of the study's `needs()` table that holds. Nil for a done ticket, for one that is not the
    /// machine's, and for a stage at work past the stop (running, not waiting on you, not only watching).
    nonisolated static func needs(_ task: BoardTask, now: Date = Date()) -> Needs? {
        guard let m = task.machine, !task.isDone else { return nil }
        if m.unmade != nil {
            return Needs(tone: .bad, symbol: "exclamationmark.triangle", text: "Not made: the Harness didn't answer", verb: "Open", mini: "Not made", opens: .edit)
        }
        if !m.conflicts.isEmpty {
            return Needs(tone: .bad, symbol: "exclamationmark.triangle", text: "Not saved: your text is kept", verb: "Open", mini: "Not saved", opens: .edit)
        }
        if let hold = m.hold {
            return Needs(tone: .bad, symbol: "pause.circle", text: hold, verb: "Raise", mini: "Held")
        }
        if m.isStopped {
            let over = BoardClocks.clocks(task, now: now).first { c in
                if case .stage = c.kind { c.tone == .over } else { false }
            }
            return Needs(tone: .bad, symbol: "stop.circle", text: ["Stopped", m.reason].compactMap { $0 }.joined(separator: " · "), verb: "Open",
                         clock: over.map { BoardClocks.text($0) }, mini: "Stopped")
        }
        // The stage works, or only watches its pull request: nothing asks you yet.
        if m.running, !m.waitingOnYou, !isWatching(task) { return nil }
        let gate = BoardClocks.cardClock(task, now: now).flatMap { $0.kind == .waiting ? $0 : nil }
        let gateText = gate.map { BoardClocks.text($0) }
        let pullRequest: Needs.Opens = task.pullRequest != nil ? .pullRequest : .ticket
        if m.atPlanGate {
            return Needs(tone: .warn, symbol: "doc.text", text: "Plan ready for your review", verb: "Review", clock: gateText,
                         mini: gate?.elapsed.map { BoardClocks.span($0) } ?? "Review")
        }
        if task.checksFail {
            return Needs(tone: .bad, symbol: "xmark.circle", text: checksChip(failed: task.pullRequest?.failed, first: m.failedCheck), verb: "Fix", mini: "Checks", opens: pullRequest)
        }
        if task.readyToMerge {
            return Needs(tone: .good, symbol: "arrow.triangle.merge", text: "Ready to merge", verb: "Release", mini: "Merge", opens: pullRequest)
        }
        guard m.waitingOnYou else { return nil }
        if m.state == "awaiting_answers" {
            return Needs(tone: .warn, symbol: "questionmark.bubble", text: "“\(m.question ?? "")”", verb: "Answer", clock: gateText, mini: "Answer")
        }
        if let evidence = m.evidence, evidence.count > 0 {
            return Needs(tone: .warn, symbol: "eye", text: "Look at the evidence", verb: "Review", clock: gateText, mini: "Review")
        }
        return Needs(tone: .warn, symbol: "questionmark.circle", text: m.question ?? "Waits on you", verb: "Open", clock: gateText, mini: "Open")
    }

    struct Line: Equatable, Sendable {
        enum Kind: Equatable, Sendable { case working, queued, watching, session, saving }
        struct Phase: Equatable, Sendable { let n: Int; let of: Int }
        let kind: Kind
        /// The agent's words (Activity on).
        let text: String
        /// The stage's word (Activity off).
        let short: String
        var phase: Phase? = nil
    }

    /// What the machine does, in one line. Nil when done, when `needs` is set, or when nothing happens.
    nonisolated static func line(_ task: BoardTask) -> Line? {
        guard let m = task.machine, !task.isDone, needs(task) == nil else { return nil }
        if let session = m.session {
            return Line(kind: .session, text: [session.agent, session.summary ?? session.status].compactMap { $0 }.joined(separator: " · "), short: session.agent)
        }
        if m.queued { return Line(kind: .queued, text: "Waits for a free slot", short: "Waits for a free slot") }
        if isWatching(task) {
            return Line(kind: .watching, text: "Watching · " + (m.shipWait?.why ?? "the pull request"), short: "Watching CI")
        }
        if m.running {
            let phase = m.phase.flatMap { $0.of > 0 ? Line.Phase(n: $0.n, of: $0.of) : nil }
            let text = m.activity?.label ?? [m.words.sentence, phase.map { "\($0.n)/\($0.of)" }].compactMap { $0 }.joined(separator: " · ")
            return Line(kind: .working, text: text, short: m.words.sentence, phase: phase)
        }
        if m.isPending { return Line(kind: .saving, text: "Being saved", short: "Being saved") }
        return nil
    }

    struct Chip: Equatable, Identifiable, Sendable {
        enum Look: Equatable, Sendable { case plain, late, failing, mono, changes(added: Int, removed: Int) }
        /// Its property key, or "labels+", "suggestion", "rolled".
        let property: String
        let text: String
        var symbol: String? = nil
        /// A label's palette index: its dot.
        var hue: Int? = nil
        var look: Look = .plain
        var id: String { property + ":" + text }
    }

    /// The study's `chipsH`, in its order. Compact has none. A chip shows only when its property is on and it has a value.
    nonisolated static func chips(_ task: BoardTask, properties: Set<String>, size: BoardViewOptions.CardSize,
                                  labelHues: [String: Int] = [:], waitsFor: [String] = [], dueDates: Bool = true, now: Date = Date()) -> [Chip] {
        guard size != .compact else { return [] }
        let m = task.machine
        var out: [Chip] = []
        func on(_ key: String) -> Bool { properties.contains(key) }

        if on("labels") {
            var named: [(name: String, hue: Int?)] = []
            if let m, !m.labels.isEmpty { for l in m.labels { named.append((l.name, l.hue)) } }
            else { for name in task.labels { named.append((name, labelHues[name])) } }
            let most = size == .detailed ? 9 : 2
            out += named.prefix(most).map { Chip(property: "labels", text: $0.name, hue: $0.hue) }
            if named.count > most { out.append(Chip(property: "labels+", text: "+\(named.count - most)")) }
        }
        if on("size"), let s = m?.size { out.append(Chip(property: "size", text: s)) }
        if on("estimate"), let minutes = task.estimateMinutes { out.append(Chip(property: "estimate", text: BoardLogic.duration(minutes: minutes), symbol: "clock")) }
        if on("due"), dueDates, !task.isDone, let due = task.dueAt, let chip = BoardLogic.dueChip(due, now: now) {
            out.append(Chip(property: "due", text: chip.text, symbol: "calendar", look: chip.late ? .late : .plain))
        }
        if on("day"), let day = task.day {
            out.append(Chip(property: "day", text: plannedText(day: day, startMinute: task.startMinute, today: BoardLogic.dayKey(now)), symbol: "calendar"))
        }
        if on("criteria"), let m, criteriaChip(m) != nil {
            out.append(Chip(property: "criteria", text: "\(m.criteriaDone)/\(m.criteriaTotal)", symbol: "checklist"))
        }
        if on("subtasks"), let m, m.subtasks > 0 { out.append(Chip(property: "subtasks", text: "\(m.subtasksDone)/\(m.subtasks) subtasks", symbol: "list.bullet")) }
        if on("comments"), let m, m.comments > 0 { out.append(Chip(property: "comments", text: "\(m.comments)", symbol: "bubble.left")) }
        if on("parts"), let part = m?.part { out.append(Chip(property: "parts", text: "part \(part.n) of \(part.of)", symbol: "square.stack")) }
        if on("waits"), let first = waitsFor.first {
            out.append(Chip(property: "waits", text: "after \(first)" + (waitsFor.count > 1 ? " +\(waitsFor.count - 1)" : ""), symbol: "link"))
        }
        if on("jira"), let key = task.jira?.key { out.append(Chip(property: "jira", text: key, look: .mono)) }
        if on("source") {
            switch task.source {
            case .github: out.append(Chip(property: "source", text: "GitHub"))
            case .jira: out.append(Chip(property: "source", text: "Jira"))
            default: break
            }
        }
        if on("changes"), let diff = m?.diff {
            out.append(Chip(property: "changes", text: "+\(diff.added) −\(diff.removed)", look: .changes(added: diff.added, removed: diff.removed)))
        }
        if on("tests"), let tests = m?.tests {
            out.append(Chip(property: "tests", text: "\(tests.passed)/\(tests.total)", symbol: "flask", look: tests.passed < tests.total ? .failing : .plain))
        }
        if on("spend"), let spent = m?.spentUsd, spent > 0, BoardLogic.stage(of: task) != .intake {
            out.append(Chip(property: "spend", text: String(format: "$%.2f", spent)))
        }
        if on("worked"), let ms = m?.workedMs, ms > 0 { out.append(Chip(property: "worked", text: BoardClocks.span(ms / 1000) + " worked")) }
        // The same words as a lane's engine (`BoardLanes.engine`), written here because that slice lands beside this one.
        if on("engine"), let engines = m?.engines, !engines.isEmpty { out.append(Chip(property: "engine", text: engines.joined(separator: " + "))) }
        if on("retries"), let n = m?.retries, n > 0 { out.append(Chip(property: "retries", text: n == 1 ? "1 retry" : "\(n) retries")) }
        if let suggestion = m?.suggestion { out.append(Chip(property: "suggestion", text: suggestion, symbol: "sparkles")) }
        if task.rolledCount > 0, !task.isDone {
            out.append(Chip(property: "rolled", text: task.rolledCount == 1 ? "Rolled over" : "Rolled \(task.rolledCount)×"))
        }
        return out
    }

    /// "Today 14:00", "Tue 14:00", "Tue": a card's planned day.
    nonisolated static func plannedText(day: String, startMinute: Int?, today: String) -> String {
        let clock = startMinute.map { String(format: "%02d:%02d", $0 / 60, $0 % 60) }
        var name = "Today"
        if day != today {
            guard let date = BoardLogic.date(ofDay: day) else { return day }
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "EEE"
            name = f.string(from: date)
        }
        return [name, clock].compactMap { $0 }.joined(separator: " ")
    }

    // Moved here from BoardCardView, with the same bodies; its forwarders keep the tests compiling.

    /// The phase a card's bar shows: the machine's Build slice, else the harness's own report.
    nonisolated static func phase(_ task: BoardTask) -> (n: Int, of: Int, name: String?)? {
        if let phase = task.machine?.phase, phase.of > 0 { return (phase.n, phase.of, phase.name) }
        guard let run = task.runs.last, let i = run.phaseIndex, let n = run.totalPhases, n > 0 else { return nil }
        return (i, n, run.phase)
    }

    /// What the running stage does now, under the card's line: "Rebasing onto main".
    nonisolated static func activityLine(_ task: BoardTask) -> String? {
        task.isDone ? nil : task.machine?.activity?.label
    }

    /// A Ship watch that only watches its pull request: nothing works on the card, so the band does not turn; a round that rebases, merges or fixes is work again.
    nonisolated static func isWatching(_ task: BoardTask) -> Bool {
        guard let m = task.machine, !task.isDone else { return false }
        return m.running && m.state == "awaiting_ship" && m.activity == nil && !m.waitingOnYou
    }

    /// "4/4 criteria" once the stages passed some; a count that only says how many were planned says nothing on a card.
    nonisolated static func criteriaChip(_ m: BoardMachineFacts) -> String? {
        guard m.criteriaTotal > 0, m.criteriaDone > 0 else { return nil }
        return "\(m.criteriaDone)/\(m.criteriaTotal) \(m.criteriaTotal == 1 ? "criterion" : "criteria")"
    }

    /// "unit (macos) failing", the first check by name; else how many.
    nonisolated static func checksChip(failed: Int?, first: String?) -> String {
        if let first { return failed.map { $0 > 1 ? "\(first) + \($0 - 1) failing" : "\(first) failing" } ?? "\(first) failing" }
        return failed.map { "\($0) check\($0 == 1 ? "" : "s") failing" } ?? "Checks failing"
    }
}
