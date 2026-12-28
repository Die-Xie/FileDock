import AppKit
import SwiftUI

@MainActor private final class TodoAttachmentApplication: NSApplication {
    var injected: NSEvent?
    override var currentEvent: NSEvent? { injected ?? super.currentEvent }
}

@main struct TodoAttachmentActionsTests {
    @MainActor static func main() async throws {
        let app = TodoAttachmentApplication.shared as! TodoAttachmentApplication
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("FileDock-AttachmentActions-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appendingPathComponent("original.txt"), second = root.appendingPathComponent("second.txt")
        try Data("first".utf8).write(to: original); try Data("second".utf8).write(to: second)
        let model = HubModel(storageURL: root.appendingPathComponent("config.json"), monitor: false)
        model.setTodoShortcutVisible(true)
        let store = HubTodoStore(url: root.appendingPathComponent("tasks.json"))
        let id = store.create(title: "Attachments", tag: nil, deadline: nil)!
        precondition(store.attach([original, second], to: id))
        try await wait { !store.attaching }
        let history = HubOperationHistory(model: model, todos: store)
        let presentation = HubPresentationState(); presentation.previewVisible = true
        let host = NSHostingView(rootView: HubView(model: model, presentation: presentation, music: HubQQMusicController(), onSettings: {}, onClose: {}, todos: store))
        let window = NSWindow(contentRect: CGRect(x: -5000, y: -5000, width: 850, height: 650), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        defer { window.contentView = nil; window.close() }
        settle(host)
        let row = descendants(host).compactMap { $0 as? HubWorkspaceDragBridge.WorkspaceDragView }.first { $0.domain == .todo && $0.workspaceID == id }!
        func collapsedStack() -> HubFileDragBridge.FileDragView? {
            descendants(host).compactMap { $0 as? HubFileDragBridge.FileDragView }.first {
                $0.isFileStack && $0.dragContext.workspaceID == HubShortcutItem.todo.dragID
            }
        }
        guard let stack = collapsedStack() else { preconditionFailure("Missing collapsed attachment drag handle") }
        let stackFrame = host.convert(stack.bounds, from: stack)
        let rowFrame = host.convert(row.bounds, from: row)
        precondition(stackFrame.width >= 28 && stackFrame.height >= 20 && stackFrame.minX > rowFrame.minX + 40)
        precondition(stackFrame.maxX < rowFrame.maxX && rowFrame.contains(CGPoint(x: stackFrame.midX, y: stackFrame.midY)))
        precondition(stack.selectedURLs?().map { $0.resolvingSymlinksInPath() } == [original, second])
        func mouse(_ type: NSEvent.EventType) -> NSEvent {
            let point = stack.convert(CGPoint(x: stack.bounds.midX, y: stack.bounds.midY), to: nil)
            return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        let down = mouse(.leftMouseDown)
        app.injected = down
        let hit = host.superview?.convert(down.locationInWindow, from: nil) ?? host.convert(down.locationInWindow, from: nil)
        precondition(host.hitTest(hit) === stack, "The paperclip must win over the row reorder handle")
        app.injected = nil
        var lookups = 0
        let resolver = stack.selectedURLs
        stack.selectedURLs = { lookups += 1; return resolver?() ?? [] }
        stack.mouseDown(with: down)
        stack.mouseUp(with: mouse(.leftMouseUp))
        precondition(lookups == 0, "Clicking the summary never resolves an entire batch")
        settle(host)
        precondition(collapsedStack() == nil, "The expanded editor owns individual attachment drags")
        try await wait { descendants(host).compactMap { $0 as? HubFileDragBridge.FileDragView }.contains { $0.entryURL.resolvingSymlinksInPath() == original } }
        let fileViews = descendants(host).compactMap { $0 as? HubFileDragBridge.FileDragView }
        let file = fileViews.first { $0.entryURL.resolvingSymlinksInPath() == original }!
        file.onClick?([]); settle(host)
        precondition(store.selectedAttachmentURLs.map { $0.resolvingSymlinksInPath() } == [original])
        func key(_ code: UInt16, _ chars: String, _ flags: NSEvent.ModifierFlags = []) -> Bool {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
            return descendants(host).compactMap { $0 as? HubKeyMonitor.KeyboardView }.contains { $0.route(event) == nil }
        }
        precondition(key(36, "\r")); settle(host)
        let editor = descendants(host).compactMap { $0 as? HubInlineFileNameEditor.NameField }.first!
        editor.stringValue = "renamed.txt"
        editor.onCommit?("renamed.txt")
        try await wait { model.fileOperationsInProgress == 0 }
        settle(host)
        let renamed = root.appendingPathComponent("renamed.txt")
        precondition(FileManager.default.fileExists(atPath: renamed.path) && !FileManager.default.fileExists(atPath: original.path))
        precondition(store.task(id)!.attachments[0].resolve()?.resolvingSymlinksInPath() == renamed, "The attachment follows its real file")
        precondition(history.perform(redo: false)); try await wait { !model.historyBusy }
        precondition(store.task(id)!.attachments[0].resolve()?.resolvingSymlinksInPath() == original)
        precondition(history.perform(redo: true)); try await wait { !model.historyBusy }
        precondition(store.task(id)!.attachments[0].resolve()?.resolvingSymlinksInPath() == renamed)
        window.makeFirstResponder(nil); settle(host)
        precondition(key(0, "a", .command)); settle(host)
        precondition(Set(store.selectedAttachmentURLs.map { $0.resolvingSymlinksInPath() }) == Set([renamed, second]), "Select all stays within the current task's attachments")
        model.performFinderAction(.label(HubFinderLabel.orange.rawValue), urls: store.selectedAttachmentURLs)
        try await wait { model.fileOperationsInProgress == 0 }
        precondition(FileEntry(url: renamed).labelNumber == HubFinderLabel.orange.rawValue)
        precondition(FileEntry(url: second).labelNumber == HubFinderLabel.orange.rawValue)
        precondition(history.perform(redo: false)); try await wait { !model.historyBusy }
        precondition(FileEntry(url: renamed).labelNumber == 0 && FileEntry(url: second).labelNumber == 0)
        precondition(store.task(id)?.attachments.count == 2)
        let title = descendants(host).compactMap { $0 as? HubWorkspaceDragBridge.WorkspaceDragView }.first { $0.domain == .todo && $0.workspaceID == id }!
        title.onSelect?(); settle(host)
        guard let resolve = collapsedStack()?.selectedURLs else { preconditionFailure("Missing re-collapsed attachment handle") }
        try Data("different file".utf8).write(to: original)
        precondition(resolve().map { $0.resolvingSymlinksInPath() } == [renamed, second], "Reused old paths cannot replace a bookmarked file")
        let saved = HubTodoStore(url: root.appendingPathComponent("tasks.json"))
        let links = try await HubSearchIndex.linkedTodos(saved.tasks, files: [renamed, second])
        let matches = try await links.search("")
        precondition(matches.hits.map(\.id) == [.todo(id)] && matches.hits.first?.detail.contains("renamed.txt") == true)
        let unrelated = try await HubSearchIndex.linkedTodos(saved.tasks, files: [original])
        let none = try await unrelated.search("")
        precondition(none.hits.isEmpty, "An unrelated file with a reused name is not linked")
        try FileManager.default.removeItem(at: second)
        precondition(resolve().isEmpty, "An unavailable attachment cancels the entire batch")
        precondition(store.attach([original], to: id, replacing: store.task(id)?.attachments.last?.id))
        try await wait { !store.attaching }
        precondition(resolve().isEmpty, "A press cannot follow a replacement that reused the same attachment ID")
        print("PASS: collapsed attachment stack, click expansion, task reorder handle, renamed, missing and relinked files")
        print("PASS: attachment Enter rename, bookmark continuity, global undo/redo, scoped select-all and batch Finder labels with undo")
    }
    @MainActor static func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    @MainActor static func settle(_ view: NSView) { for _ in 0..<5 { view.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.04)) } }
    @MainActor static func wait(_ ready: () -> Bool) async throws {
        for _ in 0..<800 { if ready() { return }; try await Task.sleep(nanoseconds: 10_000_000) }
        preconditionFailure("Operation did not settle")
    }
}
