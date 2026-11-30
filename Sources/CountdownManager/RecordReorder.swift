import AppKit
import CountdownCore
import SwiftUI

struct RecordCardPlacement {
    let destination: Int
    let isLifted: Bool
}

struct RecordCardPlacementKey: LayoutValueKey {
    static let defaultValue: RecordCardPlacement? = nil
}

struct RecordGapKey: LayoutValueKey {
    static let defaultValue = false
}

private struct RecordSlot: Equatable {
    let index: Int
    let frame: CGRect
}

private struct RecordDrag {
    let source: UUID
    let order: [UUID]
    let sourceIndex: Int
    let origin: CGPoint
    var destination: RecordSlot?
    var entryPoint: CGPoint?
    var isSettling = false

    var placement: RecordCardPlacement? {
        guard let destination, destination.index != sourceIndex else { return nil }
        return RecordCardPlacement(destination: destination.index, isLifted: !isSettling)
    }

    var previewOrder: [UUID] {
        guard let placement else { return order }
        var result = order
        result.remove(at: sourceIndex)
        result.insert(source, at: placement.destination)
        return result
    }
}

private struct RecordGapFrame: PreferenceKey {
    static let defaultValue: RecordSlot? = nil

    static func reduce(value: inout RecordSlot?, nextValue: () -> RecordSlot?) {
        if let next = nextValue() { value = next }
    }
}

private struct RecordCardFrames: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]

    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, current in current })
    }
}

private struct RecordReorderInteraction {
    let space: Namespace.ID
    let drag: RecordDrag?
    let translation: CGSize
    let motion: Animation?
    let gesture: (UUID) -> AnyGesture<DragGesture.Value>?
    let step: (UUID, Int) -> (() -> Void)?
}

private struct RecordReorderKey: EnvironmentKey {
    static let defaultValue: RecordReorderInteraction? = nil
}

private extension EnvironmentValues {
    var recordReorder: RecordReorderInteraction? {
        get { self[RecordReorderKey.self] }
        set { self[RecordReorderKey.self] = newValue }
    }
}

struct RecordReorderScope: ViewModifier {
    let store: Store
    let isEnabled: Bool
    var feed = true

    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @Namespace private var space
    @GestureState private var gestureIsActive = false
    @State private var drag: RecordDrag?
    @State private var translation = CGSize.zero
    @State private var cancelled = false
    @State private var frames: [UUID: CGRect] = [:]
    @State private var gap: RecordSlot?
    @State private var viewport = CGSize.zero

    private var motion: Animation? {
        accessibilitySettings.prefersReducedMotion ? nil : .easeInOut(duration: 0.15)
    }

    func body(content: Content) -> some View {
        let order = store.records.map(\.id)
        let active = drag.flatMap { $0.order == order ? $0 : nil }
        let interaction = RecordReorderInteraction(space: space, drag: active, translation: liftOffset(active), motion: motion,
                                                   gesture: gesture, step: step)
        content
            .environment(\.recordReorder, isEnabled || gestureIsActive || active != nil ? interaction : nil)
            .coordinateSpace(name: space)
            .onGeometryChange(for: CGSize.self, of: \.size) { size in
                if viewport != size { cancelDrag() }
                viewport = size
            }
            .onPreferenceChange(RecordCardFrames.self) { frames = $0 }
            .onPreferenceChange(RecordGapFrame.self) { gap = $0 }
            .onChange(of: gestureIsActive) { active in
                if !active {
                    cancelDrag()
                    cancelled = false
                }
            }
            .onChange(of: isEnabled) { enabled in
                if !enabled { cancelDrag() }
            }
            .onChange(of: order) { _ in cancelDrag() }
            .onChange(of: feed) { _ in cancelDrag() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                cancelDrag()
            }
            .onExitCommand(perform: drag?.isSettling == false ? cancelDrag : nil)
    }

    private func gesture(for id: UUID) -> AnyGesture<DragGesture.Value>? {
        guard isEnabled || drag?.source == id else { return nil }
        return AnyGesture(
            DragGesture(minimumDistance: 6, coordinateSpace: .named(space))
                .updating($gestureIsActive) { _, active, _ in active = true }
                .onChanged { updateDrag($0, source: id) }
                .onEnded { finishDrag($0, source: id) }
        )
    }

    private func updateDrag(_ value: DragGesture.Value, source: UUID) {
        guard isEnabled, !cancelled, drag?.isSettling != true else { return }
        if drag == nil {
            let order = store.records.map(\.id)
            guard let frame = frames[source], let sourceIndex = order.firstIndex(of: source) else { return }
            drag = RecordDrag(source: source, order: order, sourceIndex: sourceIndex, origin: frame.origin)
        }
        guard var current = drag, current.source == source else { return }
        translation = CGSize(width: feed ? 0 : value.translation.width, height: value.translation.height)
        let destination = slot(at: value.location, during: current)
        if current.destination?.index != destination?.index {
            current.destination = destination
            current.entryPoint = destination.map { _ in contentPoint(value.location, during: current) }
            withAnimation(motion) { drag = current }
        }
    }

    private func liftOffset(_ current: RecordDrag?) -> CGSize {
        guard let current, let frame = frames[current.source] else { return translation }
        return CGSize(width: translation.width + current.origin.x - frame.minX,
                      height: translation.height + current.origin.y - frame.minY)
    }

    private func contentPoint(_ point: CGPoint, during current: RecordDrag) -> CGPoint {
        let origin = frames[current.source]?.origin ?? current.origin
        return CGPoint(x: point.x - origin.x, y: point.y - origin.y)
    }

    private func slot(at point: CGPoint, during current: RecordDrag, includingGutters: Bool = true) -> RecordSlot? {
        guard CGRect(origin: .zero, size: viewport).contains(point) else { return nil }
        let origin = frames[current.source]?.origin ?? current.origin
        let pointer = contentPoint(point, during: current)
        let placement = current.placement
        let currentGap = gap.flatMap { gap -> RecordSlot? in
            guard gap.index == placement?.destination, !gap.frame.isEmpty else { return nil }
            return RecordSlot(index: gap.index, frame: gap.frame.offsetBy(dx: -origin.x, dy: -origin.y))
        }
        if let currentGap, currentGap.frame.contains(pointer) { return currentGap }

        let slots = current.previewOrder.enumerated().compactMap { index, id -> RecordSlot? in
            if id == current.source, placement != nil {
                return currentGap ?? current.destination
            }
            return frames[id].map { RecordSlot(index: index, frame: $0.offsetBy(dx: -origin.x, dy: -origin.y)) }
        }
        if let exact = slots.first(where: { $0.frame.contains(pointer) }) {
            // Keep the preview while the pointer travels from where it chose the slot to the actual gap.
            if let destination = current.destination, let entry = current.entryPoint,
               destination.frame.contains(pointer), approachesGap(pointer, from: entry, gap: currentGap?.frame) {
                return destination
            }
            return exact
        }
        guard includingGutters else { return nil }

        let neighbors = slots.filter { $0.frame.insetBy(dx: -12, dy: -12).contains(pointer) }
        let span = neighbors.reduce(CGRect.null) { $0.union($1.frame) }
        guard neighbors.count > 1, span.contains(pointer) else { return nil }
        if let destination = current.destination, neighbors.contains(where: { $0.index == destination.index }) {
            return destination
        }
        return neighbors.min {
            hypot($0.frame.midX - pointer.x, $0.frame.midY - pointer.y)
                < hypot($1.frame.midX - pointer.x, $1.frame.midY - pointer.y)
        }
    }

    private func approachesGap(_ pointer: CGPoint, from entry: CGPoint, gap: CGRect?) -> Bool {
        let tolerance: CGFloat = 8
        guard let gap else { return hypot(pointer.x - entry.x, pointer.y - entry.y) <= tolerance }
        let edge = CGPoint(x: min(max(entry.x, gap.minX), gap.maxX), y: min(max(entry.y, gap.minY), gap.maxY))
        if feed {
            return pointer.y >= min(edge.y, entry.y) - tolerance && pointer.y <= max(edge.y, entry.y) + tolerance
        }
        let dx = edge.x - entry.x
        let dy = edge.y - entry.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(pointer.x - entry.x, pointer.y - entry.y) <= tolerance }
        let projection = ((pointer.x - entry.x) * dx + (pointer.y - entry.y) * dy) / lengthSquared
        let fraction = min(max(projection, 0), 1)
        return hypot(pointer.x - (entry.x + fraction * dx), pointer.y - (entry.y + fraction * dy)) <= tolerance
    }

    private func finishDrag(_ value: DragGesture.Value, source: UUID) {
        guard isEnabled, !cancelled, var current = drag, current.source == source,
              current.order == store.records.map(\.id),
              let destination = current.destination, destination.index != current.sourceIndex,
              slot(at: value.location, during: current, includingGutters: false)?.index == destination.index else {
            cancelDrag()
            return
        }
        current.isSettling = true
        withAnimation(motion) {
            drag = current
            translation = .zero
        }
        Task {
            let saved = await store.moveRecord(source, toPositionOf: current.order[destination.index])
            withAnimation(saved ? nil : motion) { drag = nil }
        }
    }

    private func cancelDrag() {
        guard drag?.isSettling == false else { return }
        cancelled = gestureIsActive
        withAnimation(motion) {
            drag = nil
            translation = .zero
        }
    }

    private func step(for id: UUID, by offset: Int) -> (() -> Void)? {
        guard isEnabled, drag == nil,
              let index = store.records.firstIndex(where: { $0.id == id }),
              store.records.indices.contains(index + offset) else { return nil }
        let target = store.records[index + offset].id
        return { Task { _ = await store.moveRecord(id, toPositionOf: target) } }
    }
}

struct RecordDragSource: ViewModifier {
    let recordID: UUID
    @Environment(\.recordReorder) private var reorder

    func body(content: Content) -> some View {
        let gesture = reorder?.gesture(recordID)
        content
            .contentShape(Rectangle())
            .highPriorityGesture(gesture, including: gesture == nil ? .subviews : .all)
    }
}

struct RecordReorderCard: ViewModifier {
    let recordID: UUID
    @Environment(\.recordReorder) private var reorder

    func body(content: Content) -> some View {
        let source = reorder?.drag.flatMap { $0.source == recordID ? $0 : nil }
        let lifted = source?.isSettling == false
        let offset = lifted ? (reorder?.translation ?? .zero) : .zero
        content
            .opacity(lifted ? 0.93 : 1)
            .offset(offset)
            .animation(lifted ? nil : reorder?.motion, value: offset)
            .background {
                if let reorder {
                    GeometryReader { proxy in
                        Color.clear.preference(key: RecordCardFrames.self, value: [recordID: proxy.frame(in: .named(reorder.space))])
                    }
                }
            }
            .zIndex(source != nil ? 1 : 0)
            .layoutValue(key: RecordCardPlacementKey.self, value: source?.placement)
            .accessibilityActions {
                if let moveUp = reorder?.step(recordID, -1) {
                    Button(AppText.string("record.reorderUp"), action: moveUp)
                }
                if let moveDown = reorder?.step(recordID, 1) {
                    Button(AppText.string("record.reorderDown"), action: moveDown)
                }
            }
    }
}

struct RecordDropGap: View {
    let smokeID: String
    @Environment(\.recordReorder) private var reorder

    var body: some View {
        GeometryReader { proxy in
            let slot = reorder.flatMap { interaction in
                interaction.drag?.placement.map {
                    RecordSlot(index: $0.destination, frame: proxy.frame(in: .named(interaction.space)))
                }
            }
            Color.clear.preference(key: RecordGapFrame.self, value: slot)
        }
        .uiSmokeControl(id: smokeID)
        .layoutValue(key: RecordGapKey.self, value: true)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
