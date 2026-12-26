import LunaMachine
import LunaDesign
import SwiftUI
import BuddyEngine

/// What the ticket's Kind and Type words say.
enum TaskChipsRow {
    /// "Bug": the kind you gave it, else the one triage wrote; a plain task says nothing.
    nonisolated static func kind(_ task: BoardTask, _ ticket: MachineTicket) -> String? {
        if task.kind != .task { return task.kind.label }
        return ticket.card.record?.kind.replacingOccurrences(of: "_", with: " ").sentence
    }

    /// "Backend": the type of work triage wrote, alone.
    nonisolated static func type(_ ticket: MachineTicket) -> String? {
        ticket.card.record?.typeOfWork?.replacingOccurrences(of: "_", with: " ").sentence
    }
}

/// A label as a small grey tag.
struct TaskTag: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 10.5)).foregroundStyle(Color.primary.opacity(0.75))
            .padding(.horizontal, 7).frame(height: 18).background(Color.primary.opacity(0.06), in: Capsule())
    }
}

/// What the properties rows say.
enum TaskPropertiesRail {
    nonisolated static func stage(_ task: BoardTask, _ ticket: MachineTicket) -> String {
        let stage = BoardLogic.stage(of: task)
        return stage == .build ? ticket.buildPhase.map { "\(stage.name) · \($0.n) / \($0.of)" } ?? stage.name : stage.name
    }

    /// "Today, 23:59", or the day.
    nonisolated static func due(_ date: Date, now: Date) -> String {
        let cal = Calendar.current
        // A 24-hour clock whatever the locale: the format style would say "11:59" on a 12-hour Mac.
        let hm = cal.dateComponents([.hour, .minute], from: date)
        let time = String(format: "%02d:%02d", hm.hour ?? 0, hm.minute ?? 0)
        if cal.isDate(date, inSameDayAs: now) { return "Today, \(time)" }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(date, inSameDayAs: tomorrow) { return "Tomorrow, \(time)" }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + ", \(time)"
    }

    /// "The project's recipe", or the recipe's name.
    nonisolated static func harness(_ task: BoardTask, _ board: Board) -> String {
        let id = board.project(task.projectId)?.harnessId
        return id.flatMap { id in HarnessRecipe.builtIns.first { $0.id == id }?.name } ?? "The project's recipe"
    }

    /// "Opus 5.5 · High": the engine of the stage it is on, or of the last that ran.
    nonisolated static func runsOn(_ ticket: MachineTicket, _ detail: TicketDetail?, stage: String? = nil) -> String? {
        let ran = detail?.engines.filter { $0.ranOn != nil } ?? []
        guard let run = ran.first(where: { $0.stage == stage }) ?? ran.last else { return ticket.card.engines.values.first.flatMap(TaskRunWords.engineName) }
        return [TaskRunWords.model(run.modelId) ?? run.ranOn, run.effort?.capitalized].compactMap { $0 }.joined(separator: " · ")
    }

    /// The mark of the engine "Runs on" names.
    nonisolated static func engine(_ ticket: MachineTicket, _ detail: TicketDetail?, stage: String?) -> HarnessEngine? {
        let ran = detail?.engines.filter { $0.ranOn != nil } ?? []
        let id = (ran.first { $0.stage == stage } ?? ran.last)?.ranOn ?? ticket.card.engines.values.first
        return id.flatMap { HarnessEngine(rawValue: String($0.split(separator: ":").first ?? "")) }
    }

    nonisolated static func pullRequest(_ ticket: MachineTicket, _ detail: TicketDetail?, stage: BoardStage) -> String {
        if let pr = detail?.pr { return "#\(pr.number)" + (pr.state.map { " · \($0.rawValue)" } ?? "") }
        if let pr = ticket.session?.pr { return "#\(pr.number)" + (pr.state.map { " · \($0)" } ?? "") }
        return stage.rawValue == "build" || stage.rawValue == "verify" ? "Opens at the end of Build" : "None yet"
    }
}

/// A rail value that opens its list on a click, the design's hover tile.
struct RailValue<Label: View, Editor: View>: View {
    @ViewBuilder let label: () -> Label
    @ViewBuilder let editor: (_ close: @escaping () -> Void) -> Editor
    @State private var open = false
    @State private var hovered = false

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 6) { label() }.font(.system(size: 12.5)).lineLimit(1)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(hovered || open ? Color.primary.opacity(0.04) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain).padding(.leading, -7)
        .onHover { hovered = $0 }
        .popover(isPresented: $open, arrowEdge: .bottom) { editor { open = false } }
    }
}

/// The labels' list: typed, comma separated, kept with ↩.
struct TaskLabelsEditor: View {
    let task: BoardTask
    let store: BoardStore
    let close: () -> Void
    @State private var text = ""

    var body: some View { TaskPickers(taskId: task.id, store: store).labels(task, text: $text, close: close) }
}
