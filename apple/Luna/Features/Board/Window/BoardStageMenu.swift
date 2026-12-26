import SwiftUI
import LunaDesign

/// The popover of a stage header's ⋯ (the study's `colMenu`): what the stage is for, then what you can do with it.
struct BoardStageMenu: View {
    let stage: BoardStage
    /// The cards it shows now.
    let count: Int
    /// This week's first pass, 0 to 1 (Insights); nil: not read.
    var firstPass: Double? = nil
    let onFold: () -> Void
    let onSelectAll: () -> Void
    let onShowOnly: () -> Void
    /// Nil: the row is left out.
    var onInsights: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    /// The study's target; Insights draws the same line.
    nonisolated static let passTarget = BoardInsights.passTarget

    nonisolated static func percent(_ fraction: Double) -> String { "\(Int((fraction * 100).rounded())) %" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            head
            row("rectangle.compress.vertical", "Fold \(stage.name)", keycap: BoardKeySurface.keycap(.fold), onFold)
            row("checkmark.circle", "Select all \(count)", keycap: BoardKeySurface.keycap(.markColumn), onSelectAll)
            row("line.3.horizontal.decrease", "Show only \(stage.name)", keycap: nil, onShowOnly)
            if let onInsights { row("chart.bar", "\(stage.name) in Insights", keycap: nil, onInsights) }
        }
        .padding(5)
        .frame(width: 260)
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(stage.name).font(.system(size: 12.5, weight: .semibold))
            Text(stage.purpose).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let firstPass {
                (Text("First pass this week: ") + Text(Self.percent(firstPass)).fontWeight(.semibold).foregroundStyle(.primary)
                    + Text(" (target \(Self.percent(Self.passTarget)))").foregroundStyle(.tertiary))
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 9)
        .overlay(alignment: .bottom) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
        .padding(.bottom, 4)
    }

    private func row(_ symbol: String, _ title: String, keycap: String?, _ action: @escaping () -> Void) -> some View {
        BoardStageMenuRow(symbol: symbol, title: title, keycap: keycap) { dismiss(); action() }
    }
}

private struct BoardStageMenuRow: View {
    let symbol: String
    let title: String
    let keycap: String?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 13)).frame(width: 16).foregroundStyle(.secondary)
                Text(title).font(.system(size: 12.5))
                Spacer(minLength: 8)
                if let keycap { ListKeycap(keycap) }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(hovering ? Color.primary.opacity(0.06) : .clear, in: .rect(cornerRadius: 6, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
