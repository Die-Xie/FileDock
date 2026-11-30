import SwiftUI
import AppKit
import QuartzCore

/// Motion is local to small feedback surfaces. Never attach these animations
/// to the browser's data, file geometry, or native drag destinations.
struct HubInterfaceMotion: Equatable {
    var enabled: Bool
    var speed: Double = 1
    private var normalizedSpeed: Double { speed.isFinite ? min(2, max(0.5, speed)) : 1 }
    var selectionDuration: TimeInterval { min(0.30, max(0.12, 0.28 / normalizedSpeed)) }
    var feedbackDuration: TimeInterval { min(0.18, max(0.06, 0.12 / normalizedSpeed)) }
    var selection: Animation? {
        enabled ? .timingCurve(0.25, 0.35, 0.30, 1, duration: selectionDuration) : nil
    }
    var feedback: Animation? { enabled ? .easeOut(duration: feedbackDuration) : nil }
}

enum HubWorkspaceHoverActivation {
    /// Re-tracking beneath a stationary pointer is layout, not user intent.
    static func permits(target: UUID, current: UUID?, ready: Bool, pointer: CGPoint, origin: CGPoint?) -> Bool {
        guard ready, target != current, pointer.x.isFinite, pointer.y.isFinite else { return false }
        guard let origin else { return true }
        return origin.x.isFinite && origin.y.isFinite &&
            (abs(pointer.x - origin.x) >= 2 || abs(pointer.y - origin.y) >= 2)
    }
}

/// Hover targets are already visible. Selection callbacks must not scroll the
/// strip or cancel the next hover while processing the previous selection.
struct HubWorkspaceHoverSelection: Equatable {
    private var selectedByHover: UUID?
    mutating func record(_ id: UUID?) { selectedByHover = id }
    mutating func observe(current: UUID?) {
        if current != selectedByHover { selectedByHover = nil }
    }
    mutating func reset() { selectedByHover = nil }
    func needsReveal(_ id: UUID?) -> Bool {
        guard let id else { return false }
        return id != selectedByHover
    }
}

/// Movement updates only the latest candidate. A short quiet interval prevents
/// selecting every narrow tab crossed on the way to the intended destination.
struct HubWorkspaceHoverDwell {
    struct Ticket {
        let target: UUID
        let generation: UInt64
        let deadline: TimeInterval
    }
    static let quietInterval: TimeInterval = 0.05
    private(set) var target: UUID?
    private var point = CGPoint.zero
    private var generation: UInt64 = 0
    private var deadline: TimeInterval = 0

    mutating func update(target: UUID, pointer: CGPoint, now: TimeInterval, delay: TimeInterval) -> Ticket? {
        guard pointer.x.isFinite, pointer.y.isFinite, now.isFinite, delay.isFinite, delay >= 0 else { cancel(); return nil }
        guard self.target != target || hypot(pointer.x - point.x, pointer.y - point.y) >= 1.5 else { return nil }
        // Zero means immediate, but still queue the selection until the next
        // main-loop turn so newer targets can replace a pending callback.
        let nextDeadline = now + (delay == 0 ? 0 : max(Self.quietInterval, min(2, delay)))
        guard nextDeadline.isFinite else { cancel(); return nil }
        self.target = target; point = pointer; generation &+= 1
        deadline = nextDeadline
        return Ticket(target: target, generation: generation, deadline: deadline)
    }
    func isCurrent(_ ticket: Ticket) -> Bool { target == ticket.target && generation == ticket.generation }
    func permits(_ ticket: Ticket, pointer: CGPoint, now: TimeInterval) -> Bool {
        isCurrent(ticket) && pointer.x.isFinite && pointer.y.isFinite && now.isFinite && now + 0.001 >= deadline &&
            hypot(pointer.x - point.x, pointer.y - point.y) < 1.5
    }
    mutating func cancel() { target = nil; generation &+= 1 }
}

/// Reference state is intentionally not observable: pointer movement must not
/// invalidate the file browser. Only the final workspace selection publishes.
@MainActor
final class HubWorkspaceHoverController {
    private var dwell = HubWorkspaceHoverDwell()
    private var pending: DispatchWorkItem?
    private let pointer: @MainActor () -> CGPoint
    init(pointer: @escaping @MainActor () -> CGPoint = { NSEvent.mouseLocation }) { self.pointer = pointer }
    func update(target: UUID, pointer: CGPoint, delay: TimeInterval,
                canActivate: @escaping () -> Bool, activate: @escaping () -> Void) {
        let now = ProcessInfo.processInfo.systemUptime
        guard let ticket = dwell.update(target: target, pointer: pointer, now: now, delay: delay) else {
            if dwell.target == nil { pending?.cancel(); pending = nil }
            return
        }
        pending?.cancel()
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.dwell.isCurrent(ticket) else { return }
            guard self.dwell.permits(ticket, pointer: self.pointer(), now: ProcessInfo.processInfo.systemUptime), canActivate() else {
                self.cancel(target: ticket.target); return
            }
            self.pending = nil
            self.dwell.cancel()
            activate()
        }
        pending = task
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, ticket.deadline - now), execute: task)
    }
    func cancel(target: UUID? = nil) {
        if let target, dwell.target != target { return }
        pending?.cancel(); pending = nil; dwell.cancel()
    }
}

private struct HubInterfaceMotionKey: EnvironmentKey {
    static let defaultValue = HubInterfaceMotion(enabled: false)
}
extension EnvironmentValues {
    var hubInterfaceMotion: HubInterfaceMotion {
        get { self[HubInterfaceMotionKey.self] }
        set { self[HubInterfaceMotionKey.self] = newValue }
    }
}

/// Only the decorative shape travels. Labels, click targets and drop anchors
/// retain their actual layout throughout the transition.
struct HubSelectionBackdrop: View {
    let selected: Bool
    let namespace: Namespace.ID
    var cornerRadius: CGFloat = 8
    var fill: Color = .primary.opacity(0.12)
    var body: some View {
        if selected {
            RoundedRectangle(cornerRadius: cornerRadius)
                .fill(fill)
                .matchedGeometryEffect(id: "selection", in: namespace)
                .transition(.opacity)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// One persistent decorative layer inside a scroll document. Its model and
/// presentation frames are independent of the native controls above it.
struct HubSelectionPlate: NSViewRepresentable {
    var selectionFrame: CGRect?
    var cornerRadius: CGFloat = 8
    var motion: HubInterfaceMotion
    // Type availability changes its strip's width and left origin together.
    // Other strips keep their existing local-coordinate selection behavior.
    var tracksContainerPosition = false
    var duration: TimeInterval? = nil
    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> PlateView { PlateView() }
    func updateNSView(_ view: PlateView, context: Context) {
        view.update(frame: selectionFrame, cornerRadius: cornerRadius,
                    color: (colorScheme == .dark ? NSColor.white : .black).withAlphaComponent(0.12), motion: motion,
                    tracksContainerPosition: tracksContainerPosition, duration: duration)
    }

    final class PlateView: NSView {
        private(set) var selectionLayer = CALayer()
        private(set) var targetFrame: CGRect?
        private var motionEnabled = false
        private var tracksContainerPosition = false
        private var windowOrigin: CGPoint?
        private var transitionDuration: TimeInterval = 0.28
        var presentationFrame: CGRect? {
            guard targetFrame != nil else { return nil }
            return selectionLayer.presentation()?.frame ?? selectionLayer.frame
        }
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            selectionLayer.opacity = 0
            selectionLayer.masksToBounds = true
            layer?.addSublayer(selectionLayer)
            setAccessibilityElement(false)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override var isFlipped: Bool { true }
        override var isOpaque: Bool { false }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { selectionLayer.removeAllAnimations(); windowOrigin = nil }
            else { windowOrigin = convert(CGPoint.zero, to: nil) }
        }
        override func setFrameOrigin(_ newOrigin: NSPoint) {
            super.setFrameOrigin(newOrigin)
            followContainerPosition()
        }
        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            followContainerPosition()
        }
        override func layout() { super.layout(); followContainerPosition() }

        func update(frame: CGRect?, cornerRadius: CGFloat, color: NSColor, motion: HubInterfaceMotion,
                    tracksContainerPosition: Bool = false, duration: TimeInterval? = nil) {
            let next = frame.flatMap { frame -> CGRect? in
                frame.minX.isFinite && frame.minY.isFinite && frame.width.isFinite && frame.height.isFinite &&
                    frame.width > 0 && frame.height > 0 ? frame : nil
            }
            let previous = targetFrame
            let currentOrigin = window == nil ? nil : convert(CGPoint.zero, to: nil)
            let correction = tracksContainerPosition && self.tracksContainerPosition ? containerCorrection() : .zero
            let current = presentationFrame?.offsetBy(dx: correction.x, dy: correction.y)
            let changed = next != previous || motion.enabled != motionEnabled || correction != .zero
            targetFrame = next; motionEnabled = motion.enabled
            self.tracksContainerPosition = tracksContainerPosition
            if tracksContainerPosition { layer?.masksToBounds = false }
            windowOrigin = currentOrigin
            transitionDuration = duration.flatMap { $0.isFinite && $0 > 0 ? min(1, $0) : nil } ?? motion.selectionDuration
            CATransaction.begin(); CATransaction.setDisableActions(true)
            selectionLayer.backgroundColor = color.cgColor
            selectionLayer.cornerRadius = cornerRadius
            if changed { selectionLayer.removeAllAnimations() }
            if let next {
                selectionLayer.frame = next
                selectionLayer.opacity = 1
            } else { selectionLayer.opacity = 0 }
            CATransaction.commit()
            guard changed, motion.enabled, previous != nil, let current, let next, current != next else { return }
            animate(from: current, to: next)
        }

        private func containerCorrection() -> CGPoint {
            guard window != nil, let windowOrigin else { return .zero }
            let correction = convert(windowOrigin, from: nil)
            return correction.x.isFinite && correction.y.isFinite ? correction : .zero
        }
        private func followContainerPosition() {
            guard tracksContainerPosition, window != nil else { return }
            let correction = containerCorrection()
            windowOrigin = convert(CGPoint.zero, to: nil)
            guard correction != .zero, let next = targetFrame, let current = presentationFrame else { return }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            selectionLayer.removeAllAnimations(); selectionLayer.frame = next
            CATransaction.commit()
            if motionEnabled { animate(from: current.offsetBy(dx: correction.x, dy: correction.y), to: next) }
        }
        private func animate(from current: CGRect, to next: CGRect) {
            let position = CABasicAnimation(keyPath: "position")
            position.fromValue = NSValue(point: CGPoint(x: current.midX, y: current.midY))
            position.toValue = NSValue(point: CGPoint(x: next.midX, y: next.midY))
            let bounds = CABasicAnimation(keyPath: "bounds")
            bounds.fromValue = NSValue(rect: CGRect(origin: .zero, size: current.size))
            bounds.toValue = NSValue(rect: CGRect(origin: .zero, size: next.size))
            let duration = transitionDuration
            position.duration = duration; bounds.duration = duration
            let animation = CAAnimationGroup()
            animation.animations = [position, bounds]; animation.duration = duration
            // Match the strip's scroll/reveal curve without a harsh first jump.
            animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.35, 0.30, 1)
            selectionLayer.add(animation, forKey: "selection")
        }
    }
}

struct HubToolbarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Feedback(configuration: configuration) }
    private struct Feedback: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.hubInterfaceMotion) private var motion
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false
        var body: some View {
            configuration.label
                .opacity(enabled ? 1 : 0.4)
                .background(Color.primary.opacity(enabled ? configuration.isPressed ? 0.12 : hovering ? 0.065 : 0 : 0),
                            in: RoundedRectangle(cornerRadius: 5))
                .scaleEffect(motion.enabled && configuration.isPressed ? 0.96 : 1)
                .animation(motion.feedback, value: hovering)
                .animation(motion.feedback, value: configuration.isPressed)
                .animation(nil, value: motion.enabled)
                .onHover { hovering = $0 }
        }
    }
}

/// Deadline state avoids a one-frame spinner and preserves a visible indicator
/// across consecutive batches. Repeated progress must never postpone showing it.
struct HubActivityVisibilityState {
    let delay: TimeInterval
    let minimumVisible: TimeInterval
    private(set) var visible = false
    private(set) var deadline: TimeInterval?
    private var active = false
    private var presented = false
    private var shownAt: TimeInterval?

    init(delay: TimeInterval = 0.15, minimumVisible: TimeInterval = 0.22) {
        self.delay = delay; self.minimumVisible = minimumVisible
    }
    mutating func update(active: Bool, presented: Bool, now: TimeInterval) {
        let changed = self.active != active || self.presented != presented
        self.active = active; self.presented = presented
        guard presented else {
            visible = false; shownAt = nil; deadline = nil
            return
        }
        if active {
            if visible { deadline = nil }
            else if changed || deadline == nil { deadline = now + delay }
        } else if visible {
            deadline = max(now, (shownAt ?? now) + minimumVisible)
        } else { deadline = nil }
        advance(now: now)
    }
    mutating func advance(now: TimeInterval) {
        guard presented, let deadline, now >= deadline else { return }
        self.deadline = nil
        visible = active
        shownAt = active ? now : nil
    }
}

@MainActor final class HubActivityVisibility: ObservableObject {
    @Published private(set) var visible = false
    private var state = HubActivityVisibilityState()
    private var task: Task<Void, Never>?
    private var input: (active: Bool, presented: Bool)?
    deinit { task?.cancel() }

    func update(active: Bool, presented: Bool) {
        guard input?.active != active || input?.presented != presented else { return }
        input = (active, presented)
        state.update(active: active, presented: presented, now: ProcessInfo.processInfo.systemUptime)
        publishAndSchedule()
    }
    private func publishAndSchedule() {
        task?.cancel(); task = nil
        if visible != state.visible { visible = state.visible }
        guard let deadline = state.deadline else { return }
        let delay = max(0, deadline - ProcessInfo.processInfo.systemUptime)
        task = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.state.advance(now: ProcessInfo.processInfo.systemUptime)
            self.publishAndSchedule()
        }
    }
}
