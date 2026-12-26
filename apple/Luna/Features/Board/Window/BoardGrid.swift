import SwiftUI
import LunaDesign
import BuddyEngine

/// The eight stages as columns under Planning · Make · Ship, or, with Rows, as lanes of the same columns.
/// It holds no namespace: the card closure carries `matchedGeometryEffect`.
struct BoardGrid<Card: View>: View {
    let columns: [BoardColumns.Column]
    let width: CGFloat
    let size: BoardViewOptions.CardSize
    let tasks: [BoardStage: [BoardTask]]
    let lanes: [BoardLanes.Lane]?
    @Binding var shutLanes: Set<String>
    let reading: Bool
    let working: [BoardStage: Int]
    let drops: [BoardStage: BoardColumns.Drop]
    let canReorder: Bool
    @Binding var quickAdd: String?
    let onQuickAdd: (String, Bool) -> Void
    let onNew: () -> Void
    let onDragStart: (UUID) -> Void
    let onDrop: (UUID, BoardStage, UUID?) -> Bool
    let onDropTemplate: (UUID) -> Void
    let onFold: (BoardStage, Bool) -> Void
    let onSelectAll: (BoardStage) -> Void
    let onShowOnly: (BoardStage) -> Void
    var firstPass: (BoardStage) -> Double? = { _ in nil }
    var onInsights: ((BoardStage) -> Void)? = nil
    @ViewBuilder let card: (BoardTask) -> Card

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let lanes { laned(lanes) } else { flat }
    }

    // MARK: Measures

    private func columnWidth(_ c: BoardColumns.Column) -> CGFloat { c.folded ? BoardColumns.rail : width }

    private func stages(in group: BoardStage.Group) -> [BoardColumns.Column] { columns.filter { $0.stage.group == group } }

    private func groupWidth(_ group: BoardStage.Group) -> CGFloat {
        let cs = stages(in: group)
        return cs.reduce(0) { $0 + columnWidth($1) } + CGFloat(max(0, cs.count - 1)) * BoardColumns.gap
    }

    private var rowWidth: CGFloat {
        columns.reduce(0) { $0 + columnWidth($1) } + CGFloat(max(0, columns.count - 1)) * BoardColumns.gap
    }

    // MARK: No rows

    private var flat: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: BoardColumns.gap) {
                ForEach(BoardStage.Group.allCases, id: \.self) { group in
                    VStack(alignment: .leading, spacing: 0) {
                        groupHead(group)
                        HStack(alignment: .top, spacing: BoardColumns.gap) {
                            ForEach(stages(in: group)) { c in flatColumn(c) }
                        }
                        .frame(maxHeight: .infinity)
                    }
                }
            }
            .padding(.horizontal, BoardColumns.inset)
            .padding(.top, 12).padding(.bottom, 14)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .scrollIndicators(.visible)
    }

    @ViewBuilder private func flatColumn(_ c: BoardColumns.Column) -> some View {
        if c.folded {
            rail(c, count: c.count, mini: false).padding(.top, 8)
        } else {
            VStack(spacing: 0) {
                stageHeader(c)
                cell(c.stage, tasks: tasks[c.stage] ?? [], inLane: false)
            }
            .frame(width: width)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: Rows

    private func laned(_ lanes: [BoardLanes.Lane]) -> some View {
        ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(lanes) { lane in laneView(lane) }
                } header: {
                    pinnedHead
                }
            }
            .frame(width: rowWidth + 2 * BoardColumns.inset, alignment: .leading)
            .padding(.bottom, 14)
        }
        .scrollIndicators(.visible)
    }

    // The page's own ground, so the cards that scroll under it do not show through.
    private var pinnedHead: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: BoardColumns.gap) {
                ForEach(BoardStage.Group.allCases, id: \.self) { groupHead($0) }
            }
            HStack(spacing: BoardColumns.gap) {
                ForEach(columns) { c in
                    if c.folded {
                        Button { onFold(c.stage, false) } label: {
                            Image(systemName: c.stage.symbol).font(.system(size: 13)).foregroundStyle(.tertiary)
                                .frame(width: BoardColumns.rail, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Open \(c.stage.name)")
                        .accessibilityLabel("Open \(c.stage.name)")
                    } else {
                        stageHeader(c)
                    }
                }
            }
        }
        .padding(.horizontal, BoardColumns.inset)
        .padding(.top, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background)
    }

    private func laneView(_ lane: BoardLanes.Lane) -> some View {
        let shut = shutLanes.contains(lane.id)
        return VStack(alignment: .leading, spacing: 0) {
            laneHeader(lane, shut: shut)
            if !shut {
                HStack(alignment: .top, spacing: BoardColumns.gap) {
                    ForEach(columns) { c in
                        let items = lane.tasks.filter { BoardLogic.stage(of: $0) == c.stage }
                        if c.folded {
                            rail(c, count: items.count, mini: true)
                        } else {
                            cell(c.stage, tasks: items, inLane: true).frame(width: width, alignment: .top)
                        }
                    }
                }
                .padding(.bottom, 6)
            }
        }
        .padding(.horizontal, BoardColumns.inset)
    }

    private func laneHeader(_ lane: BoardLanes.Lane, shut: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                .rotationEffect(.degrees(shut ? -90 : 0))
                .animation(Motion.press(reduceMotion), value: shut)
            lead(lane.lead)
            Text(lane.title).font(.system(size: 12.5, weight: .bold))
            Text("\(lane.open) open").font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
            ForEach(BoardAttention.counts(lane.tasks)) { pill($0) }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(Motion.press(reduceMotion)) {
                if shut { shutLanes.remove(lane.id) } else { shutLanes.insert(lane.id) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(lane.title), \(lane.open) open, \(shut ? "folded" : "shown")")
        .padding(.top, 14).padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
        .padding(.top, 6)
    }

    @ViewBuilder private func lead(_ lead: BoardLanes.Lane.Lead) -> some View {
        switch lead {
        case .project(let hue):
            Circle().fill(Color(hex: BoardPalette.hex(hue))).frame(width: 8, height: 8)
        case .priority(let p):
            PriorityGlyph(priority: p)
        case .engine:
            Image(systemName: "server.rack").font(.system(size: 11)).foregroundStyle(.secondary)
        case .none:
            EmptyView()
        }
    }

    private func pill(_ c: BoardAttention.Count) -> some View {
        let (dot, ink): (Color, Color) = switch c.kind.tone {
        case .warn: (Color(hex: BotState.approval.hex), InspectorInk.approval)
        case .bad: (Color(hex: BotState.error.hex), InspectorInk.removed)
        case .good: (Color(hex: BotState.finished.hex), InspectorInk.added)
        }
        return HStack(spacing: 4) {
            Circle().fill(dot).frame(width: 6, height: 6)
            Text("\(c.count) \(c.kind.title.lowercased())").font(.system(size: 10.5, weight: .semibold))
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 7).frame(height: 20)
        .background(dot.opacity(0.14), in: Capsule())
    }

    // MARK: Pieces

    private func groupHead(_ group: BoardStage.Group) -> some View {
        let n = stages(in: group).filter { $0.stage != .done }.reduce(0) { $0 + $1.count }
        return HStack(alignment: .lastTextBaseline, spacing: 6) {
            Text(group.label.uppercased()).font(.system(size: 10, weight: .bold)).tracking(0.7)
            if n > 0 { Text("\(n)").font(.system(size: 10, weight: .semibold)).monospacedDigit() }
        }
        .foregroundStyle(.tertiary).lineLimit(1)
        .padding(.horizontal, 2).padding(.bottom, 4)
        .frame(width: groupWidth(group), height: 22, alignment: .bottomLeading)
        .overlay(alignment: .bottom) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
        .accessibilityAddTraits(.isHeader)
    }

    private func stageHeader(_ c: BoardColumns.Column) -> some View {
        BoardStageHeader(stage: c.stage, count: c.count, working: working[c.stage] ?? 0, drop: drops[c.stage],
                         firstPass: firstPass(c.stage), onNew: onNew,
                         onFold: { onFold(c.stage, true) },
                         onSelectAll: { onSelectAll(c.stage) },
                         onShowOnly: { onShowOnly(c.stage) },
                         onInsights: onInsights.map { go in { go(c.stage) } })
            .frame(width: width)
    }

    private func rail(_ c: BoardColumns.Column, count: Int, mini: Bool) -> some View {
        BoardRail(stage: c.stage, count: count, mini: mini, drop: drops[c.stage],
                  onUnfold: { onFold(c.stage, false) },
                  onDrop: { onDrop($0, c.stage, nil) })
    }

    private func cell(_ stage: BoardStage, tasks: [BoardTask], inLane: Bool) -> some View {
        BoardColumnView(stage: stage, tasks: tasks, drop: drops[stage], reading: reading, inLane: inLane,
                        canReorder: canReorder, quickAdd: $quickAdd, onQuickAdd: onQuickAdd, onDragStart: onDragStart,
                        onDrop: { id, before in onDrop(id, stage, before) },
                        onDropTemplate: onDropTemplate, card: card)
    }
}
