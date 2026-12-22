import AppKit
import LunaDesign
import SwiftUI
import Testing
@testable import Luna

/// Draws one text with every Markdown block, light and dark, at a narrow and a wide column.
/// Opt-in: `TEST_RUNNER_LUNA_SNAPSHOT_DIR=/some/dir xcodebuild test -testPlan Snapshots -only-testing:'LunaSnapshots/MarkdownSnapshot/everyBlock()'`.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["LUNA_SNAPSHOT_DIR"] != nil), .tags(.snapshot))
struct MarkdownSnapshot {
    static let sample = """
    # Plan for the cache
    ## What changes
    ### The reader
    #### Notes

    A paragraph with **bold**, *italic*, a [link](https://example.com) and `inline code` in the middle of it.

    - First item
      - Nested item
        - Deeper item, with a long line that wraps over more than one line of the column
    - Second item

    3. Third step
    4. Fourth step
    5. Fifth step
    6. Sixth step
    7. Seventh step
    8. Eighth step
    9. Ninth step
    10. Tenth step

    - [x] Write the parser
    - [ ] Draw the view

    > A quote that says one thing
    > over two lines.

    > [!NOTE]
    > Useful, but not urgent.

    > [!TIP]
    > Start small.

    > [!IMPORTANT]
    > Read this first.

    > [!WARNING]
    > This changes the file.

    > [!CAUTION]
    > This cannot be undone.

    | Name | Count | Share |
    |:-----|------:|:-----:|
    | alpha | 12 | 40% |
    | beta | 7 | 23% |

    ```python
    def total(items):
        # add them up
        return sum(i.price for i in items)
    ```

    ---

    The end.
    """

    @Test func everyBlock() async throws {
        let base = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LUNA_SNAPSHOT_DIR"]!)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        for width in [360.0, 720.0] {
            for dark in [false, true] {
                NSAppearance.current = NSAppearance(named: dark ? .darkAqua : .aqua)
                let view = MarkdownView(text: Self.sample, baseSize: 13.5, tint: .primary, lineSpacing: 3, codeFill: Color.primary.opacity(0.05), codeTools: true)
                    .padding(16)
                    .frame(width: width, alignment: .topLeading)
                    .background(dark ? Color(white: 0.1) : Color.white)
                    .environment(\.colorScheme, dark ? .dark : .light)
                let host = NSHostingView(rootView: view)
                host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let height = host.fittingSize.height
                host.frame = CGRect(x: 0, y: 0, width: width, height: height)
                let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = host
                window.setFrameOrigin(NSPoint(x: -9000, y: -9000))
                window.orderFrontRegardless()
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(300))
                let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                window.close()
                try rep.representation(using: .png, properties: [:])?.write(to: base.appending(path: "markdown-\(Int(width))-\(dark ? "dark" : "light").png"))
            }
        }
    }
}
