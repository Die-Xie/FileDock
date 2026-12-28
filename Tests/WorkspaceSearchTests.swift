import AppKit
import SwiftUI

@main struct WorkspaceSearchTests {
    @MainActor static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).standardizedFileURL
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        func file(_ path: String) throws -> URL {
            let url = root.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(path.utf8).write(to: url)
            return url
        }
        let draft = try file("初稿/main.tex"), revision = try file("修改/main.tex")
        let summary = try file("修改/Résumé.pdf")
        let model = makeTestModel(storageURL: root.appendingPathComponent("state.json"))
        let store = HubTodoStore(url: model.todoStorageURL)
        let task = store.create(title: "Proofread", tag: nil, deadline: nil, attachments: [HubTodoAttachment(url: summary)!])!
        precondition(store.addTag(task, name: "Editorial", color: .green))
        model.setTodoShortcutVisible(true)
        model.openStagingWorkspace()
        precondition(model.stageOnFixedShelf([draft]))
        let project = model.addStagingTab(named: "Conference")!
        let group = model.createStagingGroup(named: "投稿材料", urls: [draft, revision])!
        let places = HubTodoFileLocation.matches(for: draft, in: model)
        precondition(Set(places.map(\.id)) == [project.id, model.stagingWorkspace!.id])
        precondition(places.contains { $0.id == project.id && $0.title.contains("投稿材料") })
        model.search = "not visible"
        let index = try await HubSearchIndex.build(.init(model: model, todos: store))
        let matches = try await index.search("  MAIN.tex  ")
        precondition(matches.hits.count == 2)
        precondition(matches.hits[0].id == .file(workspace: project.id, url: draft))
        precondition(matches.hits[0].detail.contains("初稿") && matches.hits[0].detail.contains("投稿材料"))
        precondition(matches.hits[1].detail.contains("修改"))
        let byGroup = try await index.search("投稿材料")
        precondition(byGroup.hits.first?.id == .group(workspace: project.id, group: group))
        for query in ["Editorial", "proofread", "resume.pdf"] {
            let result = try await index.search(query)
            precondition(result.hits.map(\.id) == [.todo(task)])
        }
        precondition(model.search == "not visible" && model.selectedWorkspaceID == project.id)
        let request = HubSearchFile(workspace: project.id, url: revision)
        let deferred = HubStagingGroupEdit(workspaceID: project.id, urls: [draft])
        precondition(!deferred.isCurrent(in: model), "A filtered-out file cannot be moved by a stale menu")
        model.search = ""
        precondition(deferred.isCurrent(in: model))
        model.openStagingWorkspace()
        precondition(model.stagedURLs.contains(draft) && !deferred.isCurrent(in: model),
                     "A deferred action must not follow a shared file to a different board")
        precondition(request.navigate(in: model) && model.selectedWorkspaceID == project.id)
        let late = request.pending(in: model)
        precondition(late.context == model.selectionContext)
        model.selectedIDs = [draft]
        model.selectedIDs = []
        precondition(late.select(in: model) == nil && model.selectedIDs.isEmpty, "Respect a later deselection")
        model.search = "another query"
        precondition(request.select(in: model) == nil && model.selectedIDs.isEmpty, "Late results respect new user input")
        precondition(request.navigate(in: model))
        precondition(request.select(in: model) == HubStagingReveal(workspace: project.id, group: group))
        precondition(model.selectedIDs == [revision] && model.search.isEmpty)
        let folderOnBoard = revision.deletingLastPathComponent()
        precondition(model.stageFiles([folderOnBoard]))
        let beforeNavigation = request.pending(in: model)
        model.navigate(to: folderOnBoard)
        precondition(!model.isReferenceRoot && model.entries.contains { $0.url.path == revision.path })
        precondition(!deferred.isCurrent(in: model))
        precondition(beforeNavigation.select(in: model) == nil && model.selectedIDs.isEmpty)
        precondition(request.navigate(in: model) && model.isStagingRoot,
                     "A direct reference takes priority over a matching file in a nested directory")
        precondition(request.select(in: model)?.group == group && model.selectedIDs == [revision])
        precondition(model.setProjectArchived(project.id, archived: true))
        precondition(!request.navigate(in: model), "An archived project must be explicitly restored first")
        precondition(!HubTodoFileLocation.matches(for: draft, in: model).contains { $0.id == project.id })
        model.setStagingEnabled(false)
        model.setTodoShortcutVisible(false)
        let folder = model.addWorkspace(name: "Review", mode: .folder, urls: [summary.deletingLastPathComponent()])!
        model.selectWorkspace(folder.id)
        let other = try await HubSearchIndex.build(.init(model: model, todos: store))
        let archived = try await other.search("Conference")
        precondition(archived.hits.first?.archived == true && archived.hits.first?.id == .workspace(project.id))
        let remaining = try await other.search("main.tex")
        precondition(remaining.hits.map(\.id) == [.file(workspace: folder.id, url: revision)])
        let disabled = try await other.search("proofread")
        precondition(disabled.hits.isEmpty)
        let liveFile = HubSearchFile(workspace: folder.id, url: revision)
        precondition(liveFile.navigate(in: model))
        precondition(liveFile.select(in: model) == nil && model.selectedIDs == [revision])
        precondition(model.visibleEntries.map(\.url) == [revision], "Focus a live directory without opening the file")

        // The highest-ranked match can appear after the displayed result limit.
        let paths = (0..<300).map { "/unmounted/search-\($0)" } + ["/unmounted/search"]
        let collection = Workspace(name: "Reference", mode: .references, referencePaths: paths)
        model.workspaces.append(collection)
        let many = try await HubSearchIndex.build(.init(model: model, todos: nil))
        let result = try await many.search("search")
        precondition(result.truncated && result.hits.count == HubSearchIndex.limit && result.hits.first?.title == "search")
        try await testInput(model, expected: project.id)
        if ProcessInfo.processInfo.environment["FILEDOCK_TEST_VISIBLE_PANELS"] == "1" {
            try await testPendingShare(root, file: summary, other: draft)
        }
        print("PASS: workspace search scope, duplicate paths, project restoration hints, current entries, task tags and attachments, ranking and keyboard routing")
    }

    @MainActor private static func testInput(_ model: HubModel, expected: UUID) async throws {
        var choices: [HubSearchTarget] = []
        var closed = false
        let host = NSHostingView(rootView: HubWorkspaceSearch(model: model, todos: nil,
            onChoose: { choices.append($0) }, onDismiss: { closed = true }))
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 520, height: 350), styleMask: .borderless, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        defer { panel.contentView = nil; panel.close() }
        host.layoutSubtreeIfNeeded()
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let field = descendants(host).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "filedock.workspace-search" }!
        let editor = NSTextView()
        func invoke(_ command: String) {
            precondition(field.delegate?.control?(field, textView: editor, doCommandBy: NSSelectorFromString(command)) == true)
        }
        field.stringValue = "Conference"
        field.delegate?.controlTextDidChange?(.init(name: NSControl.textDidChangeNotification, object: field))
        invoke("insertNewline:")
        for _ in 0..<150 where choices.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        precondition(choices == [.workspace(expected)], "A quick Return must never commit the previous query")
        choices.removeAll()
        field.stringValue = "search"
        field.delegate?.controlTextDidChange?(.init(name: NSControl.textDidChangeNotification, object: field))
        invoke("insertNewline:")
        for _ in 0..<150 where choices.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        invoke("moveDown:")
        invoke("insertNewline:")
        invoke("moveUp:")
        invoke("insertNewline:")
        let names = choices.compactMap { target -> String? in
            if case let .file(_, url) = target { return url.lastPathComponent }
            return nil
        }
        precondition(names == ["search", "search-0", "search"])
        invoke("cancelOperation:")
        precondition(closed)
    }

    // Exercise the actual shortcut callbacks with a controlled slow load. The
    // fixture has no app delegate or sharing service and never sends a file.
    @MainActor private final class HeldLoader: HubDirectoryLoading {
        var hold = false
        var resume: (() -> Void)?
        func load(id: UUID, request: HubDirectoryRequest, completion: @escaping (Result<HubDirectorySnapshot, Error>) -> Void) {
            let done = { completion(Result { try HubDirectoryLoader.readSnapshot(request) }) }
            if hold && !request.references.isEmpty { resume = done }
            else { done() }
        }
        func cancel(id: UUID) { resume = nil }
    }

    @MainActor private final class ShareProbe: NSObject {
        var batches: [[URL]] = []
        @objc func receive(_ note: Notification) { batches.append(note.userInfo?["urls"] as? [URL] ?? []) }
    }

    @MainActor private static func testPendingShare(_ root: URL, file: URL, other: URL) async throws {
        let loader = HeldLoader()
        let model = HubModel(storageURL: root.appendingPathComponent("slow.json"), monitor: false, directoryLoader: loader)
        model.settings.airDropEnabled = true
        model.openStagingWorkspace()
        let project = model.addStagingTab(named: "Conference")!
        precondition(model.stageFiles([file, other]))
        model.openStagingWorkspace()
        let probe = ShareProbe()
        NotificationCenter.default.addObserver(probe, selector: #selector(ShareProbe.receive(_:)),
                                                name: Notification.Name("HubAirDropFiles"), object: nil)
        defer { NotificationCenter.default.removeObserver(probe) }
        let presentation = HubPresentationState()
        presentation.previewVisible = true
        let host = NSHostingView(rootView: HubView(model: model, presentation: presentation,
            music: HubQQMusicController(), onSettings: {}, onClose: {}))
        let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 910, height: 410),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.alphaValue = 0
        window.orderBack(nil)
        defer { window.contentView = nil; window.close() }
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        func settle(line: Int = #line, until ready: () -> Bool) async throws {
            for _ in 0..<150 {
                host.layoutSubtreeIfNeeded()
                if ready() { return }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            preconditionFailure("Timed out waiting for native search UI at call \(line)")
        }
        func activateAirDrop() {
            let buttons = descendants(host).compactMap { $0 as? HubWorkspaceDragBridge.WorkspaceDragView }
            let button = buttons.first { $0.workspaceID == HubShortcutItem.airDrop.dragID }!
            button.onSelect!()
        }
        try await settle { descendants(host).contains { $0 is HubKeyMonitor.KeyboardView } }
        loader.hold = true
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: "k", charactersIgnoringModifiers: "k", isARepeat: false, keyCode: 40)!
        let monitors = descendants(host).compactMap { $0 as? HubKeyMonitor.KeyboardView }
        precondition(monitors.allSatisfy { $0.route(event) != nil }, "Search must not bind Command-K")
        // Press the magnifying glass immediately to the left of the local filter.
        let filter = descendants(host).compactMap { $0 as? NSTextField }.first { $0.placeholderString == L("搜索暂存区") }!
        let box = filter.convert(filter.bounds, to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let click = NSEvent.mouseEvent(with: type, location: NSPoint(x: box.minX - 12, y: box.midY),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            window.sendEvent(click)
        }
        var input: NSTextField?
        try await settle {
            guard let view = window.attachedSheet?.contentView else { return false }
            input = descendants(view).compactMap { $0 as? NSTextField }.first {
                $0.accessibilityIdentifier() == "filedock.workspace-search"
            }
            return input?.delegate != nil
        }
        let field = input!
        field.stringValue = file.lastPathComponent
        field.delegate?.controlTextDidChange?(.init(name: NSControl.textDidChangeNotification, object: field))
        precondition(field.delegate?.control?(field, textView: NSTextView(), doCommandBy: NSSelectorFromString("insertNewline:")) == true)
        try await settle { model.selectedWorkspaceID == project.id && loader.resume != nil }
        precondition(model.directoryLoading && model.selectedIDs.isEmpty && model.stagedURLs.count == 2)
        activateAirDrop()
        try await Task.sleep(nanoseconds: 100_000_000)
        precondition(probe.batches.isEmpty, "Locating one file must not share the entire project")
        loader.hold = false
        loader.resume?()
        try await settle { model.selectedIDs == [file] }
        activateAirDrop()
        try await settle { !probe.batches.isEmpty }
        precondition(probe.batches == [[file]])
        print("PASS: slow search blocks AirDrop until only the requested file is selected")
    }
}
