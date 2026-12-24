import Foundation

/// The priority's badge, as drawn: P0 solid red, P1 red tint, P2 grey, P3 a fainter grey.
struct InboxBadge: Equatable, Sendable {
    enum Style: Equatable, Sendable { case solid, tint, grey, faint }
    let label: String
    let style: Style

    nonisolated static func of(_ p: ChatPriority?) -> InboxBadge? {
        guard let p else { return nil }
        let style: Style = switch p {
        case .p0: .solid
        case .p1: .tint
        case .p2: .grey
        case .p3: .faint
        }
        return InboxBadge(label: p.label, style: style)
    }
}
