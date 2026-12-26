import CoreGraphics

/// The ticket page's sizes, from the approved study (`docs/design/plan/ticket-page.html`).
/// One CSS px is one point. The story pane and the workbench both read these, so the two halves agree.
enum TicketPageMetrics {
    // Text
    static let body: CGFloat = 13
    static let featureTitle: CGFloat = 17
    static let eventText: CGFloat = 13
    static let time: CGFloat = 11.5
    static let groupHeader: CGFloat = 10.5
    static let stageHeader: CGFloat = 11
    static let filterButton: CGFloat = 12
    static let stripLabel: CGFloat = 10.5
    static let chip: CGFloat = 11
    static let button: CGFloat = 12.5

    // The feed
    static let iconCircle: CGFloat = 23
    static let iconGlyph: CGFloat = 12
    static let avatar: CGFloat = 23
    static let avatarSmall: CGFloat = 19
    /// The least height of one event row; rows sit this far apart.
    static let rowGap: CGFloat = 31
    static let iconColumnGap: CGFloat = 10
    static let feedMaxWidth: CGFloat = 720
    static let feedPadding: CGFloat = 20

    // Cards
    static let cardRadius: CGFloat = 10
    static let cardHeader: CGFloat = 12.5
    static let cardBody: CGFloat = 13.5
    static let threadRadius: CGFloat = 9
    static let threadHeader: CGFloat = 12
    static let threadPath: CGFloat = 11.5
    static let excerpt: CGFloat = 11.5
    static let comment: CGFloat = 13

    // The workbench
    static let tabBar: CGFloat = 12.5
    static let tabIcon: CGFloat = 13
    static let tabBarHeight: CGFloat = 38
    static let tabCount: CGFloat = 11
    static let propsRow: CGFloat = 12.5
    static let sectionTitle: CGFloat = 13
    static let sectionCount: CGFloat = 12
    static let workbenchPadding: CGFloat = 20
    static let workbenchPaddingTop: CGFloat = 16
}
