#if !APPSTORE
import LunaDesign
import LunaMachine
import SwiftUI

/// "Terminals": the agents outside Luna that have the Harness's tools, a new limited token with the commands that take
/// it, and Revoke. The user runs the commands; Luna copies them, and shows a token once.
struct TerminalCard: View {
    let desk: TerminalDesk
    var flash: (String) -> Void
    var now = Date()
    @State private var name = ""
    @State private var revoking: AgentTokenEntry?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsCard {
                ForEach(desk.entries) { entry in
                    ChatSettingsRow(entry.label) {
                        Text(TerminalSteps.line(entry, now: now)).font(.system(size: 12)).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Button("Revoke…") { revoking = entry }
                            .buttonStyle(InspectorButtonStyle(tone: .grey, ink: InspectorInk.removed)).disabled(desk.isBusy)
                            .accessibilityLabel("Revoke \(entry.label)…")
                    }
                }
                if desk.made == nil {
                    ChatSettingsRow("Connect a terminal") {
                        TextField("Terminal", text: $name).textFieldStyle(.roundedBorder).font(.system(size: 12))
                            .onSubmit(make).accessibilityLabel("Its name here")
                        Button(desk.isBusy ? "Asking…" : "Make a token", action: make)
                            .buttonStyle(InspectorButtonStyle(tone: .grey)).disabled(desk.isBusy)
                    }
                } else {
                    ForEach(desk.steps) { step in
                        ChatSettingsRow(step.title, hint: step.hint, top: true) {
                            Text(verbatim: step.shown).font(.system(size: 11.5, design: .monospaced))
                                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                            InspectorIconButton(symbol: "doc.on.doc", help: "Copy the command for \(step.title)") {
                                // A token is in one of them: a clipboard's history keeps none.
                                ClipboardGuard.writeTransient(step.copied)
                                flash("Copied.")
                            }
                        }
                    }
                    ChatSettingsRow("Copy the token now") {
                        Text("Luna doesn't show it again.").font(.system(size: 12)).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Button("Done") { desk.putAway() }.buttonStyle(InspectorButtonStyle(tone: .primary))
                    }
                }
            }
            if let problem = desk.problem {
                Text(problem).font(.system(size: 11.5)).foregroundStyle(InspectorInk.removed)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled).padding(.horizontal, 14)
            }
        }
        .sheet(item: $revoking) { entry in
            GitSheetFrame(title: "Revoke \(entry.label)?") {
                Text("The agents that use this token lose the Harness's tools at once. What they proposed stays in the Inbox.")
                    .foregroundStyle(GitInk.strong).fixedSize(horizontal: false, vertical: true)
                YesNoButtons(verb: "Revoke", no: { revoking = nil }) {
                    revoking = nil
                    Task { await desk.revoke(entry.id) }
                }
            }
        }
        .onDisappear { desk.putAway() }
    }

    private func make() {
        guard !desk.isBusy else { return }
        let label = name
        name = ""
        Task { await desk.make(label) }
    }

    static let footnote = "For Claude Code and Codex in your own terminals. A token opens the Harness's tools and nothing else: they read tickets, pull requests and Jira, "
        + "and what they propose waits in the Inbox for your click. You run the commands; Luna changes no config of theirs."
}
#endif
