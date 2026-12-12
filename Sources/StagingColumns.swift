import AppKit
import SwiftUI

/// One geometry calculation for layout, resize handles, and both kinds of drop.
/// Width excludes the outer padding. All offsets start at the first card.
struct HubStagingTracks {
    static let minimum: CGFloat = 190
    static let gap: CGFloat = 12
    let capacity: Int
    let widths: [CGFloat]
    let offsets: [CGFloat]
    var count: Int { widths.count }

    init(width: CGFloat, cards: Int, preference: HubStagingColumns) {
        let available = width.isFinite ? max(0, width) : 0
        let cap = max(1, Int(min(6, (available + Self.gap) / (Self.minimum + Self.gap))))
        capacity = cap
        let automatic = min(cards, Int(min(6, (available + Self.gap) / (268 + Self.gap))))
        let count = max(1, min(cap, preference.count ?? automatic))
        let total = max(0, available - CGFloat(count - 1) * Self.gap)
        var sizes = Array(repeating: total / CGFloat(count), count: count)
        if count > 1, preference.widths.count == count {
            // Clamp only the columns which no longer fit their saved proportion.
            var remaining = total
            var pending = Array(sizes.indices)
            while !pending.isEmpty {
                let largest = pending.map { preference.widths[$0] }.max() ?? 1
                let weights = pending.map { CGFloat(preference.widths[$0] / largest) }
                let unit = remaining / weights.reduce(0, +)
                var clamped = false
                for (i, weight) in zip(pending, weights) {
                    sizes[i] = max(Self.minimum, weight * unit)
                    if weight * unit < Self.minimum {
                        pending.removeAll { $0 == i }
                        remaining -= Self.minimum
                        clamped = true
                    }
                }
                if !clamped { break }
            }
        }
        widths = sizes
        var x: CGFloat = 0
        offsets = sizes.map { size in
            defer { x += size + Self.gap }
            return x
        }
    }

    func column(at x: CGFloat) -> Int {
        for i in 1..<count where x < offsets[i] - Self.gap / 2 { return i - 1 }
        return count - 1
    }

    func resize(at i: Int, by delta: CGFloat) -> [Double] {
        var sizes = widths
        let shift = min(sizes[i + 1] - Self.minimum, max(Self.minimum - sizes[i], delta))
        sizes[i] += shift
        sizes[i + 1] -= shift
        let sum = sizes.reduce(0, +)
        return sizes.map { Double($0 / sum) }
    }
}

@MainActor
struct HubStagingColumnDividers: View {
    let model: HubModel
    let surface: HubStagingSurface
    let tracks: HubStagingTracks

    var body: some View {
        ForEach(1..<tracks.count, id: \.self) { column in
            HubStagingColumnGrip(model: model, surface: surface, dividerIndex: column - 1)
                .frame(width: HubStagingTracks.gap - 2)
                .frame(maxHeight: .infinity)
                .offset(x: HubStagingPlacement.inset + tracks.offsets[column] - HubStagingTracks.gap + 1)
        }
    }
}

/// Use window coordinates so that a moving divider never changes the drag
/// origin. A live preview is transient. Mouse up commits just one undo step.
@MainActor
struct HubStagingColumnGrip: NSViewRepresentable {
    let model: HubModel
    let surface: HubStagingSurface
    let dividerIndex: Int

    func makeNSView(context: Context) -> GripView { GripView() }
    func updateNSView(_ view: GripView, context: Context) {
        view.model = model
        view.surface = surface
        view.dividerIndex = dividerIndex
        if model.stagingTransferInProgress { view.cancel() }
    }
    static func dismantleNSView(_ view: GripView, coordinator: ()) { view.cancel() }

    final class GripView: NSView {
        static weak var active: GripView?
        weak var model: HubModel?
        weak var surface: HubStagingSurface?
        var dividerIndex = 0
        private struct Drag {
            let start: CGFloat
            let initial: HubStagingColumns
            let tracks: HubStagingTracks
            var moved = false
        }
        private var drag: Drag?
        private var releaseTime: TimeInterval?
        private var tracking: NSTrackingArea?
        private var hovering = false { didSet { needsDisplay = true } }

        override var mouseDownCanMoveWindow: Bool { false }
        override var isOpaque: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            tracking = area
        }
        override func mouseEntered(with event: NSEvent) { hovering = true }
        override func mouseExited(with event: NSEvent) { hovering = false }
        override func draw(_ dirtyRect: NSRect) {
            let active = hovering || drag != nil
            if active {
                NSColor.controlAccentColor.withAlphaComponent(0.42).setFill()
                NSBezierPath(rect: CGRect(x: bounds.midX - 0.5, y: 5, width: 1, height: max(1, bounds.height - 10))).fill()
            }
            let height = min(32, bounds.height / 3)
            let grip = CGRect(x: bounds.midX - 1.5, y: (bounds.height - height) / 2, width: 3, height: height)
            (active ? NSColor.controlAccentColor : NSColor.labelColor.withAlphaComponent(0.19)).setFill()
            NSBezierPath(roundedRect: grip, xRadius: 1.5, yRadius: 1.5).fill()
        }
        override func hitTest(_ point: NSPoint) -> NSView? {
            if let event = NSApp.currentEvent, !HubFileDragData.takesMouseDown(event.type, modifiers: event.modifierFlags) { return nil }
            guard bounds.contains(convert(point, from: superview)), !HubFileDragState.isDragging, !HubWorkspaceDragState.isDragging,
                  model?.stagingCardsActive == true, model?.stagingTransferInProgress == false else { return nil }
            return self
        }
        override func mouseDown(with event: NSEvent) {
            guard event.window === window, let model, let board = surface?.placement,
                  HubFileDragData.takesMouseDown(event.type, modifiers: event.modifierFlags),
                  model.stagingCardsActive, !model.stagingTransferInProgress,
                  window?.attachedSheet == nil, NSApp.modalWindow == nil else { return }
            Self.active?.cancel()
            let tracks = board.tracks
            guard dividerIndex >= 0 && dividerIndex + 1 < tracks.count else { return }
            if event.clickCount == 2 {
                var columns = model.stagingColumns
                columns.widths = []
                model.setStagingColumns(columns)
                return
            }
            drag = Drag(start: event.locationInWindow.x, initial: model.stagingColumns, tracks: tracks)
            Self.active = self
            needsDisplay = true
        }
        override func mouseDragged(with event: NSEvent) {
            guard var drag, let surface else { return }
            let delta = event.locationInWindow.x - drag.start
            guard drag.moved || abs(delta) >= 3 else { return }
            drag.moved = true
            self.drag = drag
            var preview = drag.initial
            if abs(delta) >= 1 {
                let resized = drag.tracks.resize(at: dividerIndex, by: delta.rounded())
                if resized != drag.tracks.resize(at: dividerIndex, by: 0) { preview.widths = resized }
            }
            if surface.preview != preview { surface.preview = preview }
        }
        override func mouseUp(with event: NSEvent) {
            guard let drag, let model else { cancel(); return }
            let selection = surface?.preview
            cancel()
            guard event.window === window, model.stagingCardsActive, model.stagingColumns == drag.initial,
                  !model.stagingTransferInProgress else { return }
            if drag.moved, let selection, selection != drag.initial {
                model.setStagingColumns(selection)
            }
        }

        override func cancelOperation(_ sender: Any?) { cancel() }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { cancel() }
        }
        func reconcile(mousePressed: Bool, now: TimeInterval) {
            if mousePressed { releaseTime = nil }
            else if let releaseTime {
                if now - releaseTime > 0.12 { cancel() }
            } else { releaseTime = now }
        }
        func cancel() {
            guard drag != nil else { return }
            drag = nil
            releaseTime = nil
            if Self.active === self { Self.active = nil }
            surface?.preview = nil
            needsDisplay = true
        }
    }
}
