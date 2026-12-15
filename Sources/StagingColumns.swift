import AppKit
import SwiftUI

/// One geometry calculation for layout, resize handles, and both kinds of drop.
/// Width excludes the outer padding. All offsets start at the first card.
struct HubStagingTracks {
    static let minimum: CGFloat = 168
    private let resizeMinimum: CGFloat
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
        // Keep the usual 190 pt resize limit whenever it fits. Only
        // explicit dense layouts need the compact minimum.
        resizeMinimum = total >= CGFloat(count) * 190 ? 190 : Self.minimum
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
                    sizes[i] = max(resizeMinimum, weight * unit)
                    if weight * unit < resizeMinimum {
                        pending.removeAll { $0 == i }
                        remaining -= resizeMinimum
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
        let shift = min(sizes[i + 1] - resizeMinimum, max(resizeMinimum - sizes[i], delta))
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
    var card: HubStagingSlot? = nil
    var liveHeight: Binding<CGFloat?>? = nil

    @Environment(\.hubInterfaceMotion) private var motion

    func makeNSView(context: Context) -> GripView {
        let view = GripView()
        view.wantsLayer = true
        return view
    }
    func updateNSView(_ view: GripView, context: Context) {
        view.model = model
        view.surface = surface
        view.dividerIndex = dividerIndex
        view.card = card
        view.liveHeight = liveHeight
        view.motion = motion
        if model.stagingTransferInProgress { view.cancel() }
    }
    static func dismantleNSView(_ view: GripView, coordinator: ()) { view.cancel() }

    final class GripView: NSView {
        static weak var active: GripView?
        weak var model: HubModel?
        weak var surface: HubStagingSurface?
        var dividerIndex = 0
        var card: HubStagingSlot?
        var liveHeight: Binding<CGFloat?>?
        private var proposedHeight: CGFloat?
        private struct Drag {
            let start: CGFloat
            let initial: HubStagingColumns
            let tracks: HubStagingTracks
            var originalHeight: CGFloat = 0
            var slots: [HubStagingSlot] = []
            var moved = false
        }
        private var drag: Drag?
        private var releaseTime: TimeInterval?
        private static weak var hovered: GripView? {
            didSet {
                guard oldValue !== hovered else { return }
                oldValue?.updateGrip()
                hovered?.updateGrip()
            }
        }
        var highlighted: Bool { (Self.active ?? Self.hovered) === self }
        var gripRect: CGRect {
            let length: CGFloat = drag != nil ? 44 : (highlighted ? 38 : 30)
            let size = card == nil ? CGSize(width: 3, height: length) : CGSize(width: length, height: 3)
            return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                          width: size.width, height: size.height)
        }

        override var mouseDownCanMoveWindow: Bool { false }
        override var isOpaque: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: card == nil ? .resizeLeftRight : .resizeUpDown) }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            // AppKit follows visibleRect across resizes. Replacing the area
            // on every layout can lose exits and leave several grips lit.
            guard !trackingAreas.contains(where: { $0.owner === self }) else { return }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                           owner: self, userInfo: nil))
        }
        override func mouseEntered(with event: NSEvent) {
            if Self.active == nil { Self.hovered = self }
        }
        override func mouseExited(with event: NSEvent) {
            if Self.hovered === self { Self.hovered = nil }
        }
        fileprivate var motion = HubInterfaceMotion(enabled: false) {
            didSet { if !motion.enabled { indicator.removeAllAnimations() } }
        }
        private let indicator = CALayer()

        override func layout() {
            super.layout()
            guard let layer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if indicator.superlayer !== layer {
                indicator.name = "resizeGrip"
                indicator.cornerRadius = 1.5
                layer.addSublayer(indicator)
                updateGrip(animated: false)
            }
            // Never animate the pointer-driven position or the hit area.
            indicator.position = CGPoint(x: bounds.midX, y: bounds.midY)
            CATransaction.commit()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateGrip(animated: false)
        }

        // Reverse from the visible length and tint when the pointer crosses
        // a grip again before the previous transition has finished.
        private func updateGrip(animated: Bool = true) {
            guard indicator.superlayer != nil else { return }
            let size = gripRect.size
            var color = NSColor.clear.cgColor
            effectiveAppearance.performAsCurrentDrawingAppearance {
                let accent = NSColor.controlAccentColor
                color = (highlighted ? accent.withAlphaComponent(drag == nil ? 0.74 : 1)
                                     : NSColor.labelColor.withAlphaComponent(0.2)).cgColor
            }
            guard indicator.bounds.size != size || indicator.backgroundColor != color else { return }
            let current = indicator.presentation() ?? indicator
            let fromSize = current.bounds.size
            let fromColor = current.backgroundColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            indicator.bounds = CGRect(origin: .zero, size: size)
            indicator.backgroundColor = color
            if animated && motion.enabled {
                let length = CABasicAnimation(keyPath: "bounds.size")
                length.fromValue = fromSize
                length.toValue = size
                let tint = CABasicAnimation(keyPath: "backgroundColor")
                tint.fromValue = fromColor
                tint.toValue = color
                let feedback = CAAnimationGroup()
                feedback.animations = [length, tint]
                feedback.duration = motion.feedbackDuration
                feedback.timingFunction = CAMediaTimingFunction(name: .easeOut)
                indicator.add(feedback, forKey: "feedback")
            } else {
                indicator.removeAllAnimations()
            }
            CATransaction.commit()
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
            if Self.hovered !== self { Self.hovered = nil }
            let tracks = board.tracks
            if let card {
                guard let frame = board.cards[card.id] else { return }
                var columns = model.stagingColumns
                if event.clickCount == 2 {
                    columns.setHeight(nil, for: card.id)
                    model.setStagingColumns(columns)
                    return
                }
                // Keep automatic neighbours on their current tracks during a resize.
                let slots = board.slots.map { slot -> HubStagingSlot in
                    guard slot.column == nil, let rect = board.cards[slot.id],
                          board.cards.count == board.slots.count else { return slot }
                    return HubStagingSlot(id: slot.id, column: tracks.column(at: rect.midX - HubStagingPlacement.inset))
                }
                drag = Drag(start: event.locationInWindow.y, initial: columns, tracks: tracks,
                            originalHeight: frame.height, slots: slots)
                Self.active = self
                updateGrip()
                return
            }
            guard dividerIndex >= 0 && dividerIndex + 1 < tracks.count else { return }
            if event.clickCount == 2 {
                var columns = model.stagingColumns
                columns.widths = []
                model.setStagingColumns(columns)
                return
            }
            drag = Drag(start: event.locationInWindow.x, initial: model.stagingColumns, tracks: tracks)
            Self.active = self
            updateGrip()
        }
        override func mouseDragged(with event: NSEvent) {
            applyPoint(event.locationInWindow)
        }

        // AppKit coalesces drag events. Publish the newest position immediately
        // so SwiftUI can consume it in the current display cycle.
        private func applyPoint(_ point: CGPoint) {
            guard var drag, let surface else { return }
            let delta = card == nil ? point.x - drag.start : drag.start - point.y
            guard drag.moved || abs(delta) >= 1 else { return }
            drag.moved = true
            self.drag = drag
            if card != nil {
                if surface.resizingSlots == nil { surface.resizingSlots = drag.slots }
                let height = abs(delta) < 1 ? nil : min(8192, max(94, drag.originalHeight + delta.rounded()))
                if proposedHeight != height {
                    proposedHeight = height
                    liveHeight?.wrappedValue = height
                }
                return
            }
            var preview = drag.initial
            if abs(delta) >= 1 {
                let resized = drag.tracks.resize(at: dividerIndex, by: delta.rounded())
                if resized != drag.tracks.resize(at: dividerIndex, by: 0) { preview.widths = resized }
            }
            if surface.preview != preview { surface.preview = preview }
        }
        override func mouseUp(with event: NSEvent) {
            if drag?.moved == true { applyPoint(event.locationInWindow) }
            guard let drag, let model else { cancel(); return }
            var selection = surface?.preview
            if let card, let proposedHeight {
                selection = drag.initial
                selection?.setHeight(proposedHeight, for: card.id)
            }
            cancel()
            guard event.window === window, model.stagingCardsActive, model.stagingColumns == drag.initial,
                  !model.stagingTransferInProgress else { return }
            if drag.moved, let selection, selection != drag.initial {
                if card != nil { model.arrangeStagingCards(drag.slots, columns: selection) }
                else { model.setStagingColumns(selection) }
            }
        }

        override func cancelOperation(_ sender: Any?) { cancel() }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                if Self.hovered === self { Self.hovered = nil }
                cancel()
            }
        }
        func reconcile(mousePressed: Bool, now: TimeInterval) {
            if mousePressed { releaseTime = nil }
            else if let releaseTime {
                if now - releaseTime > 0.12 { cancel() }
            } else { releaseTime = now }
        }
        func cancel() {
            guard drag != nil else { return }
            proposedHeight = nil
            liveHeight?.wrappedValue = nil
            drag = nil
            releaseTime = nil
            if Self.active === self {
                Self.active = nil
                let inside = window.map { visibleRect.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) }
                Self.hovered = inside == true ? self : nil
            }
            surface?.resizingSlots = nil
            surface?.preview = nil
            updateGrip()
        }
    }
}
