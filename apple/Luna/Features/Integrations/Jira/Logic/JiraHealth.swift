import Foundation

// MARK: - JiraHealth
// Sync health in one place, in words: the band's pill, the sidebar's site rows,
// the notices over the list, the sync popover and the band's second line.
// Pure: what the machine last said goes in, the words come out.

enum JiraHealthTone: Sendable { case ok, reading, warn, bad, off }

/// The band's pill.
struct JiraPill: Equatable, Sendable { let tone: JiraHealthTone; let words: String; let short: String; let help: String }

/// A site's row in the sidebar.
struct JiraSiteLine: Identifiable, Equatable, Sendable {
    let site: String
    /// "acme" (`JiraMachineWords.tag`).
    let tag: String
    let tone: JiraHealthTone
    /// "Read 3 m ago", "Reading…", "Harness offline · as read 10:09", "Refused the token at 08:50", "Token ends in 11 days".
    let words: String
    /// Its open issues.
    let count: Int
    var id: String { site }
}

/// One notice over the list.
struct JiraNotice: Identifiable, Equatable, Sendable {
    let id: String
    let tone: JiraHealthTone
    /// In bold: "nimbus.atlassian.net refused the token at 08:50."
    let strong: String
    /// "Its 1 issue shows as read then, and Luna sends it nothing. Luna tries again at 10:20."
    let text: String
    let renew: Bool
}

/// One site in the sync popover.
struct JiraPopoverSite: Identifiable, Equatable, Sendable {
    struct Fact: Equatable, Sendable { let label: String; let value: String; var chips: [String] = [] }
    let site: String
    let tone: JiraHealthTone
    /// "read 3 m ago", "reading…", "refused the token", "token ends Jan 3", "offline".
    let status: String
    let alert: JiraNotice?
    let facts: [Fact]
    var id: String { site }
}

/// What the band's second line counts.
struct JiraBandFacts: Equatable, Sendable {
    var open = 0, sites = 0, onBoard = 0, needs = 0, refused = 0, waiting = 0, triage = 0
    var matched = 0, inIntake = 0, brief = 0, tickets = 0, running = 0, due = 0, dueToday = 0, overdue = 0
    var changed = 0
    var seenAt: Date? = nil
    var keepsActivity = true
}

enum JiraBandState: Equatable, Sendable { case offline, notConnected, firstRead(sites: Int), live }

enum JiraHealth {
    /// What is wrong with a site, worst first. Nil: nothing.
    private enum Fault { case expired, refused, unreachable, other, rateLimited, tokenEnds(Int) }

    // MARK: Pill

    /// The first that holds: gated, a site's problem, reading, else synced. `started`: the person asked for this read (R, Read again).
    /// A read the Harness started by itself keeps "Synced N m ago", so the pill does not flicker every few minutes.
    nonisolated static func pill(_ reads: JiraMachineReads?, gated: Bool, now: Date, started: Bool = false,
                                 calendar: Calendar = .current) -> JiraPill {
        if gated { return JiraPill(tone: .bad, words: "Harness offline", short: "Offline", help: "Luna can't reach the Harness") }
        let faults = (reads?.sites ?? []).compactMap { fault($0, now: now, calendar: calendar) }
        if !faults.isEmpty {
            let words = faults.count == 1 ? "1 site needs you" : "\(faults.count) sites need you"
            let bad = faults.contains { severity($0) == .bad }
            return JiraPill(tone: bad ? .bad : .warn, words: words, short: words, help: "Open the sync details")
        }
        if showsReading(reads, started: started) {
            return JiraPill(tone: .reading, words: "Reading Jira…", short: "Reading…", help: "Luna is reading Jira")
        }
        let words = syncedAgo(reads?.readAt, now: now)
        let short = words.hasPrefix("Synced ") ? String(words.dropFirst("Synced ".count)) : words
        return JiraPill(tone: reads?.readAt == nil ? .off : .ok, words: words, short: short, help: words)
    }

    /// "Synced 3 m ago", "Synced just now".
    nonisolated static func syncedAgo(_ date: Date?, now: Date) -> String {
        guard date != nil else { return "Not synced yet" }
        return "Synced " + String(JiraWords.readAgo(date, now: now).dropFirst("read ".count))
    }

    /// "PLAT → luna-notch".
    nonisolated static func projectTitle(key: String, boardProject: String) -> String { "\(key) → \(boardProject)" }

    // MARK: Sites

    nonisolated static func sites(_ reads: JiraMachineReads?, gated: Bool, counts: [String: Int], now: Date,
                                  calendar: Calendar = .current, started: Bool = false) -> [JiraSiteLine] {
        guard let reads else { return [] }
        let names = reads.sites.map(\.site)
        return reads.sites.map { site in
            let tag = JiraMachineWords.tag(site.site, among: names)
            let count = counts[site.site] ?? 0
            func line(_ tone: JiraHealthTone, _ words: String) -> JiraSiteLine {
                JiraSiteLine(site: site.site, tag: tag, tone: tone, words: words, count: count)
            }
            if gated {
                let at = site.readAt ?? reads.readAt
                return line(.off, "Harness offline" + (at.map { " · as read \(clock($0, calendar))" } ?? ""))
            }
            if let wrong = fault(site, now: now, calendar: calendar) {
                return line(severity(wrong), siteWords(wrong, site: site, reads: reads, calendar: calendar))
            }
            if showsReading(reads, started: started) { return line(.reading, "Reading…") }
            guard let read = site.readAt else { return line(.off, "Not read yet") }
            return line(.ok, capital(JiraWords.readAgo(read, now: now)))
        }
    }

    // MARK: Notices

    /// One per failing site when not gated; one for all of them when every site fails.
    nonisolated static func notices(_ reads: JiraMachineReads?, state: JiraStore.State, gated: Bool, counts: [String: Int], now: Date,
                                    calendar: Calendar = .current) -> [JiraNotice] {
        guard !gated, let reads else { return [] }
        let failing: [(JiraSiteFacts, Fault)] = reads.sites.compactMap { site in
            guard let f = fault(site, now: now, calendar: calendar), !isTokenEnd(f) else { return nil }
            return (site, f)
        }
        // A lone site keeps its own notice: it names the site and the time, and has Renew.
        let all = reads.sites.isEmpty ? isFailed(state) : reads.sites.count > 1 && failing.count == reads.sites.count
        if all {
            var why = failing.first?.0.problem ?? "no answer"
            if case .failed(let words) = state { why = words }
            let seen = reads.readAt.map { "The list shows what was read at \(clock($0, calendar)). " } ?? ""
            return [JiraNotice(id: "all", tone: .bad, strong: "Jira can't be read: \(trimmed(why)).",
                               text: seen + "Luna tries again by itself.",
                               renew: failing.contains { renews($0.1) })]
        }
        return failing.map { notice(site: $0.0, fault: $0.1, count: counts[$0.0.site] ?? 0, reads: reads, calendar: calendar) }
    }

    // MARK: Popover

    nonisolated static func popover(_ reads: JiraMachineReads?, gated: Bool, counts: [String: Int], matched: [String: Int], now: Date,
                                    calendar: Calendar = .current, started: Bool = false) -> [JiraPopoverSite] {
        if gated {
            let alert = JiraNotice(id: "harness", tone: .bad, strong: "Luna can't reach the Harness.",
                                   text: "Jira lives there, so nothing is read or sent. Luna tries again by itself.", renew: false)
            return [JiraPopoverSite(site: "The Harness", tone: .bad, status: "offline", alert: alert, facts: [])]
        }
        guard let reads else { return [] }
        return reads.sites.map { site in
            let wrong = fault(site, now: now, calendar: calendar)
            let count = counts[site.site] ?? 0
            var tone = JiraHealthTone.ok
            var status = "not read yet"
            var alert: JiraNotice?
            if let wrong {
                tone = severity(wrong)
                status = popoverStatus(wrong, site: site, calendar: calendar)
                alert = isTokenEnd(wrong)
                    ? JiraNotice(id: site.site, tone: .warn, strong: "The token ends in \(tokenDays(wrong)) days.",
                                 text: "After that, Luna can't read or write this site.", renew: true)
                    : notice(site: site, fault: wrong, count: count, reads: reads, calendar: calendar)
            } else if showsReading(reads, started: started) {
                tone = .reading
                status = "reading…"
            } else if let read = site.readAt {
                status = JiraWords.readAgo(read, now: now)
            } else {
                tone = .off
            }
            return JiraPopoverSite(site: site.site, tone: tone, status: status, alert: alert,
                                   facts: facts(site, reads: reads, count: count, matched: matched, now: now, calendar: calendar))
        }
    }

    /// "Luna reads Jira every 5 minutes and when the Harness says it changed." Gated: "Last read 10:09".
    nonisolated static func popoverFoot(_ reads: JiraMachineReads?, gated: Bool, calendar: Calendar = .current) -> String {
        guard gated else { return "Luna reads Jira every 5 minutes and when the Harness says it changed." }
        return reads?.readAt.map { "Last read \(clock($0, calendar))" } ?? "Nothing read yet"
    }

    // MARK: Band

    nonisolated static func band(_ view: JiraView, _ facts: JiraBandFacts, state: JiraBandState, now: Date,
                                 calendar: Calendar = .current) -> String {
        switch state {
        case .offline: return "Harness offline"
        case .notConnected: return "Not connected"
        case .firstRead(let n): return "Reading your issues on \(n) \(n == 1 ? "site" : "sites")…"
        case .live: break
        }
        func part(_ n: Int, _ text: String) -> String? { n > 0 ? "\(n) \(text)" : nil }
        func join(_ parts: [String?], empty: String) -> String {
            let kept = parts.compactMap { $0 }
            return kept.isEmpty ? empty : kept.joined(separator: " · ")
        }
        switch view {
        case .needs:
            guard facts.needs > 0 else { return "Nothing needs you" }
            return join([part(facts.needs, facts.needs == 1 ? "needs you" : "need you"),
                         part(facts.refused, facts.refused == 1 ? "move refused" : "moves refused"),
                         part(facts.waiting, facts.waiting == 1 ? "waits on you" : "wait on you"),
                         part(facts.triage, "to triage")], empty: "Nothing needs you")
        case .changed:
            guard facts.keepsActivity else { return "Update the Harness to see what Luna did" }
            let since = facts.seenAt.map { "since you looked at \(clock($0, calendar))" } ?? "in the last day"
            guard facts.changed > 0 else { return "Nothing " + since }
            return "\(facts.changed) \(since) · by Luna, the intake and people"
        case .assigned, .project:
            return join([part(facts.open, "open" + (facts.sites > 0 ? " on \(facts.sites) \(facts.sites == 1 ? "site" : "sites")" : "")),
                         part(facts.onBoard, "on the board"),
                         part(facts.needs, facts.needs == 1 ? "needs you" : "need you")], empty: "Nothing open")
        case .intake:
            return join([part(facts.matched, facts.matched == 1 ? "the intake matched" : "the intakes matched"),
                         part(facts.inIntake, "in Intake"),
                         part(facts.brief, "asked for a brief")], empty: "Nothing from the intakes")
        case .linked:
            return join([part(facts.tickets, facts.tickets == 1 ? "ticket carries an issue" : "tickets carry an issue"),
                         part(facts.running, facts.running == 1 ? "runs" : "run"),
                         part(facts.waiting, facts.waiting == 1 ? "waits on you" : "wait on you")], empty: "No ticket carries an issue")
        case .dueThisWeek:
            guard facts.due > 0 else { return "Nothing due by Sunday" }
            return join(["\(facts.due) due by Sunday", part(facts.dueToday, "today"),
                         facts.overdue > 0 ? "\(facts.overdue) overdue" : "none overdue"], empty: "")
        case .found: return "Found"
        }
    }

    /// What a failing site's rows say after its tag: "refused the token". Nil while the site reads: a token that
    /// only ends soon still reads.
    nonisolated static func failureWords(_ site: JiraSiteFacts, now: Date, calendar: Calendar) -> String? {
        guard let f = fault(site, now: now, calendar: calendar), !isTokenEnd(f) else { return nil }
        return popoverStatus(f, site: site, calendar: calendar)
    }

    // MARK: Private

    /// The first read, or one the person started. The Harness's own reads stay quiet.
    private nonisolated static func showsReading(_ reads: JiraMachineReads?, started: Bool) -> Bool {
        guard let reads else { return true }
        return reads.isReading && (reads.readAt == nil || started)
    }

    private nonisolated static func fault(_ site: JiraSiteFacts, now: Date, calendar: Calendar) -> Fault? {
        let days = site.tokenExpires.map { JiraWords.daysLeft($0, now: now, calendar: calendar) }
        switch site.problemCode {
        case "expired": return .expired
        case "unauthorized": return .refused
        case "unreachable": return .unreachable
        case "rate_limited": return .rateLimited
        default: break
        }
        if site.isRefused { return days.map { $0 < 0 } == true ? .expired : .refused }
        if site.problem != nil { return .other }
        if let days, days < 0 { return .expired }
        if let days, days <= JiraWords.warnDays { return .tokenEnds(days) }
        return nil
    }

    private nonisolated static func severity(_ fault: Fault) -> JiraHealthTone {
        switch fault {
        case .rateLimited, .tokenEnds: .warn
        default: .bad
        }
    }

    private nonisolated static func isTokenEnd(_ fault: Fault) -> Bool {
        if case .tokenEnds = fault { return true }
        return false
    }

    private nonisolated static func tokenDays(_ fault: Fault) -> Int {
        if case .tokenEnds(let d) = fault { return d }
        return 0
    }

    private nonisolated static func renews(_ fault: Fault) -> Bool {
        switch fault {
        case .refused, .expired, .tokenEnds: true
        default: false
        }
    }

    private nonisolated static func isFailed(_ state: JiraStore.State) -> Bool {
        if case .failed = state { return true }
        return false
    }

    /// The time of a site's newest refusal: its newest `siteFailed` entry.
    private nonisolated static func failedAt(_ site: String, in reads: JiraMachineReads) -> Date? {
        reads.activity.filter { $0.kind == .siteFailed && $0.site == site }.map(\.at).max()
    }

    private nonisolated static func siteWords(_ fault: Fault, site: JiraSiteFacts, reads: JiraMachineReads, calendar: Calendar) -> String {
        switch fault {
        case .refused: "Refused the token" + (failedAt(site.site, in: reads).map { " at \(clock($0, calendar))" } ?? "")
        case .expired: "The token has expired"
        case .unreachable: "Can't be reached"
        case .other: "Can't be read"
        case .rateLimited: "Limits the rate" + (site.backoffUntil.map { " until \(clock($0, calendar))" } ?? "")
        case .tokenEnds(let d): "Token ends " + (d == 0 ? "today" : d == 1 ? "tomorrow" : "in \(d) days")
        }
    }

    private nonisolated static func popoverStatus(_ fault: Fault, site: JiraSiteFacts, calendar: Calendar) -> String {
        switch fault {
        case .refused: "refused the token"
        case .expired: "token expired"
        case .unreachable: "can't be reached"
        case .other: "can't be read"
        case .rateLimited: "limits the rate"
        case .tokenEnds: "token ends " + (site.tokenExpires.map { day($0, calendar) } ?? "soon")
        }
    }

    private nonisolated static func notice(site: JiraSiteFacts, fault: Fault, count: Int, reads: JiraMachineReads, calendar: Calendar) -> JiraNotice {
        let at = failedAt(site.site, in: reads)
        let strong: String
        switch fault {
        case .refused: strong = "\(site.site) refused the token" + (at.map { " at \(clock($0, calendar))" } ?? "") + "."
        case .expired: strong = "The token for \(site.site) has expired."
        case .unreachable: strong = "\(site.site) can't be reached."
        case .rateLimited: strong = "\(site.site) limits the rate."
        case .other, .tokenEnds: strong = "\(site.site) can't be read" + (site.problem.map { ": \(trimmed($0))" } ?? "") + "."
        }
        let issues = count == 1 ? "Its 1 issue shows" : "Its \(count) issues show"
        let shown = count == 0 ? "Luna sends it nothing." : "\(issues) as \(at == nil ? "last read" : "read then"), and Luna sends it nothing."
        let again = site.backoffUntil.map { "Luna tries again at \(clock($0, calendar))." } ?? "Luna tries again by itself."
        return JiraNotice(id: site.site, tone: severity(fault), strong: strong, text: "\(shown) \(again)", renew: renews(fault))
    }

    private nonisolated static func facts(_ site: JiraSiteFacts, reads: JiraMachineReads, count: Int, matched: [String: Int], now: Date,
                                          calendar: Calendar) -> [JiraPopoverSite.Fact] {
        typealias Fact = JiraPopoverSite.Fact
        var out: [Fact] = []
        if let account = site.account {
            let city = JiraInbox.city(account.timeZone)
            out.append(Fact(label: "As", value: account.displayName + (city.map { " · \($0) time" } ?? "")))
        }
        if let read = site.readAt {
            let ago = JiraWords.readAgo(read, now: now).dropFirst("read ".count)
            out.append(Fact(label: "Read", value: "\(ago) · \(count) \(count == 1 ? "issue" : "issues")"))
        }
        let projects = reads.projects.values.filter { $0.isLinked && ($0.site == site.site || ($0.site == nil && reads.sites.count == 1)) }
            .sorted { $0.projectKey < $1.projectKey }
        let intakes = projects.filter(\.takesIn).map { intake($0, matched: matched[$0.projectKey], calendar: calendar) }
        out += intakes.isEmpty ? [Fact(label: "Intake", value: "none set")] : intakes.map { Fact(label: "Intake", value: $0) }
        let cells = JiraMachineStage.grid.map(\.0) + JiraMachineStage.grid.map(\.1)
        for project in projects {
            let chips = cells.compactMap { cell -> String? in
                guard let stage = JiraStage.allCases.first(where: { JiraMachineStage.state($0) == cell.state }),
                      let status = project.status(for: stage) else { return nil }
                return "\(JiraMachineStage.name(of: stage)) → \(status)"
            }
            if !chips.isEmpty { out.append(Fact(label: "\(project.projectKey) moves", value: "", chips: chips)) }
        }
        if let first = projects.first {
            let words = ["gates": "At every gate", "none": "Never"][first.comments ?? ""] ?? "At milestones"
            out.append(Fact(label: "Comments", value: words))
        }
        return out
    }

    private nonisolated static func intake(_ p: JiraProjectSettings, matched: Int?, calendar: Calendar) -> String {
        if let error = p.intakeError {
            return "\(p.projectKey) · failed" + (p.intakePolledAt.map { " at \(clock($0, calendar))" } ?? "") + ": \(trimmed(error))"
        }
        var parts = [p.projectKey]
        if let secs = p.intakeEverySecs {
            parts.append(secs >= 3_600 ? "every \(secs / 3_600) h" : "every \(max(1, secs / 60)) min")
        }
        var last: [String] = []
        if let at = p.intakePolledAt { last.append("last \(clock(at, calendar))") }
        if let matched { last.append("\(matched) matched") }
        if !last.isEmpty { parts.append(last.joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }

    private nonisolated static func capital(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    private nonisolated static func trimmed(_ text: String) -> String { text.hasSuffix(".") ? String(text.dropLast()) : text }

    private nonisolated static func formatted(_ date: Date, _ pattern: String, _ calendar: Calendar) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = calendar.timeZone
        f.dateFormat = pattern
        return f.string(from: date)
    }

    private nonisolated static func clock(_ date: Date, _ calendar: Calendar) -> String { formatted(date, "HH:mm", calendar) }

    private nonisolated static func day(_ date: Date, _ calendar: Calendar) -> String { formatted(date, "MMM d", calendar) }
}
