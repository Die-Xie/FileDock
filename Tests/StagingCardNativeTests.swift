import AppKit
import SwiftUI

@MainActor private final class StagingCardTestWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// Exercise the actual HubView geometry and drop router. All file actions use
/// temporary fixtures, and the hosting window never needs to be on screen.
@main @MainActor struct StagingCardNativeTests {
    static func main() throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("FileDock-StagingCards-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        func directory(_ name: String) throws -> URL {
            let url = root.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: url, withIntermediateDirectories: false)
            return url
        }
        func document(_ name: String) throws -> URL {
            let url = root.appendingPathComponent(name)
            let lines = (1...48).map { "\($0),\(name),阶段记录,本周更新,等待确认" }
            try Data(lines.joined(separator: "\n").utf8).write(to: url)
            return url
        }
        let folder = try directory("品牌素材")
        let files = try ["设计说明.md", "交付清单.csv", "采访提纲.txt"].map(document)
        let incoming = try document("会议记录.md")
        let storage = root.appendingPathComponent("config.json")
        do {
            let old = makeTestModel(storageURL: storage)
            old.settings.language = "zh-Hans"
            old.settings.qqMusicEnabled = false
            old.settings.backgroundTheme = "solid"
            old.settings.appearance = "dark"
            old.openStagingWorkspace()
            precondition(old.stageFiles(files))
            old.save()
        }
        let model = makeTestModel(storageURL: storage)
        precondition(model.activeFileView == .list && model.stagingCardsActive)
        precondition(model.stagingGroups.isEmpty && model.visibleEntries.count == files.count)
        precondition(files.allSatisfy { model.stagingGroupID(for: $0) == nil })
        let presentation = HubPresentationState()
        presentation.previewVisible = true
        var feedback: HubFileDropFeedback?
        let host = NSHostingView(rootView: HubView(model: model, presentation: presentation,
            music: HubQQMusicController(), onSettings: {}, onClose: {}, onFileDropFeedbackChanged: { feedback = $0 }))
        let window = StagingCardTestWindow(contentRect: CGRect(x: 0, y: 0, width: 760, height: 460),
                                           styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        let output = ProcessInfo.processInfo.environment["FILEDOCK_STAGING_CAPTURE_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let output { try fm.createDirectory(at: output, withIntermediateDirectories: true) }
        settle(host)
        let routers = descendants(host).compactMap { $0 as? HubNativeFileDropBridge.DestinationView }
        precondition(routers.count == 1, "Card and tab drops must share the native file destination")
        let router = routers[0]
        func row(_ url: URL, line: Int = #line) -> HubFileDragBridge.FileDragView {
            // Rows in a lazy stack can arrive one display cycle
            // after scrolling, especially under compiler load.
            for _ in 0..<20 {
                if let view = descendants(host).compactMap({ $0 as? HubFileDragBridge.FileDragView })
                    .first(where: { !$0.isFileStack && $0.entryURL.standardizedFileURL == url.standardizedFileURL && !$0.visibleRect.isEmpty }) {
                    return view
                }
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.025))
            }
            preconditionFailure("Missing hosted file row at \(line): \(url.lastPathComponent)")
        }
        func center(_ view: NSView) -> CGPoint {
            router.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), from: view)
        }
        let start = center(row(files[0]))
        precondition(router.operation?(start, [incoming], nil, false) == .copy && feedback?.title == L("未分组"))
        precondition(feedback?.action == .stageInGroup)
        let single = feedback!.rect
        precondition(single.width > router.bounds.width * 0.85, "One card should use the full available width")
        for x in [single.minX + 42, single.maxX - 42] {
            let gap = CGPoint(x: x, y: single.maxY + 18)
            precondition(router.operation?(gap, [incoming], nil, false) == .copy)
            guard let hint = feedback, hint.action == .createStagingGroup else { preconditionFailure("Missing split preview") }
            precondition(!single.intersects(hint.rect) && hint.rect.minX <= x && hint.rect.maxX >= x)
            let center = CGPoint(x: hint.rect.midX, y: hint.rect.midY)
            precondition(router.operation?(center, [incoming], nil, false) == .copy && feedback == hint,
                         "Following the preview must not send the drop back to the existing card")
        }
        router.exited?()
        presentation.setFileDragActive(false)
        let name = "设计交付"
        let id = model.createStagingGroup(named: name)!
        settle(host)
        let clipped: [HubFileDropRegion: CGRect] = [
            .content: CGRect(x: 0, y: 90, width: 500, height: 220),
            .stagingGroup(id): CGRect(x: 20, y: 30, width: 200, height: 200)
        ]
        precondition(HubFileDropRegion.at(CGPoint(x: 65, y: 89), in: clipped) == nil,
                     "A partially scrolled card cannot receive files through the toolbar")
        precondition(HubFileDropRegion.at(CGPoint(x: 65, y: 91), in: clipped) == .stagingGroup(id))

        // An empty card has no file anchor. Discover it from real hover
        // feedback so this also detects a missing or swallowed background hit.
        var emptyCard: CGRect?
        for y in stride(from: CGFloat(100), to: router.bounds.height - 35, by: 16) {
            for x in stride(from: CGFloat(16), to: router.bounds.width, by: 24) {
                let point = CGPoint(x: x, y: y)
                if router.operation?(point, [folder], nil, false) == .copy, feedback?.title == name {
                    emptyCard = feedback?.rect
                    break
                }
            }
            if emptyCard != nil { break }
        }
        guard let rect = emptyCard else { preconditionFailure("Empty cards need a usable drop target") }
        let target = CGPoint(x: rect.midX, y: rect.midY)
        precondition(rect.width > 100 && rect.height > 40 && model.stagingGroups[0].paths.isEmpty)
        precondition(rect.width < single.width * 0.55 && center(row(files[0])).x < rect.minX)
        if let output {
            settle(host)
            try capture(host, in: output, name: "staging-drop")
        }
        precondition(router.receive?([folder], nil, target, false) == true)
        router.exited?()
        presentation.setFileDragActive(false)
        settle(host)
        precondition(model.stagingGroupID(for: folder) == id)

        // Hit the middle of the actual folder icon row. An ordinary list
        // would move the source into that folder; a card must only group it.
        let folderPoint = center(row(folder))
        precondition(router.operation?(folderPoint, [incoming], nil, false) == .copy && feedback?.title == name)
        precondition(router.receive?([incoming], nil, folderPoint, false) == true)
        router.exited?()
        presentation.setFileDragActive(false)
        settle(host)
        precondition(model.stagingGroupID(for: incoming) == id && model.fileOperationsInProgress == 0)
        let source = row(files[0])
        source.onClick?([])
        row(files[1]).onClick?(.command)
        settle(host)
        let selection = source.selectedURLs?() ?? []
        precondition(Set(selection) == Set(files.prefix(2)))
        let payload = HubFileDragPayload(id: UUID(), context: source.dragContext, urls: selection, folderURLs: [])
        HubFileDragState.begin(payload, source: source)
        let groupPoint = center(row(folder))
        let hit = host.superview?.convert(groupPoint, from: router) ?? host.convert(groupPoint, from: router)
        precondition(host.hitTest(hit) === router, "Rows cannot steal a native card drag")
        precondition(router.operation?(groupPoint, selection, payload, false) == .copy && feedback?.title == name)
        precondition(feedback?.count == 2 && router.receive?(selection, payload, groupPoint, false) == true)
        router.exited?()
        HubFileDragState.end(payload.id)
        settle(host)
        precondition(model.stagedURLs.count == 5 && model.stagingGroupID(for: files[2]) == nil)
        precondition(selection.allSatisfy { model.stagingGroupID(for: $0) == id })
        let folderContents = try fm.contentsOfDirectory(atPath: folder.path)
        precondition(folderContents.isEmpty && (files + [incoming]).allSatisfy { fm.fileExists(atPath: $0.path) })

        let staleReceive = router.receive!
        model.navigate(to: folder)
        settle(host)
        precondition(!model.stagingCardsActive && model.currentURL?.standardizedFileURL == folder.standardizedFileURL)
        precondition(!staleReceive([files[2]], nil, groupPoint, false), "Old card callbacks must expire on navigation")
        model.openStagingWorkspace()
        let originalSlots = model.stagingSlots
        let ordinaryMode = model.viewMode
        model.selectedIDs = [incoming]
        for mode in [HubViewMode.grid, .columns, .list] {
            model.activeFileView = mode
            settle(host)
            let cell = row(folder)
            precondition(model.stagingCardsActive && model.visibleEntries.count == 5)
            precondition(model.stagingSlots == originalSlots && model.viewMode == ordinaryMode)
            precondition(model.selectedIDs == [incoming])
            precondition((cell.bounds.height > 50) == (mode == .grid))
            precondition(router.operation?(center(cell), [files[2]], nil, false) == .copy && feedback?.action == .stageInGroup)
            router.exited?()
            presentation.setFileDragActive(false)
            if let output { try capture(host, in: output, name: "cards-\(mode.rawValue)") }
        }
        model.selectedIDs = []
        settle(host)
        precondition(model.stagingGroupID(for: incoming) == id && model.stagingGroupID(for: files[2]) == nil)
        precondition(model.errorMessage == nil)

        precondition(center(row(files[2])).x < center(row(folder)).x, "Cards should initially occupy two columns")
        if let output {
            try capture(host, in: output, name: "staging-compact")
            let selectionBefore = model.selectedIDs
            model.selectedIDs = [files[2]]
            settle(host)
            try capture(host, in: output, name: "staging-toolbar-selected")
            model.selectedIDs = selectionBefore
            settle(host)
        }
        window.setContentSize(NSSize(width: 520, height: 600))
        settle(host)
        if let output { try capture(host, in: output, name: "staging-toolbar-narrow") }
        let narrowTarget = center(row(folder))
        precondition(abs(center(row(files[2])).x - narrowTarget.x) < 2, "Narrow panels need a single column")
        precondition(router.operation?(narrowTarget, [files[2]], nil, false) == .copy && feedback?.title == name)
        router.exited?()
        presentation.setFileDragActive(false)

        // At this width the second pair of cards should follow their own
        // column's bottom edge, not a shared baseline from the tallest card.
        window.setContentSize(NSSize(width: 850, height: 570))
        let research = try [directory("参考文献"), document("阅读笔记.md"), document("引文索引.bib")]
        let publication = try [document("发布说明.md"), directory("宣传海报"), document("校对清单.txt")]
        let loose = try [directory("灵感收集"), document("日程安排.csv")]
        let researchID = model.createStagingGroup(named: "研究资料", urls: research)!
        let publicationID = model.createStagingGroup(named: "本周发布", urls: publication)!
        precondition(model.stageFiles(loose))
        model.selectedIDs = []
        settle(host)
        let buckets = model.visibleStagingBuckets
        precondition([nil, id, researchID, publicationID].map { buckets[$0]?.count ?? 0 } == [3, 4, 3, 3])
        func cardFrame(_ url: URL, title: String, line: Int = #line) -> CGRect {
            let point = center(row(url, line: line))
            defer { router.exited?(); presentation.setFileDragActive(false) }
            guard router.operation?(point, [incoming], nil, false) == .copy,
                  let target = feedback, target.action == .stageInGroup, target.title == title,
                  target.rect.contains(point) else { preconditionFailure("Missing card under \(url.lastPathComponent)") }
            return target.rect
        }
        let topLeft = cardFrame(loose[0], title: L("未分组"))
        let topRight = cardFrame(folder, title: name)
        let bottomLeft = cardFrame(research[0], title: "研究资料")
        let bottomRight = cardFrame(publication[0], title: "本周发布")
        let leftGap = bottomLeft.minY - topLeft.maxY
        let rightGap = bottomRight.minY - topRight.maxY
        precondition(topLeft.maxX < topRight.minX && abs(topLeft.midX - bottomLeft.midX) < 2
                     && abs(topRight.midX - bottomRight.midX) < 2)
        precondition(leftGap > 0 && leftGap < 20 && abs(leftGap - rightGap) < 2,
                     "Each column must use the same spacing after its own previous card")
        let between = CGPoint(x: bottomLeft.midX, y: topLeft.maxY + leftGap / 2)
        precondition(router.operation?(between, [incoming], nil, false) == .copy)
        precondition(feedback?.action == .createStagingGroup && feedback?.insertion == true &&
                     feedback!.rect.contains(between), "Show an insertion line inside a tight gap")
        router.exited?()
        presentation.setFileDragActive(false)
        let firstResearch = center(row(buckets[researchID]!.first!.url))
        let firstPublication = center(row(buckets[publicationID]!.first!.url))
        precondition(bottomRight.minY - bottomLeft.minY > 18 && firstPublication.y - firstResearch.y > 18,
                     "Shorter cards must pull up both the next header and its files")
        if let output {
            for dark in [true, false] {
                let style = dark ? "dark" : "light"
                model.settings.appearance = style
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                settle(host)
                try capture(host, in: output, name: "staging-\(style)")
            }
        }

        // This part of the lower-left header was dead space in an aligned
        // grid. A drop here should shrink the first card from three to two.
        let raisedHeader = CGPoint(x: bottomLeft.midX, y: bottomLeft.minY + 5)
        precondition(raisedHeader.y < topRight.maxY)
        let dragged = row(files[2])
        let transfer = HubFileDragPayload(id: UUID(), context: dragged.dragContext, urls: [files[2]], folderURLs: [])
        HubFileDragState.begin(transfer, source: dragged)
        let headerHit = host.superview?.convert(raisedHeader, from: router) ?? host.convert(raisedHeader, from: router)
        precondition(host.hitTest(headerHit) === router)
        precondition(router.operation?(raisedHeader, transfer.urls, transfer, false) == .copy && feedback?.title == "研究资料")
        precondition(router.receive?(transfer.urls, transfer, raisedHeader, false) == true)
        router.exited?()
        HubFileDragState.end(transfer.id)
        settle(host)
        precondition(model.stagingGroupID(for: files[2]) == researchID)
        let shorter = cardFrame(loose[0], title: L("未分组"))
        let raised = cardFrame(research[0], title: "研究资料")
        precondition(shorter.height + 18 < topLeft.height && abs(raised.minY - shorter.maxY - leftGap) < 2)

        // Scroll to selections without expanding the card.
        let extra = try ["周报.md", "校样.md", "时间表.csv", "访谈记录.txt"].map(document)
        precondition(model.stageFiles(extra))
        model.selectedIDs = []
        settle(host)
        let six = model.visibleStagingBuckets[nil]!
        precondition(six.count == 6)
        let collapsed = cardFrame(six[0].url, title: L("未分组"))
        guard let inner = row(six[0].url).enclosingScrollView, let previewDocument = inner.documentView else {
            preconditionFailure("Missing scrollable preview")
        }
        precondition(abs(inner.bounds.height - 123) < 2)
        previewDocument.scroll(NSPoint(x: 0, y: 62))
        settle(host)
        let last = row(six[5].url)
        last.onClick?([])
        settle(host)
        precondition(abs(cardFrame(six[5].url, title: L("未分组")).height - collapsed.height) < 2)
        if let output { try capture(host, in: output, name: "scrolled-preview") }
        model.selectedIDs = []
        previewDocument.scroll(.zero)
        settle(host)
        func verifyCardEdgeScrolling() {
            guard let board = inner.superview?.enclosingScrollView else { preconditionFailure("Missing outer board") }
            let boardStart = board.contentView.bounds.origin
            let clip = inner.contentView
            let frame = router.convert(clip.bounds, from: clip)
            let lower = CGPoint(x: frame.midX, y: frame.maxY - 3)
            let upper = CGPoint(x: frame.midX, y: frame.minY + 3)
            let original = six.map(\.url)
            let source = row(original[0])
            let payload = HubFileDragPayload(id: UUID(), context: source.dragContext, urls: [original[0]], folderURLs: [])
            HubFileDragState.begin(payload, source: source)
            func hover(_ point: CGPoint, ticks: Int, drag: HubFileDragPayload) {
                for _ in 0..<ticks {
                    _ = router.operation?(point, drag.urls, drag, false)
                    RunLoop.main.run(until: Date().addingTimeInterval(0.04))
                    host.layoutSubtreeIfNeeded()
                }
                precondition(board.contentView.bounds.origin == boardStart, "Reordering inside a card must leave the board still")
            }
            hover(lower, ticks: 1, drag: payload)
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            precondition(clip.bounds.minY < 1, "Passing over a card edge should not scroll")
            hover(lower, ticks: 15, drag: payload)
            precondition(clip.bounds.minY > 30 && clip.bounds.maxY >= previewDocument.bounds.maxY - 2,
                         "Holding over the bottom edge must reveal the final row")
            let bottom = clip.bounds.minY
            for _ in 0..<19 {
                hover(upper, ticks: 1, drag: payload)
                if clip.bounds.minY < bottom - 2 { break }
            }
            let stopped = clip.bounds.minY
            precondition(stopped < bottom - 2, "The opposite edge must reverse the scroll")
            router.exited?()
            RunLoop.main.run(until: Date().addingTimeInterval(0.16))
            precondition(abs(clip.bounds.minY - stopped) < 1 && feedback == nil, "Leaving the card stops its scroll")
            hover(upper, ticks: 19, drag: payload)
            precondition(clip.bounds.minY < 1)
            router.exited?()
            HubFileDragState.end(payload.id)
            presentation.setFileDragActive(false)
            precondition(model.visibleStagingBuckets[nil]?.map(\.url) == original, "Cancelling preserves file order")

            // External files are looking for a destination card, so only
            // the outer board should scroll, even with the inner list at rest.
            let viewport = router.convert(board.contentView.bounds, from: board.contentView)
            let edge = CGPoint(x: viewport.midX, y: viewport.maxY - 3)
            for _ in 0..<18 {
                _ = router.operation?(edge, [incoming], nil, false)
                RunLoop.main.run(until: Date().addingTimeInterval(0.04))
                host.layoutSubtreeIfNeeded()
            }
            let scrolled = board.contentView.bounds.minY
            precondition(scrolled > boardStart.y + 5 && clip.bounds.minY < 1)
            router.exited?()
            presentation.setFileDragActive(false)
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            precondition(abs(board.contentView.bounds.minY - scrolled) < 1)
            board.contentView.scroll(to: boardStart)
            board.reflectScrolledClipView(board.contentView)
            settle(host)

            let drop = HubFileDragPayload(id: UUID(), context: source.dragContext, urls: payload.urls, folderURLs: [])
            HubFileDragState.begin(drop, source: row(original[0]))
            hover(lower, ticks: 19, drag: drop)
            precondition(router.operation?(lower, drop.urls, drop, false) == .move && feedback?.insertion == true)
            precondition(router.receive?(drop.urls, drop, lower, false) == true)
            router.exited?()
            HubFileDragState.end(drop.id)
            presentation.setFileDragActive(false)
            settle(host)
            precondition(model.visibleStagingBuckets[nil]?.map(\.url) == Array(original.dropFirst()) + drop.urls,
                         "A drop after scrolling must use the newly visible final row")
            precondition(model.reorderStagingRows(drop.urls, in: nil, before: original[1]))
            model.selectedIDs = []
            previewDocument.scroll(.zero)
            settle(host)
        }
        verifyCardEdgeScrolling()
        let first = row(six[0].url)
        let local = HubFileDragPayload(id: UUID(), context: first.dragContext, urls: [six[0].url], folderURLs: [])
        HubFileDragState.begin(local, source: first)
        let second = center(row(six[1].url))
        let below = CGPoint(x: second.x, y: second.y + 8)
        precondition(router.operation?(below, local.urls, local, false) == .move && feedback?.insertion == true)
        precondition(router.receive?(local.urls, local, below, false) == true)
        router.exited?()
        HubFileDragState.end(local.id)
        presentation.setFileDragActive(false)
        settle(host)
        precondition(model.visibleStagingBuckets[nil]![1].url == six[0].url)
        precondition(model.reorderStagingRows(local.urls, in: nil, before: six[1].url))
        model.selectedIDs = []
        settle(host)
        model.selectedIDs = [six[5].url]
        settle(host)
        precondition(abs(cardFrame(six[5].url, title: L("未分组")).height - collapsed.height) < 2)
        precondition(inner.contentView.bounds.minY > 0, "Selection should scroll inside the card")
        window.setFrameOrigin(CGPoint(x: -5000, y: -5000))
        window.makeKeyAndOrderFront(nil)
        settle(host)
        let pair = six.suffix(2).map(\.url)
        model.selectedIDs = Set(pair)
        settle(host)
        let selectedFrame = cardFrame(pair[1], title: L("未分组"))
        precondition(abs(selectedFrame.height - collapsed.height) < 2)
        precondition(model.stageFiles(pair, in: id))
        settle(host)
        precondition(model.selectedIDs == Set(pair))
        precondition(model.visibleStagingBuckets[id]?.count == 6)
        if let output { try capture(host, in: output, name: "moved-selection") }
        for url in pair {
            let moved = cardFrame(url, title: name)
            precondition(abs(moved.height - collapsed.height) < 2,
                         "Moving selected rows must preserve the card height")
        }

        // Leave free space below each column for both external and same-board
        // drops. Reuse the four-card example without changing earlier captures.
        model.removeStagedFiles(extra)
        precondition(model.stageFiles([files[2]], in: nil))
        model.selectedIDs = []
        model.settings.appearance = "dark"
        window.appearance = NSAppearance(named: .darkAqua)
        window.orderOut(nil)
        window.setContentSize(NSSize(width: 850, height: 710))
        window.center()
        settle(host)
        guard let scroll = descendants(host).compactMap({ $0 as? NSScrollView })
            .max(by: { $0.bounds.height < $1.bounds.height }) else { preconditionFailure("Missing card viewport") }
        let viewport = router.convert(scroll.bounds, from: scroll)
        func createByDrop(_ urls: [URL], below card: CGRect, local: HubFileDragPayload? = nil) throws {
            let point = CGPoint(x: card.midX, y: card.maxY + 42)
            let groupsBefore = model.stagingGroups
            let slotsBefore = model.stagingSlots
            let stagedBefore = model.stagedURLs
            let proposed = model.nextStagingGroupName!
            precondition(viewport.contains(point))
            func preview() {
                precondition(router.operation?(point, urls, local, false) == .copy)
                guard let hint = feedback, hint.action == .createStagingGroup, hint.title == proposed,
                      hint.count == urls.count else { preconditionFailure("Missing new card preview") }
                precondition(viewport.insetBy(dx: -1, dy: -1).contains(hint.rect) && hint.rect.height > 30
                             && hint.rect.width < viewport.width * 0.6 && hint.rect.width > 100,
                             "The preview must stay inside the board and match a card, not cover the panel")
            }
            preview()
            settle(host)
            precondition(model.stagingGroups == groupsBefore && model.stagedURLs == stagedBefore)
            if let output, local == nil { try capture(host, in: output, name: "staging-create") }
            router.exited?()
            presentation.setFileDragActive(false)
            settle(host)
            precondition(feedback == nil && model.stagingGroups == groupsBefore && model.stagingSlots == slotsBefore)
            precondition(model.stagedURLs == stagedBefore && window.attachedSheet == nil)
            preview()
            precondition(router.receive?(urls, local, point, false) == true)
            router.exited?()
            if let local { HubFileDragState.end(local.id) }
            presentation.setFileDragActive(false)
            settle(host)
            let added = model.stagingGroups.filter { group in !groupsBefore.contains(where: { $0.id == group.id }) }
            precondition(added.count == 1 && added[0].name == proposed && window.attachedSheet == nil,
                         "Dropping should commit just the previewed group without an editor")
            precondition(Set(added[0].paths) == Set(urls.map(\.path)))
            precondition(urls.allSatisfy { model.stagingGroupID(for: $0) == added[0].id && fm.fileExists(atPath: $0.path) })
            precondition(Set(model.stagedURLs) == Set(stagedBefore + urls))
        }
        let external = try document("视觉提案.md")
        try createByDrop([external], below: cardFrame(research[0], title: "研究资料"))
        let localSource = row(files[0])
        localSource.onClick?([])
        row(files[1]).onClick?(.command)
        settle(host)
        let existing = localSource.selectedURLs?() ?? []
        precondition(Set(existing) == Set(files.prefix(2)))
        let localDrag = HubFileDragPayload(id: UUID(), context: localSource.dragContext, urls: existing, folderURLs: [])
        let rightCard = cardFrame(publication[0], title: "本周发布")
        HubFileDragState.begin(localDrag, source: localSource)
        try createByDrop(existing, below: rightCard, local: localDrag)
        precondition(model.stagingGroups.first { $0.id == id }?.paths.count == 2)
        let stillRight = cardFrame(publication[0], title: "本周发布")
        let inserted = cardFrame(existing[0], title: model.stagingGroups.first { $0.id == model.stagingGroupID(for: existing[0]) }!.name)
        precondition(abs(rightCard.midX - stillRight.midX) < 2 && abs(inserted.midX - stillRight.midX) < 2 &&
                     inserted.minY > stillRight.maxY, "A shorter source must not displace the previewed neighbour")
        model.selectedIDs = []
        settle(host)

        // Drag the ungrouped title to the lower half of the card to its right.
        // The overlay's AppKit events use window coordinates, not board coordinates.
        let left = cardFrame(loose[0], title: L("未分组"))
        let right = cardFrame(folder, title: name)
        guard let handle = descendants(host).compactMap({ $0 as? HubStagingCardDragBridge.HandleView }).first else {
            preconditionFailure("Missing card header drag handle")
        }
        let from = CGPoint(x: left.minX + 60, y: left.minY + 18)
        let to = CGPoint(x: right.midX, y: right.maxY - 16)
        precondition(left.maxX < right.minX)
        let handlePoint = handle.superview!.convert(from, from: router)
        precondition(handle.hitTest(handlePoint) === handle)
        precondition(handle.hitTest(handle.superview!.convert(center(row(loose[0])), from: router)) == nil)
        func mouse(_ type: NSEvent.EventType, at point: CGPoint, clicks: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: router.convert(point, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: clicks, pressure: type == .leftMouseUp ? 0 : 1)!
        }
        let gridSurface = descendants(host).compactMap { ($0 as? HubStagingColumnGrip.GripView)?.surface }.first!
        let beforeMove = model.stagingSlots
        router.currentEventType = { .leftMouseDown }
        router.currentEventIsLocalPress = { true }
        let headerPoint = host.superview!.convert(from, from: router)
        precondition(host.hitTest(headerPoint) === handle, "The actual card header must receive the initial press")
        func stack(in frame: CGRect) -> HubFileDragBridge.FileDragView {
            let point = CGPoint(x: frame.minX + HubStagingHeaderMetrics.stackWidth / 2, y: frame.minY + 19)
            guard let stack = host.hitTest(host.superview!.convert(point, from: router)) as? HubFileDragBridge.FileDragView,
                  stack.isFileStack else { preconditionFailure("The leading stack must drag files, not reorder the card") }
            return stack
        }
        func verifyHeaderClick(_ url: URL, title: String) {
            let original = cardFrame(url, title: title)
            let point = CGPoint(x: original.midX, y: original.minY + HubStagingHeaderMetrics.height / 2)
            let slots = model.stagingSlots
            let files = model.stagedURLs
            let selected = model.selectedIDs
            let writes = model.configurationWriteCount
            let surface = descendants(host).compactMap { ($0 as? HubStagingColumnGrip.GripView)?.surface }.first!
            let frames = surface.placement!.cards
            func press(drag: Bool = false) {
                let hit = host.superview!.convert(point, from: router)
                guard let header = host.hitTest(hit) as? HubStagingCardDragBridge.HandleView else {
                    preconditionFailure("The blank middle of the header must receive clicks")
                }
                header.mouseDown(with: mouse(.leftMouseDown, at: point))
                if drag {
                    header.mouseDragged(with: mouse(.leftMouseDragged, at: CGPoint(x: point.x + 12, y: point.y)))
                    header.mouseDragged(with: mouse(.leftMouseDragged, at: point))
                }
                header.mouseUp(with: mouse(.leftMouseUp, at: point))
                settle(host)
            }
            press(drag: true)
            precondition(cardFrame(url, title: title) == original, "Returning a drag to its origin must not toggle the card")
            press()
            precondition(router.operation?(point, [incoming], nil, false) == .copy)
            guard let target = feedback, target.title == title, target.action == .stageInGroup,
                  abs(target.rect.height - HubStagingHeaderMetrics.height) < 1 else {
                preconditionFailure("A folded card keeps only its header as a drop target")
            }
            router.exited?()
            presentation.setFileDragActive(false)
            precondition(stack(in: target.rect).selectedURLs?().contains(url) == true)
            let folded = surface.placement!.cards
            precondition(frames.allSatisfy { folded[$0.key]?.minX == $0.value.minX },
                         "Folding must not shuffle the automatic columns")
            precondition(!descendants(host).compactMap { $0 as? HubFileDragBridge.FileDragView }
                .contains { !$0.isFileStack && $0.entryURL == url && !$0.visibleRect.isEmpty })
            press()
            precondition(cardFrame(url, title: title) == original && model.stagingSlots == slots && model.stagedURLs == files,
                         "Reopening restores the original layout and file order")
            precondition(surface.placement!.cards == frames && model.selectedIDs == selected)
            precondition(model.configurationWriteCount == writes, "Folding must not save the temporary geometry")
        }
        verifyHeaderClick(folder, title: name)
        do {
            let stack = stack(in: right)
            let visible = model.visibleStagingBuckets[id]!.map(\.url)
            precondition(stack.selectedURLs?() == visible && stack.folderURLsForDrag?(visible) == [folder])
            precondition(stack.onTrash == nil && HubFileDragData.sourceOperations(for: .outsideApplication,
                canTrash: false, isFileStack: stack.isFileStack) == .copy)
            stack.selectEntry?()
            precondition(model.selectedIDs.isEmpty && model.stagingSlots == beforeMove)
            let point = center(stack)
            let resolve = stack.selectedURLs
            var resolutions = 0
            stack.selectedURLs = { resolutions += 1; return [] }
            stack.mouseDown(with: mouse(.leftMouseDown, at: point))
            precondition(resolutions == 0, "A click must not prepare a full drag payload")
            stack.mouseDragged(with: mouse(.leftMouseDragged, at: CGPoint(x: point.x + 10, y: point.y)))
            precondition(resolutions == 1 && !HubFileDragState.isDragging && model.selectedIDs.isEmpty,
                         "An invalidated group must never fall back to dragging the first row")
            stack.selectedURLs = resolve
            stack.mouseDown(with: mouse(.leftMouseDown, at: point))
            stack.mouseUp(with: mouse(.leftMouseUp, at: point))
            precondition(model.selectedIDs == Set(visible), "A click, unlike dragging, selects the visible group")
            model.selectedIDs = []
            settle(host)
        }
        func testCardHeight() {
            let grip = descendants(host).compactMap { $0 as? HubStagingColumnGrip.GripView }
                .first { $0.card != nil && $0.card?.id == nil }!
            let start = center(grip)
            let end = CGPoint(x: start.x, y: start.y + 52)
            precondition(host.hitTest(host.superview!.convert(start, from: router)) === grip, "Card grip must receive mouse down")
            let writes = model.configurationWriteCount
            let indicator = grip.layer!.sublayers!.first { $0.name == "resizeGrip" }!
            let event = mouse(.mouseMoved, at: start)
            grip.mouseExited(with: event)
            settle(host)
            grip.mouseEntered(with: event)
            precondition(indicator.bounds.width == 38)
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                CATransaction.flush()
                RunLoop.main.run(until: Date().addingTimeInterval(0.045))
                let intermediate = indicator.presentation()!.bounds.width
                precondition(intermediate > 30 && intermediate < 38)
                grip.mouseExited(with: event)
                let feedback = indicator.animation(forKey: "feedback") as! CAAnimationGroup
                let length = feedback.animations!.first as! CABasicAnimation
                let origin = (length.fromValue as! NSValue).sizeValue.width
                precondition(origin >= intermediate && origin < 38)
                precondition((feedback.animations!.last as! CABasicAnimation).keyPath == "backgroundColor")
            } else {
                precondition(indicator.animationKeys()?.isEmpty != false)
                grip.mouseExited(with: event)
            }
            settle(host)
            precondition(indicator.bounds.width == 30)
            for cancel in [true, false] {
                grip.mouseDown(with: mouse(.leftMouseDown, at: start))
                grip.mouseDragged(with: mouse(.leftMouseDragged, at: CGPoint(x: start.x, y: start.y + 1)))
                precondition(grip.liveHeight?.wrappedValue != nil)
                grip.mouseDragged(with: mouse(.leftMouseDragged, at: end))
                precondition(grip.gripRect.size == CGSize(width: 44, height: 3))
                precondition(abs((grip.liveHeight?.wrappedValue ?? 0) - left.height - 52) < 2)
                settle(host)
                let resized = gridSurface.placement!.cards[nil]!
                precondition(abs(resized.height - left.height - 52) < 2, "Height must follow pointer")
                precondition(model.configurationWriteCount == writes)
                if cancel { grip.cancelOperation(nil) }
                grip.mouseUp(with: mouse(.leftMouseUp, at: end))
                settle(host)
                precondition(model.configurationWriteCount == writes + (cancel ? 0 : 1))
                if !cancel {
                    let saved = model.stagingColumns
                    precondition(saved.height(for: nil) != nil)
                    precondition(makeTestModel(storageURL: storage).stagingColumns == saved)
                    grip.mouseDown(with: mouse(.leftMouseDown, at: center(grip), clicks: 2))
                    settle(host)
                    precondition(model.stagingColumns.height(for: nil) == nil)
                    precondition(model.undoLastFileDrop())
                    settle(host)
                    precondition(model.stagingColumns == saved)
                    precondition(model.undoLastFileDrop())
                    settle(host)
                }
                precondition(model.stagingSlots == beforeMove && model.stagingColumns.height(for: nil) == nil)
            }
        }
        testCardHeight()
        // Dissolve only after a named card enters the toolbar target and
        // is released there. Neither cancellation nor a near miss may edit.
        let dissolvePoint = router.convert(CGPoint(x: handle.bounds.midX, y: -22), from: handle)
        let namedHeader = CGPoint(x: right.minX + 36, y: right.minY + 17)
        let originalGroups = model.stagingGroups
        let originalFiles = model.stagedURLs
        for start in [from, namedHeader] {
            handle.mouseDown(with: mouse(.leftMouseDown, at: start))
            handle.mouseDragged(with: mouse(.leftMouseDragged, at: dissolvePoint))
            precondition(gridSurface.dissolve.state == (start == from ? .hidden : .targeted))
            handle.cancelOperation(nil)
            handle.mouseUp(with: mouse(.leftMouseUp, at: dissolvePoint))
            precondition(gridSurface.dissolve.state == .hidden && model.stagingGroups == originalGroups)
        }
        handle.mouseDown(with: mouse(.leftMouseDown, at: namedHeader))
        handle.mouseDragged(with: mouse(.leftMouseDragged, at: dissolvePoint))
        let miss = CGPoint(x: dissolvePoint.x + 130, y: dissolvePoint.y)
        handle.mouseDragged(with: mouse(.leftMouseDragged, at: miss))
        precondition(gridSurface.dissolve.state == .ready)
        handle.mouseUp(with: mouse(.leftMouseUp, at: miss))
        precondition(model.stagingGroups == originalGroups)
        handle.mouseDown(with: mouse(.leftMouseDown, at: namedHeader))
        handle.mouseDragged(with: mouse(.leftMouseDragged, at: dissolvePoint))
        settle(host)
        if let output { try capture(host, in: output, name: "dissolve-target") }
        handle.mouseUp(with: mouse(.leftMouseUp, at: dissolvePoint))
        settle(host)
        precondition(gridSurface.dissolve.state == .hidden && model.stagingGroupID(for: folder) == nil)
        precondition(model.stagingGroups.count == originalGroups.count - 1 && model.stagedURLs == originalFiles)
        precondition(model.undoLastFileDrop())
        settle(host)
        precondition(model.stagingGroups == originalGroups && model.stagingSlots == beforeMove)

        // Moving a grid card must reuse the floating badge and keep grid
        // geometry stable, including while previewing a new edge column.
        model.activeFileView = .grid
        settle(host)
        let tile = row(loose[0])
        let originalTile = router.convert(tile.bounds, from: tile)
        let gridCard = cardFrame(loose[0], title: L("未分组"))
        let startGrid = CGPoint(x: gridCard.minX + 40, y: gridCard.minY + 18)
        let writes = model.configurationWriteCount
        handle.mouseDown(with: mouse(.leftMouseDown, at: startGrid))
        handle.mouseDragged(with: mouse(.leftMouseDragged, at: to))
        guard let badge = handle.subviews.first, badge.wantsLayer else { preconditionFailure("Missing drag badge") }
        let initial = badge.frame.origin
        for dx in 1...80 {
            handle.mouseDragged(with: mouse(.leftMouseDragged, at: CGPoint(x: to.x - CGFloat(dx), y: to.y)))
        }
        precondition(handle.subviews.first === badge && badge.frame.origin != initial)
        settle(host)
        if let output { try capture(host, in: output, name: "grid-drag") }
        handle.mouseDragged(with: mouse(.leftMouseDragged, at: CGPoint(x: 6, y: to.y)))
        settle(host)
        precondition(badge.superview == nil)
        precondition(row(loose[0]) === tile && router.convert(tile.bounds, from: tile) == originalTile)
        if let output { try capture(host, in: output, name: "grid-edge") }
        handle.cancelOperation(nil)
        precondition(model.configurationWriteCount == writes && model.stagingSlots == beforeMove)
        // The logical move commits immediately, while the compositor moves
        // the existing tiles. Do not leave an overlay behind on interruption.
        handle.mouseDown(with: mouse(.leftMouseDown, at: startGrid))
        handle.mouseDragged(with: mouse(.leftMouseDragged, at: to))
        precondition(badge.frame.height == 58, "Card drags use the compact text badge")
        handle.mouseUp(with: mouse(.leftMouseUp, at: to))
        precondition(model.stagingSlots != beforeMove)
        let overlay = handle.layer?.sublayers?.first { $0.name == "stagingMove" }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let lifted = overlay?.sublayers?.first { $0.zPosition == 1 }
            let slide = lifted?.animation(forKey: "slide") as? CABasicAnimation
            let origin = (slide?.fromValue as? NSValue)?.pointValue
            let original = handle.convert(gridCard, from: router)
            precondition(origin == CGPoint(x: original.midX, y: original.midY))
            precondition(lifted?.bounds.size == original.size)
            precondition(badge.superview == nil)
            precondition(lifted?.frame == gridSurface.placement?.cards[nil])
            precondition(lifted?.animationKeys() == ["slide"])
            let peers = overlay?.sublayers?.first { $0.zPosition == 0 }
            precondition(peers?.mask?.animation(forKey: "cutout") != nil)
            precondition(peers?.sublayers?.allSatisfy { card in
                CATransform3DIsIdentity(card.transform) && card.animationKeys() == ["slide"]
            } == true)
        }
        if let overlay, let tile = overlay.sublayers?.first(where: { $0.zPosition == 1 }) {
            host.layoutSubtreeIfNeeded()
            CATransaction.flush()
            let initial = tile.presentation()?.position
            RunLoop.main.run(until: Date().addingTimeInterval(0.065))
            let intermediate = tile.presentation()?.position
            precondition(overlay.presentation()?.opacity == 1 && intermediate != nil)
            precondition(initial != intermediate && intermediate != tile.position, "Expected visible motion after layout")
        }
        settle(host)
        precondition(overlay?.superlayer == nil)
        precondition(model.arrangeStagingCards(beforeMove))
        settle(host)
        let originalColumns = model.stagingColumns
        let edgePoint = CGPoint(x: 6, y: to.y)
        handle.mouseDown(with: mouse(.leftMouseDown, at: startGrid))
        handle.mouseDragged(with: mouse(.leftMouseDragged, at: edgePoint))
        handle.mouseUp(with: mouse(.leftMouseUp, at: edgePoint))
        precondition(model.stagingColumns.count == 3)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let movement = handle.layer?.sublayers?.first { $0.name == "stagingMove" }
            precondition(movement?.opacity == 1 && movement?.animationKeys()?.isEmpty != false)
            guard let lifted = movement?.sublayers?.first(where: { $0.zPosition == 1 }),
                  let resize = lifted.animation(forKey: "resize") as? CABasicAnimation else {
                preconditionFailure("The surface must travel to its actual destination width")
            }
            let end = gridSurface.placement!.cards[nil]!
            precondition(lifted.frame == end && end.width < gridCard.width)
            precondition((resize.fromValue as? NSValue)?.sizeValue == gridCard.size)
            precondition((resize.toValue as? NSValue)?.sizeValue == end.size)
            let files = lifted.sublayers?.filter { $0.name == "stagingFile" } ?? []
            precondition(!files.isEmpty && files.allSatisfy {
                $0.animationKeys() == ["slide"] && CATransform3DIsIdentity($0.transform)
            })
            CATransaction.flush()
            RunLoop.main.run(until: Date().addingTimeInterval(0.065))
            let width = lifted.presentation()?.bounds.width ?? 0
            precondition(width > end.width && width < gridCard.width)
            precondition(files.allSatisfy { $0.presentation()?.bounds.size == $0.bounds.size })
        }
        settle(host)
        // Merge back into the middle column. The last animated frame must
        // already agree with the full-width grid, including displaced cards.
        let splitFrames = gridSurface.placement!.cards
        let mergeStart = router.convert(CGPoint(x: splitFrames[nil]!.minX + 40, y: splitFrames[nil]!.minY + 18), from: handle)
        let mergePoint = router.convert(CGPoint(x: handle.bounds.midX, y: 15), from: handle)
        handle.mouseDown(with: mouse(.leftMouseDown, at: mergeStart))
        handle.mouseDragged(with: mouse(.leftMouseDragged, at: mergePoint))
        handle.mouseUp(with: mouse(.leftMouseUp, at: mergePoint))
        precondition(gridSurface.placement?.tracks.count == 2 || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let movement = handle.layer!.sublayers!.first { $0.name == "stagingMove" }!
            let lifted = movement.sublayers!.first { $0.zPosition == 1 }!
            let merged = gridSurface.placement!.cards
            let peers = movement.sublayers!.first { $0.zPosition == 0 }!
            precondition(lifted.frame == merged[nil] && lifted.frame.width > splitFrames[nil]!.width)
            precondition(peers.sublayers?.allSatisfy { merged.values.contains($0.frame) } == true)
            CATransaction.flush()
            RunLoop.main.run(until: Date().addingTimeInterval(0.065))
            let width = lifted.presentation()?.bounds.width ?? 0
            precondition(width > splitFrames[nil]!.width && width < lifted.bounds.width)
            settle(host)
            precondition(movement.superlayer == nil)
        }
        precondition(model.arrangeStagingCards(beforeMove, columns: originalColumns))
        model.activeFileView = .list
        settle(host)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            for mode in [HubViewMode.columns, .list] {
                model.activeFileView = mode
                settle(host)
                let frames = gridSurface.placement!.cards
                let start = router.convert(CGPoint(x: frames[nil]!.minX + 40, y: frames[nil]!.minY + 18), from: handle)
                handle.mouseDown(with: mouse(.leftMouseDown, at: start))
                handle.mouseDragged(with: mouse(.leftMouseDragged, at: CGPoint(x: 6, y: start.y)))
                settle(host)
                precondition(gridSurface.edgePreview != nil && gridSurface.placement!.cards == frames)
                handle.mouseDragged(with: mouse(.leftMouseDragged, at: to))
                handle.mouseUp(with: mouse(.leftMouseUp, at: to))
                precondition(handle.layer?.sublayers?.contains { $0.name == "stagingMove" } == true)
                settle(host)
                precondition(model.undoLastFileDrop())
                settle(host)
            }
        }
        let gap = CGPoint(x: from.x, y: left.maxY + 4)
        handle.mouseDown(with: mouse(.leftMouseDown, at: from))
        handle.mouseDragged(with: mouse(.leftMouseDragged, at: gap))
        handle.mouseUp(with: mouse(.leftMouseUp, at: gap))
        precondition(model.stagingSlots == beforeMove, "An unchanged location must not pin the automatic columns")
        handle.mouseDown(with: mouse(.leftMouseDown, at: from))
        handle.mouseDragged(with: mouse(.leftMouseDragged, at: to))
        handle.cancelOperation(nil)
        handle.mouseUp(with: mouse(.leftMouseUp, at: to))
        precondition(model.stagingSlots == beforeMove && HubStagingCardDragBridge.HandleView.active == nil)
        handle.mouseDown(with: mouse(.leftMouseDown, at: from))
        handle.mouseDragged(with: mouse(.leftMouseDragged, at: CGPoint(x: from.x + 15, y: from.y)))
        handle.mouseDragged(with: mouse(.leftMouseDragged, at: to))
        settle(host)
        if let output { try capture(host, in: output, name: "staging-reorder") }
        handle.mouseUp(with: mouse(.leftMouseUp, at: to))
        settle(host)
        precondition(model.stagingSlots != beforeMove && model.stagingSlots.first { $0.id == nil }?.column == 1)
        let newPosition = cardFrame(loose[0], title: L("未分组"))
        let anchor = cardFrame(folder, title: name)
        precondition(abs(newPosition.midX - right.midX) < 2 && newPosition.minY > anchor.maxY,
                     "The ungrouped card should follow its new neighbour in the right column")
        model.save()
        let restored = makeTestModel(storageURL: storage)
        precondition(restored.stagingSlots == model.stagingSlots && restored.stagingGroups == model.stagingGroups)
        if let output { try capture(host, in: output, name: "staging-reordered") }
        let filteredSlots = model.stagingSlots
        model.search = "md"
        settle(host)
        verifyHeaderClick(research[1], title: "研究资料")
        precondition(model.stagingSlots == filteredSlots)
        model.search = ""
        model.resetStagingArrangement()
        settle(host)
        precondition(model.stagingSlots.first?.id == nil && model.stagingSlots.allSatisfy { $0.column == nil })

        // Start with automatic columns on the restored, unfiltered board.
        // Measure file rows during live drags without triggering the file
        // router. After release, check the actual card drop rectangles too.
        func verifyColumnGrips() throws {
            let slots = model.stagingSlots
            func dividers() -> [HubStagingColumnGrip.GripView] {
                descendants(host).compactMap { $0 as? HubStagingColumnGrip.GripView }
                    .filter { $0.card == nil && !$0.visibleRect.isEmpty }
            }
            let firstThree = slots.prefix(3).map { slot in
                let url = model.visibleStagingBuckets[slot.id]!.first!.url
                let title = model.stagingGroups.first { $0.id == slot.id }?.name ?? L("未分组")
                return (url, title)
            }
            func liveRows() -> [CGRect] {
                firstThree.map { item in
                    let view = row(item.0)
                    return router.convert(view.bounds, from: view)
                }
            }
            func cards() -> [CGRect] { firstThree.map { cardFrame($0.0, title: $0.1) } }
            func dragGrip(_ index: Int, by dx: CGFloat, cancel: Bool = false) -> [CGRect] {
                guard let grip = dividers().first(where: { $0.dividerIndex == index }) else {
                    preconditionFailure("Missing staging column grip")
                }
                let start = center(grip)
                let end = CGPoint(x: start.x + dx, y: start.y)
                let hit = host.superview!.convert(start, from: router)
                precondition(host.hitTest(hit) === grip, "A column control must receive its mouse down above the selection surface")
                let writes = model.configurationWriteCount
                grip.mouseDown(with: mouse(.leftMouseDown, at: start))
                grip.mouseDragged(with: mouse(.leftMouseDragged, at: CGPoint(x: start.x + dx / 2, y: start.y)))
                let halfway = gridSurface.preview
                grip.mouseDragged(with: mouse(.leftMouseDragged, at: end))
                precondition(gridSurface.preview != halfway, "Latest drag position must not wait for a timer")
                precondition(grip.gripRect.size == CGSize(width: 3, height: 44))
                settle(host)
                let grips = descendants(host).compactMap { $0 as? HubStagingColumnGrip.GripView }
                precondition(grips.filter { $0.highlighted } == [grip])
                if let output, !cancel { try? capture(host, in: output, name: "active-divider") }
                precondition(model.configurationWriteCount == writes, "Previewing a split must not save it")
                let preview = liveRows()
                if cancel { grip.cancelOperation(nil) }
                grip.mouseUp(with: mouse(.leftMouseUp, at: end))
                settle(host)
                precondition(model.configurationWriteCount == writes + (cancel ? 0 : 1),
                             "A completed drag should save once, and a cancelled drag never")
                return preview
            }
            let automatic = cards()
            precondition(model.stagingColumns.count == nil && automatic[0].maxX < automatic[1].minX
                         && automatic[2].minY > automatic[0].minY + 20)
            precondition(dividers().count == 1, "Only the divider between the two columns should accept resize gestures")
            precondition(model.setStagingColumns(.init(count: 3), redistribute: true))
            settle(host)
            let three = liveRows()
            precondition(three[0].maxX < three[1].minX && three[1].maxX < three[2].minX)
            let equal = cards()
            precondition(model.stagingColumns.count == 3 && equal[1].maxX < equal[2].minX && dividers().count == 2)
            let adjusted = dragGrip(0, by: 30)
            precondition(adjusted[0].width > three[0].width + 8 && adjusted[1].width < three[1].width - 8)
            let saved = model.stagingColumns
            let split = cards()
            precondition(saved.count == 3 && saved.widths.count == 3 && saved.widths[0] > saved.widths[1])
            precondition(split[0].width > equal[0].width + 8 && split[1].width < equal[1].width - 8
                         && abs(split[2].width - equal[2].width) < 2, "Only adjacent columns should resize")
            precondition(makeTestModel(storageURL: storage).stagingColumns == saved)
            if let output { try capture(host, in: output, name: "staging-columns") }
            let gap = CGPoint(x: split[1].midX, y: split[1].maxY + 5)
            precondition(router.operation?(gap, [incoming], nil, false) == .copy)
            precondition(feedback?.action == .createStagingGroup && abs(feedback!.rect.minX - split[1].minX) < 2 &&
                         abs(feedback!.rect.width - split[1].width) < 2, "Drop feedback must follow the resized tracks")
            router.exited?()
            presentation.setFileDragActive(false)

            func checkRestoredSplit() {
                let current = cards()
                precondition(model.stagingColumns == saved && model.stagingSlots == slots)
                for i in current.indices {
                    precondition(abs(current[i].minX - split[i].minX) < 2 && abs(current[i].width - split[i].width) < 2)
                }
            }
            let cancelled = dragGrip(0, by: -22, cancel: true)
            precondition(cancelled[0].width < adjusted[0].width - 8, "Escape must cancel an active resize")
            checkRestoredSplit()
            window.setContentSize(NSSize(width: 520, height: 710))
            settle(host)
            let narrow = cards()
            precondition(narrow[2].minY > narrow[0].minY + 20 && model.stagingColumns == saved && dividers().count == 1,
                         "A narrow panel should fit fewer columns without discarding the split")
            if let output { try capture(host, in: output, name: "staging-columns-narrow") }
            window.setContentSize(NSSize(width: 850, height: 710))
            settle(host)
            checkRestoredSplit()
            precondition(dividers().count == 2)

            // Even extreme imported proportions must keep all controls usable.
            let extreme = HubStagingTracks(width: 822, cards: 6, preference: .init(
                count: 3, widths: [.leastNonzeroMagnitude, 1, .greatestFiniteMagnitude]))
            precondition(extreme.widths.allSatisfy { $0.isFinite && $0 >= HubStagingTracks.minimum })
            precondition(abs(extreme.widths.reduce(0, +) + 2 * HubStagingTracks.gap - 822) < 1)
        }
        try verifyColumnGrips()

        // A card dragged to the outer edge creates a new column only on
        // release. The same gesture must leave both old columns in order.
        func verifyEdgeColumn(onLeft: Bool, interior: Bool = false) throws {
            window.setContentSize(NSSize(width: 760, height: 710))
            precondition(model.setStagingColumns(.init(), redistribute: true))
            model.resetStagingArrangement()
            settle(host)
            let slots = model.stagingSlots
            let beforeWrites = model.configurationWriteCount
            let controls = descendants(host).compactMap { $0 as? HubStagingColumnGrip.GripView }
            let surface = controls.first { $0.dividerIndex == 0 }!.surface!
            precondition(surface.placement?.tracks.capacity == 4)
            func framesInOriginalOrder() -> [CGRect] {
                slots.map { slot in
                    let url = model.visibleStagingBuckets[slot.id]!.first!.url
                    let title = model.stagingGroups.first { $0.id == slot.id }?.name ?? L("未分组")
                    return cardFrame(url, title: title)
                }
            }
            let before = framesInOriginalOrder()
            precondition(slots.count == 6 && slots[0].id == nil && before[0].maxX < before[1].minX)
            precondition(before.allSatisfy { abs($0.midX - before[0].midX) < 2 || abs($0.midX - before[1].midX) < 2 })
            let source = CGPoint(x: before[0].minX + 60, y: before[0].minY + 18)
            let divider = (before[0].maxX + before[1].minX) / 2
            let edge = CGPoint(x: interior ? divider : (onLeft ? router.bounds.minX + 8 : router.bounds.maxX - 8),
                               y: router.bounds.midY)
            let point = host.superview!.convert(source, from: router)
            guard let grip = host.hitTest(point) as? HubStagingCardDragBridge.HandleView else {
                preconditionFailure("The ungrouped header must remain draggable after a window resize")
            }
            func checkUnchanged() {
                precondition(model.configurationWriteCount == beforeWrites && model.stagingColumns.count == nil
                             && model.stagingSlots == slots, "Previewing or cancelling a column must not commit it")
            }
            func dragToEdge() {
                grip.mouseDown(with: mouse(.leftMouseDown, at: source))
                grip.mouseDragged(with: mouse(.leftMouseDragged, at: edge))
                settle(host)
                precondition(surface.edgePreview?.edge == (interior ? .between(1) : (onLeft ? .left : .right)))
                precondition(surface.edgePreview?.columns.count == 3)
                checkUnchanged()
            }
            dragToEdge()
            // The search field and staging actions now share one 45 pt bar.
            let boardTop = router.convert(grip.bounds, from: grip).minY
            precondition(boardTop < 125, "Staging must not reserve a second toolbar row")
            let toolbarEdge = CGPoint(x: edge.x, y: boardTop - 23)
            grip.mouseDragged(with: mouse(.leftMouseDragged, at: toolbarEdge))
            precondition(surface.edgePreview?.columns.count == (interior ? nil : 3), "The margins beside the search field also accept cards")
            grip.mouseDragged(with: mouse(.leftMouseDragged, at: CGPoint(x: edge.x, y: -1)))
            precondition(surface.edgePreview == nil, "Leaving the panel must cancel the preview")
            grip.mouseDragged(with: mouse(.leftMouseDragged, at: edge))
            grip.cancelOperation(nil)
            grip.mouseUp(with: mouse(.leftMouseUp, at: edge))
            precondition(surface.edgePreview == nil)
            settle(host)
            checkUnchanged()
            dragToEdge()
            let middle = CGPoint(x: before[0].midX, y: before[0].midY)
            grip.mouseDragged(with: mouse(.leftMouseDragged, at: middle))
            grip.mouseUp(with: mouse(.leftMouseUp, at: middle))
            settle(host)
            checkUnchanged()
            if onLeft {
                dragToEdge()
                if let output { try capture(host, in: output, name: "staging-edge-left") }
            } else {
                // AppKit can deliver the first edge coordinate on mouseUp.
                grip.mouseDown(with: mouse(.leftMouseDown, at: source))
                grip.mouseDragged(with: mouse(.leftMouseDragged, at: CGPoint(x: edge.x - 50, y: edge.y)))
                precondition(surface.edgePreview == nil)
            }
            grip.mouseUp(with: mouse(.leftMouseUp, at: edge))
            settle(host)
            precondition(model.configurationWriteCount == beforeWrites + 1 && model.stagingColumns.count == 3,
                         "The new column and the card move should commit together")
            let after = framesInOriginalOrder()
            let others = after.dropFirst()
            let columns = [others.map(\.midX).min()!, others.map(\.midX).max()!]
            precondition(columns[1] - columns[0] > 100)
            if interior {
                precondition(after[0].minX > columns[0] && after[0].maxX < columns[1])
            } else {
                precondition(onLeft ? after[0].maxX < others.map(\.minX).min()! : after[0].minX > others.map(\.maxX).max()!)
            }
            for oldColumn in 0...1 {
                let peers = before.indices.dropFirst().filter { abs(before[$0].midX - before[oldColumn].midX) < 2 }
                precondition(!peers.isEmpty && peers.allSatisfy { abs(after[$0].midX - columns[oldColumn]) < 2 })
                let originalOrder = peers.sorted { before[$0].minY < before[$1].minY }
                let newOrder = peers.sorted { after[$0].minY < after[$1].minY }
                precondition(originalOrder == newOrder,
                             "Adding a column must keep the relative order of the other cards")
            }
            let reopened = makeTestModel(storageURL: storage)
            precondition(reopened.stagingSlots == model.stagingSlots && reopened.stagingColumns == model.stagingColumns)
            if let output, onLeft { try capture(host, in: output, name: "staging-edge-result") }
            let full = model.stagingSlots
            let outerHeader = CGPoint(x: after[0].minX + 60, y: after[0].minY + 18)
            grip.mouseDown(with: mouse(.leftMouseDown, at: outerHeader))
            let sameEdge = interior ? CGPoint(x: after[0].minX - 6, y: edge.y) : edge
            grip.mouseDragged(with: mouse(.leftMouseDragged, at: sameEdge))
            precondition(surface.edgePreview == nil)
            grip.mouseUp(with: mouse(.leftMouseUp, at: sameEdge))
            precondition(model.stagingSlots == full && model.configurationWriteCount == beforeWrites + 1,
                         "Dragging a single-card column to its own edge must be a no-op")

            // Drop the detached card above the first remaining card in its
            // original column. Use the measured top half, below the scroll zone.
            let originalPeers = before.indices.dropFirst().filter { abs(before[$0].midX - before[0].midX) < 2 }
            let firstPeer = originalPeers.min { after[$0].minY < after[$1].minY }!
            let destination = CGPoint(x: after[firstPeer].midX, y: after[firstPeer].minY + after[firstPeer].height * 0.4)
            func checkLayout(_ expected: [CGRect]) {
                let actual = framesInOriginalOrder()
                for i in expected.indices {
                    precondition(abs(actual[i].minX - expected[i].minX) < 2 && abs(actual[i].minY - expected[i].minY) < 2 &&
                                 abs(actual[i].width - expected[i].width) < 2 && abs(actual[i].height - expected[i].height) < 2,
                                 "Card \(i) should return to its original column and position")
                }
            }
            func checkPendingMerge() {
                precondition(model.stagingSlots == full && model.stagingColumns.count == 3 &&
                             model.configurationWriteCount == beforeWrites + 1,
                             "Neither previewing nor cancelling a merge should alter the saved layout")
            }
            grip.mouseDown(with: mouse(.leftMouseDown, at: outerHeader))
            grip.mouseDragged(with: mouse(.leftMouseDragged, at: destination))
            settle(host)
            checkPendingMerge()
            if let output { try capture(host, in: output, name: "merge-badge") }
            grip.cancelOperation(nil)
            grip.mouseUp(with: mouse(.leftMouseUp, at: destination))
            settle(host)
            checkPendingMerge()
            checkLayout(after)

            grip.mouseDown(with: mouse(.leftMouseDown, at: outerHeader))
            if onLeft {
                // An occupied column can still change sides. Move
                // back inside before releasing to exercise normal targeting.
                let opposite = CGPoint(x: router.bounds.maxX - 8, y: edge.y)
                grip.mouseDragged(with: mouse(.leftMouseDragged, at: opposite))
                settle(host)
                precondition(surface.edgePreview?.edge == .right && surface.edgePreview?.columns.count == 3)
                checkPendingMerge()
            }
            grip.mouseDragged(with: mouse(.leftMouseDragged, at: destination))
            settle(host)
            precondition(surface.edgePreview == nil)
            checkPendingMerge()
            grip.mouseUp(with: mouse(.leftMouseUp, at: destination))
            settle(host)
            precondition(model.configurationWriteCount == beforeWrites + 2,
                         "Removing the empty column and returning its card should save once")
            precondition(model.stagingColumns.count == nil && surface.placement?.tracks.count == 2)
            checkLayout(before)
            let merged = makeTestModel(storageURL: storage)
            precondition(merged.stagingColumns == model.stagingColumns && merged.stagingSlots == model.stagingSlots &&
                         merged.stagingGroups == model.stagingGroups && merged.stagedURLs == model.stagedURLs)
            if let output { try capture(host, in: output, name: onLeft ? "staging-merged-left" : "staging-merged-right") }
        }
        try verifyEdgeColumn(onLeft: true)
        try verifyEdgeColumn(onLeft: false)
        try verifyEdgeColumn(onLeft: false, interior: true)
        let fixedContents = model.fixedStagedURLs
        let independent = model.addStagingTab(named: "Independent")!
        let uniqueFile = try document("Independent.txt")
        precondition(model.stageFiles([uniqueFile]))
        settle(host)
        verifyHeaderClick(uniqueFile, title: L("未分组"))
        precondition(model.visibleEntries.map(\.url) == [uniqueFile.standardizedFileURL])
        model.openStagingWorkspace()
        settle(host)
        precondition(model.isFixedStagingSelected && model.stagedURLs == fixedContents)
        precondition(!descendants(host).compactMap { $0 as? HubFileDragBridge.FileDragView }
            .contains { $0.entryURL == uniqueFile && !$0.visibleRect.isEmpty })
        model.selectWorkspace(independent.id)
        settle(host)
        _ = row(uniqueFile)
        do {
            let extra = try document("Other.txt")
            precondition(model.stageFiles([extra]))
            let group = model.createStagingGroup(named: "Delivery", urls: [uniqueFile, extra])!
            settle(host)
            let grip = descendants(host).compactMap { $0 as? HubStagingColumnGrip.GripView }
                .first { $0.card != nil && $0.card?.id == nil }!
            let empty = grip.surface!.placement!.cards[nil]!
            precondition(abs(empty.height - 94) < 1, "The automatic empty inbox should shrink to a compact drop target")
            let inside = CGPoint(x: center(grip).x, y: center(grip).y - 23)
            precondition(router.operation?(inside, [incoming], nil, false) == .copy &&
                         feedback?.title == L("未分组") && feedback?.action == .stageInGroup)
            router.exited?()
            presentation.setFileDragActive(false)
            var columns = model.stagingColumns
            columns.setHeight(167, for: nil)
            columns.setHeight(175, for: group)
            precondition(model.setStagingColumns(columns))
            settle(host)
            precondition(abs(grip.surface!.placement!.cards[nil]!.height - 167) < 1)
            verifyHeaderClick(uniqueFile, title: "Delivery")
            precondition(abs(cardFrame(uniqueFile, title: "Delivery").height - 175) < 1)
            let oldBatch = stack(in: cardFrame(uniqueFile, title: "Delivery")).selectedURLs!
            precondition(oldBatch() == model.visibleStagingBuckets[group]!.map(\.url))
            model.search = "Independent.txt"
            settle(host)
            precondition(oldBatch().isEmpty, "A stale menu or drag must not deliver newly hidden files")
            let filtered = stack(in: cardFrame(uniqueFile, title: "Delivery"))
            precondition(filtered.selectedURLs?() == [uniqueFile.standardizedFileURL])
            filtered.onClick?([])
            precondition(model.selectedIDs == [uniqueFile.standardizedFileURL])
            precondition(model.fixedStagedURLs == fixedContents)
        }
        verifyStackPositions()
        precondition(model.errorMessage == nil)
        print("PASS: legacy rows, safe drops, navigation, card views, masonry, inner scrolling, new groups, card dragging, resizing, edge splits and merges")
    }

    private static func verifyStackPositions() {
        // Mirrors one tall card on the left and two small cards on the right.
        let one = HubStagingSlot(id: nil), two = HubStagingSlot(id: UUID()), three = HubStagingSlot(id: UUID())
        let example = HubStagingPlacement(viewport: CGRect(x: 0, y: 0, width: 760, height: 300),
            cards: [nil: CGRect(x: 14, y: 5, width: 390, height: 218),
                    two.id: CGRect(x: 416, y: 5, width: 330, height: 80),
                    three.id: CGRect(x: 416, y: 97, width: 330, height: 80)],
            slots: [one, two, three], preference: .init(count: 2, widths: [390, 330]))
        precondition(example.insertingColumn(at: .left, moving: one) == nil)
        let movedColumn = example.insertingColumn(at: .right, moving: one)!
        precondition(movedColumn.columns.count == 2 && movedColumn.columns.widths == [330, 390])
        precondition(movedColumn.slots.filter { $0.column == 0 }.map(\.id) == [two.id, three.id] &&
                     movedColumn.slots.filter { $0.column == 1 }.map(\.id) == [one.id],
                     "Moving the sole card carries its column width without taking another card from its neighbours")
        let center = CGPoint(x: 410, y: 110)
        precondition(example.edge(at: center, above: 45) == .between(1))
        precondition(example.insertingColumn(at: .between(1), moving: one) == nil)
        let inner = example.insertingColumn(at: .between(1), moving: two)!
        precondition(inner.columns.widths == [390, 360, 330] && inner.slots.map(\.column) == [0, 1, 2])
        let four = HubStagingSlot(id: UUID(), column: 1)
        let board = HubStagingPlacement(viewport: example.viewport,
            cards: [nil: .zero, two.id: .zero, three.id: .zero, four.id: .zero],
            slots: inner.slots + [four], preference: inner.columns)
        for i in 1...2 {
            let point = CGPoint(x: 14 + board.tracks.offsets[i] - 6, y: 270)
            precondition(board.edge(at: point, above: 45) == .between(i))
            let inserted = board.insertingColumn(at: .between(i), moving: four)!
            precondition(inserted.destination == i && inserted.columns.count == 4 && inserted.slots[i].id == four.id)
            precondition(inserted.slots.filter { $0.id != four.id }.map(\.id) == inner.slots.map(\.id))
        }
        let shifted = board.insertingColumn(at: .between(2), moving: inner.slots[0])!
        precondition(shifted.destination == 1 && shifted.movesColumn && shifted.columns.widths == [360, 390, 330])
        let rightSplit = example.insertingColumn(at: .right, moving: two)!
        precondition(rightSplit.slots.map(\.column) == [0, 1, 2] && rightSplit.columns.widths == [390, 330, 360])
        // Restore a top or bottom card from either edge. The tall left card
        // stays alone, and the right stack recovers its original order.
        for side in [HubStagingPlacement.Edge.left, .right] {
            for picked in [two, three] {
                let split = example.insertingColumn(at: side, moving: picked)!
                let tracks = HubStagingTracks(width: 732, cards: 3, preference: split.columns)
                let frames = Dictionary(uniqueKeysWithValues: split.slots.map { slot in
                    let col = slot.column!
                    return (slot.id, CGRect(x: 14 + tracks.offsets[col], y: 5,
                                            width: tracks.widths[col], height: slot.id == nil ? 218 : 80))
                })
                let detached = HubStagingPlacement(viewport: example.viewport, cards: frames,
                                                    slots: split.slots, preference: split.columns)
                let peer = picked == two ? three : two
                let back = CGPoint(x: frames[peer.id]!.midX, y: picked == two ? 20 : 75)
                let target = detached.target(at: back, moving: split.slots.first { $0.id == picked.id })!
                precondition(target.columns == example.preference && target.proposal.map(\.column) == [0, 1, 1])
                precondition(target.proposal.map(\.id) == example.slots.map(\.id))
            }
        }
        // Vacating the middle column removes only its width and shifts the
        // right track one slot left, without changing the insertion side.
        let middle = HubStagingPlacement(viewport: example.viewport,
            cards: [nil: CGRect(x: 14, y: 5, width: 230, height: 218),
                    two.id: CGRect(x: 256, y: 5, width: 240, height: 80),
                    three.id: CGRect(x: 508, y: 5, width: 238, height: 80)],
            slots: [one, two, three], preference: .init(count: 3, widths: [230, 240, 238]))
        let back = middle.target(at: CGPoint(x: 620, y: 70), moving: two)!
        precondition(back.columns == .init(count: 2, widths: [230, 238]) && back.column == 1)
        precondition(back.proposal.map(\.id) == [one.id, three.id, two.id] && back.proposal.map(\.column) == [0, 1, 1])
        let single = example.target(at: CGPoint(x: 620, y: 200), moving: one)!
        precondition(single.columns == .init(count: 1) && single.proposal.map(\.column) == [0, 0, 0])
    }

    private static func capture(_ host: NSView, in directory: URL, name: String) throws {
        let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent("\(name).png"))
    }

    private static func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private static func settle(_ view: NSView) {
        for _ in 0..<12 { view.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
    }
}
