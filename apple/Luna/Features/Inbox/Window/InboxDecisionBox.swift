import SwiftUI
import LunaDesign
import BuddyEngine

/// The side panel's decision box: the head, the sentence, a question's options or a command, and the verbs.
/// It only draws. `onVerb` and `onPick` tell the store what the person chose.
struct InboxDecisionBox: View {
    let item: InboxItem
    let box: InboxBox
    let lines: [InboxVerbLine]
    #if !APPSTORE
    /// A pull request's: Git's box in place of the head and the sentence (`GitBoxView`).
    var gitBox: GitBoxStory? = nil
    #endif
    /// A question's ticked options (`InboxDeck.picks`).
    var picks: Set<String> = []
    var onPick: (Int) -> Void = { _ in }
    var onVerb: (InboxVerb) -> Void

    @Environment(IslandDrafts.self) private var drafts
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var typing: Bool

    var body: some View {
        #if !APPSTORE
        if let gitBox {
            // Git's box draws its own frame, so the verbs sit under it.
            VStack(alignment: .leading, spacing: 8) {
                GitBoxView(box: gitBox, onStep: { _ in })
                verbs
            }
        } else {
            card
        }
        #else
        card
        #endif
    }

    // MARK: - The card

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            head
            if let sentence = box.sentence, !sentence.isEmpty {
                Text(sentence)
                    .font(.system(size: 12.5)).lineSpacing(2)
                    .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let question { options(question) }
            if let mono = box.mono, !mono.isEmpty { command(mono) }
            verbs
            if let auto = box.auto { autoLine(auto) }
        }
        .background(.background)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(border))
        .accessibilityElement(children: .contain)
    }

    private var head: some View {
        HStack(spacing: 8) {
            Image(systemName: box.symbol).font(.system(size: 12.5)).foregroundStyle(ink)
            Text(box.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(ink).lineLimit(1)
            Spacer(minLength: 4)
            Text(right).font(.system(size: 11)).foregroundStyle(.tertiary).lineLimit(1)
        }
        .padding(.horizontal, 12).padding(.top, 9).padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(wash)
    }

    /// A question in parts says where it stands: "1 of 2".
    private var right: String {
        [box.right, question?.progress].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: - Tone

    private var state: BotState? {
        switch box.tone {
        case .question: .question
        case .warn: .approval
        case .bad: .error
        case .accent, .idle: nil
        }
    }

    private var ink: Color {
        switch box.tone {
        case .accent: SettingsTheme.accent
        case .idle: .secondary
        default: state.map(InspectorInk.ink) ?? .secondary
        }
    }

    private var wash: Color {
        switch box.tone {
        case .accent: SettingsTheme.accent.opacity(0.09)
        case .idle: Color.primary.opacity(0.05)
        default: (state.map(InspectorInk.state) ?? .clear).opacity(0.1)
        }
    }

    private var border: Color {
        switch box.tone {
        case .accent: SettingsTheme.accent.opacity(0.45)
        case .idle: Color.primary.opacity(0.08)
        default: (state.map(InspectorInk.state) ?? .clear).opacity(0.5)
        }
    }

    // MARK: - A question

    private var question: PendingQuestion? {
        guard item.kind == .question else { return nil }
        return item.entry?.question
    }

    @ViewBuilder private func options(_ q: PendingQuestion) -> some View {
        let shown = InboxQueue.options(q)
        let step = q.items.isEmpty ? nil : q.items[min(q.index, q.items.count - 1)]
        VStack(spacing: 6) {
            ForEach(Array(shown.enumerated()), id: \.offset) { index, option in
                optionRow(n: index + 1, option: option,
                          detail: step.flatMap { $0.descriptions.indices.contains(index) ? $0.descriptions[index] : nil } ?? "",
                          recommended: step?.recommended == index)
            }
            if q.answerable && q.allowsFreeText { otherRow(n: shown.count + 1, q) }
        }
        .padding(.horizontal, 12).padding(.top, 2).padding(.bottom, 2)
    }

    private func optionRow(n: Int, option: String, detail: String, recommended: Bool) -> some View {
        let on = picks.contains(option)
        return Button { onPick(n) } label: {
            HStack(alignment: .top, spacing: 8) {
                numberCap(n)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(option).font(.system(size: 12, weight: .semibold)).multilineTextAlignment(.leading)
                        if recommended {
                            Text("Recommended").font(.system(size: 10, weight: .bold))
                                .foregroundStyle(InspectorInk.added)
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Color(hex: BotState.finished.hex).opacity(0.14), in: Capsule())
                        }
                    }
                    if !detail.isEmpty {
                        Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary).lineSpacing(1)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(on ? SettingsTheme.accent.opacity(0.07) : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(on ? SettingsTheme.accent : Color.primary.opacity(0.1)))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .animation(Motion.press(reduceMotion), value: on)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// The field shares the notch's draft, so a half-typed answer shows in both.
    private func otherRow(n: Int, _ q: PendingQuestion) -> some View {
        let typed = Binding { drafts.answer(to: q.stepId) } set: { drafts.setAnswer($0, to: q.stepId) }
        return HStack(alignment: .top, spacing: 8) {
            numberCap(n)
            VStack(alignment: .leading, spacing: 4) {
                Text("Something else").font(.system(size: 12, weight: .semibold))
                TextField("Type an answer…", text: typed)
                    .textFieldStyle(.plain).font(.system(size: 11.5))
                    .focused($typing)
                    .onSubmit { onVerb(.answer) }
                    .padding(.horizontal, 8).frame(height: 24)
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(typing ? SettingsTheme.accent : Color.primary.opacity(0.1)))
        .contentShape(.rect)
        .onTapGesture { onPick(n); typing = true }
    }

    private func numberCap(_ n: Int) -> some View {
        Text(String(n)).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
            .frame(width: 18, height: 16)
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.primary.opacity(0.14)))
    }

    // MARK: - A command

    private func command(_ mono: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(mono).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if let note = box.monoNote, !note.isEmpty {
                Text(note).font(.system(size: 10.5)).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(WindowChrome.hairline))
        .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 4)
    }

    // MARK: - The verbs

    private var verbs: some View {
        VStack(spacing: 0) {
            ForEach(lines) { verbRow($0) }
        }
        .padding(.top, 4).padding(.bottom, 6)
    }

    private func verbRow(_ line: InboxVerbLine) -> some View {
        HStack(spacing: 10) {
            Button { onVerb(line.verb) } label: {
                HStack(spacing: 6) {
                    Text(line.title).lineLimit(1).fixedSize()
                    Spacer(minLength: 4)
                    if let key = line.key { InspectorKeycap(keys: key, onAccent: line.primary) }
                }
            }
            .buttonStyle(InspectorButtonStyle(tone: line.primary ? .primary : .grey))
            // The column lines the verbs up; a long verb widens its button rather than being cut.
            .frame(minWidth: 148)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(line.off != nil)
            Text(line.does).font(.system(size: 11.5)).foregroundStyle(.secondary).lineSpacing(1)
                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        .opacity(line.off == nil ? 1 : 0.55)
        .help(line.off ?? "")
    }

    // MARK: - The auto line

    private func autoLine(_ text: String) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(WindowChrome.hairline).frame(height: 1)
            HStack(spacing: 6) {
                Image(systemName: "clock").font(.system(size: 11.5)).accessibilityHidden(true)
                Text(text).lineLimit(1)
                Spacer(minLength: 4)
                Button(InboxVerb.hold.title) { onVerb(.hold) }
                    .buttonStyle(.plain).fontWeight(.medium)
            }
            .font(.system(size: 11.5)).foregroundStyle(InspectorInk.working)
            .padding(.horizontal, 12).padding(.top, 7).padding(.bottom, 8)
        }
    }
}
