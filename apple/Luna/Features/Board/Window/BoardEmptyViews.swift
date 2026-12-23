import SwiftUI
import LunaDesign

/// The study's empty board: one message that says where new tickets land, with the two ways in.
struct BoardEmptyPage: View {
    /// The registry's key for a new ticket; nil leaves the hint out.
    let newKey: String?
    let onNew: () -> Void
    let onImport: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "tray")
                .font(.system(size: 22)).foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            Text("The board is empty")
                .font(.system(size: 15, weight: .semibold)).padding(.top, 10).padding(.bottom, 4)
            Text("New tickets land in Intake. Write one, or bring issues in from Jira; the machine imports by each project's intake.")
                .font(.system(size: 12.5)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 14)
            HStack(spacing: 8) {
                Button(action: onNew) {
                    HStack(spacing: 6) {
                        Image(systemName: "plus").fontWeight(.bold)
                        Text("New ticket")
                        if let newKey {
                            Text(newKey).font(.system(size: 10.5).monospacedDigit())
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(SettingsTheme.onAccent.opacity(0.5), lineWidth: 1))
                        }
                    }
                }
                .buttonStyle(InspectorButtonStyle(tone: .primary))
                Button("Import from Jira", action: onImport)
                    .buttonStyle(InspectorButtonStyle(tone: .grey))
            }
        }
        .frame(maxWidth: 360)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A link in the board's footer: the accent, semibold, as the study's hidline draws it.
struct BoardFootLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(SettingsTheme.accent)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(.rect)
    }
}
