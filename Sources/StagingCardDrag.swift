import AppKit
import SwiftUI

/// All coordinates are relative to the visible board. Off-screen card frames
/// are retained so scrolling never changes the order of their neighbours.
struct HubStagingPlacement {
    static let gap = HubStagingTracks.gap
    static let inset: CGFloat = 14
    let preference: HubStagingColumns
    var tracks: HubStagingTracks {
        HubStagingTracks(width: viewport.width - 2 * Self.inset, cards: cards.count, preference: preference)
    }

    let viewport: CGRect
    let cards: [UUID?: CGRect]
    let slots: [HubStagingSlot]

    init(viewport: CGRect, cards: [UUID?: CGRect], slots: [HubStagingSlot], preference: HubStagingColumns = .init()) {
        self.preference = preference
        self.viewport = viewport
        self.cards = cards
        self.slots = slots
    }

    init(regions: [HubFileDropRegion: CGRect], slots: [HubStagingSlot], preference: HubStagingColumns) {
        var cards: [UUID?: CGRect] = [:]
        for (region, frame) in regions {
            if case .stagingGroup(let id) = region { cards[id] = frame }
        }
        self.init(viewport: regions[.content] ?? .zero, cards: cards, slots: slots, preference: preference)
    }

    struct Target {
        var index: Int
        var column: Int?
        var marker: CGRect
        var original: [HubStagingSlot]
        var proposal: [HubStagingSlot]
        var columns: HubStagingColumns?
    }

    enum Edge: Equatable { case left, between(Int), right }
    struct EdgeInsertion {
        let edge: Edge
        let destination: Int
        let movesColumn: Bool
        let columns: HubStagingColumns
        let slots: [HubStagingSlot]
    }

    // The margins above the card scroller (search and staging actions) are
    // also valid targets once the drag has started on a card header.
    func edge(at point: CGPoint, above: CGFloat, current: Edge? = nil) -> Edge? {
        guard point.y >= viewport.minY - above, point.y < viewport.maxY,
              point.x >= viewport.minX, point.x <= viewport.maxX else { return nil }
        if point.x - viewport.minX <= (current == .left ? 34 : 26) { return .left }
        if viewport.maxX - point.x <= (current == .right ? 34 : 26) { return .right }
        // Keep the toolbar available for dissolving a group. Track the
        // original divider, with a wider exit threshold to avoid flicker.
        guard point.y >= viewport.minY else { return nil }
        let layout = tracks
        for index in 1..<layout.count {
            let center = viewport.minX + Self.inset + layout.offsets[index] - Self.gap / 2
            let boundary = Edge.between(index)
            if abs(point.x - center) <= (current == boundary ? 18 : 11) { return boundary }
        }
        return nil
    }

    /// Keep already-pinned columns authoritative even while the view animates.
    /// Resolve automatic cards from the measured layout before the first move.
    fileprivate func restingColumn(_ slot: HubStagingSlot, frame: CGRect, tracks: HubStagingTracks) -> Int {
        if let pinned = slot.column, tracks.widths.indices.contains(pinned) { return pinned }
        return tracks.column(at: frame.midX - viewport.minX - Self.inset)
    }

    /// Move the entire track when its last card goes to an edge. Only splitting
    /// a stack can increase the number of columns without disturbing its peers.
    func insertingColumn(at edge: Edge, moving source: HubStagingSlot) -> EdgeInsertion? {
        let current = tracks
        guard cards.count == slots.count, (preference.count ?? current.count) == current.count,
              let sourceFrame = cards[source.id], let index = slots.firstIndex(of: source) else { return nil }
        let oldColumn = restingColumn(source, frame: sourceFrame, tracks: current)
        var result = slots
        result.remove(at: index)
        for i in result.indices {
            guard let frame = cards[result[i].id] else { return nil }
            result[i].column = restingColumn(result[i], frame: frame, tracks: current)
        }
        let movesColumn = !result.contains { $0.column == oldColumn }
        let count = current.count + (movesColumn ? 0 : 1)
        let boundary: Int
        switch edge {
        case .left: boundary = 0
        case .right: boundary = current.count
        case .between(let index):
            guard (1..<current.count).contains(index) else { return nil }
            boundary = index
        }
        // The pointer refers to the original layout, before removing the source.
        let destination = boundary - (movesColumn && oldColumn < boundary ? 1 : 0)
        guard count <= current.capacity, !movesColumn || destination != oldColumn else { return nil }
        for i in result.indices {
            guard let column = result[i].column else { return nil }
            let compact = column - (movesColumn && column > oldColumn ? 1 : 0)
            result[i].column = compact + (compact >= destination ? 1 : 0)
        }
        let added = HubStagingSlot(id: source.id, column: destination)
        let insertion = result.firstIndex { ($0.column ?? 0) > destination } ?? result.endIndex
        result.insert(added, at: insertion)
        var columns = preference
        if !movesColumn {
            if columns.count == nil { columns.automaticBaseCount = current.count }
            columns.count = count
            if columns.widths.count != current.count { columns.widths = [] }
        }
        if columns.widths.count == current.count {
            // Preserve the unclamped ratios. A running mean avoids overflow
            // for valid imported weights near the limit of Double.
            let weight = movesColumn ? columns.widths.remove(at: oldColumn)
                : columns.widths.enumerated().reduce(0.0) { mean, pair in
                    mean + (pair.element - mean) / Double(pair.offset + 1)
                }
            columns.widths.insert(weight, at: destination)
        }
        return EdgeInsertion(edge: edge, destination: destination, movesColumn: movesColumn, columns: columns, slots: result)
    }

    /// Freeze the other visible cards in their current columns on a manual
    /// move. A simple linear reorder would let the shortest column win again
    /// and cause the released card to land on the wrong side.
    func target(at point: CGPoint, moving source: HubStagingSlot? = nil) -> Target? {
        guard viewport.contains(point), point.x.isFinite, point.y.isFinite else { return nil }
        let width = max(1, viewport.width - 2 * Self.inset)
        let currentTracks = tracks
        let layout = source == nil ? HubStagingTracks(width: width, cards: cards.count + 1, preference: preference) : currentTracks
        let count = layout.count
        let left = viewport.minX + Self.inset
        func column(_ x: CGFloat) -> Int { layout.column(at: x - left) }
        let expanding = count > currentTracks.count
        let destination = column(point.x)
        var finalColumn = destination
        var updatedColumns: HubStagingColumns?
        var result = slots
        if let source {
            guard cards.count == slots.count, let index = result.firstIndex(of: source), let frame = cards[source.id],
                  !frame.contains(point) else { return nil }
            result.remove(at: index)
        }
        var next: Int?
        var previous: Int?
        var y = viewport.minY + 6
        for index in result.indices {
            guard let frame = cards[result[index].id] else { continue }
            if expanding {
                let old = currentTracks.column(at: frame.midX - left)
                result[index].column = old < destination ? old : old + 1
                if old >= destination && next == nil { next = index }
                y = max(y, frame.maxY + Self.gap / 2)
                continue
            }
            let current = restingColumn(result[index], frame: frame, tracks: layout)
            // Moving files out of a group can change its height. Keep existing
            // neighbours in place when committing a drop-created card, too.
            if count > 1, (result[index].column ?? 0) < count { result[index].column = current }
            guard current == destination else { continue }
            if point.y < frame.midY {
                if next == nil {
                    next = index
                    y = frame.minY - Self.gap / 2
                }
            } else {
                previous = index
                y = frame.maxY + Self.gap / 2
            }
        }
        let index = next ?? previous.map { $0 + 1 } ?? result.count
        if let source {
            // Dropping in the gap immediately beside the original header or
            // footer must not freeze the automatic layout or consume an undo.
            guard let original = cards[source.id] else { return nil }
            let oldColumn = restingColumn(source, frame: original, tracks: layout)
            if oldColumn == destination {
                let oldNext = result.firstIndex { other in
                    guard let frame = cards[other.id] else { return false }
                    return restingColumn(other, frame: frame, tracks: layout) == destination && frame.minY > original.minY
                }
                if next == oldNext { return nil }
            } else if (next != nil || previous != nil), (preference.count ?? count) == count,
                      (source.column ?? 0) < count,
                      result.allSatisfy({ ($0.column ?? count) < count && $0.column != oldColumn }) {
                // Collapse only the track vacated by this gesture. The marker
                // stays in the old coordinates until release, so it can't
                // move the target out from under the pointer.
                for i in result.indices {
                    if let pinned = result[i].column, pinned > oldColumn { result[i].column = pinned - 1 }
                }
                if destination > oldColumn { finalColumn -= 1 }
                var merged = preference.removingColumn(at: oldColumn, visibleCount: count)
                if merged.count == nil, HubStagingTracks(width: width, cards: cards.count, preference: merged).count != count - 1 {
                    // The window may have been widened since the split. Auto
                    // must not immediately reopen the column we just closed.
                    merged.count = count - 1
                }
                updatedColumns = merged
            }
            var moved = source
            if count > 1 { moved.column = finalColumn }
            result.insert(moved, at: index)
            guard result != slots else { return nil }
        }
        let marker = CGRect(x: left + layout.offsets[destination], y: min(viewport.maxY - 4, max(viewport.minY + 1, y - 1.5)),
                            width: layout.widths[destination], height: 3)
        return Target(index: index, column: count > 1 ? finalColumn : nil, marker: marker, original: slots,
                      proposal: result, columns: updatedColumns)
    }

    func preview(for target: Target) -> CGRect {
        let y = max(target.marker.midY + Self.gap / 2, viewport.minY + 4)
        var preview = CGRect(x: target.marker.minX, y: y, width: target.marker.width, height: 86)
        var bottom = viewport.maxY - 4
        for frame in cards.values where frame.intersects(preview) { bottom = min(bottom, frame.minY - 4) }
        // Never draw a drop zone over another real destination. Inside a tight
        // gap we show just the insertion line and a separate creation prompt.
        guard bottom - y >= 42 else { return target.marker }
        preview.size.height = min(86, bottom - y)
        return preview
    }

    func feedback(for target: Target, name: String, urls: [URL] = []) -> HubFileDropFeedback {
        let rect = preview(for: target)
        return HubFileDropFeedback(rect: rect, title: name, count: urls.count, action: .createStagingGroup,
                                   insertion: rect == target.marker, firstFile: urls.first?.lastPathComponent)
    }
}

/// SwiftUI-only providers (promised files and web images) share the same
/// measured frames as the native file router, without publishing scroll ticks.
@MainActor final class HubStagingSurface: ObservableObject {
    let dissolve = HubStagingDissolve()
    var dragPanes: [HubFileDropRegion: HubStagingScrollProbe.Anchor] = [:]
    @Published var resizingSlots: [HubStagingSlot]?
    @Published var preview: HubStagingColumns?
    @Published var edgePreview: HubStagingPlacement.EdgeInsertion?
    weak var handle: HubStagingCardDragBridge.HandleView?
    var placement: HubStagingPlacement? { handle?.placement }
}

/// The drop zone lives in the toolbar, outside the card layout and its
/// scrolling edges. Keep its hit area fixed while the label animates.
@MainActor final class HubStagingDissolve: ObservableObject {
    enum State { case hidden, ready, targeted }
    @Published private(set) var state: State = .hidden
    static let height: CGFloat = 34
    static let top: CGFloat = 5
    static func width(_ available: CGFloat) -> CGFloat { max(0, min(212, available - 84)) }

    func set(_ next: State) {
        if state != next { state = next }
    }
}

struct HubStagingDissolveHint: View {
    @ObservedObject var target: HubStagingDissolve
    @Environment(\.hubInterfaceMotion) private var motion

    var body: some View {
        GeometryReader { geometry in
            let active = target.state == .targeted
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            Label(active ? L("松开解散，文件回到未分组") : L("拖到这里解散分组"),
                  systemImage: "rectangle.stack.badge.minus")
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(active ? Color.white : Color.primary)
                .frame(width: HubStagingDissolve.width(geometry.size.width), height: HubStagingDissolve.height)
                .background(active ? Color(red: 0.72, green: 0.31, blue: 0.06) : Color(nsColor: .windowBackgroundColor), in: shape)
                .overlay(shape.strokeBorder(Color.orange.opacity(active ? 1 : 0.7),
                    style: StrokeStyle(lineWidth: 1.2, dash: active ? [] : [4, 3])))
                .opacity(target.state == .hidden ? 0 : 1)
                .offset(y: target.state == .hidden ? -4 : 0)
                .animation(motion.feedback, value: target.state)
                .frame(maxWidth: .infinity)
                .padding(.top, HubStagingDissolve.top)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(target.state == .hidden)
    }
}

@MainActor
struct HubStagingCardDragBridge: NSViewRepresentable {
    let model: HubModel
    let placement: HubStagingPlacement
    let surface: HubStagingSurface
    let filtered: Bool
    @Environment(\.hubInterfaceMotion) private var motion
    let grid: HubStagingGridFrames?
    let toolbarHeight: CGFloat
    let toggle: (UUID?) -> Void

    func makeNSView(context: Context) -> HandleView { HandleView() }
    func updateNSView(_ view: HandleView, context: Context) {
        view.motion = motion
        view.grid = grid
        view.toggle = toggle
        view.configure(model: model, placement: placement, filtered: filtered, surface: surface, toolbarHeight: toolbarHeight)
        surface.handle = view
    }

    static func dismantleNSView(_ view: HandleView, coordinator: ()) {
        view.cancel()
        view.toggle = nil
    }

    /// Track a local press, not a file dragging session. The same top-level
    /// view survives reflow, scrolling and the SwiftUI file-row virtualization.
    final class HandleView: NSView {
        static weak var active: HandleView?
        fileprivate var motion = HubInterfaceMotion(enabled: false)
        fileprivate var grid: HubStagingGridFrames?
        fileprivate var toggle: ((UUID?) -> Void)?
        private var sourceGrid: HubStagingGridSnapshot?
        private weak var animatedScroll: NSScrollView?
        private var transitionLayer: CALayer?
        private weak var model: HubModel?
        private weak var surface: HubStagingSurface?
        private var toolbarHeight: CGFloat = 0
        private var edge: HubStagingPlacement.Edge?
        fileprivate private(set) var placement = HubStagingPlacement(viewport: .zero, cards: [:], slots: [])
        private var filtered = false
        private var releasedAt: TimeInterval?
        private struct Press {
            var slot: HubStagingSlot
            var start: CGPoint
            var title: String
            let workspace: UUID?
        }
        private var press: Press?
        private var pointer: CGPoint?
        private var target: HubStagingPlacement.Target?
        private var edgeHint: String?
        private let badge = DragBadge()
        private var scrollTimer: Timer?
        private weak var scroll: NSScrollView?

        override var isFlipped: Bool { true }
        override var isOpaque: Bool { false }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        func configure(model: HubModel, placement: HubStagingPlacement, filtered: Bool,
                       surface: HubStagingSurface, toolbarHeight: CGFloat) {
            if self.model !== model || placement.slots != self.placement.slots ||
                placement.viewport.size != self.placement.viewport.size || model.stagingTransferInProgress ||
                filtered != self.filtered || (press != nil && press?.workspace != model.selectedWorkspaceID) {
                cancel()
            }
            if !motion.enabled || filtered || placement.viewport.size != self.placement.viewport.size ||
                placement.slots != self.placement.slots {
                stopTransition()
            }
            self.surface = surface
            self.toolbarHeight = max(0, toolbarHeight)
            // Ignore the animated preview's own layout feedback.
            if edge != nil { return }
            let changed = placement.cards != self.placement.cards || self.filtered != filtered
            self.filtered = filtered
            self.model = model
            self.placement = placement
            if changed {
                window?.invalidateCursorRects(for: self)
                if let pointer, press != nil { update(at: pointer); needsDisplay = true }
            }
        }

        private func handle(_ frame: CGRect) -> CGRect {
            // Leave the stack icon and trailing controls to their native responders.
            let leading = HubStagingHeaderMetrics.stackWidth
            return CGRect(x: frame.minX + leading, y: frame.minY, width: max(0, frame.width - leading - HubStagingHeaderMetrics.controlsWidth),
                          height: HubStagingHeaderMetrics.height).intersection(bounds)
        }
        private func source(at point: CGPoint) -> HubStagingSlot? {
            guard model?.stagingCardsActive == true, model?.stagingTransferInProgress == false,
                  bounds.contains(point), window?.attachedSheet == nil,
                  NSApp.modalWindow == nil, !HubFileDragState.isDragging, !HubWorkspaceDragState.isDragging else { return nil }
            return placement.slots.first { slot in
                placement.cards[slot.id].map { handle($0).contains(point) } == true
            }
        }

        private var canReorder: Bool { !filtered && (placement.cards.count > 1 || placement.tracks.count > 1) }

        override func resetCursorRects() {
            let cursor: NSCursor = canReorder ? .openHand : .pointingHand
            for frame in placement.cards.values where frame.intersects(bounds) {
                let rect = handle(frame)
                if !rect.isEmpty { addCursorRect(rect, cursor: cursor) }
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            if let event = NSApp.currentEvent, !HubFileDragData.takesMouseDown(event.type, modifiers: event.modifierFlags) { return nil }
            return source(at: convert(point, from: superview)) == nil ? nil : self
        }

        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            guard event.window === window, HubFileDragData.takesMouseDown(event.type, modifiers: event.modifierFlags),
                  let slot = source(at: point), let model else { return }
            Self.active?.cancel()
            stopTransition()
            let name = model.stagingGroups.first { $0.id == slot.id }?.name ?? L("未分组")
            press = Press(slot: slot, start: point, title: name, workspace: model.selectedWorkspaceID)
            Self.active = self
        }

        override func mouseDragged(with event: NSEvent) {
            guard let press else { return }
            let point = convert(event.locationInWindow, from: nil)
            guard pointer != nil || hypot(point.x - press.start.x, point.y - press.start.y) >= 4 else { return }
            if pointer == nil {
                // Once the pointer has crossed the drag threshold a release
                // cannot be a click, even if it returns to the same header.
                guard canReorder else { cancel(); return }
                NSCursor.closedHand.push()
                if motion.enabled {
                    scroll = boardScrollView(in: window?.contentView)
                    if let scroll { sourceGrid = captureBoard(scroll) }
                }
            }
            update(at: point)
            updateEdgeScroll()
        }

        func dissolveContains(_ point: CGPoint) -> Bool {
            let width = HubStagingDissolve.width(bounds.width)
            let rect = CGRect(x: bounds.midX - width / 2, y: -toolbarHeight + HubStagingDissolve.top,
                              width: width, height: HubStagingDissolve.height)
            return toolbarHeight >= HubStagingDissolve.height + HubStagingDissolve.top && rect.contains(point)
        }

        private func update(at point: CGPoint) {
            guard let press else { return }
            let wasVisible = pointer.map { bounds.contains($0) } ?? false
            let oldMarker = target?.marker
            let oldEdge = edge
            pointer = point
            if press.slot.id != nil {
                surface?.dissolve.set(dissolveContains(point) ? .targeted : .ready)
            }
            let next = placement.edge(at: point, above: toolbarHeight, current: edge)
            if next != edge {
                edge = next
                surface?.edgePreview = next.flatMap { placement.insertingColumn(at: $0, moving: press.slot) }
                edgeHint = nil
                if next != nil, surface?.edgePreview == nil {
                    let tracks = placement.tracks
                    if tracks.count == tracks.capacity, let source = placement.cards[press.slot.id] {
                        let origin = placement.restingColumn(press.slot, frame: source, tracks: tracks)
                        let splitting = placement.slots.contains { slot in
                            guard slot != press.slot, let frame = placement.cards[slot.id] else { return false }
                            return placement.restingColumn(slot, frame: frame, tracks: tracks) == origin
                        }
                        if splitting {
                            edgeHint = tracks.count == 6 ? L("最多显示 6 列") : L("加宽面板后可新增一列")
                        }
                    }
                }
            }
            target = edge == nil ? placement.target(at: point, moving: press.slot) : nil
            let visible = bounds.contains(point)
            if wasVisible != visible || oldEdge != edge || oldMarker != target?.marker {
                needsDisplay = true
            }
            if surface?.edgePreview != nil || (!visible && edge == nil) {
                badge.removeFromSuperview()
            } else {
                let title = edgeHint ?? (target?.columns != nil ? L("松开并入此列") : press.title)
                badge.follow(point, title: title, in: self)
            }
        }

        override func mouseUp(with event: NSEvent) {
            defer { cancel() }
            guard let press, let model, model.stagingCardsActive, !model.stagingTransferInProgress,
                  press.workspace == model.selectedWorkspaceID,
                  window === event.window, window?.attachedSheet == nil, NSApp.modalWindow == nil,
                  model.stagingSlots == placement.slots, model.stagingColumns == placement.preference else { return }
            let point = convert(event.locationInWindow, from: nil)
            if pointer == nil {
                guard hypot(point.x - press.start.x, point.y - press.start.y) < 4,
                      source(at: point) == press.slot else { return }
                cancel()
                toggle?(press.slot.id)
                return
            }
            guard canReorder else { return }
            if let id = press.slot.id, surface?.dissolve.state == .targeted, dissolveContains(point) {
                cancel()
                model.removeStagingGroup(id)
                return
            }
            if let side = placement.edge(at: point, above: toolbarHeight, current: edge) {
                // A quick release can reach the edge between AppKit drag events.
                let preview = surface?.edgePreview.flatMap { $0.edge == side ? $0 : nil }
                guard let insertion = preview ?? placement.insertingColumn(at: side, moving: press.slot) else { return }
                commit(insertion.slots, columns: insertion.columns, moving: press.slot, atEdge: true)
            } else if let target = placement.target(at: point, moving: press.slot) {
                commit(target.proposal, columns: target.columns, moving: press.slot, atEdge: false)
            }
        }

        private func captureBoard(_ scroll: NSScrollView) -> HubStagingGridSnapshot? {
            guard !scroll.bounds.isEmpty, let document = scroll.documentView else { return nil }
            // Capture an extra row on either side of the viewport. Otherwise
            // a tile crossing the window edge carries a half-drawn icon with it.
            let margin = min(bounds.height, (model?.stagingTileHeight ?? 96) + 44)
            let visible = document.convert(scroll.bounds, from: scroll)
            let area = visible.insetBy(dx: 0, dy: -margin).intersection(document.bounds)
            guard !area.isEmpty, let rep = document.bitmapImageRepForCachingDisplay(in: area) else { return nil }
            document.cacheDisplay(in: area, to: rep)
            guard let image = rep.cgImage else { return nil }
            return HubStagingGridSnapshot(image: image, viewport: bounds, capture: scroll.convert(area, from: document),
                                          cards: placement.cards, grid: grid ?? HubStagingGridFrames())
        }

        private func commit(_ slots: [HubStagingSlot], columns: HubStagingColumns?,
                            moving: HubStagingSlot, atEdge: Bool) {
            guard let model else { return }
            guard motion.enabled, let scroll, let live = scroll.layer,
                  let source = sourceGrid?.cards == placement.cards ? sourceGrid : captureBoard(scroll) else {
                if model.arrangeStagingCards(slots, columns: columns), atEdge,
                   let scroller = scroll ?? boardScrollView(in: window?.contentView) {
                    scrollToTop(scroller)
                }
                return
            }
            wantsLayer = true
            let marker = releaseMarker()
            defer { marker?.removeFromSuperlayer() }

            // Reflow once. The board's row count, disclosure, card heights
            // and scroll offset can all change even if just one card moves.
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            let committed = withTransaction(transaction) {
                cancel()
                return model.arrangeStagingCards(slots, columns: columns)
            }
            guard committed else { return }
            if atEdge { scrollToTop(scroll) }
            window?.contentView?.layoutSubtreeIfNeeded()
            guard motion.enabled, placement.slots == slots, bounds == source.viewport,
                  let destination = captureBoard(scroll), let layer else { return }

            let duration = motion.selectionDuration * (columns == nil ? 1.25 : 1.52)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let overlay = CALayer()
            overlay.name = "stagingMove"
            overlay.frame = bounds
            overlay.masksToBounds = true
            CATransaction.setCompletionBlock { [weak self, weak overlay] in
                MainActor.assumeIsolated {
                    if let self, self.transitionLayer === overlay { self.stopTransition() }
                }
            }
            var move = HubStagingGridMove(source: source, destination: destination,
                                          duration: duration, files: grid == nil ? [:] : model.visibleStagingBuckets)
            let peers = CALayer()
            peers.frame = overlay.bounds
            overlay.addSublayer(peers)
            move.maskPeers(peers, moving: moving.id)
            for slot in slots {
                let lifted = slot.id == moving.id
                move.addCard(slot.id, lifted: lifted, to: lifted ? overlay : peers)
            }
            // A constant hold keeps both boards from showing through each
            // other if the completion callback arrives a frame late.
            let hold = CABasicAnimation(keyPath: "opacity")
            hold.duration = duration
            hold.fromValue = 0
            hold.toValue = 0
            hold.fillMode = .forwards
            hold.isRemovedOnCompletion = false
            live.add(hold, forKey: "stagingReveal")
            layer.addSublayer(overlay)
            transitionLayer = overlay
            animatedScroll = scroll
            CATransaction.commit()
        }

        // Acknowledge the drop immediately. The compositor retracts the
        // existing line while AppKit measures the new rows on the main thread.
        private func releaseMarker() -> CALayer? {
            let rect = target?.marker
            badge.removeFromSuperview()
            target = nil
            needsDisplay = true
            displayIfNeeded()
            guard let rect, let layer else { return nil }
            let line = CALayer()
            line.position = CGPoint(x: rect.midX, y: rect.midY)
            line.backgroundColor = NSColor.controlAccentColor.cgColor
            line.cornerRadius = rect.height / 2
            let retract = CABasicAnimation(keyPath: "bounds.size")
            retract.fromValue = rect.size
            retract.toValue = CGSize(width: 0, height: rect.height)
            retract.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            retract.duration = motion.feedbackDuration
            line.add(retract, forKey: "release")
            layer.addSublayer(line)
            CATransaction.flush()
            return line
        }

        private func scrollToTop(_ scroller: NSScrollView) {
            guard placement.cards.values.contains(where: { $0.minY < 4.5 }),
                  let document = scroller.documentView else { return }
            document.scrollToVisible(CGRect(x: 0, y: document.isFlipped ? 0 : document.bounds.maxY - 1,
                                          width: 1, height: 1))
        }

        private func stopTransition() {
            animatedScroll?.layer?.removeAnimation(forKey: "stagingReveal")
            animatedScroll = nil
            transitionLayer?.removeFromSuperlayer()
            transitionLayer = nil
        }

        override func cancelOperation(_ sender: Any?) { cancel() }
        func reconcile(mousePressed: Bool, now: TimeInterval) {
            if mousePressed { releasedAt = nil }
            else if let releasedAt {
                if now - releasedAt > 0.12 { cancel() }
            } else { releasedAt = now }
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { cancel(); stopTransition() }
        }
        func cancel() {
            guard press != nil else { return }
            surface?.dissolve.set(.hidden)
            releasedAt = nil
            scrollTimer?.invalidate()
            scrollTimer = nil
            scroll = nil
            sourceGrid = nil
            if Self.active === self { Self.active = nil }
            if pointer != nil { NSCursor.pop() }
            badge.removeFromSuperview()
            press = nil
            target = nil
            edgeHint = nil
            pointer = nil
            edge = nil
            if surface?.edgePreview != nil { surface?.edgePreview = nil }
            needsDisplay = true
        }

        private func updateEdgeScroll() {
            guard edge == nil, let point = pointer, bounds.contains(point), min(point.y, bounds.height - point.y) < 28 else {
                scrollTimer?.invalidate()
                scrollTimer = nil
                return
            }
            guard scrollTimer == nil else { return }
            if scroll == nil { scroll = boardScrollView(in: window?.contentView) }
            guard scroll != nil else { return }
            let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.scrollStep() }
            }
            scrollTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }

        private func boardScrollView(in view: NSView?) -> NSScrollView? {
            guard let view else { return nil }
            if let scroller = view as? NSScrollView, scroller.hasVerticalScroller || scroller.documentView != nil {
                let frame = convert(scroller.bounds, from: scroller)
                if abs(frame.width - bounds.width) < 4 && abs(frame.height - bounds.height) < 4 && frame.contains(NSPoint(x: bounds.midX, y: bounds.midY)) {
                    return scroller
                }
            }
            for child in view.subviews {
                if let result = boardScrollView(in: child) { return result }
            }
            return nil
        }

        private func scrollStep() {
            guard let point = pointer, let scroll, let window, window.isVisible else { cancel(); return }
            let clip = scroll.contentView
            let d = point.y < 28 ? point.y - 28 : point.y - bounds.maxY + 28
            let rect = clip.constrainBoundsRect(clip.bounds.offsetBy(dx: 0, dy: d * (clip.isFlipped ? 0.45 : -0.45)))
            if rect.origin != clip.bounds.origin {
                clip.scroll(to: rect.origin)
                scroll.reflectScrolledClipView(clip)
            }
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let press, let pointer, bounds.contains(pointer) || edge != nil else { return }
            if surface?.edgePreview != nil { return }
            let accent = NSColor.controlAccentColor
            if edge == nil, let source = placement.cards[press.slot.id] {
                let shape = NSBezierPath(roundedRect: source.insetBy(dx: 1, dy: 1), xRadius: 11, yRadius: 11)
                accent.withAlphaComponent(0.08).setFill()
                shape.fill()
                accent.withAlphaComponent(0.5).setStroke()
                shape.stroke()
            }
            if let marker = target?.marker {
                accent.setFill()
                NSBezierPath(roundedRect: marker, xRadius: 1.5, yRadius: 1.5).fill()
                for x in [marker.minX, marker.maxX] {
                    NSBezierPath(ovalIn: CGRect(x: x - 3, y: marker.midY - 3, width: 6, height: 6)).fill()
                }
            }
        }
    }

    /// Move one composited label without re-rasterizing the board, shadow or
    /// text for each event. The drag handle remains the sole mouse receiver.
    private final class DragBadge: NSView {
        private var text = NSAttributedString(string: "")
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func follow(_ point: CGPoint, title: String, in parent: NSView) {
            if superview == nil || text.string != title {
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineBreakMode = .byTruncatingMiddle
                text = NSAttributedString(string: title, attributes: [
                    .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                    .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph
                ])
                let width = max(1, min(parent.bounds.width - 12, 236, ceil(text.size().width) + 46))
                setFrameSize(CGSize(width: width + 24, height: 58))
                if superview == nil {
                    wantsLayer = true
                    parent.addSubview(self)
                }
                needsDisplay = true
            }
            // Clamp continuously instead of flipping above the cursor near
            // the bottom. The twelve-point inset accommodates the shadow.
            let x = max(-6, min(point.x, parent.bounds.maxX - frame.width + 6))
            let y = max(-6, min(point.y, parent.bounds.maxY - frame.height + 6))
            setFrameOrigin(CGPoint(x: x, y: y))
        }

        override func draw(_ dirtyRect: NSRect) {
            let accent = NSColor.controlAccentColor
            let x: CGFloat = 12, y: CGFloat = 12, width = bounds.width - 24
            let rect = CGRect(x: x, y: y, width: width, height: 34)
            let shape = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = .black.withAlphaComponent(0.22)
            shadow.shadowBlurRadius = 8
            shadow.shadowOffset = NSSize(width: 0, height: -2)
            shadow.set()
            NSColor.windowBackgroundColor.withAlphaComponent(0.97).setFill()
            shape.fill()
            NSGraphicsContext.restoreGraphicsState()
            accent.withAlphaComponent(0.7).setStroke()
            shape.stroke()
            accent.setFill()
            for i in 0..<3 {
                for j in 0..<2 {
                    NSBezierPath(ovalIn: CGRect(x: x + 11 + CGFloat(j * 5), y: y + 11 + CGFloat(i * 5), width: 2.5, height: 2.5)).fill()
                }
            }
            text.draw(in: CGRect(x: x + 28, y: y + 9, width: width - 37, height: 18))
        }
    }
}
