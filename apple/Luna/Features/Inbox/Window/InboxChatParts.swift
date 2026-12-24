import SwiftUI
import LunaDesign
import BuddyEngine

// The priority badge the Inbox's rows and inspector share.

/// P0 solid red, P1 red tint, P2 grey, P3 fainter.
struct ChatPriorityBadge: View {
    let badge: InboxChat.Badge

    var body: some View {
        let red = Color(hex: BotState.error.hex)
        let (fill, ink): (Color, Color) = switch badge.style {
        case .solid: (red, .white)
        case .tint: (red.opacity(0.15), InspectorInk.removed)
        case .grey: (Color.primary.opacity(0.07), GitInk.strong)
        case .faint: (Color.primary.opacity(0.04), Color.secondary)
        }
        Text(badge.label).font(.system(size: 10, weight: .bold))
            .foregroundStyle(ink)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(fill, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}
