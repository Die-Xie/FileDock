import AppKit
import SwiftUI

/// The board and its cards are nested scroll views. Track their documents
/// directly so file drags never have to walk the view tree or publish offsets.
@MainActor struct HubStagingScrollProbe: NSViewRepresentable {
    let surface: HubStagingSurface
    let region: HubFileDropRegion

    final class Anchor {
        weak var view: NSView?
        weak var owner: HubStagingSurface?
        var key: HubFileDropRegion?
        @MainActor func detach() {
            if let key, owner?.dragPanes[key] === self { owner?.dragPanes[key] = nil }
        }
    }

    func makeCoordinator() -> Anchor { Anchor() }
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        let anchor = context.coordinator
        guard anchor.owner !== surface || anchor.key != region else { return }
        anchor.detach()
        anchor.owner = surface
        anchor.key = region
        anchor.view = view
        surface.dragPanes[region] = anchor
    }
    static func dismantleNSView(_ view: NSView, coordinator: Anchor) { coordinator.detach() }
}

/// A single active edge for the whole panel. AppKit's periodic drag events
/// maintain the lease, while a short-lived timer keeps motion continuous even
/// when the pointer is resting. No work runs between drags.
@MainActor final class HubFileDragScroll {
    private weak var pane: NSScrollView?
    private var timer: Timer?
    private var velocity: CGFloat = 0
    private var entered: TimeInterval = 0
    private var start: TimeInterval = 0
    private var lastInput: TimeInterval = 0
    private var lastTick: TimeInterval = 0

    static func edgeSpeed(at point: CGPoint, in viewport: CGRect) -> CGFloat? {
        guard viewport.contains(point) else { return nil }
        let edge = min(26, viewport.height * 0.15)
        let y = point.y - viewport.minY
        let distance = min(y, viewport.height - y)
        guard distance < edge else { return nil }
        return (y < edge ? -1 : 1) * (90 + 310 * (1 - distance / edge))
    }

    func track(speed: CGFloat?, view: NSView?) {
        guard let speed, let scroll = view?.enclosingScrollView, let document = scroll.documentView,
              document.bounds.height > scroll.contentView.bounds.height + 1 else { stop(); return }
        let now = ProcessInfo.processInfo.systemUptime
        if pane !== scroll || velocity.sign != speed.sign || now - lastInput > 0.4 {
            stop()
            pane = scroll
            entered = now
        }
        velocity = speed
        lastInput = now
        // Require a second AppKit update at the same edge after the dwell.
        // A single pass, even across a busy view, must never start scrolling.
        guard timer == nil, now - entered >= 0.24 else { return }
        start = now
        lastTick = now
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                self.step()
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        pane = nil
    }

    private func step() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastInput < 0.4, let scroll = pane, scroll.window != nil,
              !scroll.isHiddenOrHasHiddenAncestor, let document = scroll.documentView else { stop(); return }
        let dt = min(0.04, now - lastTick)
        guard dt >= 0.001 else { return }
        lastTick = now
        let delta = velocity * dt * min(1, max(0.2, (now - start) / 0.12))
        let clip = scroll.contentView
        let bounds = clip.bounds.offsetBy(dx: 0, dy: document.isFlipped ? delta : -delta)
        let origin = clip.constrainBoundsRect(bounds).origin
        guard origin != clip.bounds.origin else { stop(); return }
        clip.scroll(to: origin)
        scroll.reflectScrolledClipView(clip)
    }
}
