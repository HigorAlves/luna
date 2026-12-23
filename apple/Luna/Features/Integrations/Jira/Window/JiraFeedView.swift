import SwiftUI
import LunaDesign
import LunaMachine

/// What changed: the machine's activity and the comments of others, by day, newest first.
struct JiraFeedView: View {
    let days: [JiraFeedDay]
    let counts: [JiraFeedFilter: Int]
    @Binding var filter: JiraFeedFilter
    /// The picked entry's id: only that entry wears the wash.
    let selected: String?
    let seenAt: Date?
    let now: Date
    let reading: Bool
    /// False when the machine has no activity route.
    let keepsActivity: Bool
    var onPick: (JiraFeedEntry) -> Void
    var onMarkSeen: () -> Void
    var onAction: (JiraFeedEntry, JiraFeedAction) -> Void

    @State private var hovered: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Explicit: the private @State would make the memberwise init private.
    init(days: [JiraFeedDay], counts: [JiraFeedFilter: Int], filter: Binding<JiraFeedFilter>, selected: String?, seenAt: Date?,
         now: Date, reading: Bool, keepsActivity: Bool, onPick: @escaping (JiraFeedEntry) -> Void,
         onMarkSeen: @escaping () -> Void, onAction: @escaping (JiraFeedEntry, JiraFeedAction) -> Void) {
        self.days = days
        self.counts = counts
        self._filter = filter
        self.selected = selected
        self.seenAt = seenAt
        self.now = now
        self.reading = reading
        self.keepsActivity = keepsActivity
        self.onPick = onPick
        self.onMarkSeen = onMarkSeen
        self.onAction = onAction
    }

    private var hasUnseen: Bool {
        days.contains { $0.entries.contains { JiraFeed.isNew($0, seenAt: seenAt, now: now) } }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if reading {
                    skeletons
                } else {
                    bar
                    if !keepsActivity {
                        Text("Update the Harness to see what Luna did.")
                            .font(.system(size: 12.5)).foregroundStyle(.secondary)
                            .padding(.horizontal, 6).padding(.top, 14).padding(.bottom, 4)
                    } else if days.isEmpty {
                        Text("Nothing changed since you looked.")
                            .font(.system(size: 12.5)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity).padding(.top, 48)
                    }
                    ForEach(days) { day in dayView(day) }
                }
            }
            .padding(.horizontal, 12).padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Bar

    private var bar: some View {
        HStack(spacing: 10) {
            ThemedSegments(
                segments: JiraFeedFilter.allCases.map { f in
                    ThemedSegment(id: f, label: f.label, badge: counts[f])
                },
                selection: $filter, raised: true, labelSize: 12)
                .fixedSize()
            Spacer(minLength: 0)
            Button(action: onMarkSeen) {
                Label("Mark all seen", systemImage: "checkmark")
            }
            .buttonStyle(InspectorButtonStyle(tone: .plain))
            .disabled(!hasUnseen)
        }
        .padding(.top, 10).padding(.bottom, 2)
    }

    // MARK: Days

    private func dayView(_ day: JiraFeedDay) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(day.title.uppercased())
                    .font(.system(size: 10.5, weight: .bold)).tracking(0.7).foregroundStyle(.tertiary)
                hairline
            }
            .padding(.horizontal, 6).padding(.top, 16).padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
            ForEach(Array(day.entries.enumerated()), id: \.element.id) { i, entry in
                if day.seenBefore == i, let seenAt { seenLine(seenAt) }
                row(entry)
            }
        }
    }

    private var hairline: some View {
        Rectangle().fill(SettingsTheme.cardStroke).frame(height: 1)
    }

    private func seenLine(_ at: Date) -> some View {
        HStack(spacing: 8) {
            Rectangle().fill(SettingsTheme.accent.opacity(0.4)).frame(height: 1)
            Text(JiraFeed.seenLine(at)).font(.system(size: 11, weight: .semibold)).foregroundStyle(SettingsTheme.accent)
            Rectangle().fill(SettingsTheme.accent.opacity(0.4)).frame(height: 1)
        }
        .padding(.horizontal, 6).padding(.top, 10).padding(.bottom, 4)
    }

    // MARK: Entry

    private func row(_ e: JiraFeedEntry) -> some View {
        let picked = e.id == selected
        return HStack(alignment: .top, spacing: 10) {
            Circle().fill(JiraFeed.isNew(e, seenAt: seenAt, now: now) ? SettingsTheme.accent : .clear)
                .frame(width: 6, height: 6).padding(.top, 7)
            Text(Self.time(e.at))
                .font(.system(size: 11).monospacedDigit()).foregroundStyle(.tertiary)
                .frame(width: 40, alignment: .trailing).padding(.top, 3)
            JiraFeedWho(who: e.who, site: e.site)
            VStack(alignment: .leading, spacing: 0) {
                Text(Self.line(e)).font(.system(size: 12.5)).lineSpacing(1.5).padding(.top, 1)
                if let detail = e.detail {
                    Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary).padding(.top, 2)
                }
                if let quote = e.quote {
                    Text(quote).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                        .padding(.vertical, 4).padding(.horizontal, 9)
                        .overlay(alignment: .leading) { Rectangle().fill(Color.primary.opacity(0.2)).frame(width: 2) }
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let action = e.action {
                Button(Self.label(action)) { onAction(e, action) }
                    .buttonStyle(InspectorButtonStyle(tone: .tinted, height: 22, size: 11.5, ink: Self.ink(e.tone)))
                    .padding(.top, 1)
            }
        }
        .padding(.vertical, 7).padding(.leading, 4).padding(.trailing, 8)
        .background(picked ? SettingsTheme.accent.opacity(0.1) : hovered == e.id ? SettingsTheme.selection : .clear,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(.rect)
        .onTapGesture { onPick(e) }
        .onHover { inside in
            withAnimation(Motion.press(reduceMotion)) { hovered = inside ? e.id : (hovered == e.id ? nil : hovered) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    // MARK: Reading

    private var skeletons: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(0..<3, id: \.self) { i in
                HStack(alignment: .top, spacing: 10) {
                    Color.clear.frame(width: 6)
                    skeleton(40, 10)
                    Circle().fill(Color.primary.opacity(0.07)).frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 6) {
                        skeleton(nil, 12).frame(maxWidth: CGFloat(420 - i * 70), alignment: .leading)
                        skeleton(nil, 9).frame(maxWidth: 240, alignment: .leading)
                    }
                }
                .padding(.horizontal, 4)
            }
        }
        .padding(.top, 24)
        .accessibilityLabel("Reading Jira")
    }

    private func skeleton(_ width: CGFloat?, _ height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.07))
            .frame(width: width, height: height)
    }

    // MARK: Text

    /// The key is a chip with a monospaced face; the tone colours the rest.
    private static func line(_ e: JiraFeedEntry) -> AttributedString {
        var text = AttributedString(e.text)
        switch e.tone {
        case .plain: break
        case .warn: text.foregroundColor = InspectorInk.approval
        case .bad: text.foregroundColor = InspectorInk.removed
        }
        if let key = e.key, let range = text.range(of: key) {
            text[range].font = .system(size: 11, weight: .semibold, design: .monospaced)
            text[range].backgroundColor = Color.primary.opacity(0.07)
            text[range].foregroundColor = Color.primary
        }
        return text
    }

    nonisolated private static func time(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    nonisolated private static func label(_ action: JiraFeedAction) -> String {
        switch action {
        case .move: "Move…"
        case .openTicket: "Open ticket"
        case .renew: "Renew"
        }
    }

    private static func ink(_ tone: JiraTone) -> Color? {
        tone == .warn ? InspectorInk.approval : nil
    }
}

/// The mark of who did it: 22 pt. Luna, Jira and you are drawn as the board's `TaskAvatar` draws them, so one actor looks the same
/// across the app; a person wears their Jira photo; the intake and a site keep their tiles.
struct JiraFeedWho: View {
    let who: JiraFeedEntry.Who
    /// The person's site, where their photo is asked.
    var site: String? = nil
    var size: CGFloat = 22

    var body: some View {
        Group {
            switch who {
            case .luna:
                TaskAvatar(actor: .init(kind: .system, name: "Luna"), size: size).help("Luna")
            case .intake:
                tile(Color.primary.opacity(0.55), "tray").help("Intake")
            case .jira:
                TaskAvatar(actor: .init(kind: .system, name: "Jira"), size: size).help("Jira")
            case .site:
                tile(Color(hex: "#FB7570"), "exclamationmark.triangle").help("Site")
            case .you:
                JiraYouMark(site: site, size: size)
            case .person(let name, let accountId):
                JiraPersonMark(name: name, accountId: accountId, site: site, size: size)
            }
        }
        .frame(width: size, height: size)
    }

    private func tile(_ fill: Color, _ symbol: String) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(fill)
            .overlay { Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white) }
    }
}

/// A person: their Jira photo in a circle once it is loaded, else their initials (yours on the accent).
struct JiraPersonMark: View {
    let name: String
    let accountId: String?
    let site: String?
    var mine = false
    var size: CGFloat = 22
    var avatars: JiraAvatars = .shared

    var body: some View {
        Group {
            if let site, let accountId, let image = avatars.image(site: site, accountId: accountId) {
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: size, height: size).clipShape(Circle()).help(name)
            } else if mine {
                // Yours, as the board draws you, until your photo is here.
                TaskAvatar(actor: .init(kind: .person, name: "You"), size: size).help(name)
            } else {
                GitAvatar(login: name, size: size)
            }
        }
        .task(id: "\(site ?? "")/\(accountId ?? "")") {
            guard let site, let accountId else { return }
            await avatars.load(site: site, accountId: accountId)
        }
    }
}

/// You: your photo on the site, read by your account there, as anyone else's is; the board's mark until it is here.
struct JiraYouMark: View {
    @Environment(JiraStore.self) private var jira
    var site: String?
    var size: CGFloat = 22

    var body: some View {
        JiraPersonMark(name: "You", accountId: Self.accountId(on: site, in: jira.machineReads?.sites ?? []), site: site ?? onlySite,
                       mine: true, size: size)
    }

    private var onlySite: String? {
        let sites = jira.machineReads?.sites ?? []
        return sites.count == 1 ? sites[0].site : nil
    }

    /// Your account on the site; with one site, that site's.
    nonisolated static func accountId(on site: String?, in sites: [JiraSiteFacts]) -> String? {
        if let site { return sites.first { $0.site == site }?.account?.accountId }
        return sites.count == 1 ? sites[0].account?.accountId : nil
    }
}
