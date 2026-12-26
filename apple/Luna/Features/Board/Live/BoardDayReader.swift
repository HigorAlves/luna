import Foundation
import LunaMachine

/// Reads what the machine says of a planner day (GET /planner/days/{day}), once per call, while a ritual's step shows it. No timer.
@MainActor @Observable
final class BoardDayReader {
    private(set) var days: [String: PlannerDaySummary] = [:]
    /// The machine has no day route: the steps work it out on the Mac.
    private(set) var unsupported = false
    /// /metrics' trailing-24 h spend, read only when the day route is missing (the Spent stat's fallback).
    private(set) var spentLast24h: Double?

    /// With no source it reads nothing. A failure other than a missing route leaves what was read.
    func read(_ source: (any MachineTicketsSource)?, day: String) async {
        guard let source else { return }
        do {
            if let read = try await source.ask({ try await $0.plannerDay(day) }) {
                days[day] = read
                unsupported = false
            }
        } catch let error as MachineError where error.isUnsupported {
            unsupported = true
            if let metrics = try? await source.ask({ try await $0.metrics(since: "1d", repo: .every) }) { spentLast24h = metrics.spentTodayUsd }
        } catch {}
    }
}
