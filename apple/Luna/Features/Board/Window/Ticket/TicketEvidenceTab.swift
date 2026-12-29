import AppKit
import BuddyEngine
import LunaDesign
import LunaMachine
import SwiftUI

/// The Evidence tab, as the study's `evidenceTab` draws it: a box with the scenarios passed and the risk; the media as a grid of
/// thumbnails (the real pictures, read through the machine with Luna's token and kept in memory only); what it proves beside how to check
/// it yourself; the other files; and whether it was useful.
struct TicketEvidenceTab: View {
    let workspace: TicketWorkspace
    let evidence: TicketEvidence?
    let artifacts: [TicketArtifact]
    let width: CGFloat
    let canRate: Bool
    let onRate: (Bool) -> Void
    let onOpen: (TicketArtifact) -> Void

    var body: some View {
        if evidence == nil, artifacts.isEmpty {
            TicketNote("No evidence yet: Verify makes it.").padding(.bottom, 22)
        } else {
            if let e = evidence { summary(e) }
            media
            if let e = evidence {
                BenchColumns(two: width >= 640) {
                    BenchSection(title: "What it proves") {
                        VStack(alignment: .leading, spacing: 8) {
                            if e.findings.isEmpty { TicketText(e.summary) } else { TicketBullets(e.findings, size: 13) }
                            if let note = e.note { TicketNote(note) }
                            if !e.outOfMap.isEmpty {
                                Text("Outside the plan: " + e.outOfMap.joined(separator: ", ")).font(.system(size: 12)).foregroundStyle(InspectorInk.approval).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                } right: {
                    if let how = e.howToVerify { BenchSection(title: "How to check it yourself") { TicketText(how) } }
                }
            }
            files
            if evidence != nil { rating }
        }
    }

    // MARK: The box

    private func summary(_ e: TicketEvidence) -> some View {
        let passed = e.scenarios.count { $0.result == "pass" }, total = e.scenarios.count
        return HStack(spacing: 14) {
            if total > 0 {
                Image(systemName: passed == total ? "checkmark.circle" : "xmark.circle").font(.system(size: 13)).foregroundStyle(passed == total ? InspectorInk.added : InspectorInk.removed)
                Text("\(passed) of \(total)").font(.system(size: 15, weight: .semibold)).monospacedDigit()
                Text(e.repaired > 0 ? "scenarios passed, \(e.repaired) after a test repair" : "scenarios passed").font(.system(size: 12.5)).foregroundStyle(.secondary)
                BenchMeter(fraction: Double(passed) / Double(total), color: passed == total ? Bench.state(.finished) : Bench.state(.error), height: 6).frame(width: 160)
            } else {
                Text(e.published ? "Published" : "Not published yet").font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if let revision = e.revision { Text("pack \(revision)").font(.system(size: 11.5)).foregroundStyle(.tertiary) }
            if let risk = e.risk, !risk.isEmpty { BenchChip(text: "Risk \(risk.lowercased())", tone: Self.riskTone(risk)) }
        }
        .benchBox()
        .padding(.bottom, 18)
    }

    nonisolated static func riskTone(_ risk: String) -> BenchChip.Tone {
        switch risk.lowercased() {
        case "none", "low": .good
        case "high": .bad
        default: .warn
        }
    }

    // MARK: Media

    /// The pictures and videos: the run's files when it has them, else the evidence's own media.
    @ViewBuilder private var media: some View {
        let shown = artifacts.filter { Self.isMedia($0.kind) }
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: width > 860 ? 4 : width > 520 ? 3 : 2)
        if !shown.isEmpty {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                ForEach(shown) { a in
                    TicketEvidenceThumb(key: "\(workspace.id)/\(a.id)", label: a.label.isEmpty ? a.name ?? a.kind : a.label, type: Self.type(a), video: a.kind == "video",
                                        read: { await Self.read(a, of: workspace) }, onOpen: { onOpen(a) })
                }
            }
            .padding(.bottom, 22)
        } else if let media = evidence?.media, !media.isEmpty {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                ForEach(Array(media.enumerated()), id: \.offset) { _, m in
                    TicketEvidenceThumb(key: m.url, label: m.label, type: m.kind, video: m.kind == "video",
                                        read: { await Self.read(m, of: workspace) }, onOpen: nil)
                }
            }
            .padding(.bottom, 22)
        }
    }

    nonisolated static func isMedia(_ kind: String) -> Bool { ["screenshot", "cover", "video"].contains(kind) }

    /// "png", "mp4": the file's own kind, else the machine's word.
    nonisolated static func type(_ a: TicketArtifact) -> String {
        let ext = ((a.name ?? "") as NSString).pathExtension.lowercased()
        return ext.isEmpty ? a.kind : ext
    }

    static func read(_ a: TicketArtifact, of workspace: TicketWorkspace) async -> NSImage? {
        let id = MachineBoardMap.wire(workspace.id)
        guard let data = try? await workspace.source.ask({ try await $0.artifact(ticket: id, a.id) }) else { return nil }
        return NSImage(data: data)
    }

    static func read(_ m: TicketEvidence.Media, of workspace: TicketWorkspace) async -> NSImage? {
        let thumb = EvidenceThumb(href: m.url, kind: EvidenceThumb.Kind(rawValue: m.kind) ?? .unknown, label: m.label)
        guard let data = try? await workspace.source.ask({ try await $0.thumbnail(thumb) }) else { return nil }
        return NSImage(data: data)
    }

    // MARK: Files and the rating

    @ViewBuilder private var files: some View {
        let other = artifacts.filter { !Self.isMedia($0.kind) }
        if !other.isEmpty {
            BenchSection(title: "Files", count: "\(other.count)") {
                VStack(spacing: 0) {
                    ForEach(other) { a in
                        Button { onOpen(a) } label: {
                            TicketRow(title: a.label.isEmpty ? a.name ?? a.kind : a.label, detail: a.name, end: a.kind) {
                                Image(systemName: Self.symbol(a.kind)).font(.system(size: 11.5)).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(BenchRowStyle())
                    }
                }
            }
        }
    }

    private var rating: some View {
        HStack(spacing: 6) {
            Text("Was it useful?").font(.system(size: 12)).foregroundStyle(.secondary)
            Button { onRate(true) } label: { HStack(spacing: 5) { Text("Yes"); InspectorKeycap(keys: "y") } }.buttonStyle(BenchButtonStyle()).disabled(!canRate)
            Button { onRate(false) } label: { HStack(spacing: 5) { Text("No…"); InspectorKeycap(keys: "n") } }.buttonStyle(BenchButtonStyle()).disabled(!canRate)
        }
        .padding(.bottom, 22)
    }

    nonisolated static func symbol(_ kind: String) -> String {
        switch kind {
        case "screenshot", "cover": "photo"
        case "video": "play.rectangle"
        case "har": "network"
        default: "doc.text"
        }
    }
}

/// One picture of the evidence at 16:10, its name and kind under it; a video has a play mark. A picture is read once a page shows it and
/// kept in memory with the last few (`TicketEvidenceImages`); one that can't be read stays a plain tile.
struct TicketEvidenceThumb: View {
    let key: String
    let label: String
    let type: String
    let video: Bool
    /// Never asked for a video: its tile keeps the play mark.
    let read: @MainActor () async -> NSImage?
    let onOpen: (() -> Void)?
    @State private var image: NSImage?

    var body: some View {
        let tile = VStack(alignment: .leading, spacing: 5) {
            Color.primary.opacity(0.04)
                .aspectRatio(16 / 10, contentMode: .fit)
                .overlay {
                    if let image = image ?? TicketEvidenceImages.images[key] {
                        Image(nsImage: image).resizable().scaledToFill()
                    } else {
                        Image(systemName: video ? "film" : "photo").font(.system(size: 18)).foregroundStyle(.tertiary)
                    }
                }
                .overlay {
                    if video {
                        Image(systemName: "play.fill").font(.system(size: 11)).foregroundStyle(.white)
                            .frame(width: 30, height: 30).background(Color(white: 0.08, opacity: 0.62), in: Circle())
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Bench.ring))
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(label).font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
                Text(type).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.tertiary).fixedSize()
            }
        }
        .task(id: key) {
            guard image == nil, !video else { return }
            if let kept = TicketEvidenceImages.images[key] { image = kept; return }
            if let read = await read() { TicketEvidenceImages.keep(read, for: key); image = read }
        }
        if let onOpen {
            Button(action: onOpen) { tile.contentShape(.rect) }.buttonStyle(.plain).help("Open \(label)")
        } else {
            tile
        }
    }
}

/// The evidence pictures read while a page showed them, the newest few, in memory only.
@MainActor
enum TicketEvidenceImages {
    private(set) static var images: [String: NSImage] = [:]
    private static var order: [String] = []
    static let kept = 40

    static func keep(_ image: NSImage, for key: String) {
        images[key] = image
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > kept { images[order.removeFirst()] = nil }
    }
}
