import AppKit
import SwiftUI
import Testing
@testable import LunaDesign

/// WrapLayout's rows, measured as SwiftUI lays them out.
@MainActor
struct WrapLayoutTests {
    private func size(_ view: some View, width: CGFloat) -> CGSize {
        NSHostingController(rootView: view.font(.system(size: 12))).sizeThatFits(in: CGSize(width: width, height: 10_000))
    }

    /// A child wider than the row gets the row's width, so a long text wraps inside it instead of running past the edge.
    @Test func aChildWiderThanTheRowWrapsInsideIt() {
        let long = String(repeating: "word ", count: 60)
        let wrapped = size(WrapLayout(spacing: 6) { Text("short"); Text(long) }, width: 200)
        #expect(wrapped.width <= 200)
        #expect(wrapped.height > 3 * size(Text("short"), width: 200).height, "the long text took several lines")
    }

    @Test func shortChildrenShareOneRow() {
        let row = size(WrapLayout(spacing: 6) { Text("a"); Text("b"); Text("c") }, width: 400)
        #expect(abs(row.height - size(Text("a"), width: 400).height) < 1)
    }
}
