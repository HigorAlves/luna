import BuddyEngine
import LunaDesign
import LunaMachine
import SwiftUI

/// The Pull request tab, as the study's `prTab` draws it: the pull request's title, number and state, its branches and auto-merge; a
/// strip of five facts (review, checks, merge, threads open, fix rounds); at the ship gate the release question and the ship checklist
/// as a short list; the review threads one line each; the checks as one bar with the running ones named; what the evidence proves. The
/// review a gate would post, its findings and what was settled follow. Facts the machine didn't read are left out.
struct TicketPullRequestTab: View {
    let workspace: TicketWorkspace
    let ticket: MachineTicket
    /// At or past shipping: the gate's own content shows here.
    let special: Bool
    let canAct: Bool
    let width: CGFloat
    let onAsk: (KeyPrompt?) -> Void
    let onEvidence: () -> Void
    let onThumb: (TicketArtifact) -> Void
    let onURL: (URL) -> Void
    @State private var openThreads: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var read: TaskPrRead? { workspace.pr }
    private var pr: TaskPr? { workspace.pr?.pr ?? workspace.detail?.pr }
    private var facts: PrDetail.Facts? { workspace.prDetail?.facts }
    private var ship: TicketShip? { workspace.detail?.ship }

    private var number: Int? { pr?.number ?? facts?.number ?? ship?.pr?.number ?? ticket.session?.pr?.number }
    private var url: URL? {
        pr.flatMap { URL(string: $0.url) } ?? facts.flatMap { URL(string: $0.url) } ?? ship?.pr.flatMap { URL(string: $0.url) }
            ?? ticket.session?.pr.flatMap { URL(string: "https://\($0.repo)/pull/\($0.number)") }
    }

    var body: some View {
        if let number {
            VStack(alignment: .leading, spacing: 0) {
                head(number)
                notes
                factsStrip
                if special { shipList }
                BenchColumns(two: width >= 880) {
                    threads
                    checks
                } right: {
                    proof
                }
                if special {
                    TicketResultView(page: ResultPage(ticket, workspace.detail), workspace: workspace, canEditReview: canAct && TicketWords.postsReview(ticket),
                                     onDismiss: { onAsk(workspace.verbs.dismiss(ticket, $0)) }, canDismiss: canAct && ticket.state == "awaiting_ship", inline: true)
                        .padding(.bottom, 22)
                }
            }
            .animation(Motion.select(reduceMotion), value: openThreads)
        } else {
            if special {
                TicketResultView(page: ResultPage(ticket, workspace.detail), workspace: workspace, canEditReview: canAct && TicketWords.postsReview(ticket),
                                 onDismiss: { onAsk(workspace.verbs.dismiss(ticket, $0)) }, canDismiss: canAct && ticket.state == "awaiting_ship")
                    .padding(.bottom, 22)
            }
            TicketNote("No pull request yet.").padding(.bottom, 22)
        }
    }

    // MARK: Head

    private var merged: Bool { workspace.prDetail?.state == .merged || pr?.state == .merged }

    private func head(_ number: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(systemName: merged ? "arrow.triangle.merge" : "arrow.triangle.pull").font(.system(size: 13, weight: .medium))
                    .foregroundStyle(merged ? InspectorInk.added : InspectorInk.working)
                Text("\(Text(facts?.title ?? "Pull request").font(.system(size: 15, weight: .semibold))) \(Text(verbatim: "#\(number)").font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary))")
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let state = Self.state(workspace.prDetail?.state, pr?.state, draft: facts?.isDraft == true || pr?.draft == true) { state }
                Spacer(minLength: 8)
                if let url {
                    InspectorIconButton(symbol: "arrow.up.right", help: "Open on GitHub (O)") { onURL(url) }
                }
            }
            if let head = pr?.headRef ?? facts?.headRef {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.branch").font(.system(size: 10.5))
                    Text("\(Text(head)) \(Text("into").foregroundStyle(.tertiary)) \(Text(pr?.baseRef ?? facts?.baseRef ?? "the base"))")
                    if let auto = pr?.autoMerge {
                        Text("·").foregroundStyle(.tertiary)
                        Text("auto-merge \(auto ? "on" : "off")").font(.system(size: 11.5))
                    }
                }
                .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.bottom, 14)
    }

    static func state(_ live: PrDetail.State?, _ local: TaskPr.State?, draft: Bool) -> BenchChip? {
        if live == .merged || local == .merged { return BenchChip(text: "Merged", tone: .good) }
        if live == .closed || local == .closed { return BenchChip(text: "Closed", tone: .bad) }
        if live == .open || local == .open { return BenchChip(text: draft ? "Draft" : "Open", tone: .plain) }
        return nil
    }

    /// When the facts were read, what the machine could not read, or that they are being read.
    @ViewBuilder private var notes: some View {
        let problems = read?.problems ?? []
        if !problems.isEmpty || workspace.prProblem != nil || read == nil {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(problems, id: \.code) { p in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle").font(.system(size: 11)).foregroundStyle(InspectorInk.approval)
                        Text(p.message).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let problem = workspace.prProblem { TicketNote(TaskPRView.plain(problem)) } else if read == nil { TicketNote("Reading its checks…") }
            }
            .padding(.bottom, 12)
        }
    }

    // MARK: Facts

    private var factsStrip: some View {
        let cells = Self.facts(pr: pr, facts: facts, ship: ship, merged: merged)
        return Group {
            if !cells.isEmpty {
                let columns = width > 600 ? min(5, cells.count) : min(3, cells.count)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0, alignment: .topLeading), count: columns), alignment: .leading, spacing: 0) {
                    ForEach(Array(cells.enumerated()), id: \.offset) { i, cell in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(cell.label).font(.system(size: 11)).foregroundStyle(.tertiary).lineLimit(1)
                            cell.value.font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .leading) { if i % columns != 0 { Rectangle().fill(WindowChrome.hairline).frame(width: 1) } }
                        .overlay(alignment: .top) { if i >= columns { Rectangle().fill(WindowChrome.hairline).frame(height: 1) } }
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Bench.ring))
                .padding(.bottom, 20)
            }
        }
    }

    struct Fact { let label: String; let value: AnyView }

    /// Review, Checks, Merge, Threads open, Fix rounds: the live read's, else the pull request's detail, else the ship watch's.
    static func facts(pr: TaskPr?, facts: PrDetail.Facts?, ship: TicketShip?, merged: Bool) -> [Fact] {
        var out: [Fact] = []
        if let chip = TicketStateTile.review(pr?.reviewDecision ?? facts?.reviewDecision.flatMap(Self.decision)) {
            out.append(Fact(label: "Review", value: AnyView(chip)))
        } else if pr?.reviewDecision == TaskPr.ReviewDecision.none {
            out.append(Fact(label: "Review", value: AnyView(Text("None yet"))))
        }
        if let checks = pr?.checks, checks.total > 0 {
            out.append(Fact(label: "Checks", value: AnyView(Text("\(checks.passed) of \(checks.total)").monospacedDigit())))
        } else if let checks = facts?.checks, checks.total > 0 {
            out.append(Fact(label: "Checks", value: AnyView(Text("\(checks.passed) of \(checks.total)").monospacedDigit())))
        }
        if merged {
            out.append(Fact(label: "Merge", value: AnyView(BenchChip(text: "Merged", tone: .good))))
        } else if let mergeable = pr?.mergeable, mergeable != .unknown {
            out.append(Fact(label: "Merge", value: AnyView(Text(mergeable == .mergeable ? "Can merge" : "Conflicts"))))
        } else if let mergeable = facts?.mergeable, mergeable != "UNKNOWN" {
            out.append(Fact(label: "Merge", value: AnyView(Text(mergeable == "MERGEABLE" ? "Can merge" : "Conflicts"))))
        }
        if let threads = pr?.unresolvedThreads ?? facts?.unresolvedThreads { out.append(Fact(label: "Threads open", value: AnyView(Text("\(threads)").monospacedDigit()))) }
        if let rounds = pr?.fixRounds ?? ship?.fixRounds { out.append(Fact(label: "Fix rounds", value: AnyView(Text("\(rounds)").monospacedDigit()))) }
        return out
    }

    /// GitHub's word for a review decision, as the detail says it.
    nonisolated static func decision(_ word: String) -> TaskPr.ReviewDecision? {
        switch word.uppercased() {
        case "APPROVED": .approved
        case "CHANGES_REQUESTED": .changesRequested
        case "REVIEW_REQUIRED": .reviewRequired
        default: nil
        }
    }

    // MARK: Ship

    /// The release question and the ship checklist, short: a line each.
    @ViewBuilder private var shipList: some View {
        let page = ResultPage(ticket, workspace.detail)
        if page.releaseQuestion != nil || !page.checklist.isEmpty {
            BenchSection(title: "Ship", count: page.checklist.isEmpty ? nil : "\(page.checklist.count { $0.ok }) of \(page.checklist.count)") {
                if page.isHighRisk { Text("High risk").foregroundStyle(InspectorInk.approval) }
            } content: {
                VStack(alignment: .leading, spacing: 0) {
                    if let question = page.releaseQuestion {
                        HStack(spacing: 8) {
                            Image(systemName: page.isHighRisk ? "flag.fill" : "shippingbox").font(.system(size: 11)).foregroundStyle(page.isHighRisk ? InspectorInk.approval : .secondary).frame(width: 16)
                            Text(question).font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 6).frame(minHeight: 28)
                    }
                    ForEach(page.checklist, id: \.id) { item in
                        HStack(spacing: 8) {
                            TicketMark(ok: item.ok).frame(width: 16)
                            Text(TicketWords.checklist(item.id)).font(.system(size: 12.5)).lineLimit(1)
                            Spacer(minLength: 8)
                            if let detail = item.detail { Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1) }
                        }
                        .padding(.horizontal, 6).frame(minHeight: 26)
                    }
                    if let auto = ship?.autoMerge {
                        Text(auto.allowed ? "It merges by itself once every item passes." : auto.reason ?? "A person merges it.").font(.system(size: 12)).foregroundStyle(.secondary).padding(.leading, 30).padding(.top, 4)
                    }
                }
            }
        }
    }

    // MARK: Threads

    @ViewBuilder private var threads: some View {
        if let all = workspace.prDetail?.threads, !all.isEmpty {
            let open = all.filter { !$0.resolved }
            BenchSection(title: "Review threads", count: "\(all.count)") {
                Text(open.isEmpty ? "all resolved" : "\(open.count) open" + (open.allSatisfy { $0.comments.count > 1 } ? ", all answered" : ""))
            } content: {
                VStack(alignment: .leading, spacing: 0) { ForEach(all, id: \.id) { thread($0) } }
            }
        }
    }

    private func thread(_ t: PrDetail.Thread) -> some View {
        let shown = openThreads.contains(t.id)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if shown { openThreads.remove(t.id) } else { openThreads.insert(t.id) }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "text.bubble").font(.system(size: 12)).foregroundStyle(t.resolved ? InspectorInk.added : InspectorInk.approval).frame(width: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t.path.map { path in t.line.map { "\(path):\($0)" } ?? path } ?? "General").font(.system(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                        if let first = t.comments.first {
                            TicketPreview(first.body, size: 12).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                        }
                    }
                    Spacer(minLength: 8)
                    Self.threadState(t)
                }
                .padding(.horizontal, 6).padding(.vertical, 4)
                .frame(minHeight: 34)
                .contentShape(.rect)
            }
            .buttonStyle(BenchRowStyle())
            .help(shown ? "Fold the thread" : "Its comments")
            if shown {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(t.comments.enumerated()), id: \.offset) { _, comment in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(Text(comment.author).fontWeight(.semibold))  \(Text(TaskTimes.hour(comment.at) ?? "").foregroundStyle(.secondary))").font(.system(size: 11.5))
                            TicketText(comment.body)
                        }
                    }
                }
                .padding(.leading, 31).padding(.trailing, 6).padding(.top, 4).padding(.bottom, 10)
            }
        }
    }

    static func threadState(_ t: PrDetail.Thread) -> BenchChip {
        if t.resolved { return BenchChip(text: "Resolved", tone: .good) }
        if t.outdated { return BenchChip(text: "Outdated", tone: .plain) }
        return BenchChip(text: t.comments.count > 1 ? "Answered" : "Open", tone: .plain)
    }

    // MARK: Checks

    @ViewBuilder private var checks: some View {
        let live = facts?.checks
        let total = live?.total ?? pr?.checks?.total ?? 0
        if total > 0 {
            let passed = live?.passed ?? pr?.checks?.passed ?? 0
            let failed = live.map { $0.failed.map(\.name) } ?? pr?.checks?.failed ?? []
            let running = (live?.all ?? []).filter { !failed.contains($0.name) && Self.running($0.state) }
            BenchSection(title: "Checks", count: "\(total)") {
                if let sha = facts?.headSha { Text("on \(String(sha.prefix(7)))").font(.system(size: 12, design: .monospaced)) }
            } content: {
                VStack(alignment: .leading, spacing: 0) {
                    BenchStack(parts: TicketStateTile.checks(passed: passed, total: total, failed: failed.count), height: 8).padding(.bottom, 8)
                    ForEach(running, id: \.name) { check in
                        row { ProgressView().controlSize(.mini).frame(width: 16) } name: { Text(check.name).font(.system(size: 12, design: .monospaced)) } end: { Text("running").foregroundStyle(.tertiary) }
                    }
                    ForEach(failed, id: \.self) { name in
                        row { Image(systemName: "xmark.circle").foregroundStyle(InspectorInk.removed) } name: { Text(name).font(.system(size: 12, design: .monospaced)) } end: { Text("failed").foregroundStyle(.tertiary) }
                    }
                    row { Image(systemName: "checkmark.circle").foregroundStyle(InspectorInk.added) } name: { Text("\(passed) passed") } end: {
                        if let url { Button { onURL(url.appending(path: "checks")) } label: { HStack(spacing: 4) { Text("Show on GitHub"); Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold)) } }.buttonStyle(BenchButtonStyle()) }
                    }
                }
            }
        }
    }

    /// A check still going: GitHub's status before it completes.
    nonisolated static func running(_ state: String) -> Bool {
        ["IN_PROGRESS", "QUEUED", "PENDING", "WAITING", "REQUESTED", "EXPECTED"].contains(state.uppercased())
    }

    private func row<G: View, N: View, E: View>(@ViewBuilder _ glyph: () -> G, @ViewBuilder name: () -> N, @ViewBuilder end: () -> E) -> some View {
        HStack(spacing: 8) {
            glyph().font(.system(size: 12.5)).frame(width: 16)
            name().lineLimit(1)
            Spacer(minLength: 8)
            end().font(.system(size: 11.5))
        }
        .font(.system(size: 12.5))
        .frame(minHeight: 26)
    }

    // MARK: The evidence

    @ViewBuilder private var proof: some View {
        if let e = ticket.card.evidence {
            let passed = e.scenarios.count { $0.result == "pass" }, total = e.scenarios.count
            let media = (workspace.detail?.artifacts ?? []).filter { TicketEvidenceTab.isMedia($0.kind) }
            BenchSection(title: "What the evidence proves") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        if total > 0 {
                            Image(systemName: passed == total ? "checkmark.circle" : "xmark.circle").foregroundStyle(passed == total ? InspectorInk.added : InspectorInk.removed)
                            Text("\(Text("\(passed) of \(total)").fontWeight(.semibold))  scenarios passed").monospacedDigit()
                        }
                        Spacer(minLength: 8)
                        Button(action: onEvidence) { HStack(spacing: 4) { Text("Open Evidence"); Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)) } }.buttonStyle(BenchButtonStyle())
                    }
                    .font(.system(size: 13))
                    if e.findings.isEmpty { TicketText(e.summary) } else { TicketBullets(e.findings, size: 13) }
                    if !media.isEmpty {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 3), alignment: .leading, spacing: 8) {
                            ForEach(media.prefix(3)) { a in
                                TicketEvidenceThumb(key: "\(workspace.id)/\(a.id)", label: a.label.isEmpty ? a.name ?? a.kind : a.label, type: TicketEvidenceTab.type(a), video: a.kind == "video",
                                                    read: a.kind == "video" ? nil : { await TicketEvidenceTab.read(a, of: workspace) }, onOpen: { onThumb(a) })
                            }
                        }
                        .padding(.top, 2)
                    }
                }
                .benchBox()
            }
        }
    }
}
