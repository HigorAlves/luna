import SwiftUI
import LunaDesign
import AppKit

// MARK: - Shared

/// The words of a part, with `strong` in bold when the words hold it.
private func jiraParts(_ text: String, strong: String?) -> Text {
    guard let strong, !strong.isEmpty, let range = text.range(of: strong) else { return Text(text) }
    let bold = Text(strong).fontWeight(.semibold)
    return Text("\(String(text[..<range.lowerBound]))\(bold)\(String(text[range.upperBound...]))")
}

/// One line of markdown with its inline marks drawn; the plain words when it can't be read.
private func jiraInline(_ text: String) -> AttributedString {
    (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
}

/// The run's dot: 7 pt, in the state's colour. It stands still.
private struct JiraRunDot: View {
    let run: JiraRun?

    var body: some View {
        Circle().fill(color).frame(width: 7, height: 7)
    }

    @MainActor private var color: Color {
        switch run {
        case .work: InspectorInk.working
        case .wait: InspectorInk.approval
        case .stop: InspectorInk.removed
        case .done: InspectorInk.added
        case .idle, nil: Color.secondary.opacity(0.6)
        }
    }
}

/// A small caption over a side of the card: "IN JIRA".
private struct JiraSideLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased()).font(.system(size: 9.5, weight: .bold)).tracking(0.7).foregroundStyle(.tertiary)
    }
}

// MARK: - JiraSyncCard

/// The card under the facts: Jira's status beside the ticket's, and what Luna
/// does next. A refused move opens it with an alert; an issue off the board
/// shows Import and Link instead.
struct JiraSyncCard: View {
    enum Kind: Equatable { case linked, refused(JiraLink.Block), offBoard }
    let kind: Kind
    let issue: JiraIssue
    let tag: JiraTicketTag?
    let run: JiraRun?
    let runWords: String?
    let next: JiraNextMove?
    let syncedAt: String?
    let comments: String?
    let branch: String?
    var importing = false
    var importFailure: String? = nil
    var importOff: String? = nil
    var linkOff: String? = nil
    var onMove: () -> Void = {}
    var onEditMapping: () -> Void = {}
    var onImport: () -> Void = {}
    var onLink: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch kind {
            case .linked:
                twoSides(should: nil)
                nextLine(synced: syncedAt)
                if let comments { line("text.bubble", comments) }
                if let branch { line("arrow.triangle.branch", branch) }
            case .refused(let block):
                alert(block)
                twoSides(should: block.wanted)
                nextLine(synced: nil)
            case .offBoard:
                offBoard
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(kind == .offBoard ? Color.clear : Color.primary.opacity(0.03), in: shape)
        .clipShape(shape)
        .overlay(border)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 10, style: .continuous) }

    @ViewBuilder private var border: some View {
        switch kind {
        case .linked: shape.strokeBorder(Color.primary.opacity(0.08))
        case .refused: shape.strokeBorder(InspectorInk.approval.opacity(0.5))
        case .offBoard: shape.strokeBorder(Color.primary.opacity(0.15), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
    }

    // MARK: Two sides

    private func twoSides(should wanted: String?) -> some View {
        HStack(alignment: .top, spacing: 4) {
            VStack(alignment: .leading, spacing: 4) {
                JiraSideLabel(text: "In Jira")
                JiraLozengeView(status: issue.status, category: issue.statusCategory)
                Text(wanted.map { "should be \($0)" } ?? "as Luna last moved it")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "arrow.left.arrow.right").font(.system(size: 11, weight: .medium)).foregroundStyle(.tertiary)
                .frame(width: 22).padding(.top, 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                JiraSideLabel(text: "On the board")
                if let tag { JiraTicketChip(tag: tag) }
                HStack(spacing: 5) {
                    JiraRunDot(run: run)
                    Text(runWords ?? "").lineLimit(2)
                }
                .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 9)
    }

    // MARK: Lines

    /// A line with a glyph, set off from the one above by a hairline.
    private func line(_ symbol: String, _ text: String) -> some View {
        lineRow(symbol) { Text(text) }
    }

    private func lineRow<Content: View>(_ symbol: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider().opacity(0.6)
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(.tertiary).frame(width: 13).padding(.top, 1)
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 11.5)).foregroundStyle(.secondary).lineSpacing(1)
            .padding(.horizontal, 12).padding(.vertical, 7)
        }
    }

    @ViewBuilder private func nextLine(synced: String?) -> some View {
        if let next {
            lineRow("arrow.right") {
                HStack(alignment: .top, spacing: 6) {
                    jiraParts(next.text, strong: next.strong).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    if let synced { Text("synced \(synced)").foregroundStyle(.tertiary).fixedSize() }
                }
            }
        }
    }

    // MARK: Refused

    private func alert(_ block: JiraLink.Block) -> some View {
        let at = block.date.map { JiraStory.at($0, now: Date()) }
        return VStack(alignment: .leading, spacing: 7) {
            Text("Luna couldn't move it to \(Text(block.wanted).fontWeight(.semibold))\(at.map { " · \($0)" } ?? "")")
                .font(.system(size: 12)).foregroundStyle(InspectorInk.approval)
            Text("\(block.why) \(tag?.label ?? "The ticket") carries on; only Jira is behind.")
                .font(.system(size: 11.5)).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button(action: onMove) {
                    HStack(spacing: 6) { Text("Move in Jira…"); ListKeycap("m") }
                }
                .buttonStyle(InspectorButtonStyle(tone: .plain, height: 24, size: 11.5, ink: InspectorInk.waitingLine))
                .background(JiraInk.amberWash, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .fixedSize()
                .help("Move it in Jira…")
                Button("Edit the mapping", action: onEditMapping)
                    .buttonStyle(InspectorButtonStyle(tone: .grey, height: 24, size: 11.5))
                    .fixedSize()
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(JiraInk.amberWash)
        .overlay(alignment: .bottom) { Rectangle().fill(InspectorInk.approval.opacity(0.3)).frame(height: 1) }
    }

    // MARK: Off the board

    private var offBoard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Not on the board").font(.system(size: 12, weight: .semibold))
            Text("Import makes a ticket in Intake from what Jira holds. You see it first, and Jira doesn't change.")
                .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button(action: onImport) {
                    if importing {
                        Text("Reading…")
                    } else {
                        HStack(spacing: 6) { Text(JiraImportWords.button); ListKeycap("↩").opacity(0.85) }
                    }
                }
                .buttonStyle(InspectorButtonStyle(tone: .primary, height: 24, size: 11.5))
                .fixedSize()
                .disabled(importing || importOff != nil)
                .help(importOff.map(JiraMachineWords.off) ?? JiraImportWords.help)
                Button(action: onLink) { Text("Link to a ticket…").lineLimit(1) }
                    .buttonStyle(InspectorButtonStyle(tone: .grey, height: 24, size: 11.5))
                    .fixedSize()
                    .disabled(linkOff != nil)
                    .help(linkOff.map(JiraMachineWords.off) ?? "Link this issue to a ticket that has none")
            }
            if let importFailure {
                Text(importFailure).font(.system(size: 11.5)).foregroundStyle(InspectorInk.removed)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - JiraActivityList

/// What happened to the issue, newest first, on a 1 pt rail. The next move
/// comes first, dashed, as what has not happened yet.
struct JiraActivityList: View {
    let entries: [JiraStoryEntry]
    /// The issue's site, where a person's photo is asked.
    let site: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(entries) { entry in row(entry) }
        }
        .background(alignment: .leading) {
            // The rail runs from the first mark's middle to the last one's.
            Rectangle().fill(Color.primary.opacity(0.1)).frame(width: 1).padding(.leading, 10).padding(.vertical, 12)
        }
    }

    private func row(_ entry: JiraStoryEntry) -> some View {
        let next = entry.who == .next
        return HStack(alignment: .top, spacing: 9) {
            JiraWho(who: entry.who, site: site)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(jiraParts(entry.text, strong: entry.strong).foregroundStyle(entry.tone == .warn ? InspectorInk.approval : (entry.tone == .bad ? InspectorInk.removed : Color.primary)))\(Text("  " + entry.when).font(.system(size: 11)).foregroundStyle(.tertiary))")
                    .font(.system(size: 12)).lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
                if let quote = entry.quote {
                    // A comment's quote is markdown: draw its bold and code, never its marks.
                    Text(jiraInline(quote)).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 9).padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.background, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 5)
        .opacity(next ? 0.75 : 1)
        .accessibilityElement(children: .combine)
    }
}

/// The 22 pt mark of who did it, as the feed draws it. The next move's is empty and dashed.
private struct JiraWho: View {
    let who: JiraStoryEntry.Who
    let site: String?

    var body: some View {
        // The feed's marks, so one actor looks the same in the feed and here.
        switch who {
        case .you: JiraFeedWho(who: .you, site: site).ringed()
        case .person(let name, let accountId): JiraFeedWho(who: .person(name, accountId: accountId), site: site).ringed()
        case .luna: JiraFeedWho(who: .luna).ringed()
        case .jira: JiraFeedWho(who: .jira).ringed()
        case .intake: JiraFeedWho(who: .intake).ringed()
        case .site: JiraFeedWho(who: .site).ringed()
        case .next:
            Circle().strokeBorder(Color.primary.opacity(0.25), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                .frame(width: 22, height: 22)
        }
    }

}

private extension View {
    /// A page-coloured halo, so the rail stops at the mark.
    func ringed() -> some View {
        self.padding(3).background(Color(nsColor: .windowBackgroundColor), in: Circle()).padding(-3)
    }
}

// MARK: - JiraCommentsList

/// The issue's comments as rows, then the field that writes one.
struct JiraCommentsList: View {
    let comments: [JiraComment]
    /// The issue's site, where a person's photo is asked.
    let site: String?
    let accountId: String?
    let commentOff: String?
    var onComment: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(comments.enumerated()), id: \.offset) { _, c in
                row(c)
                Divider().opacity(0.6)
            }
            Button(action: onComment) {
                HStack(spacing: 8) {
                    Image(systemName: "text.bubble").font(.system(size: 11)).foregroundStyle(.tertiary)
                    Text("Comment in Jira…").foregroundStyle(.tertiary)
                    Spacer(minLength: 4)
                    ListKeycap("c")
                }
                .font(.system(size: 12))
                .padding(.horizontal, 10).frame(height: 30)
                .background(.background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(commentOff != nil)
            .opacity(commentOff == nil ? 1 : 0.45)
            .padding(.top, 10)
            .help(commentOff.map(JiraMachineWords.off) ?? "Write on the issue in Jira; sent only when you press Comment")
        }
    }

    private func row(_ c: JiraComment) -> some View {
        HStack(alignment: .top, spacing: 9) {
            JiraPersonMark(name: c.author, accountId: c.authorId, site: site, mine: JiraInbox.isMine(c, accountId: accountId), size: 22)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(c.author).font(.system(size: 12, weight: .semibold))
                    if let when = JiraInbox.commentDate(c.created) {
                        Text(JiraStory.at(when, now: Date())).font(.system(size: 11)).foregroundStyle(.tertiary)
                    }
                }
                // Parsed for this pass, never cached: issue text is held only while shown.
                MarkdownView(text: c.text, baseSize: 12, tint: .primary, lineSpacing: 2,
                             codeFill: Color.primary.opacity(0.07), streaming: true)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 8)
    }
}

// MARK: - JiraDescriptionCard

/// The description's words, then its tick boxes as the acceptance criteria.
struct JiraDescriptionCard: View {
    let description: String

    var body: some View {
        let criteria = JiraInbox.criteria(description)
        VStack(alignment: .leading, spacing: 8) {
            if !criteria.body.isEmpty {
                // Parsed for this pass, never cached: issue text is held only while shown.
                MarkdownView(text: criteria.body, baseSize: 12, tint: .primary, lineSpacing: 2,
                             codeFill: Color.primary.opacity(0.07), streaming: true)
                    .textSelection(.enabled)
            }
            Text(criteria.line ?? "No acceptance criteria in the description")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 6)
            ForEach(Array(criteria.checks.enumerated()), id: \.offset) { _, c in
                HStack(spacing: 7) {
                    tick(c.done)
                    Text(c.text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue(c.done ? "ticked" : "not ticked")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tick(_ on: Bool) -> some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(on ? InspectorInk.added : Color.clear)
            .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(on ? Color.clear : Color.primary.opacity(0.3), lineWidth: 1.5))
            .overlay { if on { Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.white) } }
            .frame(width: 13, height: 13)
    }
}
