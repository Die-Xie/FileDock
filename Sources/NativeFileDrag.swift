import AppKit
import SwiftUI
import UniformTypeIdentifiers
#if FILEDOCK_DRAG_DIAGNOSTICS
import os

/// Diagnostic builds only: aggregate drag phase/status without paths or names.
@MainActor enum HubDragDiagnostics {
    private static let logger = Logger(subsystem: "local.diexie.filedock", category: "DragTrace")
    private static var last: [String: TimeInterval] = [:]
    static func log(_ phase: String, _ detail: String) {
        let now = ProcessInfo.processInfo.systemUptime
        let key = phase + "|" + detail
        if let previous = last[key], now - previous < 1 { return }
        if last.count > 128 { last.removeAll(keepingCapacity: true) }
        last[key] = now
        logger.notice("phase=\(phase, privacy: .public) status=\(detail, privacy: .public)")
    }
}
#endif

let hubFileDragType = UTType(exportedAs: "com.filedock.replica.file-drag-context")
let hubFileDragDidEnd = Notification.Name("HubFileDragDidEnd")
let hubWindowDragWillBegin = Notification.Name("HubWindowDragWillBegin")

struct HubFileDragContext: Equatable {
    let workspaceID: UUID?
    let directory: URL?

    init(workspaceID: UUID?, directory: URL?) {
        self.workspaceID = workspaceID
        self.directory = directory?.standardizedFileURL
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.workspaceID == rhs.workspaceID && lhs.directory?.path == rhs.directory?.path
    }
}

struct HubFileDragPayload {
    let id: UUID
    let context: HubFileDragContext
    let urls: [URL]
    // Captured with the URL batch before spring navigation replaces the source
    // snapshot. nil means unknown; an empty set means every item is a file.
    let folderURLs: Set<URL>?

    let sourceTodoID: UUID?
    let copyOnly: Bool

    init(id: UUID, context: HubFileDragContext, urls: [URL], folderURLs: Set<URL>? = nil,
         sourceTodoID: UUID? = nil, copyOnly: Bool = false) {
        self.id = id; self.context = context; self.urls = urls
        self.sourceTodoID = sourceTodoID
        self.copyOnly = copyOnly
        self.folderURLs = folderURLs.map { Set($0.map(\.standardizedFileURL)) }
    }
}

enum HubFileDragData {
    static func sourceOperations(for context: NSDraggingContext, canTrash: Bool, isFileStack: Bool = false) -> NSDragOperation {
        // Staging and task stacks can span directories. Protect the originals
        // in FileDock as well as Finder. Reference edits are destination-local.
        if isFileStack { return .copy }
        let regular: NSDragOperation = [.copy, .move, .link]
        return context == .outsideApplication && canTrash ? regular.union(.delete) : regular
    }
    static func takesMouseDown(_ type: NSEvent.EventType, modifiers: NSEvent.ModifierFlags) -> Bool {
        type == .leftMouseDown && !modifiers.contains(.control)
    }

    static func contains(_ point: NSPoint, bounds: NSRect, visibleRect: NSRect) -> Bool {
        // SwiftUI may report the hosting ancestor's clip rect in this view's
        // coordinates. It is not necessarily constrained to the cell itself.
        bounds.intersection(visibleRect).contains(point)
    }

    static func urls(for entry: URL, selection: [URL]) -> [URL] {
        let entry = entry.standardizedFileURL
        let candidates = selection.contains(where: { $0.isFileURL && $0.standardizedFileURL.path == entry.path }) ? selection : [entry]
        var seen = Set<String>()
        return candidates.filter(\.isFileURL).map(\.standardizedFileURL).filter { seen.insert($0.path).inserted }
    }

    static func pasteboardItem(for url: URL, sessionID: UUID) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        // One real URL per pasteboard item supports Finder and other apps,
        // including multiple selected files. No promises or temporary copies.
        item.setString(url.absoluteString, forType: .fileURL)
        item.setString(sessionID.uuidString, forType: NSPasteboard.PasteboardType(hubFileDragType.identifier))
        return item
    }

    static func shouldReorder(_ payload: HubFileDragPayload, in context: HubFileDragContext) -> Bool {
        context.workspaceID != nil && payload.context == context
    }
}

/// Capture the actual dragged URLs and handler before spring navigation can
/// reuse the source cell. Only a successful native delete result invokes it.
@MainActor final class HubFileDragCompletion {
    private let urls: [URL]
    let copyOnly: Bool
    private var onTrash: (([URL]) -> Void)?
    var canTrash: Bool { onTrash != nil }
    init(urls: [URL], copyOnly: Bool = false, onTrash: (([URL]) -> Void)?) {
        self.urls = urls
        self.copyOnly = copyOnly
        self.onTrash = copyOnly ? nil : onTrash
    }
    func finish(operation: NSDragOperation) {
        let action = onTrash
        onTrash = nil
        if operation == .delete { action?(urls) }
    }
    func cancel() { onTrash = nil }
}

@MainActor
enum HubFileDragState {
    private(set) static var current: HubFileDragPayload?
    private static weak var source: AnyObject?
    private static var releasedAt: TimeInterval?
    private static var draggingPasteboard: NSPasteboard?
    private static var pasteboardChangeCount: Int?
    static var isDragging: Bool { current != nil }

    static func begin(_ payload: HubFileDragPayload, source: AnyObject? = nil) {
        self.source = source
        releasedAt = nil
        current = payload
        draggingPasteboard = nil
        pasteboardChangeCount = nil
        #if FILEDOCK_DRAG_DIAGNOSTICS
        HubDragDiagnostics.log("source-begin", "count=\(payload.urls.count) workspace=\(payload.context.workspaceID != nil) folder=\(payload.context.directory != nil)")
        #endif
    }

    /// Bind only the real source session's pasteboard, never the general or a
    /// globally guessed drag pasteboard. The ID also rejects stale callbacks.
    static func bind(pasteboard: NSPasteboard, for id: UUID) {
        guard current?.id == id else { return }
        draggingPasteboard = pasteboard
        pasteboardChangeCount = pasteboard.changeCount
        #if FILEDOCK_DRAG_DIAGNOSTICS
        HubDragDiagnostics.log("source-bind", "items=\(pasteboard.pasteboardItems?.count ?? -1) change=\(pasteboard.changeCount)")
        #endif
    }

    static func end(_ id: UUID) {
        guard current?.id == id else { return }
        #if FILEDOCK_DRAG_DIAGNOSTICS
        HubDragDiagnostics.log("source-end", "active=true")
        #endif
        current = nil
        source = nil
        releasedAt = nil
        draggingPasteboard = nil
        pasteboardChangeCount = nil
        NotificationCenter.default.post(name: hubFileDragDidEnd, object: nil)
    }

    /// AppKit can dismantle the source cell on a spring-loaded tab change.
    /// Recover a missing end callback after release, never during a live drag.
    static func reconcile(mousePressed: Bool, now: TimeInterval) {
        guard let id = current?.id else { return }
        if mousePressed { releasedAt = nil; return }
        guard let releasedAt else { self.releasedAt = now; return }
        if now - releasedAt >= 0.6 {
            HubFileDragBridge.FileDragView.clearAbandoned(id)
            end(id)
        }
    }

    static func localPayload(source: AnyObject?, pasteboard: NSPasteboard) -> HubFileDragPayload? {
        #if FILEDOCK_DRAG_DIAGNOSTICS
        HubDragDiagnostics.log("authentication", "source=\(source != nil && self.source === source) bound=\(draggingPasteboard != nil) board=\(draggingPasteboard?.name == pasteboard.name) change=\(pasteboard.changeCount == pasteboardChangeCount)")
        #endif
        guard let source, self.source === source, draggingPasteboard?.name == pasteboard.name,
              pasteboard.changeCount == pasteboardChangeCount else { return nil }
        return validatedPayload()
    }

    private static func validatedPayload() -> HubFileDragPayload? {
        guard let current, !current.urls.isEmpty, let draggingPasteboard,
              draggingPasteboard.changeCount == pasteboardChangeCount,
              let items = draggingPasteboard.pasteboardItems, items.count == current.urls.count else { return nil }
        let tokenType = NSPasteboard.PasteboardType(hubFileDragType.identifier)
        for (item, expected) in zip(items, current.urls) {
            guard item.string(forType: tokenType) == current.id.uuidString,
                  item.string(forType: .fileURL).flatMap(URL.init(string:))?.standardizedFileURL == expected.standardizedFileURL else { return nil }
        }
        return current
    }

    static func localPayload(for providers: [NSItemProvider]) -> HubFileDragPayload? {
        // SwiftUI filters the custom UTI out of its NSItemProviders. Validate
        // the still-active native session's actual pasteboard instead. A plain
        // file provider alone must never turn an external drop into a reorder.
        guard let current, !current.urls.isEmpty,
              let draggingPasteboard,
              draggingPasteboard.changeCount == pasteboardChangeCount,
              providers.count == current.urls.count,
              providers.allSatisfy({ $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }),
              let items = draggingPasteboard.pasteboardItems,
              items.count == current.urls.count else { return nil }
        let tokenType = NSPasteboard.PasteboardType(hubFileDragType.identifier)
        for (item, expectedURL) in zip(items, current.urls) {
            guard item.string(forType: tokenType) == current.id.uuidString,
                  let text = item.string(forType: .fileURL),
                  let url = URL(string: text), url.isFileURL,
                  url.standardizedFileURL.path == expectedURL.standardizedFileURL.path else { return nil }
        }
        return current
    }
}

/// A native cell responder starts dragging during normal AppKit dispatch.
/// Context menus, scrolling and drop targeting pass through to SwiftUI.
@MainActor
struct HubFileDragBridge: NSViewRepresentable {
    var entryURL: URL
    var context: HubFileDragContext
    var interactionEnabled = true
    var isFileStack = false
    var sourceTodoID: UUID?
    var selectedURLs: @MainActor () -> [URL]
    var folderURLsForDrag: @MainActor ([URL]) -> Set<URL>? = { _ in nil }
    var selectEntry: @MainActor () -> Void
    var onClick: @MainActor (NSEvent.ModifierFlags) -> Void
    var onOpen: @MainActor () -> Void
    var onTrash: (@MainActor ([URL]) -> Void)? = nil

    func makeNSView(context: Context) -> FileDragView {
        let view = FileDragView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: FileDragView, context: Context) {
        view.entryURL = entryURL
        view.dragContext = self.context
        view.interactionEnabled = interactionEnabled
        view.isFileStack = isFileStack
        view.sourceTodoID = sourceTodoID
        if !interactionEnabled { view.cancelPendingInteraction() }
        view.selectedURLs = selectedURLs
        view.folderURLsForDrag = folderURLsForDrag
        view.selectEntry = selectEntry
        view.onClick = onClick
        view.onOpen = onOpen
        view.onTrash = onTrash
    }

    static func dismantleNSView(_ view: FileDragView, coordinator: ()) { view.cancelPendingInteraction() }

    @MainActor
    final class FileDragView: NSView, NSDraggingSource {
        var entryURL = URL(fileURLWithPath: "/")
        var interactionEnabled = true
        var isFileStack = false
        var sourceTodoID: UUID?
        var dragContext = HubFileDragContext(workspaceID: nil, directory: nil)
        var selectedURLs: (@MainActor () -> [URL])?
        var folderURLsForDrag: (@MainActor ([URL]) -> Set<URL>?)?
        var selectEntry: (@MainActor () -> Void)?
        var onClick: (@MainActor (NSEvent.ModifierFlags) -> Void)?
        var onOpen: (@MainActor () -> Void)?
        var onTrash: (@MainActor ([URL]) -> Void)?
        private struct Press {
            enum Source {
                case cell(HubFileDragPayload)
                case deferred(@MainActor () -> [URL], todoID: UUID?, stack: Bool)
            }
            let event: NSEvent
            let entryURL: URL
            let context: HubFileDragContext
            let source: Source
        }
        private var press: Press?
        private var activeID: UUID?
        private var activeSession: NSDraggingSession?
        private var activeCompletion: HubFileDragCompletion?
        private var bypassHitTesting = false
        // Keep the source alive if a successful internal reorder recreates its
        // SwiftUI cell before AppKit sends the dragging-session completion.
        private static var activeSource: FileDragView?

        override var isOpaque: Bool { false }
        override var mouseDownCanMoveWindow: Bool { false }
        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard interactionEnabled, !bypassHitTesting, !isHiddenOrHasHiddenAncestor else { return nil }
            // Right-click, Control-click, scrolling and native drop targeting
            // retain their normal SwiftUI event dispatch. AppKit delivers later
            // drag/up events to the view that accepted the initial mouseDown.
            if let event = NSApp?.currentEvent,
               !HubFileDragData.takesMouseDown(event.type, modifiers: event.modifierFlags) { return nil }
            let localPoint = convert(point, from: superview)
            return HubFileDragData.contains(localPoint, bounds: bounds, visibleRect: visibleRect) ? self : nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { cancelPendingInteraction() }
        }

        override func mouseDown(with event: NSEvent) {
            cancelPendingInteraction()
            guard interactionEnabled else { return }
            guard HubFileDragData.takesMouseDown(event.type, modifiers: event.modifierFlags) else {
                forwardContextEvent(event)
                return
            }
            guard let window, event.window === window, NSApp.modalWindow == nil,
                  window.attachedSheet == nil, Self.activeSource == nil,
                  HubFileDragData.contains(convert(event.locationInWindow, from: nil), bounds: bounds, visibleRect: visibleRect) else { return }
            window.makeFirstResponder(self)
            let source: Press.Source
            if isFileStack || sourceTodoID != nil {
                // Capture the resolver, not the entire file batch.
                // A plain click doesn't need a drag payload, and the resolver
                // can reject a changed filter before a drag actually starts.
                guard let selectedURLs else { return }
                source = .deferred(selectedURLs, todoID: sourceTodoID, stack: isFileStack)
            } else {
                source = .cell(dragPayload(for: selectedURLs?() ?? []))
            }
            press = Press(event: event, entryURL: entryURL, context: dragContext, source: source)
        }

        func dragPayload(for selection: [URL], primary: URL? = nil) -> HubFileDragPayload {
            let entry = primary ?? entryURL
            // Never fall back to a stale tile path when a bookmark is missing.
            let valid = sourceTodoID == nil || selection.contains(entry)
            let urls = valid ? HubFileDragData.urls(for: entry, selection: selection) : []
            return HubFileDragPayload(id: UUID(), context: dragContext, urls: urls, folderURLs: folderURLsForDrag?(urls),
                                      sourceTodoID: sourceTodoID, copyOnly: isFileStack)
        }

        override func mouseDragged(with event: NSEvent) {
            guard interactionEnabled, let press, press.context == dragContext,
                  press.entryURL == entryURL, Self.activeSource == nil else { return }
            let distance = hypot(event.locationInWindow.x - press.event.locationInWindow.x, event.locationInWindow.y - press.event.locationInWindow.y)
            guard distance >= 5 else { return }
            self.press = nil
            // Moving the second press of a double-click cancels opening; it
            // must not remain pending until the pointer returns to this cell.
            guard press.event.clickCount == 1 else { return }
            let payload: HubFileDragPayload
            switch press.source {
            case .cell(let snapshot):
                guard !isFileStack, snapshot.sourceTodoID == sourceTodoID else { return }
                payload = snapshot
            case .deferred(let resolve, let todoID, let stack):
                // Task stacks use a stable task identifier while their live
                // bookmarks can follow renames. Never export that identifier.
                guard stack == isFileStack, todoID == sourceTodoID else { return }
                let urls = resolve()
                guard let first = urls.first, first.isFileURL, todoID != nil || first == entryURL else { return }
                payload = dragPayload(for: urls, primary: stack ? first : entryURL)
            }
            guard !payload.urls.isEmpty else { return }
            selectEntry?()
            activeID = payload.id
            activeCompletion = HubFileDragCompletion(urls: payload.urls, copyOnly: payload.copyOnly, onTrash: onTrash)
            Self.activeSource = self
            HubFileDragState.begin(payload, source: self)
            let point = convert(press.event.locationInWindow, from: nil)
            // Reuse the two generic icons for a whole batch. Building a
            // workspace image per URL stalls the first frame on large drags.
            func dragIcon(_ type: UTType) -> NSImage {
                let icon = NSWorkspace.shared.icon(for: type)
                icon.size = NSSize(width: 40, height: 40)
                return icon
            }
            lazy var folderIcon = dragIcon(.folder)
            lazy var fileIcon = dragIcon(.data)
            let items = payload.urls.enumerated().map { index, url -> NSDraggingItem in
                let item = NSDraggingItem(pasteboardWriter: HubFileDragData.pasteboardItem(for: url, sessionID: payload.id))
                let icon = url.hasDirectoryPath ? folderIcon : fileIcon
                let offset = CGFloat(min(index, 5)) * 3
                item.setDraggingFrame(NSRect(x: point.x - 20 + offset, y: point.y - 20 - offset, width: 40, height: 40), contents: icon)
                return item
            }
            let session = beginDraggingSession(with: items, event: event, source: self)
            activeSession = session
            HubFileDragState.bind(pasteboard: session.draggingPasteboard, for: payload.id)
            session.animatesToStartingPositionsOnCancelOrFail = true
            session.draggingFormation = .stack
        }

        override func mouseUp(with event: NSEvent) {
            guard let press else { super.mouseUp(with: event); return }
            // Clear before calling into SwiftUI: a column click can navigate
            // immediately and dismantle this cell.
            self.press = nil
            guard activeID == nil, press.context == dragContext, press.entryURL == entryURL,
                  HubFileDragData.contains(convert(event.locationInWindow, from: nil), bounds: bounds, visibleRect: visibleRect) else { return }
            if press.event.clickCount == 2 { onOpen?() }
            else if press.event.clickCount == 1 { onClick?(press.event.modifierFlags) }
        }

        override func rightMouseDown(with event: NSEvent) { forwardContextEvent(event) }

        private func forwardContextEvent(_ event: NSEvent) {
            // Normally hitTest passes context-menu events through. This fallback
            // preserves the original event type if AppKit sends one directly.
            guard let root = window?.contentView else { return }
            bypassHitTesting = true
            defer { bypassHitTesting = false }
            let point = root.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
            guard let target = root.hitTest(point), target !== self else { return }
            if event.type == .rightMouseDown { target.rightMouseDown(with: event) }
            else if event.type == .leftMouseDown { target.mouseDown(with: event) }
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            // Spring navigation can reconfigure this view before the next mask request.
            return HubFileDragData.sourceOperations(for: context, canTrash: activeCompletion?.canTrash ?? (onTrash != nil),
                                                     isFileStack: activeCompletion?.copyOnly ?? isFileStack)
        }
        func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
            guard activeSession == nil || activeSession === session else { return }
            if let activeID { HubFileDragState.bind(pasteboard: session.draggingPasteboard, for: activeID) }
        }
        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            guard activeSession === session, let activeID else { return }
            let completion = activeCompletion
            activeCompletion = nil
            HubFileDragState.end(activeID)
            self.activeID = nil
            activeSession = nil
            press = nil
            if Self.activeSource === self { Self.activeSource = nil }
            completion?.finish(operation: operation)
        }

        static func clearAbandoned(_ id: UUID) {
            guard let source = activeSource, source.activeID == id else { return }
            source.activeCompletion?.cancel()
            source.activeCompletion = nil
            source.activeID = nil
            source.activeSession = nil
            source.press = nil
            activeSource = nil
        }

        func cancelPendingInteraction() {
            press = nil
        }
    }
}

/// Claims only explicit header blank rectangles on an ordinary left press.
/// Drag-destination probes, file drags and interactive controls pass through.
struct HubWindowDragHandle: NSViewRepresentable {
    var dragRects: [CGRect]?
    func makeNSView(context: Context) -> DragHandleView {
        let view = DragHandleView(); view.dragRects = dragRects; return view
    }
    func updateNSView(_ view: DragHandleView, context: Context) { view.dragRects = dragRects }

    final class DragHandleView: NSView {
        var dragRects: [CGRect]? {
            didSet { if oldValue != dragRects, let window { window.invalidateCursorRects(for: self) } }
        }
        override var isOpaque: Bool { false }
        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        private func contains(_ point: CGPoint) -> Bool {
            bounds.intersection(visibleRect).contains(point) && (dragRects ?? [bounds]).contains { $0.contains(point) }
        }
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard !isHiddenOrHasHiddenAncestor, NSApp?.currentEvent?.type == .leftMouseDown,
                  NSApp?.currentEvent?.modifierFlags.contains(.control) != true,
                  !HubFileDragState.isDragging, !HubWorkspaceDragState.isDragging,
                  contains(convert(point, from: superview)) else { return nil }
            return self
        }
        override func resetCursorRects() {
            for rect in dragRects ?? [bounds] {
                let visible = rect.intersection(bounds.intersection(visibleRect))
                if !visible.isNull && !visible.isEmpty { addCursorRect(visible, cursor: .openHand) }
            }
        }
        override func mouseDown(with event: NSEvent) {
            guard event.type == .leftMouseDown, NSApp.modalWindow == nil,
                  !event.modifierFlags.contains(.control), let window, event.window === window,
                  window.attachedSheet == nil, !HubFileDragState.isDragging, !HubWorkspaceDragState.isDragging,
                  contains(convert(event.locationInWindow, from: nil)) else { return }
            NotificationCenter.default.post(name: hubWindowDragWillBegin, object: window)
            window.performDrag(with: event)
        }
    }
}
