import SwiftUI
import LunaDesign

/// The study's "Display for Today": what Not planned, the hours, free time, weekends and done cards show. Saved at once,
/// so it has no draft. Laid out as `BoardDisplayMenu` lays out its rows, in our own segments.
struct TodayDisplayMenu: View {
    @Binding var options: TodayViewOptions

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Display for Today").font(.system(size: 10, weight: .bold)).tracking(0.7).textCase(.uppercase)
                .foregroundStyle(.tertiary).padding(.bottom, 5)
            row("Not planned") {
                segments([ThemedSegment(id: TodayViewOptions.NotPlanned.show, label: "Show"), ThemedSegment(id: .fold, label: "Fold")],
                         $options.notPlanned)
            }
            row("Hours") {
                segments([ThemedSegment(id: TodayViewOptions.Hours.day, label: "Your day"),
                          ThemedSegment(id: .fit, label: "Fit what's on it"), ThemedSegment(id: .all, label: "All 24")],
                         $options.hours)
            }
            row("Free time") {
                segments([ThemedSegment(id: true, label: "Show"), ThemedSegment(id: false, label: "Hide")], $options.freeTime)
            }
            row("Weekends in the week") {
                segments([ThemedSegment(id: TodayViewOptions.Weekends.show, label: "Show"), ThemedSegment(id: .dim, label: "Dim"),
                          ThemedSegment(id: .hide, label: "Hide")], $options.weekends)
            }
            row("Done today") {
                segments([ThemedSegment(id: true, label: "Show checked"), ThemedSegment(id: false, label: "Hide")], $options.doneToday)
            }
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(width: 336)
    }

    private func row<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title).foregroundStyle(.secondary).lineLimit(2).frame(width: 92, alignment: .leading)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 30)
    }

    private func segments<T: Hashable>(_ list: [ThemedSegment<T>], _ selection: Binding<T>) -> some View {
        ThemedSegments(segments: list, selection: selection, labelPadding: 4, labelSize: 11.5)
    }
}
