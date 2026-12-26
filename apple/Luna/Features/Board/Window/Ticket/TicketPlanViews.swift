import LunaMachine
import LunaDesign
import SwiftUI
import BuddyEngine

/// The words of the Plan tab after approval, pure.
enum TicketPlanWords {
    /// "~25 lines · needs step 1".
    nonisolated static func stepMeta(lines: Int?, needs: [Int]) -> String? {
        let needs = needs.isEmpty ? nil : "needs step\(needs.count == 1 ? "" : "s") " + needs.map(String.init).joined(separator: ", ")
        let line = [lines.map { "~\($0) lines" }, needs].compactMap { $0 }.joined(separator: " · ")
        return line.isEmpty ? nil : line
    }

    nonisolated static func groups(count: Int, largest: Int) -> String { "\(count) independent group\(count == 1 ? "" : "s"), largest \(largest)" }

    nonisolated static func triageHead(_ r: TicketCard.Record) -> String {
        let who = r.decidedByPerson ? "corrected by a person (\(r.editedFields.isEmpty ? "record" : r.editedFields.joined(separator: ", ")))" : "decided by the machine"
        return "Triage record v\(r.version ?? 1) · \(who)"
    }

    /// "P2 · who 2, what 2, impact 1, time 1, demand 3".
    nonisolated static func priority(_ r: TicketCard.Record) -> String? {
        guard let p = r.priority else { return nil }
        return r.priorityScores.isEmpty ? p : "\(p) · " + r.priorityScores.map { "\($0.label) \($0.value)" }.joined(separator: ", ")
    }

    /// "22 Oct 09:55": a 24-hour clock whatever the locale.
    nonisolated static func when(_ iso: String?, in zone: TimeZone = .current) -> String? {
        guard let iso, let date = TaskTimes.date(iso) else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        f.dateFormat = "d MMM HH:mm"
        return f.string(from: date)
    }

    /// "Low", "Medium", "High" and where the risk meter's mark sits on its bar (0 to 1).
    nonisolated static func risk(_ level: String) -> (words: String, mark: Double) {
        switch level.lowercased() {
        case "low": ("Low", 0.12)
        case "high": ("High", 0.88)
        default: ("Medium", 0.5)
        }
    }

    /// What a check of the machine said, in words.
    nonisolated static func verdict(_ verdict: String) -> String {
        switch verdict {
        case "proceed": "Clear"
        case "flag": "Flagged"
        case "ask": "Unsure"
        default: verdict.sentence
        }
    }

    nonisolated static func stale(_ behind: Int) -> String {
        "Stale: the graph is \(behind > 0 ? String(behind) : "many") commits behind the default branch; treat the map as a lead"
    }
}

/// What a plan that isn't a plan says: the reply it would post, why it archives, the split.
struct TicketPlanOutcome: View {
    let page: PlanPage

    var body: some View {
        if let reply = page.reply { TicketBlock(title: "The reply it would post") { TicketText(reply).inspectorCard() } }
        if let reason = page.archiveReason { TicketBlock(title: "Why archive it") { TicketNote(reason.replacingOccurrences(of: "_", with: " ").sentence) } }
        if !page.children.isEmpty {
            TicketBlock(title: "Split into", count: "\(page.children.count)") {
                VStack(spacing: 0) {
                    ForEach(Array(page.children.enumerated()), id: \.offset) { i, child in
                        TicketRow(title: child.repo.map { "\($0): \(child.title)" } ?? child.title, detail: child.criteria.isEmpty ? nil : child.criteria.joined(separator: "\n"), end: child.lines.map { "~\($0) lines" }) {
                            Text("\(i + 1)").font(.system(size: 11)).foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
    }
}
