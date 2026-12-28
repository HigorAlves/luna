import Foundation
import LunaCore
import LunaDesign
import LunaMachine
import BuddyEngine

/// What a verb does, each through the path Luna already has: a request of this Mac through `InboxDeck`, a ticket's gate through
/// `TicketVerbs` (asked first), a pull request in Git, a proposal through `ProposalDesk` or `ChangeDesk`, the machine's hints through `POST /inbox/{key}/act`,
/// an opening through `BoardNavigator`. Marks are `InboxStore`'s.
///
/// A refusal that comes after the verb left (the machine's, Git's, a proposal's) is said through the board's `refuse`, as `TicketVerbs` says its own.
@MainActor
struct InboxActs {
    let verbs: TicketVerbs?
    let keys: KeyDesk
    var deck: InboxDeck = .shared
    var machine: InboxMachine = .shared
    var board: BoardStore = .shared
    var nav: BoardNavigator = .shared
    var git: GitStore = .shared
    var gitActions: GitActions = .shared
    var proposals: ProposalDesk = .shared
    var changes: ChangeDesk = .shared
    var runs: RunController = .shared
    /// Opens a page of the web. Nil: the navigator's, which opens nothing in the test host.
    var browse: (@MainActor (URL) -> Void)? = nil

    /// What a prompt of this file is about: a request, a proposal or one of the machine's items.
    private struct Subject: KeyTarget {
        let id: String
        let name: String
        let rev: Int
        static let many = "items"
    }

    // MARK: - What is asked first

    /// The question a verb asks first; nil for one that runs at once. A ticket's is `TicketVerbs.prompt`; Deny… takes a note
    /// (`KeyPrompt.Body.text`); a draft, an image and a proposal take y.
    func prompt(_ verb: InboxVerb, _ item: InboxItem) -> KeyPrompt? {
        switch verb {
        case .deny: return denyPrompt(item)
        case .ignoreProposal: return ignorePrompt(item)
        case .approveDraft, .ignoreDraft, .approveImage: return hintPrompt(verb, item)
        default:
            guard let gate = verb.gate, let verbs, let ticket = verbs.ticket(item.taskId) else { return nil }
            // A duplicate is answered, never approved.
            return verbs.prompt(gate == .approve && ticket.asksDedup ? .dedup : gate, ticket)
        }
    }

    // MARK: - Running

    /// Runs a verb that is not a mark: asks first through `keys` when it asks. Nil when it went, else why not.
    @discardableResult
    func run(_ verb: InboxVerb, _ item: InboxItem) -> String? {
        if verb.isMark { return "\(verb.title) is the list's own." }
        if let question = prompt(verb, item) {
            return keys.ask(question) ? nil : "Answer the open question first."
        }
        switch verb {
        case .answer:
            guard let e = item.entry, let q = e.question, q.answerable else { return "Claude Code asks this in the terminal." }
            guard deck.answer(q) != nil else { return "Pick an answer first." }
            deck.perform(.answer, on: e)
            return nil
        case .allowOnce: return request(.allow, item)
        case .alwaysAllow: return request(.alwaysAllow, item)
        case .openSession: return request(.openSession, item)
        case .reply: return request(.reply, item)
        case .stepDone: return request(.stepDone, item)
        case .notNow: return request(.notNow, item)
        case .askWhere: return request(.askWhere, item)
        case .stopTurn: return request(.stopTurn, item)
        case .keepWaiting: return request(.keepWaiting, item)
        case .deny: return "That request is gone."
        case .reviewInGit: return reviewInGit(item)
        case .handToHarness: return agent(.review, item)
        case .fixCI: return agent(.fixCI, item)
        case .readProposal:
            // A terminal's: the side panel holds its card.
            if let m = item.machine {
                InboxMachine.open(m, inbox: machine, nav: nav)
                return nil
            }
            guard item.entry?.proposal != nil else { return "That proposal is gone." }
            return request(.openProposal, item)
        case .ignoreProposal: return "That proposal is gone."
        case .readDraft:
            guard let m = item.machine else { return "That draft is gone." }
            InboxMachine.open(m, inbox: machine, nav: nav)
            return nil
        case .approveDraft, .ignoreDraft, .approveImage: return "That item is gone."
        case .logIn: return send(.login, item)
        case .open:
            open(item)
            return nil
        case .openTicket:
            return openPage(item)
        case .approve, .ship, .retry, .resume, .answerQuestions, .sendBack, .reject, .archive, .openRun, .abort, .raise, .hold:
            return ticketVerb(verb, item)
        case .snooze, .done, .wake, .undo:
            return "\(verb.title) is the list's own."
        }
    }

    /// ↩: an answerable question answers (`InboxDeck.perform(.answer)`), else where it is acted on.
    func open(_ item: InboxItem) {
        switch item.kind {
        case .question:
            if item.entry?.question?.answerable == true {
                if let why = run(.answer, item) { board.refuse(why) }
            } else {
                run(.openSession, item)
            }
        case .approval, .step, .session:
            run(.openSession, item)
        case .quiet where item.entry?.quiet != nil:
            run(.openSession, item)
        case .pr:
            if let why = reviewInGit(item) { board.refuse(why) }
        case .proposal:
            run(.readProposal, item)
        case .draft, .base, .mcp:
            if let m = item.machine { InboxMachine.open(m, inbox: machine, nav: nav) }
        default:
            if let why = openPage(item) { board.refuse(why) }
        }
    }

    /// 1–4 on a question: `InboxDeck.pick`.
    func pick(_ n: Int, _ item: InboxItem) {
        guard let e = item.entry else { return }
        deck.pick(n, on: e)
    }

    // MARK: - A request of this Mac

    private func request(_ action: InboxQueue.Action, _ item: InboxItem) -> String? {
        guard let e = item.entry else { return "That is not a request of this Mac." }
        let wants: Bool = switch action {
        case .allow, .alwaysAllow: e.approval != nil
        case .openProposal: e.proposal != nil
        case .stepDone, .notNow: e.step != nil
        case .askWhere, .stopTurn, .keepWaiting: e.quiet != nil
        default: true
        }
        guard wants else { return "That request is gone." }
        deck.perform(action, on: e)
        return nil
    }

    private func denyPrompt(_ item: InboxItem) -> KeyPrompt? {
        guard let e = item.entry, e.approval != nil else { return nil }
        let deck = deck
        let name = InboxQueue.title(e)
        return KeyPrompt(Subject(id: e.id, name: name, rev: 0), question: "Deny \(name)?", facts: does(.deny, item), verb: "Deny", accepts: .yOrReturn,
                         body: .text(.init(hint: "A note for the agent, if any")),
                         stillValid: { subject in deck.entries().contains { $0.id == subject.id } }) { subject, reply in
            guard case .text(let note) = reply, let e = deck.entries().first(where: { $0.id == subject.id }) else { return }
            deck.deny(e, note: note.isEmpty ? nil : note)
        }
    }

    // MARK: - A ticket

    private func ticketVerb(_ verb: InboxVerb, _ item: InboxItem) -> String? {
        guard let gate = verb.gate else { return "Nothing to do." }
        guard let verbs else { return "Tickets are on the Harness only." }
        guard let ticket = verbs.ticket(item.taskId) else { return "That ticket isn't here." }
        switch gate {
        case .run: return openRun(item)
        case .answer: return openPage(item)
        case .resume, .hold:
            verbs.run(gate, ticket)
            return nil
        default: return "\(verb.title) has nothing to ask now."
        }
    }

    /// As the board does: the live session of the ticket's run, else its page.
    private func openRun(_ item: InboxItem) -> String? {
        guard let id = item.taskId else { return "That ticket isn't here." }
        if let task = board.task(id), let live = runs.liveSession(for: task) {
            nav.show(session: live.id.uuidString)
        } else {
            nav.showPage(id)
        }
        return nil
    }

    private func openPage(_ item: InboxItem) -> String? {
        if let id = item.taskId {
            nav.showPage(id)
            return nil
        }
        guard let m = item.machine else { return "There is no page for it." }
        InboxMachine.open(m, inbox: machine, nav: nav)
        return nil
    }

    // MARK: - A pull request

    /// The pull request's address: the machine's `ref`, else its key, else the entry's.
    private func pullURL(_ item: InboxItem) -> URL? {
        if let m = item.machine, case .pull(let url) = InboxMachine.place(m) { return url }
        return item.entry?.pr?.url
    }

    /// Git's review page: the pull request is picked there, then its review opens (`GitStore.review`).
    private func reviewInGit(_ item: InboxItem) -> String? {
        guard let url = pullURL(item) else { return "That pull request has no address." }
        nav.showGit(pick: url)
        let id = git.pulls.first { $0.pr.url == url }?.id ?? item.machine.flatMap { InboxMachine.pullID($0.key) }
        if let id { git.review(id, path: nil) }
        return nil
    }

    /// Hand to the Harness and Fix CI start the agent's task at once, as the notch does; with a clone to make or a blocker, Git's page asks.
    private func agent(_ job: GitAction, _ item: InboxItem) -> String? {
        guard let url = pullURL(item), let pull = git.pulls.first(where: { $0.pr.url == url }),
              GitInbox.blocker(pull, job, directBuild: GitStore.directBuild) == nil, !GitInbox.needsClone(pull, job) else {
            return reviewInGit(item)
        }
        let gitActions = gitActions, board = board
        Task {
            do { try await gitActions.start(job, pull) } catch { board.refuse(error.localizedDescription) }
        }
        return nil
    }

    // MARK: - A proposal

    /// Ignore asks y first. A proposal's tickets are made only from its own card (a click there), so the Inbox reads it.
    private func ignorePrompt(_ item: InboxItem) -> KeyPrompt? {
        if let set = changeSet(item) { return ignorePrompt(set, item) }
        guard let p = item.entry?.proposal, let card = proposals.book.card(p.id), card.isOpen else { return nil }
        let proposals = proposals
        let still: @MainActor (Subject) -> Bool = { _ in proposals.book.card(card.id)?.isOpen == true }
        let subject = Subject(id: card.id.uuidString, name: p.title, rev: card.revision)
        let facts = [KeyPrompt.Fact(label: "From", value: p.who), KeyPrompt.Fact(label: "Where", value: p.destination)]
        return KeyPrompt(subject, question: "Ignore \(p.title)?", facts: facts + does(.ignoreProposal, item), verb: "Ignore", accepts: .yOnly, stillValid: still) { _, _ in
            proposals.refuse(card.id)
        }
    }

    /// The set of changes an item is about: a terminal's by the machine's item, a session's by its card.
    private func changeSet(_ item: InboxItem) -> ChangeSet? {
        if let m = item.machine { return changes.set(inbox: m.key) }
        return item.entry?.proposal.flatMap { p in changes.waiting.first { UUID(uuidString: $0.id) == p.id } }
    }

    private func ignorePrompt(_ set: ChangeSet, _ item: InboxItem) -> KeyPrompt {
        let changes = changes, board = board
        let still: @MainActor (Subject) -> Bool = { _ in changeSet(item).map { $0.hash == set.hash && !changes.isApplying($0) } == true }
        let facts = [KeyPrompt.Fact(label: "From", value: set.from.label), KeyPrompt.Fact(label: "What", value: ChangeWords.waits(set))]
        return KeyPrompt(Subject(id: set.id, name: set.title, rev: 0), question: "Ignore \(set.title)?", facts: facts + does(.ignoreProposal, item), verb: "Ignore",
                         accepts: .yOnly, stillValid: still) { _, _ in
            Task {
                await changes.dismiss(set.id)
                if let why = changes.refusals[set.id] { board.refuse(why) }
            }
        }
    }

    // MARK: - The machine's drafts, images and logins

    private nonisolated static func hint(_ verb: InboxVerb) -> InboxHint? {
        switch verb {
        case .approveDraft, .approveImage: .approve
        case .ignoreDraft: .ignore
        case .logIn: .login
        default: nil
        }
    }

    private func hintPrompt(_ verb: InboxVerb, _ item: InboxItem) -> KeyPrompt? {
        guard let m = item.machine, let hint = Self.hint(verb) else { return nil }
        let inbox = machine
        let question: String = switch verb {
        case .ignoreDraft: "Ignore \(m.title)?"
        case .approveImage: "Approve the image for \(m.title)?"
        default: "Approve \(m.title)?"
        }
        return KeyPrompt(Subject(id: m.key, name: m.title, rev: m.rev), question: question, facts: does(verb, item), verb: verb == .ignoreDraft ? "Ignore" : "Approve",
                         accepts: .yOnly, stillValid: { subject in inbox.items?.contains { $0.key == subject.id && $0.rev == subject.rev } == true }) { _, _ in
            _ = send(hint, item)
        }
    }

    /// `POST /inbox/{key}/act`; a login's page opens in the browser. A refusal is said when it comes.
    private func send(_ hint: InboxHint, _ item: InboxItem) -> String? {
        guard let m = item.machine else { return "That item isn't the Harness's." }
        let inbox = machine, board = board
        Task {
            let result = await inbox.act(m, hint)
            if let why = result.why {
                board.refuse(why)
            } else if let url = result.url {
                visit(url)
            }
        }
        return nil
    }

    private func visit(_ url: URL) {
        if let browse { browse(url) } else { nav.openOnGitHub(url) }
    }

    // MARK: - Words

    /// What the verb does, as the study words it: the line a prompt shows under its question.
    private func does(_ verb: InboxVerb, _ item: InboxItem) -> [KeyPrompt.Fact] {
        InboxVerbs.lines(item, InboxVerbFacts()).first { $0.verb == verb }.map { [KeyPrompt.Fact(label: "Then", value: $0.does)] } ?? []
    }
}
