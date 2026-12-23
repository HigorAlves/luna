import AppKit
import AVKit
import LunaDesign
import LunaMachine
import SwiftUI

/// An evidence file in a sheet, as a run's log opens: Markdown drawn, a picture shown whole, a video played, any other text as it is.
/// The file comes through the ticket's workspace (Luna's token, the private temporary folder), so nothing new is kept.
struct TicketEvidencePreview: View {
    let artifact: TicketArtifact
    let workspace: TicketWorkspace
    let onClose: () -> Void
    @State private var file: URL?
    @State private var shown: Shown?
    @State private var problem: String?

    enum Kind: Equatable { case markdown, image, video, text }

    private enum Shown {
        case markdown(String)
        case image(NSImage)
        case video(AVPlayer)
        case text([String], more: Int)
    }

    /// What the sheet does with a file, by its name; nil for a kind it can't show (a WebM: AVKit doesn't play it).
    nonisolated static func kind(_ name: String) -> Kind? {
        switch (name as NSString).pathExtension.lowercased() {
        case "md", "markdown": .markdown
        case "png", "jpg", "jpeg", "gif", "webp": .image
        case "mp4", "mov", "m4v": .video
        case "txt", "log", "json", "har", "csv", "vtt": .text
        default: nil
        }
    }

    /// A text file's lines, at most `limit` of them; a JSON one (a HAR is JSON) laid out with indents when it is small enough to parse.
    nonisolated static func text(_ data: Data, pretty: Bool, limit: Int = 20_000) -> (lines: [String], more: Int) {
        var data = data
        if pretty, data.count <= 4_000_000, let object = try? JSONSerialization.jsonObject(with: data),
           let laid = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .withoutEscapingSlashes]) {
            data = laid
        }
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        return (Array(lines.prefix(limit)), max(0, lines.count - limit))
    }

    private var title: String { artifact.label.isEmpty ? artifact.name ?? artifact.kind : artifact.label }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: TicketEvidenceTab.symbol(artifact.kind)).font(.system(size: 12)).foregroundStyle(.secondary).accessibilityHidden(true)
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(TicketEvidenceTab.type(artifact)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.tertiary).fixedSize()
                Spacer(minLength: 8)
                if let file {
                    Button { NSWorkspace.shared.open(file) } label: {
                        HStack(spacing: 5) { Image(systemName: "arrow.up.forward.app"); Text("Open in its app") }
                    }
                    .buttonStyle(InspectorButtonStyle(tone: .grey))
                    .help("Open it in the app this Mac uses for this kind of file")
                }
                Button(action: onClose) { HStack(spacing: 6) { Text("Close"); InspectorKeycap(keys: "esc") } }
                    .buttonStyle(InspectorButtonStyle(tone: .grey))
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .overlay(alignment: .bottom) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 960, height: 680)
        .background(SettingsTheme.page).tint(SettingsTheme.accent)
        .task(id: artifact.id) { await read() }
        .onDisappear { if case .video(let player) = shown { player.pause() } }
    }

    @ViewBuilder private var content: some View {
        switch shown {
        case .markdown(let text):
            ScrollView {
                MarkdownView(text: text, baseSize: 13.5, tint: .primary, lineSpacing: 3, codeFill: Color.primary.opacity(0.05))
                    .textSelection(.enabled)
                    .frame(maxWidth: 760, alignment: .leading)
                    .padding(.horizontal, 32).padding(.vertical, 24)
                    .frame(maxWidth: .infinity)
            }
        case .image(let image):
            Image(nsImage: image).resizable().scaledToFit().padding(20).accessibilityLabel(title)
        case .video(let player):
            VideoPlayer(player: player).onAppear { player.play() }
        case .text(let lines, let more):
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(verbatim: line.isEmpty ? " " : line).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if more > 0 {
                        Text("\(more) more lines. Open it in its app to read them.").font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 8)
                    }
                }
                .font(.system(size: 11.5, design: .monospaced))
                .padding(16)
            }
        case nil:
            VStack(spacing: 6) {
                if let problem {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(InspectorInk.approval)
                    Text(problem).multilineTextAlignment(.center)
                } else {
                    Text("Reading…").foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 12.5)).padding(24)
        }
    }

    private func read() async {
        var got: URL?, refused: String?
        await workspace.open(artifact, refuse: { refused = $0 }, show: { got = $0 })
        guard let got else { problem = refused ?? "Luna couldn't read this file."; return }
        file = got
        guard let kind = Self.kind(got.lastPathComponent) else {
            problem = "Luna can't show a .\(got.pathExtension.lowercased()) file here. Open it in its app."
            return
        }
        switch kind {
        case .markdown: shown = (try? String(contentsOf: got, encoding: .utf8)).map { .markdown($0) }
        case .image: shown = NSImage(contentsOf: got).map { .image($0) }
        case .video: shown = .video(AVPlayer(url: got))
        case .text:
            if let data = try? Data(contentsOf: got) {
                let pretty = ["json", "har"].contains(got.pathExtension.lowercased())
                let laid = await Task.detached(priority: .userInitiated) { Self.text(data, pretty: pretty) }.value
                shown = .text(laid.lines, more: laid.more)
            }
        }
        if shown == nil { problem = "Luna couldn't read this file." }
    }
}
