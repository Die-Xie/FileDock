import AppKit
import SwiftUI

@MainActor private final class TodoDragTestApplication: NSApplication {
    var injected: NSEvent?
    override var currentEvent: NSEvent? { injected ?? super.currentEvent }
}

@main struct TodoInteractionTests {
    @MainActor static func main() async throws {
        let app = TodoDragTestApplication.shared as! TodoDragTestApplication
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FileDock-TodoInteraction-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = HubTodoStore(url: root.appendingPathComponent("tasks.json"))
        let a = store.create(title: "A", tag: nil, deadline: nil)!
        let hidden = store.create(title: "Hidden", tag: nil, deadline: nil)!
        let b = store.create(title: "B", tag: nil, deadline: nil)!
        precondition(store.orderedTasks.map(\.id) == [b, hidden, a])
        precondition(store.reorder(a, relativeTo: b, after: false, visibleIDs: [b, a]))
        precondition(store.orderedTasks.map(\.id) == [a, hidden, b], "Hidden tasks retain their slot")
        precondition(HubTodoStore(url: root.appendingPathComponent("tasks.json")).orderedTasks.map(\.id) == [a, hidden, b])
        precondition(store.undoLastChange() && store.orderedTasks.map(\.id) == [b, hidden, a])
        precondition(store.redoLastChange() && store.orderedTasks.map(\.id) == [a, hidden, b])
        precondition(!store.reorder(a, relativeTo: b, after: false, visibleIDs: [a, b]))
        precondition(!store.reorder(a, relativeTo: b, after: true, visibleIDs: [b, a]), "Reject stale views")
        store.toggleCompletion(b)
        precondition(!store.reorder(a, relativeTo: b, after: true, visibleIDs: [a, b]), "Dragging cannot change completion")
        store.toggleCompletion(b)

        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("Clipboard task\nDetails on another line", forType: .string)
        store.pasteClipboard(into: a, from: board)
        try await wait { store.tasks.count == 4 && !HubImportActivity.isBusy }
        let pasted = store.tasks.first!
        precondition(pasted.title == "Clipboard task" && pasted.note == "Details on another line")
        precondition(store.task(a)?.note == "", "Text creates a task rather than overwriting the expanded task")
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3, pixelsHigh: 2, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        for y in 0..<2 { for x in 0..<3 { bitmap.setColor(NSColor(deviceRed: 0.1, green: 0.4, blue: 0.9, alpha: 1), atX: x, y: y) } }
        let data = bitmap.representation(using: .png, properties: [:])!
        board.clearContents(); board.setData(data, forType: .png)
        store.pasteClipboard(into: a, from: board)
        try await wait { store.task(a)?.attachments.count == 1 && !store.attaching && !HubImportActivity.isBusy }
        let image = store.task(a)!.attachments[0].resolve()!
        precondition(FileManager.default.fileExists(atPath: image.path))
        precondition(store.undoLastChange() && store.task(a)!.attachments.isEmpty)
        precondition(store.redoLastChange() && store.task(a)!.attachments.count == 1)
        precondition(FileManager.default.fileExists(atPath: image.path), "Undo only removes the reference")
        store.pasteClipboard(into: nil, from: board)
        try await wait { store.tasks.count == 5 && !store.attaching && !HubImportActivity.isBusy }
        precondition(store.tasks.first?.attachments.count == 1)
        print("PASS: persistent filtered ordering, undo/redo, stale/completion guards, real clipboard text and PNG paste, permanent image references")

        let model = HubModel(storageURL: root.appendingPathComponent("config.json"), monitor: false)
        model.setTodoShortcutVisible(true)
        let nativeStore = HubTodoStore(url: root.appendingPathComponent("native.json"))
        let ids = (1...3).map { nativeStore.create(title: "Task \($0)", tag: nil, deadline: nil)! }.reversed().map { $0 }
        let presentation = HubPresentationState(); presentation.previewVisible = true
        let host = NSHostingView(rootView: HubView(model: model, presentation: presentation, music: HubQQMusicController(),
            onSettings: {}, onClose: {}, todos: nativeStore))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 720, height: 500), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        defer { window.contentView = nil; window.close() }
        settle(host)
        let sources = descendants(host).compactMap { $0 as? HubWorkspaceDragBridge.WorkspaceDragView }.filter { $0.domain == .todo }
        let receiver = descendants(host).compactMap { $0 as? HubShortcutReorderDropBridge.DestinationView }.first { $0.domain == .todo }!
        precondition(sources.count == 3 && receiver.frames.count == 3)
        let source = sources.first { $0.workspaceID == ids.last! }!
        let center = source.convert(CGPoint(x: source.bounds.midX, y: source.bounds.midY), to: nil)
        app.injected = NSEvent.mouseEvent(with: .leftMouseDown, location: center, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
        let rootPoint = host.superview?.convert(center, from: nil) ?? host.convert(center, from: nil)
        precondition(host.hitTest(rootPoint) === source, "Actual task title must receive a drag-start mouse down")
        app.injected = nil
        let dragBoard = NSPasteboard.withUniqueName()
        defer { dragBoard.releaseGlobally() }
        let payload = HubWorkspaceDragPayload(id: UUID(), workspaceID: ids.last!, domain: .todo)
        dragBoard.writeObjects([HubWorkspaceDragData.pasteboardItem(for: payload)])
        HubWorkspaceDragState.begin(payload, source: source)
        HubWorkspaceDragState.bind(pasteboard: dragBoard, source: source, for: payload.id)
        defer { HubWorkspaceDragState.end(payload.id, source: source) }
        let info = TodoReorderInfo(board: dragBoard, source: source)
        info.draggingDestinationWindow = window
        let first = receiver.frames[ids.first!]!
        info.draggingLocation = receiver.convert(CGPoint(x: first.midX, y: first.minY + 1), to: nil)
        precondition(receiver.draggingEntered(info) == .move)
        precondition(receiver.insertion?.marker.height == 2 && (receiver.insertion?.marker.width ?? 0) > 200)
        precondition(receiver.prepareForDragOperation(info) && receiver.performDragOperation(info))
        precondition(nativeStore.orderedTasks.first?.id == ids.last!)
        HubWorkspaceDragState.end(payload.id, source: source)
        precondition(receiver.insertion == nil)
        settle(host)
        let lastPayload = HubWorkspaceDragPayload(id: UUID(), workspaceID: ids.last!, domain: .todo)
        dragBoard.clearContents()
        dragBoard.writeObjects([HubWorkspaceDragData.pasteboardItem(for: lastPayload)])
        HubWorkspaceDragState.begin(lastPayload, source: source)
        HubWorkspaceDragState.bind(pasteboard: dragBoard, source: source, for: lastPayload.id)
        let last = receiver.frames[ids[1]]!
        info.draggingLocation = receiver.convert(CGPoint(x: last.midX, y: last.maxY + 8), to: nil)
        precondition(receiver.draggingEntered(info) == .move, "The gap after the last row accepts sorting")
        precondition(receiver.insertion?.after == true && receiver.insertion?.marker.height == 2)
        precondition(receiver.prepareForDragOperation(info) && receiver.performDragOperation(info))
        precondition(nativeStore.orderedTasks.map(\.id) == ids)
        HubWorkspaceDragState.end(lastPayload.id, source: source)
        precondition(receiver.insertion == nil)
        settle(host)
        let scheduled = ids.last!
        let timed = HubTodoDeadline(Date(), timed: true)
        precondition(nativeStore.setDeadline(scheduled, timed, reminderLead: 10))
        nativeStore.period = .today
        settle(host)
        let row = descendants(host).compactMap { $0 as? HubWorkspaceDragBridge.WorkspaceDragView }.first { $0.workspaceID == scheduled }!
        let datePayload = HubWorkspaceDragPayload(id: UUID(), workspaceID: scheduled, domain: .todo)
        dragBoard.clearContents()
        dragBoard.writeObjects([HubWorkspaceDragData.pasteboardItem(for: datePayload)])
        HubWorkspaceDragState.begin(datePayload, source: row)
        HubWorkspaceDragState.bind(pasteboard: dragBoard, source: row, for: datePayload.id)
        settle(host)
        let dateInfo = TodoReorderInfo(board: dragBoard, source: row)
        dateInfo.draggingDestinationWindow = window
        let targets = descendants(host).compactMap { $0 as? HubTodoDateDrop.DateView }
        precondition(targets.count == 3)
        let tomorrow = targets.first { $0.destination?.period == .upcoming }!
        let datePoint = tomorrow.convert(CGPoint(x: tomorrow.bounds.midX, y: tomorrow.bounds.midY), to: nil)
        dateInfo.draggingLocation = datePoint
        let hit = host.superview?.convert(datePoint, from: nil) ?? host.convert(datePoint, from: nil)
        precondition(host.hitTest(hit) === tomorrow, "The date control should accept a dragged task")
        precondition(tomorrow.draggingEntered(dateInfo) == .move)
        tomorrow.draggingExited(dateInfo)
        precondition(nativeStore.task(scheduled)?.deadline == timed, "Hover alone never reschedules")
        precondition(tomorrow.prepareForDragOperation(dateInfo) && tomorrow.performDragOperation(dateInfo))
        HubWorkspaceDragState.end(datePayload.id, source: row)
        settle(host)
        var expected = HubTodoPeriod.upcoming.defaultDeadline(now: Date())
        expected?.minuteOfDay = timed.minuteOfDay
        precondition(nativeStore.task(scheduled)?.deadline == expected && nativeStore.task(scheduled)?.reminderLead == 10)
        precondition(nativeStore.period == .upcoming && !descendants(host).contains { $0 is HubTodoDateDrop.DateView })
        precondition(HubTodoPeriod.all.reschedule(scheduled, in: nativeStore, now: Date()))
        precondition(nativeStore.task(scheduled)?.deadline == nil && nativeStore.task(scheduled)?.reminderLead == nil)
        precondition(nativeStore.period == .all)
        precondition(nativeStore.undoLastChange() && nativeStore.task(scheduled)?.deadline == expected)
        precondition(nativeStore.undoLastChange() && nativeStore.task(scheduled)?.deadline == timed)
        print("PASS: native date drag, cancelled hover, reminder retention, visibility and undo")
        print("PASS: native task-title hit routing, vertical first/last-position insertion guides, authenticated drop and cleanup")
    }
    @MainActor static func wait(_ ready: () -> Bool) async throws {
        for _ in 0..<800 { if ready() { return }; try await Task.sleep(nanoseconds: 10_000_000) }
        preconditionFailure("Async clipboard operation did not settle")
    }
    @MainActor static func settle(_ view: NSView) {
        for _ in 0..<5 { view.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.04)) }
    }
    @MainActor static func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
}
@MainActor private final class TodoReorderInfo: NSObject, NSDraggingInfo {
    var draggingDestinationWindow: NSWindow?
    var draggingSourceOperationMask: NSDragOperation = .move
    var draggingLocation = NSPoint.zero
    var draggedImageLocation = NSPoint.zero
    nonisolated var draggedImage: NSImage? { nil }
    let draggingPasteboard: NSPasteboard
    var draggingSource: Any?
    var draggingSequenceNumber = 1
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    init(board: NSPasteboard, source: AnyObject) { draggingPasteboard = board; draggingSource = source }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    nonisolated override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}
