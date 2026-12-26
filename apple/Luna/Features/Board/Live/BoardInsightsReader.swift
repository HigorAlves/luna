import Foundation
import LunaMachine

/// Reads the numbers Insights shows. Once per call: it has no timer, so the machine is read only while the panel shows.
@MainActor @Observable
final class BoardInsightsReader {
    private(set) var metrics: OpsMetrics?
    private(set) var series: OpsSeries?
    private(set) var problem: String?
    private(set) var isReading = false

    /// Reads /metrics (since 7d) and /metrics/series (since 14d) for every project, or for one repository.
    /// With no source it reads nothing. A machine without the series route keeps the totals.
    func read(_ source: (any MachineTicketsSource)?, repo: String?) async {
        guard let source else { return }
        isReading = true
        defer { isReading = false }
        let scope: MachineClient.MetricsRepo = repo.map { .one(OpsRepo($0)) } ?? .every
        problem = nil
        do {
            if let read = try await source.ask({ try await $0.metrics(since: "7d", repo: scope) }) { metrics = read }
        } catch {
            if !(error is CancellationError) { problem = Self.words(error) }
        }
        // The route is newer than /metrics: its failure is no problem to show.
        if let read = try? await source.ask({ try await $0.metricsSeries(since: "14d", repo: scope) }) { series = read }
    }

    private static func words(_ error: Error) -> String {
        OpsText.line((error as? MachineError)?.message ?? error.localizedDescription, max: 400)
    }
}
