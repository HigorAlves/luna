import Testing
import Foundation
import LunaMachine
@testable import Luna
import LunaCore
import LunaDesign
@testable import BuddyEngine

/// What a row and the decision box say: the line of each kind, the timer, the style, the box, the tabs, the band.
struct InboxStoryTests {
    // Tuesday 2026-12-01, 10:00 in UTC.
    private let now = Date(timeIntervalSince1970: 1_796_119_200)
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
    private var facts: InboxStoryFacts { InboxStoryFacts(now: now) }

    private func ago(_ s: TimeInterval) -> Date { now.addingTimeInterval(-s) }
    private func later(_ s: TimeInterval) -> Date { now.addingTimeInterval(s) }

    private func iso(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: d)
    }

    private func machine(_ key: String, kind: String = "ticket", split: String = "approve", why: String = "waits", title: String = "Title",
                         extra: [String: WireValue] = [:]) -> MachineInbox.Item {
        guard case .object(var o) = InboxJSON.item(key, kind: kind, split: split, task: nil, title: title, why: why, gate: nil, actions: []) else {
            fatalError("an item is an object")
        }
        for (k, v) in extra { o[k] = v }
        return InboxJSON.read(.object(o))
    }

    private func entry(_ kind: InboxQueue.Kind, _ id: String = "e", since: TimeInterval = 2400, machine m: MachineInbox.Item? = nil) -> InboxQueue.Entry {
        var e = InboxQueue.Entry(id: id, kind: kind, since: ago(since))
        e.machine = m
        return e
    }

    private func item(_ kind: InboxKind, _ e: InboxQueue.Entry, task: UUID? = nil, late: Bool = false, project: String? = nil) -> InboxItem {
        var i = InboxItem(source: .entry(e), kind: kind, since: e.since)
        i.taskId = task
        i.overdue = late
        i.project = project.map { InboxProject(name: $0, hex: "7C6CF0") }
        return i
    }

    private func marked(_ kind: InboxKind, _ m: MachineInbox.Item) -> InboxItem {
        InboxItem(source: .marked(m), kind: kind, since: ago(2400))
    }

    private func line(_ i: InboxItem, _ f: InboxStoryFacts? = nil) -> InboxLine { InboxStory.line(i, f ?? facts) }

    private func pr(_ n: Int, author: String = "mkato") -> GitHubPullRequest {
        var p = GitHubPullRequest(repository: "acme/pandacode", number: n, title: "PR \(n)",
                                  url: URL(string: "https://github.com/acme/pandacode/pull/\(n)")!, author: author, branch: "b\(n)",
                                  isDraft: false, updatedAt: ago(3600), checks: .passing, review: .none, hasConflicts: false)
        p.createdAt = ago(3600)
        return p
    }

    // MARK: - The line

    @Test func aQuestionNamesItsAgentAndItsOptions() {
        var q = PendingQuestion(sessionId: "s", header: "Host", question: "Keep the host per session or per repo?", options: ["Per session", "Per repo", "Else"])
        q.answerable = true
        var e = entry(.question)
        e.question = q
        e.asker = InboxQueue.Asker(who: "Claude Code in pandacode", project: "pandacode", agent: .claudeCode)
        #expect(line(item(.question, e)) == InboxLine(text: "Claude Code asks · 3 options · its session waits", strong: "Claude Code asks"))
        q.items[0] = .init(header: "Host", question: "Which?", options: ["Only"])
        e.question = q
        #expect(line(item(.question, e)).text == "Claude Code asks · 1 option · its session waits")
        q.items[0] = .init(header: "Host", question: "Which?", options: [])
        e.question = q
        #expect(line(item(.question, e)).text == "Claude Code asks · its session waits", "a part with no fact is left out")
    }

    @Test func aTerminalQuestionIsAnsweredThere() {
        var e = entry(.question)
        e.question = PendingQuestion(sessionId: "s", header: "Host", question: "Which?", options: ["A"])
        #expect(line(item(.question, e)) == InboxLine(text: "Claude Code asks in its terminal · answer it there", strong: "Claude Code asks in its terminal"))
    }

    @Test func anApprovalSaysWhatItWouldDo() {
        var e = entry(.approval, since: 60)
        e.asker = InboxQueue.Asker(who: "Codex in luna-notch", project: "luna-notch", agent: .codex)
        e.approval = ApprovalInfo(sessionId: "s", tool: "Bash", command: "pnpm install", since: ago(60))
        #expect(line(item(.approval, e)).text == "Codex wants to run a command · in luna-notch")
        e.approval = ApprovalInfo(sessionId: "s", tool: "Edit", command: "a.swift", since: ago(60))
        #expect(line(item(.approval, e)).text == "Codex wants to change files · in luna-notch")
        e.approval = ApprovalInfo(sessionId: "s", tool: "WebFetch", command: "x", since: ago(60))
        #expect(line(item(.approval, e)).text == "Codex wants to use WebFetch · in luna-notch")
        e.asker = nil
        #expect(line(item(.approval, e)).text == "Claude Code wants to use WebFetch")
    }

    @Test func aTicketGateSaysWhatIsReady() {
        let id = UUID()
        var f = facts
        f.tickets[id] = InboxTicketFacts(label: "LUNA-41", title: "Composer keeps the draft", steps: 6, size: "M", criteriaDone: 4, criteriaTotal: 4, questions: 2)
        #expect(line(item(.plan, entry(.plan), task: id), f) == InboxLine(text: "The plan is ready · 6 steps · size M", strong: "The plan is ready"))
        #expect(line(item(.plan, entry(.plan)), f).text == "The plan is ready", "no facts, no parts")
        #expect(line(item(.check, entry(.plan), task: id), f).text == "The test check is ready · 4 of 4 criteria have a test")
        #expect(line(item(.design, entry(.plan))).text == "The design is ready · sign it off")
        #expect(line(item(.memory, entry(.plan))).text == "The rules it learned are ready · keep them or not")
        #expect(line(item(.answers, entry(.plan), task: id), f).text == "2 questions before the plan · the planner asks")
        #expect(line(item(.answers, entry(.plan))).text == "Questions before the plan · the planner asks")
        let setup = machine("task:s", why: "the toolchain is missing")
        #expect(line(item(.setup, entry(.plan, machine: setup))).text == "The setup waits for you · the toolchain is missing")
    }

    @Test func aShipLineNamesItsPullRequest() {
        let m = machine("task:a", why: "all gates passed", extra: ["pr": ["repo": "acme/luna-notch", "number": 30, "url": "https://github.com/acme/luna-notch/pull/30",
                                                                          "checks": ["state": "success", "passed": 7, "total": 7, "failed": .array([])]]])
        let l = line(item(.ship, entry(.ship, machine: m)))
        #expect(l == InboxLine(text: "Ready to ship · luna-notch #30 · 7 of 7 green", strong: "Ready to ship", tone: .good))
        #expect(line(item(.ship, entry(.ship, machine: machine("task:b", why: "approved")))).text == "Ready to ship · approved")
    }

    @Test func aFailedRunSaysWhatBroke() {
        let m = machine("task:f", split: "failed", extra: ["tries": 3, "lastRun": ["stage": "verify", "summary": "hooks.test.ts: 2 tests fail\nthe release is twice"]])
        let l = line(item(.failed, entry(.failed, machine: m)))
        #expect(l == InboxLine(text: "Tests failed 3 times · hooks.test.ts: 2 tests fail · the Harness stopped", strong: "Tests failed 3 times", tone: .bad))
        let once = machine("task:g", split: "failed", extra: ["tries": 1, "lastRun": ["stage": "build"]])
        #expect(line(item(.failed, entry(.failed, machine: once))).text == "Build failed · the Harness stopped")
        let red = machine("task:h", split: "failed", extra: ["lastRun": ["stage": "verify", "summary": "x"],
                                                              "pr": ["repo": "a/b", "number": 1, "url": "u", "checks": ["state": "failure", "passed": 0, "total": 1, "failed": ["lint"]]]])
        #expect(line(item(.failed, entry(.failed, machine: red))).text == "Tests failed · lint · the Harness stopped")
    }

    @Test func aPullRequestUsesGitsLineWhenGitHoldsIt() {
        let p = pr(212)
        let pull = GitPull(pr: p, mine: false, reviewRequested: true, checks: GitChecks.of(p))
        let e = { () -> InboxQueue.Entry in var e = entry(.review, since: 3 * 86_400); e.pr = p; return e }()
        var f = facts
        f.pulls[p.id] = pull
        f.git = GitStoryFacts(now: now)
        let l = line(item(.pr, e), f)
        #expect(l.text == GitStory.line(pull, GitStoryFacts(now: now)).text)
        let own = line(item(.pr, e))
        #expect(own == InboxLine(text: "Review requested · asked 3 d ago", strong: "Review requested"))
        let checks = { () -> InboxQueue.Entry in var e = entry(.checks, since: 86_400); e.pr = p; return e }()
        #expect(line(item(.pr, checks)).text == "CI failed · asked 1 d ago")
    }

    @Test func theQuietKindsSayHowLong() {
        var t = entry(.stale, since: 26 * 60)
        t.ticket = InboxQueue.Ticket(display: "LUNA-29", title: "Board", stage: "Build")
        #expect(line(item(.quiet, t)) == InboxLine(text: "Nothing heard for 26 m · in Build"))
        var q = entry(.quiet, since: 26 * 60)
        q.quiet = StallWatch.Quiet(session: UUID(), who: "Claude Code in Usage", project: nil, since: ago(26 * 60), last: nil)
        #expect(line(item(.session, q)).text == "Claude Code in Usage has gone quiet · 26 m")
        #expect(line(item(.paused, entry(.waiting, machine: machine("task:p", why: "resets at 10:00")))).text == "Paused at the usage limit · resets at 10:00")
    }

    @Test func aStepAndAProposalNameWho() {
        var s = entry(.step)
        s.step = SessionAsks.Step(id: UUID(), session: UUID(), title: "sign in to Sentry", why: "w", since: ago(60), who: "Claude Code in pandacode", project: nil)
        #expect(line(item(.step, s)) == InboxLine(text: "Claude Code in pandacode asks you to sign in to Sentry", strong: "Claude Code in pandacode asks you to"))
        var p = entry(.proposal)
        p.proposal = InboxQueue.Proposal(id: UUID(), session: UUID(), title: "Create tickets", destination: "board", who: "Claude Code", since: ago(60))
        #expect(line(item(.proposal, p)).text == "Claude Code sent a proposal · from a session")
        let c = machine("changes:c1", kind: "changes", split: "review", why: "6 changes to look at", extra: ["ref": ["label": "Codex on this Mac"]])
        #expect(line(item(.proposal, entry(.proposal, machine: c))).text == "Codex on this Mac sent a proposal · 6 changes to look at")
        #expect(InboxStory.story(item(.proposal, entry(.proposal, machine: c)), facts).label == "Proposal")
        let d = machine("d:1", kind: "ticket_draft", split: "machine", why: "a draft of 3 tickets")
        #expect(line(item(.draft, entry(.machine, machine: d))).text == "A draft of 3 tickets · nothing leaves before you approve")
    }

    @Test func theSetupKindsSayWhatBlocks() {
        let base = machine("base:orc", kind: "base", split: "machine", why: "the devcontainer changed", extra: ["ref": ["label": "orc", "repo": "acme/orc"]])
        #expect(line(item(.base, entry(.machine, machine: base))).text == "The devcontainer changed · runs on orc wait for it")
        let mcp = line(item(.mcp, entry(.machine, machine: machine("mcp:x", kind: "mcp", split: "machine"))))
        #expect(mcp == InboxLine(text: "Not logged in · sessions that use it can't call it", strong: "Not logged in", tone: .warn))
        #expect(line(item(.budget, entry(.machine, machine: machine("b:x", kind: "budget", split: "machine", why: "limit reached")))).tone == .warn)
        #expect(line(item(.jira, entry(.machine, machine: machine("j:x", kind: "jira", split: "machine", why: "no such status")))).text == "Jira refused the move · no such status")
        #expect(line(item(.other, entry(.machine, machine: machine("o:x", kind: "later", split: "unknown", why: "something new")))) == InboxLine(text: "something new"))
    }

    @Test func aDoneItemSaysNothingWasSent() {
        let m = machine("pr:acme/app#1", kind: "pr", split: "pr", extra: ["doneAt": .string(iso(ago(2400)))])
        #expect(line(marked(.pr, m)) == InboxLine(text: "Marked done · nothing was sent"))
    }

    // MARK: - The timer

    private func gated(_ kind: InboxKind, action: String? = nil, attempt: Int? = nil, of: Int? = nil, in secs: TimeInterval = 720) -> InboxItem {
        var auto: [String: WireValue] = ["at": .string(iso(later(secs)))]
        if let action { auto["action"] = .string(action) }
        if let attempt { auto["attempt"] = .int(attempt) }
        if let of { auto["of"] = .int(of) }
        let m = machine("task:g", extra: ["gate": ["id": "g1", "auto": .object(auto), "autoOff": .null, "together": true]])
        return item(kind, entry(.plan, machine: m))
    }

    @Test func anAutoAnswerCountsDown() {
        #expect(InboxStory.timer(gated(.plan), now: now, calendar: utc) == InboxTimer(glyph: .clock, text: "auto-approves in 12 m"))
        #expect(InboxStory.timer(gated(.failed, action: "retry", attempt: 2, of: 3), now: now, calendar: utc)?.text == "retries in 12 m · try 2 of 3")
        #expect(InboxStory.timer(gated(.failed, action: "retry"), now: now, calendar: utc)?.text == "retries in 12 m")
        #expect(InboxStory.timer(gated(.failed, action: "suggestion"), now: now, calendar: utc)?.text == "the Harness answers in 12 m")
    }

    @Test func aHeldGateHasNoTimer() {
        let m = machine("task:g", extra: ["gate": ["id": "g1", "auto": ["held": true, "at": .string(iso(later(720)))], "autoOff": .null, "together": true]])
        #expect(InboxStory.timer(item(.plan, entry(.plan, machine: m)), now: now, calendar: utc) == nil)
        #expect(InboxStory.timer(item(.plan, entry(.plan)), now: now, calendar: utc) == nil)
    }

    @Test func aSnoozeWakesTodayOrLater() {
        let today = machine("task:a", extra: ["snoozedUntil": .string(iso(later(8 * 3600)))])
        #expect(InboxStory.timer(marked(.plan, today), now: now, calendar: utc) == InboxTimer(glyph: .moon, text: "wakes at 18:00"))
        // Monday 2026-12-07, 09:00 UTC.
        let monday = machine("task:b", extra: ["snoozedUntil": .string(iso(Date(timeIntervalSince1970: 1_796_119_200 + 6 * 86_400 - 3600)))])
        #expect(InboxStory.timer(marked(.plan, monday), now: now, calendar: utc)?.text == "wakes Monday 09:00")
    }

    @Test func aDoneItemSaysHowLongAgo() {
        let m = machine("task:a", extra: ["doneAt": .string(iso(ago(2400)))])
        #expect(InboxStory.timer(marked(.ship, m), now: now, calendar: utc) == InboxTimer(glyph: .check, text: "done 40 m ago"))
    }

    // MARK: - Style, who, story

    @Test func eachKindHasItsButtonStyle() {
        let e = entry(.plan)
        for k in [InboxKind.question, .approval] { #expect(InboxStory.style(item(k, e)) == .primary, "\(k)") }
        for k in [InboxKind.quiet, .paused, .session, .mcp, .budget, .jira] { #expect(InboxStory.style(item(k, e)) == .hover, "\(k)") }
        for k in [InboxKind.plan, .check, .ship, .failed, .pr, .base, .answers, .draft] { #expect(InboxStory.style(item(k, e)) == .tinted, "\(k)") }
        let snoozed = machine("task:a", extra: ["snoozedUntil": .string(iso(later(3600)))])
        #expect(InboxStory.style(marked(.plan, snoozed)) == .hover)
        let done = machine("task:b", extra: ["doneAt": .string(iso(ago(60)))])
        #expect(InboxStory.style(marked(.question, done)) == .hover)
    }

    @Test func theStoryHasItsWhoAndItsAge() {
        var e = entry(.approval, since: 60)
        e.asker = InboxQueue.Asker(who: "Codex", agent: .codex)
        e.approval = ApprovalInfo(sessionId: "s", tool: "Bash", command: "ls", since: ago(60))
        #expect(InboxStory.who(item(.approval, e)) == .agent(.codex))
        var r = entry(.review, since: 3 * 86_400)
        r.pr = pr(212)
        let s = InboxStory.story(item(.pr, r, late: true), facts, calendar: utc)
        #expect(s.who == .person("mkato") && s.age == "3 d" && s.late && s.label == "pandacode #212" && s.title == "PR 212" && s.button == nil)
        #expect(InboxStory.who(item(.plan, entry(.plan))) == nil)
    }

    // MARK: - The box

    @Test func aQuestionBoxHoldsTheQuestion() {
        var q = PendingQuestion(sessionId: "s", header: "Host", question: "Keep the host per session?", options: ["A", "B"])
        q.answerable = true
        var e = entry(.question, since: 240)
        e.question = q
        let b = InboxStory.box(item(.question, e), facts, calendar: utc)
        #expect(b == InboxBox(tone: .question, symbol: "bubble.left", title: "Claude Code asks", right: "4 m ago", sentence: "Keep the host per session?"))
    }

    @Test func anApprovalBoxHoldsTheCommand() {
        var e = entry(.approval, since: 60)
        e.asker = InboxQueue.Asker(who: "Codex", project: "luna-notch", agent: .codex)
        e.approval = ApprovalInfo(sessionId: "s", tool: "Bash", command: "pnpm install --frozen-lockfile", since: ago(60))
        let b = InboxStory.box(item(.approval, e), facts, calendar: utc)
        #expect(b.tone == .warn && b.title == "Codex wants to run a command" && b.right == "1 m ago")
        #expect(b.mono == "$ pnpm install --frozen-lockfile" && b.monoNote == "Bash · in luna-notch")
    }

    @Test func aPlanBoxNamesItsBranchAndItsAutoApproval() {
        let id = UUID()
        var f = facts
        f.tickets[id] = InboxTicketFacts(label: "LUNA-41", title: "T", branch: "feat/draft-per-session")
        let m = machine("task:p", extra: ["gate": ["id": "g", "auto": ["at": .string(iso(later(720)))], "autoOff": .null, "together": true]])
        let i = item(.plan, entry(.plan, machine: m), task: id)
        let b = InboxStory.box(i, f, calendar: utc)
        #expect(b.tone == .accent && b.symbol == "checkmark.seal" && b.title == "The plan is ready" && b.right == "waiting 40 m")
        #expect(b.sentence == "Approve it, and the Harness builds it on feat/draft-per-session.")
        #expect(b.auto == "Approves itself at 10:12, in 12 m")
        f.tickets[id]?.branch = nil
        #expect(InboxStory.box(i, f, calendar: utc).sentence == "Approve it, and the Harness builds it.")
    }

    @Test func aFailedBoxShowsWhatTheRunSaid() {
        let m = machine("task:f", split: "failed", extra: ["tries": 3, "lastRun": ["stage": "verify", "summary": "line 1\nline 2\nline 3\nline 4\nline 5"]])
        let i = item(.failed, entry(.failed, since: 2 * 3600, machine: m), late: true)
        let b = InboxStory.box(i, facts, calendar: utc)
        #expect(b.tone == .bad && b.title == "Tests failed 3 times" && b.right == "2 h · late")
        #expect(b.sentence == "The Harness stopped after 3 tries in Verify.")
        #expect(b.mono == "line 1\nline 2\nline 3\nline 4")
    }

    /// RFC 0019: a draft's Dockerfile waits with its branch. No run waits for it: only the draft's own proof does.
    @Test func aDraftsDockerfileIsNamedByItsBranch() {
        let draft = machine("base:orc:draft", kind: "base", split: "machine", why: ".devcontainer/Dockerfile waits for approval", title: "acme/orc",
                            extra: ["ref": ["label": "orc", "repo": "acme/orc", "branch": "luna/setup"]])
        let row = line(item(.base, entry(.machine, machine: draft)))
        #expect(row.text == "The Dockerfile of the branch luna/setup waits for approval · its draft proof waits for it" && row.strong == "The Dockerfile of the branch luna/setup waits for approval")
        let b = InboxStory.box(item(.base, entry(.machine, since: 5 * 3600, machine: draft)), facts, calendar: utc)
        #expect(b.title == "A draft's Dockerfile waits for approval" && b.symbol == "server.rack" && b.right == "5 h")
        #expect(b.sentence == "orc has a Dockerfile on the branch luna/setup that nobody approved. Its draft proof builds nothing until you approve it. Tickets on orc keep the image they have.")
        #expect(InboxVerbs.imageQuestion(draft) == "Approve the Dockerfile of the branch luna/setup of acme/orc?")
        #expect(InboxQueue.machineNotes(draft) == [".devcontainer/Dockerfile waits for approval", "A draft's, on the branch luna/setup: only its proof waits for it"], "the notch's card names the branch too")
        let merged = machine("base:orc:dockerfile", kind: "base", split: "machine", title: "acme/orc", extra: ["ref": ["label": "orc", "repo": "acme/orc"]])
        #expect(InboxVerbs.imageQuestion(merged) == "Approve the image for acme/orc?")
        // A Harness that names the draft only in its words: the row and the box still say what waits, and what does not.
        let worded = machine("base:orc:dockerfile", kind: "base", split: "machine", why: ".devcontainer/Dockerfile of the draft luna/setup waits for approval", title: "acme/orc",
                             extra: ["ref": ["label": "orc", "repo": "acme/orc"]])
        #expect(line(item(.base, entry(.machine, machine: worded))).text == row.text)
        #expect(InboxStory.box(item(.base, entry(.machine, since: 5 * 3600, machine: worded)), facts, calendar: utc) == b)
    }

    @Test func anImageAndALoginHaveTheirOwnBoxes() {
        let base = machine("base:orc", kind: "base", split: "machine", why: "The devcontainer changed", extra: ["ref": ["label": "orc", "repo": "acme/orc"]])
        let b = InboxStory.box(item(.base, entry(.machine, since: 5 * 3600, machine: base)), facts, calendar: utc)
        #expect(b.title == "The sandbox image changed" && b.symbol == "server.rack" && b.right == "5 h")
        #expect(b.sentence == "orc's devcontainer changed. Runs on orc wait until you approve the new image.")
        let mcp = machine("mcp:sentry", kind: "mcp", split: "machine", extra: ["ref": ["label": "sentry"]])
        let l = InboxStory.box(item(.mcp, entry(.machine, machine: mcp)), facts, calendar: utc)
        #expect(l.tone == .warn && l.symbol == "key" && l.title == "The Sentry MCP server needs a login")
        #expect(l.sentence == "Sessions that use Sentry can't call it until you log in.")
    }

    @Test func aSnoozedAndADoneBoxAreIdle() {
        let s = machine("task:s", extra: ["snoozedUntil": .string(iso(later(8 * 3600)))])
        let sb = InboxStory.box(marked(.plan, s), facts, calendar: utc)
        #expect(sb.tone == .idle && sb.symbol == "moon" && sb.title == "Snoozed: wakes at 18:00" && sb.right == "or earlier, when it changes")
        let d = machine("task:d", extra: ["doneAt": .string(iso(ago(2400)))])
        let db = InboxStory.box(marked(.ship, d), facts, calendar: utc)
        #expect(db == InboxBox(tone: .idle, symbol: "checkmark", title: "Done 40 m ago", right: "today", sentence: "Marked done: nothing was sent."))
    }

    // MARK: - Tabs

    @Test func eachKindHasItsTabs() {
        let e = entry(.plan)
        func tabs(_ k: InboxKind) -> [InboxTab] { InboxStory.tabs(item(k, e)) }
        #expect(tabs(.question) == [.context, .session] && tabs(.approval) == [.context, .session])
        for k in [InboxKind.plan, .check, .design, .setup, .memory, .ship] { #expect(tabs(k) == [.plan, .details, .activity], "\(k)") }
        #expect(tabs(.failed) == [.said, .details, .activity] && tabs(.pr) == [.activity, .threads] && tabs(.base) == [.change, .details])
        for k in [InboxKind.waiting, .quiet, .mcp, .draft, .other] { #expect(tabs(k) == [.details, .activity], "\(k)") }
        #expect(InboxTab.said.label == "What it said" && InboxTab.change.label == "The change")
    }

    // MARK: - The band and the zero line

    private func band(_ view: InboxView, shown: Int = 9, late: Int = 2, oldest: Date? = nil, unseen: Int = 5, seenAt: Date? = nil,
                      snoozed: [InboxItem] = [], done: Int = 4, harness: InboxHarness = .live) -> String {
        InboxStory.band(view: view, shown: shown, late: late, oldest: oldest ?? ago(3 * 86_400), unseen: unseen, seenAt: seenAt, snoozed: snoozed,
                        done: done, harness: harness, now: now, calendar: utc)
    }

    private func snoozedItem(_ until: TimeInterval) -> InboxItem {
        marked(.plan, machine("task:z", extra: ["snoozedUntil": .string(iso(later(until)))]))
    }

    @Test func theBandSaysWhatTheViewHolds() {
        #expect(band(.needsYou) == "9 need you · 2 late · the oldest waits 3 d")
        #expect(band(.needsYou, shown: 1, late: 0, oldest: nil).contains("1 needs you"))
        #expect(InboxStory.band(view: .needsYou, shown: 3, late: 0, oldest: nil, unseen: 0, seenAt: nil, snoozed: [], done: 0, harness: .live, now: now,
                                calendar: utc) == "3 need you", "zero parts are left out")
        #expect(band(.changed, seenAt: ago(3000)) == "5 since you looked at 09:10")
        #expect(band(.changed) == "5 in the last day")
        #expect(band(.snoozed, snoozed: [snoozedItem(8 * 3600), snoozedItem(3600)]) == "2 snoozed · the next wakes at 11:00")
        #expect(band(.done) == "4 done · each comes back when it changes")
        #expect(band(.done, done: 0) == "each comes back when it changes")
        #expect(band(.group(.questions), shown: 3) == "3 · sessions wait for your answer")
        #expect(band(.group(.approve), shown: 3) == "3 · the oldest first")
        #expect(band(.project("orc"), shown: 3) == "3 · the oldest first")
    }

    @Test func theBandSaysWhereTheHarnessStands() {
        #expect(band(.needsYou, harness: .reading) == "Reading the Harness…")
        #expect(band(.needsYou, harness: .offline("no route")) == "Harness offline · this Mac's questions only")
        #expect(band(.needsYou, harness: .notSetUp) == "No Harness · this Mac's questions only")
        #expect(band(.needsYou, shown: 0) == "Nothing needs you")
    }

    @Test func inboxZeroSaysWhatIsDoneAndSnoozed() {
        #expect(InboxStory.zeroLine(doneToday: 4, snoozed: [snoozedItem(8 * 3600), snoozedItem(86_400)], now: now, calendar: utc)
                == "4 done today · 2 snoozed, the next wakes at 18:00")
        #expect(InboxStory.zeroLine(doneToday: 0, snoozed: [snoozedItem(8 * 3600)], now: now, calendar: utc) == "1 snoozed, the next wakes at 18:00")
        #expect(InboxStory.zeroLine(doneToday: 2, snoozed: [], now: now, calendar: utc) == "2 done today")
        #expect(InboxStory.zeroLine(doneToday: 0, snoozed: [], now: now, calendar: utc) == "Nothing done or snoozed yet")
    }
}
