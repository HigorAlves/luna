import Foundation

// MARK: - GitHealth
// GitHub's sync health in words: the band's pill, the sidebar's accounts, the notices,
// the sync popover and the band's line. It makes Jira's models, so Jira's views draw them.
// Pure: what the machine last said goes in, the words come out.

enum GitBandState: Equatable, Sendable { case offline, notConnected, firstRead(accounts: Int), live }

/// What the band's second line counts.
struct GitBandFacts: Equatable, Sendable {
    var view: GitView = .needsYou
    var shown = 0
    var accounts = 0
    var sort: GitSort = .waiting
    var unseen = 0
    var seenAt: Date? = nil
    var keepsActivity = true
}

enum GitHealth {
    // MARK: Pill

    /// The first that holds: gated, an account refused, GitHub off, the poll's error, reading, else synced.
    /// `reading` comes from the store: true only on the first read and on a read the person started, so the Harness's own reads stay quiet.
    nonisolated static func pill(readAt: Date?, readers: [MachineReader], error: String?, served: Bool?, gated: Bool, reading: Bool,
                                 now: Date) -> JiraPill {
        if gated { return JiraPill(tone: .bad, words: "Harness offline", short: "Offline", help: "Luna can't reach the Harness") }
        let refused = readers.filter { $0.error != nil }.count
        if refused > 0 {
            let words = refused == 1 ? "1 account needs you" : "\(refused) accounts need you"
            return JiraPill(tone: .bad, words: words, short: words, help: "Open the sync details")
        }
        if served == false {
            return JiraPill(tone: .warn, words: "GitHub is off", short: "GitHub is off", help: GitAccountProblems.offLine)
        }
        if error != nil {
            return JiraPill(tone: .bad, words: "GitHub can't be read", short: "Can't be read", help: "Open the sync details")
        }
        if reading { return JiraPill(tone: .reading, words: "Reading GitHub…", short: "Reading…", help: "Luna is reading GitHub") }
        guard let readAt else { return JiraPill(tone: .off, words: "Not synced yet", short: "Not synced yet", help: "Not synced yet") }
        let ago = agoWords(readAt, now: now)
        return JiraPill(tone: .ok, words: "Synced " + ago, short: ago, help: "Synced " + ago)
    }

    // MARK: Accounts

    nonisolated static func accounts(_ readers: [MachineReader], gated: Bool, now: Date, calendar: Calendar = .current) -> [JiraSiteLine] {
        readers.map { reader in
            func line(_ tone: JiraHealthTone, _ words: String) -> JiraSiteLine {
                JiraSiteLine(site: reader.id, tag: reader.name, tone: tone, words: words, count: reader.pulls)
            }
            let asRead = reader.readAt.map { " · as read \(clock($0, calendar))" } ?? ""
            if gated { return line(.off, "Harness offline" + asRead) }
            if reader.error != nil { return line(.bad, "Refused the token" + asRead) }
            guard let read = reader.readAt else { return line(.off, "Not read yet") }
            return line(.ok, "Read " + agoWords(read, now: now))
        }
    }

    // MARK: Notices

    /// Not when gated. Refused accounts first, then GitHub off, the poll's error and the repositories with no account.
    nonisolated static func notices(readers: [MachineReader], error: String?, served: Bool?, unchosen: [String], gated: Bool, counts: [String: Int],
                                    readAt: Date?, calendar: Calendar = .current) -> [JiraNotice] {
        guard !gated else { return [] }
        var out = readers.filter { $0.error != nil }.map {
            refusal($0, count: counts[$0.id] ?? $0.pulls, others: readers.count - 1, calendar: calendar)
        }
        if served == false {
            out.append(JiraNotice(id: "off", tone: .warn, strong: "GitHub is off.", text: GitAccountProblems.offLine, renew: false))
        }
        if let error {
            let seen = readAt.map { "The list shows what was read at \(clock($0, calendar)). " } ?? ""
            out.append(JiraNotice(id: "error", tone: .bad, strong: "GitHub can't be read: \(trimmed(error)).",
                                  text: seen + "Luna tries again by itself.", renew: false))
        }
        if !unchosen.isEmpty {
            out.append(JiraNotice(id: "unchosen", tone: .warn, strong: GitAccountWords.unchosenLine(unchosen), text: "", renew: false))
        }
        return out
    }

    // MARK: Popover

    nonisolated static func popover(readers: [MachineReader], gated: Bool, counts: [String: Int], repos: [String: [String]], now: Date,
                                    calendar: Calendar = .current) -> [JiraPopoverSite] {
        if gated {
            let alert = JiraNotice(id: "harness", tone: .bad, strong: "Luna can't reach the Harness.",
                                   text: "GitHub lives there, so nothing is read or sent. Luna tries again by itself.", renew: false)
            return [JiraPopoverSite(site: "The Harness", tone: .bad, status: "offline", alert: alert, facts: [])]
        }
        return readers.map { reader in
            let count = counts[reader.id] ?? reader.pulls
            var tone = JiraHealthTone.ok
            var status = "not read yet"
            var alert: JiraNotice?
            if reader.error != nil {
                tone = .bad
                status = "refused the token"
                alert = refusal(reader, count: count, others: readers.count - 1, calendar: calendar)
            } else if let read = reader.readAt {
                status = "read " + agoWords(read, now: now)
            } else {
                tone = .off
            }
            var facts: [JiraPopoverSite.Fact] = []
            if let read = reader.readAt {
                facts.append(.init(label: "Read", value: "\(agoWords(read, now: now)) · \(count) \(count == 1 ? "pull request" : "pull requests")"))
            }
            let names = (repos[reader.id] ?? []).map(GitInbox.shortName)
            if !names.isEmpty { facts.append(.init(label: "Repos", value: "", chips: names)) }
            return JiraPopoverSite(site: "\(reader.name) · github.com", tone: tone, status: status, alert: alert, facts: facts)
        }
    }

    nonisolated static func popoverFoot(gated: Bool, readAt: Date?, calendar: Calendar = .current) -> String {
        guard gated else { return "The Harness reads GitHub and tells Luna what changed." }
        return readAt.map { "Last read \(clock($0, calendar))" } ?? "Nothing read yet"
    }

    // MARK: Band

    nonisolated static func band(_ facts: GitBandFacts, state: GitBandState, calendar: Calendar = .current) -> String {
        switch state {
        case .offline: return "Harness offline"
        case .notConnected: return "Not connected"
        case .firstRead(let n): return n > 1 ? "Reading GitHub on \(n) accounts…" : "Reading GitHub…"
        case .live: break
        }
        if facts.view == .changed {
            guard facts.keepsActivity else { return "Update the Harness to see what changed" }
            let since = facts.seenAt.map { "since you looked at \(clock($0, calendar))" } ?? "in the last day"
            guard facts.unseen > 0 else { return "Nothing " + since }
            return "\(facts.unseen) \(since) · pushes, reviews, comments, checks"
        }
        let count = facts.shown == 0 ? "No pull requests" : facts.shown == 1 ? "1 pull request" : "\(facts.shown) pull requests"
        let mixed = facts.accounts > 1 && facts.shown > 0 ? " from \(facts.accounts) accounts" : ""
        return count + mixed + (facts.sort == .waiting ? " · waiting longest first" : " · updated first")
    }

    // MARK: Private

    /// "40 s ago" under a minute, "just now" under 10 s, else "3 m ago".
    private nonisolated static func agoWords(_ date: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 10 { return "just now" }
        if seconds < 60 { return "\(seconds) s ago" }
        return String(JiraWords.readAgo(date, now: now).dropFirst("read ".count))
    }

    private nonisolated static func refusal(_ reader: MachineReader, count: Int, others: Int, calendar: Calendar) -> JiraNotice {
        let shown = reader.readAt.map { "read at \(clock($0, calendar))" } ?? "last read"
        let its = count == 1 ? "Its 1 pull request shows" : "Its \(count) pull requests show"
        let first = count == 0 ? "Luna sends it nothing." : "\(its) as \(shown), and Luna sends it nothing."
        let rest = others <= 0 ? "" : others == 1 ? " The other account carries on." : " The other accounts carry on."
        return JiraNotice(id: reader.id, tone: .bad, strong: "\(reader.name) refused its token.", text: first + rest, renew: true)
    }

    private nonisolated static func trimmed(_ text: String) -> String { text.hasSuffix(".") ? String(text.dropLast()) : text }

    private nonisolated static func clock(_ date: Date, _ calendar: Calendar) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = calendar.timeZone
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }
}
