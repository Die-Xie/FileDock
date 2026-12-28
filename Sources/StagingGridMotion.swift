import AppKit
import SwiftUI

/// Reuse the same anchors as file hit testing. A partial row in an inner
/// scroll view must not borrow pixels from the card below it.
struct HubStagingGridFrames {
    var panes: [UUID?: CGRect] = [:]
    var items: [URL: CGRect] = [:]

    // Lists and preview columns travel as a single clipped body.
    // Only grid cells need individual frames when they wrap.
    init() {}

    init(_ regions: [HubFileDropRegion: Anchor<CGRect>], in geometry: GeometryProxy) {
        for (key, anchor) in regions {
            switch key {
            case .stagingRows(let id): panes[id] = geometry[anchor]
            case .item(let url): items[url] = geometry[anchor]
            default: break
            }
        }
    }
}

struct HubStagingGridSnapshot {
    let image: CGImage
    let viewport: CGRect
    let capture: CGRect
    let cards: [UUID?: CGRect]
    let grid: HubStagingGridFrames

    // A file slice already includes the translucent card fill. Remove the
    // flat gutter colour once, before compositing it over the moving card.
    // Never touch the live board, cached icons or original file contents.
    func foreground() -> CGImage {
        let width = image.width, height = image.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue),
              let data = context.data else { return image }
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = data.bindMemory(to: UInt32.self, capacity: width * height)
        let scale = CGFloat(width) / capture.width
        for frame in cards.values {
            let body = CGRect(x: frame.minX + 3, y: frame.minY + 40,
                              width: frame.width - 6, height: max(0, frame.height - 40))
            let visible = body.intersection(capture).offsetBy(dx: -capture.minX, dy: -capture.minY)
            guard !visible.isEmpty else { continue }
            let left = max(0, Int(visible.minX * scale)), right = min(width, Int(visible.maxX * scale))
            let top = max(0, Int(visible.minY * scale)), bottom = min(height, Int(visible.maxY * scale))
            guard right > left, bottom > top else { continue }
            let fill = pixels[top * width + left]
            guard fill >> 24 < 255 else { continue }
            for y in top..<bottom {
                let row = y * width
                for x in left..<right where pixels[row + x] == fill { pixels[row + x] = 0 }
            }
        }
        return context.makeImage() ?? image
    }

    func slice(_ rect: CGRect, relativeTo origin: CGPoint, contents: CGImage? = nil) -> CALayer? {
        let visible = rect.intersection(capture)
        guard !visible.isEmpty else { return nil }
        let part = CALayer()
        part.frame = visible.offsetBy(dx: -origin.x, dy: -origin.y)
        part.contents = contents ?? image
        part.contentsRect = CGRect(x: (visible.minX - capture.minX) / capture.width,
                                   y: (visible.minY - capture.minY) / capture.height,
                                   width: visible.width / capture.width, height: visible.height / capture.height)
        return part
    }
}

/// Only the card surface changes size. A file (including its label) is a
/// fixed-size slice of the board; all its motion is translation.
struct HubStagingGridMove {
    let source: HubStagingGridSnapshot
    let destination: HubStagingGridSnapshot
    let duration: TimeInterval
    let files: [UUID?: [FileEntry]]
    private lazy var originalFiles = source.foreground()
    private lazy var finalFiles = destination.foreground()

    init(source: HubStagingGridSnapshot, destination: HubStagingGridSnapshot,
         duration: TimeInterval, files: [UUID?: [FileEntry]]) {
        self.source = source
        self.destination = destination
        self.duration = duration
        self.files = files
    }

    private func slide(_ layer: CALayer, from origin: CGPoint) {
        let motion = CABasicAnimation(keyPath: "position")
        motion.fromValue = origin
        motion.toValue = layer.position
        motion.duration = duration
        motion.timingFunction = easing
        layer.add(motion, forKey: "slide")
    }

    private var easing: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: 0.24, 0.44, 0.24, 1)
    }

    // Exclude the lifted card's footprint from the cards passing underneath.
    // This also preserves the panel's own glass material in light and dark mode.
    func maskPeers(_ peers: CALayer, moving id: UUID?) {
        guard let old = source.cards[id], let new = destination.cards[id] else { return }
        func cutout(_ rect: CGRect) -> CGPath {
            let path = CGMutablePath()
            path.addRect(peers.bounds)
            path.addRoundedRect(in: rect, cornerWidth: 12, cornerHeight: 12)
            return path
        }
        let mask = CAShapeLayer()
        mask.frame = peers.bounds
        mask.fillRule = .evenOdd
        mask.path = cutout(new)
        let move = CABasicAnimation(keyPath: "path")
        move.fromValue = cutout(old)
        move.toValue = mask.path
        move.duration = duration
        move.timingFunction = easing
        mask.add(move, forKey: "cutout")
        peers.mask = mask
    }

    mutating func addCard(_ id: UUID?, lifted: Bool, to overlay: CALayer) {
        guard let old = source.cards[id], let new = destination.cards[id],
              old.intersects(source.viewport) || new.intersects(destination.viewport) else { return }
        let card = CALayer()
        card.frame = new
        card.cornerRadius = 12
        card.cornerCurve = .continuous
        card.masksToBounds = true
        card.zPosition = lifted ? 1 : 0
        overlay.addSublayer(card)
        slide(card, from: CGPoint(x: old.midX, y: old.midY))

        if old.size == new.size {
            // The more visible endpoint also covers any portion exposed
            // while scrolling into or out of the window.
            let useOld = old.intersection(source.capture).height > new.intersection(destination.capture).height
            let frame = useOld ? old : new
            if let face = (useOld ? source : destination).slice(frame, relativeTo: frame.origin) {
                card.addSublayer(face)
            }
            return
        }

        let resize = CABasicAnimation(keyPath: "bounds.size")
        resize.fromValue = old.size
        resize.toValue = new.size
        resize.duration = duration
        resize.timingFunction = easing
        card.add(resize, forKey: "resize")

        // Stretch only a strip of empty header and gutter. Neither the title
        // nor the trailing controls belong to the stretchable center.
        // A folded card has no gutter or body. Do not sample the gap below
        // its rounded corners while splitting or merging columns.
        let headerHeight = min(43, old.height, new.height)
        guard headerHeight > 0 else { return }
        let oldHeader = old.minY >= source.capture.minY && old.minY + headerHeight <= source.capture.maxY
        let newHeader = new.minY >= destination.capture.minY && new.minY + headerHeight <= destination.capture.maxY
        let useOld = oldHeader && (!newHeader || old.width < new.width)
        let board = useOld ? source : destination
        let rect = useOld ? old : new
        if oldHeader || newHeader {
            let scale = CGFloat(board.image.width) / board.capture.width
            let header = CGRect(x: rect.minX - board.capture.minX, y: rect.minY - board.capture.minY, width: rect.width, height: headerHeight)
            card.contents = board.image.cropping(to: header.applying(CGAffineTransform(scaleX: scale, y: scale)))
            card.contentsScale = scale
            let controls = HubStagingHeaderMetrics.controlsWidth
                + (rect.width >= HubStagingHeaderMetrics.disclosureThreshold ? 26 : 0)
                + (rect.width >= HubStagingHeaderMetrics.dragHintThreshold ? 22 : 0)
            card.contentsCenter = CGRect(x: 1 - controls / rect.width, y: 1 - 2 / headerHeight,
                                         width: 1 / rect.width, height: 1 / headerHeight)
        } else if new.height > 43 {
            // The header is scrolled out at both ends. A vertical strip of
            // the gutter still gives the visible body its normal material.
            let strip = CGRect(x: new.minX + 3, y: new.minY + 40, width: 1, height: new.height - 43)
                .intersection(destination.viewport)
            if !strip.isEmpty {
                let strip = strip.offsetBy(dx: -destination.capture.minX, dy: -destination.capture.minY)
                let scale = CGFloat(destination.image.width) / destination.capture.width
                card.contents = destination.image.cropping(to: strip.applying(CGAffineTransform(scaleX: scale, y: scale)))
            }
        }
        guard new.height > HubStagingHeaderMetrics.height else { return }
        guard let before = source.grid.panes[id], let after = destination.grid.panes[id] else {
            let empty = CGRect(x: new.minX + 6, y: new.minY + 40, width: new.width - 12, height: new.height - 42)
            if let body = destination.slice(empty, relativeTo: new.origin, contents: finalFiles) {
                card.addSublayer(body)
                slide(body, from: CGPoint(x: old.width / 2, y: body.position.y))
            }
            return
        }
        addRows(id, before: before, after: after, old: old, new: new, to: card)
        if new.maxY - after.maxY > 12 {
            let button = CGRect(x: new.midX - 80, y: after.maxY + 6, width: 160, height: new.maxY - after.maxY - 8)
            if let footer = destination.slice(button, relativeTo: new.origin, contents: finalFiles) {
                card.addSublayer(footer)
                slide(footer, from: CGPoint(x: old.width / 2, y: footer.position.y + old.height - new.height))
            }
        }
    }

    private mutating func addRows(_ id: UUID?, before: CGRect, after: CGRect, old: CGRect, new: CGRect, to card: CALayer) {
        var previous = [URL: CGRect](), next = [URL: CGRect]()
        for entry in files[id] ?? [] {
            if let a = source.grid.items[entry.url], a.intersects(before) { previous[entry.url] = a }
            if let b = destination.grid.items[entry.url], b.intersects(after) { next[entry.url] = b }
        }

        // When a row wraps, extrapolate the pitch from a file that stays on
        // that row. This keeps neighbours together as they enter/leave the
        // clipping edge, instead of flying diagonally over the text.
        struct Reference {
            let old: CGRect
            let new: CGRect
        }
        var references = [Int: Reference]()
        var staying = Set<URL>()
        for (url, a) in previous {
            guard let b = next[url], abs((a.midY - old.minY) - (b.midY - new.minY)) < 1 else { continue }
            staying.insert(url)
            let row = Int((b.midY - new.minY).rounded())
            if let reference = references[row], reference.new.minX < b.minX { continue }
            references[row] = Reference(old: a, new: b)
        }
        let distance = new.width > old.width ? old.width : -new.width
        func offset(_ frame: CGRect, incoming: Bool) -> CGFloat {
            let origin = incoming ? new.origin : old.origin
            guard let reference = references[Int((frame.midY - origin.y).rounded())] else {
                return incoming ? distance : -distance
            }
            let a = incoming ? reference.new : reference.old
            let b = incoming ? reference.old : reference.new
            let step = ((frame.midX - a.midX) / max(1, a.width + 4)).rounded()
            let delta = (b.midX - a.midX) + step * (b.width - a.width)
            return delta + (incoming ? new.minX - old.minX : old.minX - new.minX)
        }

        for (url, frame) in next {
            let visible = frame.intersection(after)
            let prior = previous[url]?.intersection(before) ?? .null
            let keepOriginal = staying.contains(url) &&
                prior.intersection(source.capture).height > visible.intersection(destination.capture).height
            let delta: CGFloat
            if let a = previous[url], staying.contains(url) {
                delta = (a.midX - old.minX) - (frame.midX - new.minX)
            } else {
                delta = offset(frame, incoming: true)
            }
            let part: CALayer?
            if keepOriginal {
                // A file moving below the viewport must stay whole right up
                // to the edge, even if the destination snapshot cuts it off.
                part = source.slice(prior, relativeTo: old.origin, contents: originalFiles)
                part?.position.x -= delta
            } else {
                part = destination.slice(visible, relativeTo: new.origin, contents: finalFiles)
            }
            guard let file = part else { continue }
            file.name = "stagingFile"
            card.addSublayer(file)
            slide(file, from: CGPoint(x: file.position.x + delta, y: file.position.y))
        }
        for (url, frame) in previous where !staying.contains(url) {
            guard let file = source.slice(frame.intersection(before), relativeTo: old.origin, contents: originalFiles) else { continue }
            let start = file.position
            file.position.x += offset(frame, incoming: false)
            file.name = "stagingFile"
            card.addSublayer(file)
            slide(file, from: start)
        }
    }
}
