import AppKit
import SwiftUI

@MainActor private final class FolderTabLoader: HubDirectoryLoading {
    func load(id: UUID, request: HubDirectoryRequest, completion: @escaping (Result<HubDirectorySnapshot, Error>) -> Void) {
        completion(.success(.init(entries: [], canonicalDirectoryPath: request.directory?.path)))
    }
    func cancel(id: UUID) {}
}
@MainActor private final class FolderTabInfo: NSObject, NSDraggingInfo {
    var draggingDestinationWindow: NSWindow?
    var draggingSourceOperationMask: NSDragOperation = [.move, .copy]
    var draggingLocation = NSPoint.zero
    var draggedImageLocation = NSPoint.zero
    nonisolated var draggedImage: NSImage? { nil }
    let draggingPasteboard: NSPasteboard
    var draggingSource: Any?
    var draggingSequenceNumber = 1
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    init(board: NSPasteboard, source: Any?) { draggingPasteboard = board; draggingSource = source }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    nonisolated override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

@MainActor private final class TodoTestWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@main struct FolderTabNativeTests {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("FileDock-FolderTab-Native-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let incoming = root.appendingPathComponent("New Folder", isDirectory: true)
        try fm.createDirectory(at: incoming, withIntermediateDirectories: true)
        let child = incoming.appendingPathComponent("unchanged.svg")
        try Data("<svg/>".utf8).write(to: child)
        let sibling = incoming.appendingPathComponent("second.txt")
        let siblingBytes = Data("second file".utf8)
        try siblingBytes.write(to: sibling)
        for split in [false, true] {
            for local in [false, true] {
                let model = HubModel(storageURL: root.appendingPathComponent("config-\(split)-\(local).json"), directoryLoader: FolderTabLoader())
                let a = Workspace(name: "Left", mode: .folder, rootPath: root.path)
                let b = Workspace(name: "Right", mode: .folder, rootPath: root.path)
                model.workspaces = [a, b]
                model.settings.language = local ? "zh-Hans" : "en"
                model.settings.backgroundTheme = "solid"
                model.settings.appearance = "dark"
                model.settings.qqMusicEnabled = true
                model.selectWorkspace(a.id)
                let presentation = HubPresentationState()
                presentation.previewVisible = true
                presentation.header = .init(embedded: split, exclusionWidth: split ? 200 : 0, topInset: split ? 32 : 0, split: split)
                let music = HubQQMusicController() // Disabled: no real player reads or permissions.
                let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 450), styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: .darkAqua)
                let host = NSHostingView(rootView: HubView(model: model, presentation: presentation, music: music, onSettings: {}, onClose: {}))
                window.contentView = host
                settle(host)
                let receivers = descendants(host).compactMap { $0 as? HubNativeFileDropBridge.DestinationView }
                precondition(receivers.count == 1, "Tab creation and transfers share the sole native file receiver")
                let native = receivers[0]
                let views = descendants(host).compactMap { $0 as? HubWorkspaceDragBridge.WorkspaceDragView }
                let left = views.first { $0.workspaceID == a.id }!
                let right = views.first { $0.workspaceID == b.id }!
                let leftFrame = native.convert(left.bounds, from: left)
                let rightFrame = native.convert(right.bounds, from: right)
                let gap = CGPoint(x: (leftFrame.maxX + rightFrame.minX) / 2, y: leftFrame.midY)
                let center = CGPoint(x: rightFrame.midX, y: rightFrame.midY)
                for domain in [HubWorkspaceDragDomain.workspace, .shortcut] {
                    guard let privateSource = views.first(where: { $0.domain == domain }) else { preconditionFailure("Missing private drag domain") }
                    let privateDrag = HubWorkspaceDragPayload(id: UUID(), workspaceID: privateSource.workspaceID, domain: domain)
                    HubWorkspaceDragState.begin(privateDrag, source: privateSource)
                    settle(host)
                    precondition(native.hitTest(CGPoint(x: native.bounds.midX, y: native.bounds.midY)) == nil,
                                 "The top file receiver must yield to private tab and shortcut reorders")
                    let privateTargets = descendants(host).compactMap { $0 as? HubShortcutReorderDropBridge.DestinationView }
                        .filter { $0.registeredDraggedTypes.contains(hubWorkspaceDragType) }
                    precondition(!privateTargets.isEmpty && privateTargets.allSatisfy { $0.domain == domain },
                                 "Only the active private reorder domain may register its UTI")
                    HubWorkspaceDragState.end(privateDrag.id, source: privateSource)
                    settle(host)
                }
                let board = NSPasteboard.withUniqueName(), source = HubFileDragBridge.FileDragView(frame: .zero), session = UUID()
                let payload = HubFileDragPayload(id: session, context: .init(workspaceID: a.id, directory: root), urls: [incoming], folderURLs: [incoming])
                // The local marker stands in for a held mouse for native hit
                // testing. Finder-style inputs below have no private URL token.
                HubFileDragState.begin(payload, source: source)
                if local {
                    board.writeObjects([HubFileDragData.pasteboardItem(for: incoming, sessionID: session)])
                    HubFileDragState.bind(pasteboard: board, for: session)
                } else { board.writeObjects([incoming as NSURL]) }
                let info = FolderTabInfo(board: board, source: local ? source : nil)
                info.draggingDestinationWindow = window
                info.draggingLocation = native.convert(center, to: nil)
                precondition(!native.draggingEntered(info).isEmpty, "Existing tab centers must still accept ordinary file drops")
                info.draggingLocation = native.convert(gap, to: nil)
                precondition(native.draggingUpdated(info) == .copy, "Creating a folder tab must not advertise a source move")
                settle(host)
                let hitPoint = host.superview?.convert(gap, from: native) ?? host.convert(gap, from: native)
                precondition(host.hitTest(hitPoint) === native,
                             "The unified native receiver must own gap drops over actual SwiftUI tabs")
                precondition(model.workspaces.count == 2 && model.fileOperationsInProgress == 0,
                             "Hover only displays guidance; no metadata preparation or tab creation starts")
                try await Task.sleep(nanoseconds: 200_000_000)
                precondition(model.selectedWorkspaceID == a.id, "Entering an insertion gap cancels the old spring-loading timer")
                if split {
                    precondition(!native.contains(CGPoint(x: native.bounds.midX, y: leftFrame.midY)),
                                 "The physical notch and music exclusion cannot create tabs")
                }
                if let folder = ProcessInfo.processInfo.environment["FILEDOCK_FOLDER_TAB_CAPTURE_DIR"] {
                    try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
                    let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder)
                        .appendingPathComponent("new-tab-\(split)-\(local).png"))
                }
                precondition(native.prepareForDragOperation(info) && native.performDragOperation(info))
                for _ in 0..<400 {
                    if model.fileOperationsInProgress == 0 { break }
                    try await Task.sleep(nanoseconds: 5_000_000)
                }
                precondition(model.fileOperationsInProgress == 0 && model.errorMessage == nil)
                precondition(model.tabWorkspaces.count == 3 && model.tabWorkspaces[1].rootPath == incoming.path)
                precondition(model.selectedWorkspaceID == model.tabWorkspaces[1].id)
                precondition(descendants(host).contains { $0 === native }, "The native destination survives tab insertion and selection")
                precondition(fm.fileExists(atPath: child.path))
                HubFileDragState.end(session); board.releaseGlobally()
                // The current directory is now the created tab and its loader
                // has no source entry. Preserve captured file kind nonetheless.
                let fileBoard = NSPasteboard.withUniqueName(), fileSession = UUID()
                let filePayload = HubFileDragPayload(id: fileSession, context: .init(workspaceID: a.id, directory: root),
                    urls: [child], folderURLs: [])
                HubFileDragState.begin(filePayload, source: source)
                fileBoard.writeObjects([HubFileDragData.pasteboardItem(for: child, sessionID: fileSession)])
                HubFileDragState.bind(pasteboard: fileBoard, for: fileSession)
                settle(host)
                let currentRight = descendants(host).compactMap { $0 as? HubWorkspaceDragBridge.WorkspaceDragView }.first { $0.workspaceID == b.id }!
                let edge = native.convert(currentRight.bounds, from: currentRight)
                let fileInfo = FolderTabInfo(board: fileBoard, source: source)
                fileInfo.draggingDestinationWindow = window
                fileInfo.draggingLocation = native.convert(CGPoint(x: edge.minX + 2, y: edge.midY), to: nil)
                precondition(native.draggingEntered(fileInfo) == .move,
                    "A local file at a tab edge after navigation remains a file transfer, never a create-tab operation")
                precondition(model.fileOperationsInProgress == 0 && model.tabWorkspaces.count == 3)
                native.draggingExited(fileInfo)
                let batchSource = HubFileDragBridge.FileDragView(frame: .zero)
                batchSource.entryURL = child
                batchSource.isFileStack = true
                batchSource.sourceTodoID = split ? UUID() : nil
                batchSource.dragContext = .init(workspaceID: split ? HubShortcutItem.todo.dragID : UUID(), directory: nil)
                let stack = batchSource.dragPayload(for: [child, sibling])
                precondition(stack.copyOnly && stack.urls == [child, sibling])
                precondition(native.operation?(CGPoint(x: edge.midX, y: edge.midY), stack.urls, stack, false) == .copy,
                             "Staging and task stacks must preserve originals even if a destination suggests moving")
                fileInfo.draggingSourceOperationMask = .copy
                fileInfo.draggingLocation = native.convert(CGPoint(x: edge.midX, y: edge.midY), to: nil)
                precondition(native.draggingEntered(fileInfo) == .copy)
                precondition(native.prepareForDragOperation(fileInfo) && native.performDragOperation(fileInfo),
                             "An existing tab center must perform the captured root transfer")
                for _ in 0..<400 where model.fileOperationsInProgress > 0 { try await Task.sleep(nanoseconds: 5_000_000) }
                let copied = root.appendingPathComponent(child.lastPathComponent)
                precondition(model.fileOperationsInProgress == 0 && fm.fileExists(atPath: copied.path))
                let copiedBytes = try Data(contentsOf: copied), sourceBytes = try Data(contentsOf: child)
                precondition(copiedBytes == sourceBytes, "Cross-tab copy preserves SVG bytes")
                try fm.removeItem(at: copied)
                HubFileDragState.end(fileSession); fileBoard.releaseGlobally()
                if local {
                    // Exercise the complete receive path with a permissive mask:
                    // the captured stack must still force a copy.
                    let batchBoard = NSPasteboard.withUniqueName()
                    HubFileDragState.begin(stack, source: batchSource)
                    batchBoard.writeObjects(stack.urls.map { HubFileDragData.pasteboardItem(for: $0, sessionID: stack.id) })
                    HubFileDragState.bind(pasteboard: batchBoard, for: stack.id)
                    settle(host)
                    let batchInfo = FolderTabInfo(board: batchBoard, source: batchSource)
                    batchInfo.numberOfValidItemsForDrop = stack.urls.count
                    batchInfo.draggingDestinationWindow = window
                    let tab = descendants(host).compactMap { $0 as? HubWorkspaceDragBridge.WorkspaceDragView }.first { $0.workspaceID == b.id }!
                    batchInfo.draggingLocation = tab.convert(CGPoint(x: tab.bounds.midX, y: tab.bounds.midY), to: nil)
                    precondition(native.draggingEntered(batchInfo) == .copy && native.prepareForDragOperation(batchInfo))
                    precondition(native.performDragOperation(batchInfo))
                    HubFileDragState.end(stack.id)
                    batchBoard.releaseGlobally()
                    for _ in 0..<400 where model.fileOperationsInProgress > 0 { try await Task.sleep(nanoseconds: 5_000_000) }
                    let after = try Data(contentsOf: child), copy = try Data(contentsOf: copied)
                    precondition(after == sourceBytes && copy == sourceBytes)
                    let copiedSibling = root.appendingPathComponent(sibling.lastPathComponent)
                    let siblingAfter = try Data(contentsOf: sibling), siblingCopy = try Data(contentsOf: copiedSibling)
                    precondition(siblingAfter == siblingBytes && siblingCopy == siblingBytes)
                    try fm.removeItem(at: copied)
                    try fm.removeItem(at: copiedSibling)
                }
                window.contentView = nil; window.close()
            }
        }
        try await testTodoDrops(root, incoming: incoming)
        try await testTodoCreationTargets(root, incoming: child)
        print("PASS: actual HubView tab-gap native routing/guidance, Finder/local URL inputs, center spring cancellation, notch exclusion, copy-only proposals, exact inserted position, unchanged source and stable receiver in floating/embedded layouts")
    }
    @MainActor private static func testTodoCreationTargets(_ root: URL, incoming: URL) async throws {
        let model = HubModel(storageURL: root.appendingPathComponent("todo-targets.json"), directoryLoader: FolderTabLoader())
        model.settings.qqMusicEnabled = false
        model.settings.switchDelay = 0.15
        model.setTodoShortcutVisible(true)
        let store = HubTodoStore(url: model.todoStorageURL)
        let original = store.document
        let presentation = HubPresentationState()
        presentation.previewVisible = true
        var feedback: HubFileDropFeedback?
        let host = NSHostingView(rootView: HubView(model: model, presentation: presentation, music: HubQQMusicController(),
            onSettings: {}, onClose: {}, todos: store, onFileDropFeedbackChanged: { feedback = $0 }))
        let window = TodoTestWindow(contentRect: CGRect(x: 0, y: 0, width: 760, height: 500),
                                    styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally(); window.contentView = nil; window.close() }
        board.writeObjects([incoming as NSURL])
        let info = FolderTabInfo(board: board, source: nil)
        info.draggingDestinationWindow = window
        settle(host)
        let native = descendants(host).compactMap { $0 as? HubNativeFileDropBridge.DestinationView }.first!
        let middle = NSPoint(x: native.bounds.midX, y: native.bounds.midY)
        info.draggingLocation = native.convert(middle, to: nil)
        precondition(native.draggingEntered(info) == .copy && feedback?.action == .todoCreate)
        guard let blank = feedback?.rect, blank.width > native.bounds.width * 0.8, blank.contains(middle) else {
            preconditionFailure("Empty to-do list must expose its blank viewport")
        }
        for point in [NSPoint(x: native.bounds.minX + 2, y: middle.y), NSPoint(x: middle.x, y: blank.maxY + 8)] {
            info.draggingLocation = native.convert(point, to: nil)
            precondition(native.draggingUpdated(info).isEmpty, "Gutters and footer are not creation targets")
        }

        // Locate the real control bounds in either language without relying on text widths.
        var controls: [HubTodoPeriod: NSPoint] = [:]
        for y in stride(from: blank.minY - 4, to: native.bounds.minY, by: -8) {
            for x in stride(from: native.bounds.minX + 12, to: native.bounds.midX, by: 12) {
                let point = NSPoint(x: x, y: y)
                guard native.contains(point), native.operation?(point, [incoming], nil, false) == .copy,
                      let hit = feedback, hit.action == .todoCreate,
                      let period = HubTodoPeriod.allCases.first(where: { $0.creationHint == hit.title }) else { continue }
                controls[period] = NSPoint(x: hit.rect.midX, y: hit.rect.midY)
            }
            if controls.count == HubTodoPeriod.allCases.count { break }
        }
        precondition(controls.count == HubTodoPeriod.allCases.count)
        native.draggingExited(info)
        func enter(_ period: HubTodoPeriod) {
            info.draggingLocation = native.convert(controls[period]!, to: nil)
            precondition(native.draggingEntered(info) == .copy && feedback?.title == period.creationHint)
        }
        enter(.upcoming)
        native.draggingExited(info)
        try await Task.sleep(nanoseconds: 300_000_000)
        precondition(feedback == nil && store.period == .all && store.document == original && !store.attaching,
                     "Exiting before dwell cancels the switch and cannot create a task")
        enter(.today)
        for _ in 0..<100 where store.period != .today { try await Task.sleep(nanoseconds: 10_000_000) }
        settle(host)
        precondition(store.period == .today && store.document == original && !store.attaching,
                     "Hover changes only the period until the file is released")

        func drop(expect period: HubTodoPeriod) async throws {
            let before = store.tasks
            let now = Date()
            precondition(native.prepareForDragOperation(info) && native.performDragOperation(info))
            for _ in 0..<400 where store.attaching { try await Task.sleep(nanoseconds: 5_000_000) }
            guard let created = store.tasks.first else { preconditionFailure("Missing new task") }
            precondition(!store.attaching && store.tasks.dropFirst().elementsEqual(before))
            precondition(created.attachments.map(\.path) == [incoming.path] && store.period == period)
            let calendar = HubTodoDeadline.localCalendar
            let day = calendar.date(byAdding: .day, value: period == .today ? 0 : 1, to: now)!
            precondition(created.deadline == HubTodoDeadline(day, timed: false, calendar: calendar))
            native.draggingEnded(info)
            presentation.setFileDragActive(false)
            settle(host)
        }
        info.draggingLocation = native.convert(middle, to: nil)
        precondition(native.draggingUpdated(info) == .copy && feedback?.rect == blank)
        try await drop(expect: .today)
        for period in [HubTodoPeriod.upcoming, .today] {
            enter(period)
            precondition(store.period != period, "Release before spring loading has switched the filter")
            try await drop(expect: period)
        }
        precondition(store.tasks.count == 3 && FileManager.default.fileExists(atPath: incoming.path))
        print("PASS: blank creation, period hover and cancellation, immediate today/tomorrow drops and unchanged source")
    }
    @MainActor private static func testTodoDrops(_ root: URL, incoming: URL) async throws {
        let model = HubModel(storageURL: root.appendingPathComponent("todo-native.json"), directoryLoader: FolderTabLoader())
        model.settings.language = "zh-Hans"
        model.settings.qqMusicEnabled = false
        model.settings.backgroundTheme = "solid"
        model.settings.appearance = "dark"
        model.setTodoShortcutVisible(true)
        model.selectWorkspace(model.tabWorkspaces[0].id)
        let savedWorkspaces = model.workspaces
        let store = HubTodoStore(url: model.todoStorageURL)
        let date = HubTodoPeriod.today.defaultDeadline(now: Date())
        let task = store.create(title: "整理项目资料", tag: nil, deadline: date)!
        let addedTag = store.addTag(task, name: "工作", color: .blue)
        precondition(addedTag)
        let review = root.appendingPathComponent("设计评审摘要.md")
        let checklist = root.appendingPathComponent("交付清单.txt")
        try Data("synthetic design notes".utf8).write(to: review)
        try Data("synthetic checklist".utf8).write(to: checklist)
        let rich = HubTodoDraft(title: "发送设计初稿", note: "和产品团队确认交付范围和评审人",
                                deadline: HubTodoDeadline(Date(), timed: true), reminderLead: 10,
                                tagIDs: [store.tags[0].id],
                                newTags: [HubTodoTag(name: "设计", color: .purple), HubTodoTag(name: "评审", color: .orange)],
                                files: [review, checklist])
        let richID = await store.create(rich)
        precondition(richID != nil)
        _ = store.edit(task, title: "整理项目资料", note: "\n汇总会议记录和预算，周会前准备完成。")
        let nextTask = store.create(title: "预约体检", tag: nil, deadline: nil)!
        let presentation = HubPresentationState()
        presentation.previewVisible = true
        presentation.header = .init(embedded: true, exclusionWidth: 186, topInset: 26, split: true)
        let window = TodoTestWindow(contentRect: CGRect(x: 0, y: 0, width: 683, height: 450), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        var feedback: HubFileDropFeedback?
        let host = NSHostingView(rootView: HubView(model: model, presentation: presentation, music: HubQQMusicController(),
            onSettings: {}, onClose: {}, todos: store, onFileDropFeedbackChanged: { feedback = $0 }))
        window.contentView = host
        settle(host)
        let native = descendants(host).compactMap { $0 as? HubNativeFileDropBridge.DestinationView }.first!
        let shortcut = descendants(host).compactMap { $0 as? HubWorkspaceDragBridge.WorkspaceDragView }
            .first { $0.workspaceID == HubShortcutItem.todo.dragID }!
        let shortcutRect = native.convert(shortcut.bounds, from: shortcut)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally(); window.contentView = nil; window.close() }
        board.writeObjects([incoming as NSURL])
        let info = FolderTabInfo(board: board, source: nil)
        info.draggingDestinationWindow = window
        info.draggingLocation = native.convert(NSPoint(x: shortcutRect.midX, y: shortcutRect.midY), to: nil)
        precondition(native.draggingEntered(info) == .copy && feedback?.action == .todoCreate,
                     "Finder folders over the to-do icon must offer task creation without moving")
        try await Task.sleep(nanoseconds: 420_000_000)
        settle(host)
        precondition(model.isTodoWorkspace && store.tasks.count == 3 && model.workspaces == savedWorkspaces,
                     "Dwell switches to To-Do without creating a task, a folder workspace, or changing source files")

        if let folder = ProcessInfo.processInfo.environment["FILEDOCK_TODO_CAPTURE_DIR"] {
            let url = URL(fileURLWithPath: folder)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            native.draggingExited(info)
            presentation.setFileDragActive(false)
            for width in [760, 540] {
                window.setContentSize(NSSize(width: width, height: 450))
                settle(host)
                guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { preconditionFailure("Missing native list render") }
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])!.write(to: url.appendingPathComponent("todo-inline-\(width).png"))
            }
            window.setContentSize(NSSize(width: 683, height: 450))
            settle(host)
        }

        func target(_ action: HubFileDropPlan.Action, title: String? = nil, x: CGFloat? = nil, width: CGFloat? = nil) -> NSPoint? {
            for y in stride(from: native.bounds.minY, to: native.bounds.maxY, by: 2) {
                let point = NSPoint(x: x ?? native.bounds.midX, y: y)
                guard native.contains(point), native.operation?(point, [incoming], nil, false) == .copy,
                      feedback?.action == action, title == nil || feedback?.title == title,
                      width == nil || feedback?.rect.width == width else { continue }
                return point
            }
            return nil
        }
        let row = target(.todoAttach, title: "整理项目资料")!
        let initialFrame = feedback!.rect
        let sameTask = HubFileDragPayload(id: UUID(), context: .init(workspaceID: HubShortcutItem.todo.dragID, directory: nil),
            urls: [incoming], sourceTodoID: task, copyOnly: true)
        precondition(native.operation?(row, [incoming], sameTask, false).isEmpty == true)
        precondition(native.receive?([incoming], sameTask, row, false) == false && !store.attaching)
        info.draggingLocation = native.convert(row, to: nil)
        precondition(native.draggingUpdated(info) == .copy && native.prepareForDragOperation(info))
        precondition(native.performDragOperation(info))
        for _ in 0..<400 where store.attaching { try await Task.sleep(nanoseconds: 5_000_000) }
        precondition(store.task(task)?.attachments.first?.path == incoming.path && model.workspaces == savedWorkspaces)

        settle(host)
        if let folder = ProcessInfo.processInfo.environment["FILEDOCK_TODO_CAPTURE_DIR"] {
            try await Task.sleep(nanoseconds: 150_000_000)
            settle(host)
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder).appendingPathComponent("todo-native.png"))
        }

        precondition(target(.todoAttach, title: "整理项目资料") != nil)
        let expandedFrame = feedback!.rect
        precondition(abs(expandedFrame.minY - initialFrame.minY) < 1 && expandedFrame.height > initialFrame.height + 35,
                     "Attaching a file should reveal details in place without scrolling the existing row")
        native.draggingExited(info)
        presentation.setFileDragActive(false)
        settle(host)
        let attachmentMarquee = descendants(host).compactMap { $0 as? HubMarqueeSelectionBridge.SelectionView }.first!
        precondition(attachmentMarquee.bounds.height >= 120, "The whole attachment section must offer a generous marquee area")
        precondition(attachmentMarquee.bounds.width > 650, "Selection must cover the whole task row, including editor side margins")
        precondition(attachmentMarquee.acceptsBlankPoint(CGPoint(x: 2, y: 45)), "The task left gutter above attachments must begin selection")
        for control in attachmentMarquee.excludedFrames where attachmentMarquee.bounds.contains(CGPoint(x: control.midX, y: control.midY)) {
            precondition(!attachmentMarquee.acceptsBlankPoint(CGPoint(x: control.midX, y: control.midY)), "Task controls must retain their mouse events")
        }
        let blank = CGPoint(x: 2, y: 45)
        precondition(attachmentMarquee.acceptsBlankPoint(blank))
        func sendAttachmentMouse(_ type: NSEvent.EventType, at point: CGPoint) {
            let event = NSEvent.mouseEvent(with: type, location: attachmentMarquee.convert(point, to: nil),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            NSApp.sendEvent(event)
        }
        let end = CGPoint(x: attachmentMarquee.bounds.maxX - 2, y: attachmentMarquee.bounds.maxY - 2)
        sendAttachmentMouse(.leftMouseDown, at: blank)
        sendAttachmentMouse(.leftMouseDragged, at: end)
        precondition(attachmentMarquee.selectionRectangle != nil, "Attachment editor must draw the marquee from native mouse events")
        sendAttachmentMouse(.leftMouseUp, at: end)
        precondition(attachmentMarquee.selectionRectangle == nil)
        store.revealRequest = .init(id: nextTask, scrollToTask: false)
        try await Task.sleep(nanoseconds: 300_000_000)
        settle(host)
        precondition(target(.todoAttach, title: "整理项目资料") != nil)
        let collapsedFrame = feedback!.rect
        precondition(abs(initialFrame.minY - collapsedFrame.minY) < 1 && abs(initialFrame.height - collapsedFrame.height) < 1,
                     "When the previous details close, the title should stay at its original top and row height")
        let rowCenter = NSPoint(x: collapsedFrame.midX, y: collapsedFrame.midY)
        precondition(native.operation?(rowCenter, [incoming], nil, false) == .copy &&
                     feedback?.action == .todoAttach && feedback?.title == "整理项目资料",
                     "Blank-space creation must never obscure existing task rows")
        let creation = target(.todoCreate, x: native.bounds.maxX - 39, width: 42)!
        guard let ball = feedback?.rect else { preconditionFailure("Missing floating action geometry") }
        precondition(ball.width == 42 && ball.height == 42 && creation.x > native.bounds.midX)
        let corner = NSPoint(x: ball.minX + 1, y: ball.minY + 1)
        _ = native.operation?(corner, [incoming], nil, false)
        precondition(feedback?.action != .todoCreate, "The circular action's transparent corners cannot create a task")
        info.draggingLocation = native.convert(NSPoint(x: ball.midX, y: ball.midY), to: nil)
        precondition(native.draggingUpdated(info) == .copy && native.prepareForDragOperation(info))
        precondition(native.performDragOperation(info))
        for _ in 0..<400 where store.attaching { try await Task.sleep(nanoseconds: 5_000_000) }
        precondition(store.tasks.count == 4 && store.tasks.first?.attachments.first?.path == incoming.path)
        precondition(model.workspaces == savedWorkspaces && FileManager.default.fileExists(atPath: incoming.path))
        native.draggingExited(info)
        presentation.setFileDragActive(false)
        settle(host)
        let keyDown = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                        windowNumber: window.windowNumber, context: nil,
                                        characters: "n", charactersIgnoringModifiers: "n", isARepeat: false, keyCode: 45)!
        let opensComposer = descendants(host).compactMap { $0 as? HubKeyMonitor.KeyboardView }
            .contains { $0.handler?(keyDown) == true }
        precondition(opensComposer, "The shortcut must open the same creation form as the add button")
        settle(host)
        if let folder = ProcessInfo.processInfo.environment["FILEDOCK_TODO_CAPTURE_DIR"] {
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder).appendingPathComponent("todo-composer.png"))
        }
        func sendCommand(_ character: String, code: UInt16) -> Bool {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: character,
                charactersIgnoringModifiers: character, isARepeat: false, keyCode: code)!
            return descendants(host).compactMap { $0 as? HubKeyMonitor.KeyboardView }.contains { $0.handler?(event) == true }
        }

        for number in 1...14 {
            _ = store.create(title: "Task \(number)", tag: nil, deadline: nil)
        }
        _ = store.edit(nextTask, title: "预约体检", note: "First line\nSecond line\nThird line\nFourth line")
        store.revealRequest = .init(id: nextTask)
        try await Task.sleep(nanoseconds: 350_000_000)
        settle(host)
        guard let scroll = descendants(host).compactMap({ $0 as? NSScrollView }).max(by: { $0.bounds.height < $1.bounds.height }),
              let document = scroll.documentView else { preconditionFailure("Missing native to-do scroll view") }
        let clip = scroll.contentView
        let bottom = document.isFlipped ? document.bounds.maxY - clip.bounds.height : document.bounds.minY
        clip.scroll(to: CGPoint(x: clip.bounds.minX, y: bottom))
        scroll.reflectScrolledClipView(clip)
        settle(host)
        let bottomOpen = scroll.documentVisibleRect.origin.y
        precondition(sendCommand("a", code: 0))
        try await Task.sleep(nanoseconds: 350_000_000)
        settle(host)
        precondition(abs(bottomOpen - scroll.documentVisibleRect.origin.y) < 2,
                     "Collapsing an editor near the bottom must not move the viewport")

        let top = document.isFlipped ? document.bounds.minY : document.bounds.maxY - clip.bounds.height
        clip.scroll(to: CGPoint(x: clip.bounds.minX, y: top))
        scroll.reflectScrolledClipView(clip)
        settle(host)
        // A stationary drag at the viewport edge should scroll only after a dwell.
        let viewport = native.convert(clip.bounds, from: clip)
        let edge = CGPoint(x: viewport.midX, y: viewport.maxY - 4)
        let scrollStart = scroll.documentVisibleRect.minY
        _ = native.operation?(edge, [incoming], nil, false)
        precondition(abs(scrollStart - scroll.documentVisibleRect.minY) < 1)
        for _ in 0..<8 {
            try await Task.sleep(nanoseconds: 50_000_000)
            _ = native.operation?(edge, [incoming], nil, false)
        }
        precondition(abs(scrollStart - scroll.documentVisibleRect.minY) > 5, "Dragging near the lower edge must scroll")
        native.draggingExited(info)
        presentation.setFileDragActive(false)
        clip.scroll(to: CGPoint(x: clip.bounds.minX, y: top))
        scroll.reflectScrolledClipView(clip)
        settle(host)
        let ids = Set(store.tasks.map(\.id))
        precondition(sendCommand("\r", code: 36))
        precondition(store.tasks.allSatisfy { $0.completedAt != nil },
                     "Marking the selection saves every task immediately")
        settle(host)
        precondition(target(.todoAttach, title: "发送设计初稿") != nil,
                     "The checked row must stay visible at its old position before moving to Completed")
        if let folder = ProcessInfo.processInfo.environment["FILEDOCK_TODO_CAPTURE_DIR"] {
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder).appendingPathComponent("todo-completed-feedback.png"))
        }
        try await Task.sleep(nanoseconds: 970_000_000)
        settle(host)
        precondition(target(.todoAttach) == nil, "Completed rows leave the open section after showing the check")
        if let folder = ProcessInfo.processInfo.environment["FILEDOCK_TODO_CAPTURE_DIR"] {
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder).appendingPathComponent("todo-completed-section.png"))
        }
        native.draggingExited(info)
        presentation.setFileDragActive(false)
        settle(host)
        // Route real clicks through AppKit without moving or using the user's cursor.
        window.setFrameOrigin(.init(x: -5000, y: -5000))
        window.makeKeyAndOrderFront(nil)
        settle(host)
        func click(_ point: CGPoint) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
                window.sendEvent(event)
            }
        }
        let closedHeight = document.bounds.height
        let disclosure = CGPoint(x: 64, y: host.bounds.height - 123)
        info.draggingLocation = disclosure
        let beforeHover = store.document
        precondition(native.draggingEntered(info).isEmpty, "A section header is never a drop destination")
        native.draggingExited(info)
        try await Task.sleep(nanoseconds: 460_000_000)
        precondition(store.document == beforeHover && document.bounds.height == closedHeight)
        _ = native.draggingEntered(info)
        try await Task.sleep(nanoseconds: 700_000_000)
        settle(host)
        precondition(document.bounds.height > closedHeight + 200 && store.document == beforeHover,
                     "Dwelling over Completed reveals rows without changing the task list")
        native.draggingExited(info)
        presentation.setFileDragActive(false)
        click(disclosure)
        try await Task.sleep(nanoseconds: 350_000_000)
        settle(host)
        click(disclosure)
        try await Task.sleep(nanoseconds: 350_000_000)
        settle(host)
        precondition(document.bounds.height > closedHeight + 200, "Expanding Completed reveals its rows")
        click(disclosure)
        try await Task.sleep(nanoseconds: 45_000_000)
        host.layoutSubtreeIfNeeded()
        precondition(document.bounds.height > closedHeight + 200, "Keep the fading rows laid out during close")
        try await Task.sleep(nanoseconds: 330_000_000)
        settle(host)
        precondition(target(.todoAttach) == nil, "Collapsed archive rows cannot receive a file")
        if let folder = ProcessInfo.processInfo.environment["FILEDOCK_TODO_CAPTURE_DIR"] {
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder).appendingPathComponent("todo-footer-undo.png"))
        }
        click(CGPoint(x: host.bounds.width * 0.565, y: 19))
        settle(host)
        precondition(Set(store.tasks.filter { $0.completedAt == nil }.map(\.id)) == ids)
        native.draggingExited(info)
        presentation.setFileDragActive(false)
        settle(host)
        let topTask = store.tasks.first { $0.title == "发送设计初稿" }!
        precondition(sendCommand("a", code: 0))
        settle(host)
        precondition(sendCommand("\r", code: 36))
        precondition(store.setCompletion([topTask.id], completed: false))
        try await Task.sleep(nanoseconds: 930_000_000)
        settle(host)
        precondition(store.task(topTask.id)?.completedAt == nil)
        precondition(target(.todoAttach, title: topTask.title) != nil,
                     "Unchecking before the completion animation must cancel relocation")
        native.draggingExited(info)
        store.revealRequest = .init(id: task, scrollToTask: false)
        try await Task.sleep(nanoseconds: 320_000_000)
        settle(host)
        precondition(store.task(task)?.completedAt != nil)
        let archiveBottom = document.isFlipped ? document.bounds.maxY - clip.bounds.height : document.bounds.minY
        clip.scroll(to: CGPoint(x: clip.bounds.minX, y: archiveBottom))
        scroll.reflectScrolledClipView(clip)
        settle(host)
        if let folder = ProcessInfo.processInfo.environment["FILEDOCK_TODO_CAPTURE_DIR"] {
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder).appendingPathComponent("todo-archived-before-restore.png"))
        }
        let archiveRows = store.tasks.filter { $0.completedAt != nil }
        let visibleArchived = archiveRows.first { target(.todoAttach, title: $0.title) != nil }
        guard let restoring = visibleArchived else { preconditionFailure("No archived rows visible, viewport=\(scroll.documentVisibleRect), document=\(document.bounds)") }
        precondition(target(.todoAttach, title: topTask.title) == nil,
                     "The fixture starts scrolled into archived tasks with the open section off-screen")
        native.draggingExited(info)
        precondition(store.setCompletion([restoring.id], completed: false))
        try await Task.sleep(nanoseconds: 300_000_000)
        settle(host)
        precondition(store.task(restoring.id)?.completedAt == nil && store.task(restoring.id)?.attachments == restoring.attachments)
        precondition(target(.todoAttach, title: restoring.title) != nil && target(.todoAttach, title: topTask.title) != nil,
                     "Reopening an archived task must lead to the newly visible open row with its existing data")
        print("PASS: native to-do drop, scroll preservation, completion, cancel-in-place and restoration into view")
    }

    @MainActor private static func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    @MainActor private static func settle(_ view: NSView) {
        for _ in 0..<4 { view.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
    }
}
