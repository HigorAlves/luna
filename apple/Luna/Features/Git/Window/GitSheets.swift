import SwiftUI
import AppKit

/// The confirmation Git asks before the machine writes: No checkout on the machine
/// (Clone and start). Nothing is sent until the sheet's own button; a failure stays in
/// the sheet, in GitHub's words.
struct GitSheetFrame<Body: View>: View {
    let title: String
    @ViewBuilder let content: () -> Body

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12.5, weight: .bold))
            content()
        }
        .font(.system(size: 12))
        .padding(16)
        .frame(width: 340, alignment: .leading)
    }
}

/// A sheet's failure: what the machine or GitHub said.
struct GitSheetFailure: View {
    let text: String?
    var body: some View {
        if let text {
            Text(text).font(.system(size: 11.5)).foregroundStyle(InspectorInk.removed)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }
}

/// "As HigorAlves": who the machine sends it as, when it says.
struct GitWriterRow: View {
    let pull: GitPull
    @Environment(GitDesk.self) private var desk
    var body: some View {
        if let login = desk.writer(pull).login {
            HStack { Text("As").foregroundStyle(.secondary); Spacer(); Text(login) }
        }
    }
}

/// "No checkout on the Harness": it clones the repository under the folder it sees, then the agent starts.
struct GitCloneSheet: View {
    @Environment(GitActions.self) private var actions
    let pull: GitPull
    let action: GitAction
    /// Starts the agent once the clone is there.
    let onCloned: (GitPull) -> Void
    let onCancel: () -> Void
    @State private var working = false
    @State private var failure: String?
    @State private var cloning: Task<Void, Never>?

    /// The Luna machine clones under the folder it sees, by the repository's name: no folder to pick.
    nonisolated static func machineLine(_ repoName: String) -> String { "The Harness clones it beside its other repositories, as \(repoName)." }

    var body: some View {
        GitSheetFrame(title: "No checkout on the Harness") {
            Text("\(Text(verbatim: "\(pull.repoName) #\(pull.pr.number)").font(.system(size: 12, design: .monospaced))): the Harness needs the repository first.")
                .foregroundStyle(GitInk.strong)
            Text(Self.machineLine(pull.repoName)).font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            GitWriterRow(pull: pull)
            GitSheetFailure(text: failure)
            HStack(spacing: 6) {
                Spacer()
                Button("Cancel", action: onCancel).buttonStyle(InspectorButtonStyle(tone: .grey)).keyboardShortcut(.cancelAction)
                Button(working ? "Cloning…" : "Clone and start") { clone() }
                    .buttonStyle(InspectorButtonStyle(tone: .primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(working)
            }
        }
        // The machine goes on cloning; only the wait for it ends with the sheet.
        .onDisappear { cloning?.cancel() }
    }

    private func clone() {
        guard !working else { return }
        working = true; failure = nil
        cloning = Task {
            do {
                #if !APPSTORE
                try await actions.cloneOnMachine(pull.pr)
                #endif
                try Task.checkCancellation()
                onCloned(pull)
            } catch is CancellationError {
            } catch { failure = error.localizedDescription }
            working = false
        }
    }
}
