import AppKit
import SwiftUI
import Combine
import Carbon
import Quartz
import ServiceManagement

@MainActor
final class HubPanel: NSPanel {
    weak var hubDelegate: AppDelegate?
    weak var clipboardModel: HubModel?
    var allowsScreenTopOverlap = false
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        allowsScreenTopOverlap ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func cancelOperation(_ sender: Any?) {
        if let grip = HubStagingColumnGrip.GripView.active { grip.cancel(); return }
        if let handle = HubStagingCardDragBridge.HandleView.active { handle.cancel(); return }
        if HubMarqueeSelectionState.isSelecting { HubMarqueeSelectionState.cancel(); return }
        if HubFileDragState.isDragging || HubWorkspaceDragState.isDragging { return }
        hubDelegate?.hidePanel()
    }
    private var canHandleFileClipboard: Bool {
        isKeyWindow && clipboardModel?.isTodoWorkspace != true && attachedSheet == nil && NSApp.modalWindow == nil &&
            !HubInlinePreviewFocus.contains(firstResponder) && !(firstResponder is NSTextView) &&
            !HubFileDragState.isDragging && !HubWorkspaceDragState.isDragging && !HubMarqueeSelectionState.isSelecting
    }
    @objc func copy(_ sender: Any?) {
        if canHandleHistory, clipboardModel?.isTodoWorkspace == true { hubDelegate?.copyTodoAttachments(); return }
        guard canHandleFileClipboard else { return }
        clipboardModel?.copySelectedFiles()
    }
    @objc func paste(_ sender: Any?) {
        if canHandleHistory, clipboardModel?.isTodoWorkspace == true { hubDelegate?.pasteTodoClipboard(); return }
        guard canHandleFileClipboard else { return }
        clipboardModel?.pasteFiles()
    }
    private var canHandleHistory: Bool {
        isKeyWindow && attachedSheet == nil && NSApp.modalWindow == nil &&
            !HubInlinePreviewFocus.contains(firstResponder) && !(firstResponder is NSTextView) &&
            !HubFileDragState.isDragging && !HubWorkspaceDragState.isDragging && !HubMarqueeSelectionState.isSelecting
    }
    @objc func undo(_ sender: Any?) {
        guard canHandleHistory else { return }
        _ = hubDelegate?.performHistory(redo: false)
    }
    @objc func redo(_ sender: Any?) {
        guard canHandleHistory else { return }
        _ = hubDelegate?.performHistory(redo: true)
    }
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(copy(_:)) { return (canHandleHistory && clipboardModel?.isTodoWorkspace == true && hubDelegate?.canCopyTodoAttachments == true) || (canHandleFileClipboard && clipboardModel?.selectedURLs.isEmpty == false) }
        if item.action == #selector(paste(_:)) { return (canHandleHistory && clipboardModel?.isTodoWorkspace == true) || (canHandleFileClipboard && clipboardModel?.canPasteFiles == true) }
        if item.action == #selector(undo(_:)) { return canHandleHistory && hubDelegate?.canUndoGlobal == true }
        if item.action == #selector(redo(_:)) { return canHandleHistory && hubDelegate?.canRedoGlobal == true }
        return super.validateUserInterfaceItem(item)
    }
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = hubDelegate
        panel.delegate = hubDelegate
    }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, @preconcurrency QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    private var model: HubModel!
    private var todos: HubTodoStore!
    private var operationHistory: HubOperationHistory!
    private var todoReminders: HubTodoReminders?
    private var music: HubQQMusicController!
    private let sharing = HubAirDropController()
    private let sharingWindows = HubSharingWindowSuspension()
    private var updater: FileDockUpdater!
    private var pendingTermination: Task<Void, Never>?
    private var panel: HubPanel!
    private var settingsWindow: NSWindow?
    private var statusItem: NSStatusItem!
    private var hotKeys: [EventHotKeyRef] = []
    private var hotKeyHandler: EventHandlerRef?
    private var timer: Timer?
    private var subscriptions: Set<AnyCancellable> = []
    private var notificationTokens: [NSObjectProtocol] = []
    private var keyMonitor: Any?
    private var triggerClickMonitors: [Any] = []
    private var hoverActivation = HubHoverActivation()
    private var hoverDismissal = HubHoverDismissal()
    private var panelInteractionGrace = HubPanelInteractionGrace()
    private var fileDragDismissal = HubFileDragDismissal()
    private var fileDragReentry = HubFileDragReentry()
    private let triggerSuppression = HubTriggerSuppressionMonitor()
    private let notchDragGuard = HubNotchDragGuard.shared
    private var hoverSettingsSignature: String?
    private var windowAttachment = HubWindowAttachmentPolicy()
    private var windowDragSession: (origin: NSPoint, wasAttached: Bool, corner: String?)?
    private var windowDragReleased = false
    private var anchoredCorner: String?
    private var cornerKeepAliveFrame: NSRect?
    private var lastRefresh = Date.distantPast
    private var lastSettingsData: Data?
    private var interfaceLanguage: HubLanguage?
    private var previewURLs: [URL] = []
    private var shownFromHover = false
    private var restoringSize = false
    private var registeredTriggerMode: String?
    private var registeredShortcuts: HubGlobalShortcuts?
    private var shortcutRecordingActive = false
    private var registeredActions: [UInt32: Bool] = [:]
    private var nextHotKeyID: UInt32 = 0
    private var surface: HubNotchSurface!
    private var bridgePanel: NSPanel!
    private var bridgeView: HubNotchBridgeView!
    private var attachedToNotch = false
    private let auxiliaryWindowLevels = HubAuxiliaryWindowLevels()
    private var desiredVisible = false
    private var transitionGeneration = 0
    private var attachedScreenNumber: NSNumber?
    private let presentation = HubPresentationState()

    private var embeddedAtNotch: Bool {
        attachedToNotch && model.settings.resolvedNotchIntegrationStyle != "connected"
    }

    func applicationDidHide(_ notification: Notification) {
        // Keep the presentation state aligned with the system's Hide command.
        // Otherwise the next shortcut would try to close an invisible panel.
        hidePanel()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let demo = CommandLine.arguments.contains("--demo")
        let fixture = CommandLine.arguments.firstIndex(of: "--data").flatMap { index -> URL? in
            guard CommandLine.arguments.indices.contains(index + 1) else { return nil }
            return URL(fileURLWithPath: CommandLine.arguments[index + 1])
        }
        model = HubModel(storageURL: fixture, demo: demo)
        todos = HubTodoStore(url: model.todoStorageURL)
        operationHistory = HubOperationHistory(model: model, todos: todos)
        model.externalFileWorkInProgress = { [weak self] in HubImportActivity.isBusy || self?.todos.attaching == true }
        sharing.onError = { [weak self] in self?.model.errorMessage = $0 }
        sharing.presentationStateDidChange = { [weak self] in self?.setSharingPresentation($0) }
        sharing.$state.sink { [weak self] state in
            self?.model.sharingInProgress = state != .idle
        }.store(in: &subscriptions)
        music = HubQQMusicController()
        music.setPlayerSelection(HubMusicPlayerSelection(rawValue: model.settings.resolvedMusicPlayer) ?? .automatic)
        updater = FileDockUpdater()
        updater.presentationBusy = { [weak self] in
            self?.sharing.isBusy == true || HubWindowPresentation.isPresentingDialog || NSApp.modalWindow != nil || NSApp.windows.contains { $0.attachedSheet != nil }
        }
        updater.filesBusy = { [weak self] in
            guard let self else { return false }
            return self.todos.attaching || self.todoReminders?.isSynchronizing == true || self.model.stagingTransferInProgress || self.model.fileOperationsInProgress > 0 || self.sharing.isBusy ||
                HubImportActivity.isBusy || HubFileDragState.isDragging || HubWorkspaceDragState.isDragging ||
                HubMarqueeSelectionState.isSelecting || HubWindowPresentation.isPresentingDialog || NSApp.modalWindow != nil || NSApp.windows.contains { $0.attachedSheet != nil }
        }
        updater.$sessionInProgress.sink { [weak self] active in
            guard active else { return }
            self?.setPanelLevel(.normal)
        }.store(in: &subscriptions)
        music.setEnabled(model.settings.resolvedQQMusicEnabled)
        if model.isInitialConfiguration && model.settings.launchAtLogin && fixture == nil && !demo {
            setLoginItem(true)
        } else { model.settings.launchAtLogin = SMAppService.mainApp.status == .enabled }
        NSApp.setActivationPolicy(.accessory)
        configureMainMenu()
        configurePanel()
        configureMenuBar()
        configureHotKeys()
        configureNotifications()
        configureKeyboard()
        if fixture == nil && !demo { configureTodoReminders() }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] event in self?.wakeFromTriggerClick(event) }) { triggerClickMonitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] event in self?.wakeFromTriggerClick(event); return event }) { triggerClickMonitors.append(monitor) }
        model.$settings.sink { [weak self] _ in
            DispatchQueue.main.async { self?.applySettings() }
        }.store(in: &subscriptions)
        model.$pinned.sink { [weak self] pinned in
            self?.windowAttachment.didChangePin(pinned)
        }.store(in: &subscriptions)
        let hoverTimer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        hoverTimer.tolerance = 0.003
        RunLoop.main.add(hoverTimer, forMode: .common)
        timer = hoverTimer
        applySettings()
        showPanel(atCursor: false)
    }

    private func configurePanel() {
        panel = HubPanel(contentRect: NSRect(x: 0, y: 0, width: 800, height: 420),
                         styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        panel.hubDelegate = self
        panel.clipboardModel = model
        panel.delegate = self
        panel.title = "FileDock"
        panel.identifier = NSUserInterfaceItemIdentifier("FileDockPanel")
        panel.minSize = NSSize(width: 600, height: 300)
        panel.maxSize = NSSize(width: 1600, height: 1100)
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isMovableByWindowBackground = false
        let root = HubView(model: model, presentation: presentation, music: music, onSettings: { [weak self] in self?.showSettings() },
                           onClose: { [weak self] in self?.hidePanel() }, todos: todos)
        surface = HubNotchSurface(contentView: NSHostingView(rootView: root))
        panel.contentView = surface
        surface.configure(attached: false, sourceWidth: 186, bodyColor: bodyColor, reduceMotion: reduceMotion)
        surface.setPresented(false, animated: false) {}
        surface.resizeConfiguration = { [weak self] event in self?.panelResizeConfiguration(for: event) }
        surface.resizeCursorAllowedEdges = { [weak self] in self?.panelResizeConfiguration()?.allowedEdges ?? [] }
        surface.resizeDidBegin = { [weak self] in self?.beginPanelResize() }
        surface.resizeFrameRequested = { [weak self] frame in
            guard let self else { return }
            self.setPanelLogicalFrame(frame, overscan: self.surface.overscanEnabled)
        }
        surface.resizeDidEnd = { [weak self] in self?.endPanelResize() }
        bridgePanel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        bridgePanel.backgroundColor = .clear
        bridgePanel.isOpaque = false
        bridgePanel.hasShadow = false
        bridgePanel.ignoresMouseEvents = true
        bridgePanel.hidesOnDeactivate = false
        bridgePanel.isReleasedWhenClosed = false
        bridgePanel.level = .statusBar
        bridgePanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        bridgeView = HubNotchBridgeView(frame: .zero)
        bridgePanel.contentView = bridgeView
        bridgeView.configure(sourceWidth: 186, bodyColor: bodyColor, reduceMotion: reduceMotion)
        bridgeView.setPresented(false, animated: false) {}
        let animationChanged: () -> Void = { [weak self] in
            guard let self else { return }
            self.presentation.setSurfaceAnimating(self.surface.isAnimating || self.bridgeView.isAnimating)
        }
        surface.animationStateChanged = animationChanged
        bridgeView.animationStateChanged = animationChanged
        surface.effectiveAppearanceDidChange = { [weak self] in self?.updateSurfaceStyle() }
        HubWindowPresentation.backgroundWindows = { [weak self] in
            guard let self else { return [] }
            let preview = QLPreviewPanel.sharedPreviewPanelExists() ? QLPreviewPanel.shared() : nil
            let color = NSColorPanel.sharedColorPanelExists ? NSColorPanel.shared : nil
            return [self.panel, self.bridgePanel, self.settingsWindow, preview, color]
                .compactMap { $0 }.filter(\.isVisible)
        }
        HubWindowPresentation.modalStateDidChange = { [weak self] active in
            guard let self else { return }
            if active {
                self.suspendHotKeys()
            } else {
                self.configureHotKeys()
                self.updatePanelLevel()
                // A picker may close with the pointer outside the browser.
                // Give it the same bounded return period as a context menu,
                // then resume the normal hide policy without changing pinning.
                self.panelInteractionGrace.begin(now: ProcessInfo.processInfo.systemUptime)
                self.hoverDismissal.reset()
                self.fileDragDismissal.reset()
            }
        }
    }

    private func configureMainMenu() {
        let menuBar = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "FileDock")
        let preferences = NSMenuItem(title: L("设置…"), action: #selector(showSettings), keyEquivalent: ",")
        preferences.target = self
        appMenu.addItem(preferences)
        let update = NSMenuItem(title: L("检查更新…"), action: #selector(checkForUpdates), keyEquivalent: "")
        update.target = self
        appMenu.addItem(update)
        appMenu.addItem(.separator())
        let hide = NSMenuItem(title: L("收起窗口"), action: #selector(hideApplicationWindows), keyEquivalent: "h")
        hide.target = self
        appMenu.addItem(hide)
        appMenu.addItem(withTitle: L("退出 FileDock"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        menuBar.addItem(appItem)
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: L("编辑"))
        for (title, action, key) in [(L("撤销"), "undo:", "z"), (L("剪切"), "cut:", "x"), (L("复制"), "copy:", "c"),
                                     (L("粘贴"), "paste:", "v"), (L("全选"), "selectAll:", "a")] {
            editMenu.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        let redoItem = NSMenuItem(title: L("重做"), action: #selector(HubPanel.redo(_:)), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.insertItem(redoItem, at: 1)
        editItem.submenu = editMenu
        menuBar.addItem(editItem)
        NSApp.mainMenu = menuBar
    }

    private func configureMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = FileDockMenuBarIcon.make()
            button.image?.isTemplate = true
            button.toolTip = L("FileDock · 右键打开菜单")
            button.target = self
            button.action = #selector(statusClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    @objc private func statusClicked(_ sender: Any?) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(withTitle: L("显示 / 隐藏面板"), action: #selector(toggleFromMenu), keyEquivalent: "")
            menu.addItem(withTitle: L("在光标位置显示"), action: #selector(showAtCursor), keyEquivalent: "")
            menu.addItem(.separator())
            menu.addItem(withTitle: L("设置…"), action: #selector(showSettings), keyEquivalent: ",")
            menu.addItem(withTitle: L("检查更新…"), action: #selector(checkForUpdates), keyEquivalent: "")
            menu.addItem(withTitle: L("使用说明"), action: #selector(showHelp), keyEquivalent: "")
            menu.addItem(.separator())
            menu.addItem(withTitle: L("退出 FileDock"), action: #selector(quit), keyEquivalent: "q")
            for item in menu.items { item.target = self }
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else { togglePanel(atCursor: false) }
    }

    @objc private func toggleFromMenu() { togglePanel(atCursor: false) }
    @objc private func showAtCursor() { togglePanel(atCursor: true) }
    @objc private func hideApplicationWindows() {
        guard !hasActiveDialog else { return }
        hidePanel()
        settingsWindow?.orderOut(nil)
        music.setConfigurationVisible(false)
    }
    @objc private func quit() { NSApp.terminate(nil) }

    private func suspendHotKeys() {
        hotKeys.forEach { UnregisterEventHotKey($0) }
        hotKeys.removeAll()
        registeredActions.removeAll()
        if let hotKeyHandler { RemoveEventHandler(hotKeyHandler); self.hotKeyHandler = nil }
    }

    private func configureHotKeys() {
        suspendHotKeys()
        registeredTriggerMode = model.settings.triggerMode
        let shortcuts = model.settings.resolvedGlobalShortcuts
        registeredShortcuts = shortcuts
        let topLabel = shortcuts.top.map { L(" · \($0.displayString) 显示 / 隐藏") } ?? ""
        statusItem?.button?.toolTip = L("FileDock\(topLabel) · 右键打开菜单")
        guard !HubWindowPresentation.isPresentingDialog, !shortcutRecordingActive else { return }
        model.shortcutRegistrationErrors = [:]
        guard model.settings.triggerMode != "hover" else { return }
        defer { preserveMenuBarAccess() }
        let callback: EventHandlerUPP = { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var identity = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &identity)
            guard result == noErr else { return result }
            guard identity.signature == 0x46485250 else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
            let keyID = identity.id
            DispatchQueue.main.async { owner.receivedHotKey(keyID) }
            return noErr
        }
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(), callback, 1, &event,
                                           Unmanaged.passUnretained(self).toOpaque(), &hotKeyHandler)
        guard installed == noErr else {
            model.shortcutRegistrationErrors = ["top": L("无法注册快捷键（\(installed)），可通过菜单栏呼出。")]
            return
        }
        var accepted: [HubShortcut] = []
        for (name, shortcut, atCursor) in [("top", shortcuts.top, false), ("cursor", shortcuts.cursor, true)] {
            guard let shortcut else { continue }
            if let error = shortcut.validationError {
                model.shortcutRegistrationErrors[name] = error
                continue
            }
            guard !accepted.contains(shortcut) else {
                model.shortcutRegistrationErrors[name] = L("两个呼出动作不能使用同一个快捷键。")
                continue
            }
            accepted.append(shortcut)
            nextHotKeyID &+= 1
            let id = nextHotKeyID
            var ref: EventHotKeyRef?
            let result = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers,
                                            EventHotKeyID(signature: 0x46485250, id: id),
                                            GetApplicationEventTarget(), 0, &ref)
            if result == noErr, let ref {
                hotKeys.append(ref)
                registeredActions[id] = atCursor
            } else {
                model.shortcutRegistrationErrors[name] = L("\(shortcut.displayString) 未能注册，可能已被系统或其他应用占用。请录制其他组合。")
            }
        }
    }

    private func receivedHotKey(_ id: UInt32) {
        guard !shortcutRecordingActive, !hasActiveDialog, !HubFileDragState.isDragging, !HubWorkspaceDragState.isDragging, model.settings.triggerMode != "hover",
              let atCursor = registeredActions[id] else { return }
        togglePanel(atCursor: atCursor)
    }

    private func preserveMenuBarAccess() {
        guard !shortcutRecordingActive, !HubWindowPresentation.isPresentingDialog,
              !model.settings.showMenuBarIcon, model.settings.triggerMode == "keyboard", hotKeys.isEmpty else { return }
        model.settings.showMenuBarIcon = true
        statusItem?.isVisible = true
    }

    private func configureTodoReminders() {
        let reminders = HubTodoReminders()
        todoReminders = reminders
        reminders.openTask = { [weak self] id in
            guard let self, self.todos.task(id) != nil else { return }
            self.model.setTodoShortcutVisible(true)
            self.model.selectWorkspace(HubShortcutItem.todo.dragID)
            self.todos.revealRequest = .init(id: id)
            self.showPanel(atCursor: false)
        }
        reminders.onFailure = { [weak self] in
            self?.todos.message = L("部分待办提醒未能安排，请检查系统通知设置。")
        }
        todos.remindersChanged = { [weak self] in self?.updateTodoReminders() }
        reminders.start()
        updateTodoReminders()
        notificationTokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateTodoReminders() }
        })
        notificationTokens.append(NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateTodoReminders() }
        })
    }

    private func updateTodoReminders() {
        guard !todos.loadFailed else { return }
        todoReminders?.synchronize(HubTodoStore.reminderPlan(todos.tasks))
    }

    private func configureNotifications() {
        for name in [NSMenu.didEndTrackingNotification, Notification.Name("HubPanelFilterInteraction")] {
            notificationTokens.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.desiredVisible, self.panel.isVisible else { return }
                    self.panelInteractionGrace.begin(now: ProcessInfo.processInfo.systemUptime)
                    self.hoverDismissal.reset()
                }
            })
        }
        notificationTokens.append(NotificationCenter.default.addObserver(forName: hubExternalColorDropAccepted, object: nil, queue: .main) { [weak self] note in
            guard let expected = note.userInfo?["frontmostPID"] as? pid_t else { return }
            // Run after AppKit finishes the source application's drag callback.
            DispatchQueue.main.async { [weak self] in self?.focusAfterExternalColorDrop(expectedFrontmostPID: expected) }
        })
        notificationTokens.append(NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.synchronizeAuxiliaryWindows() }
        })
        notificationTokens.append(NotificationCenter.default.addObserver(forName: hubWindowDragWillBegin, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let window = note.object as? NSWindow, window === self.panel,
                      self.desiredVisible, !self.hasActiveDialog else { return }
                self.windowDragSession = (self.logicalPanelFrame.origin, self.attachedToNotch, self.anchoredCorner)
                self.windowDragReleased = false
            }
        })
        for name in ["HubPreview", "HubShare", "HubAirDrop", "HubAirDropFiles", "HubSettings", "HubMusicSettings", "HubLaunchAtLogin", "HubHelp", "HubShortcutRecording", "HubDismissForExternalFileAction"] {
            let token = NotificationCenter.default.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    switch name {
                    case "HubPreview": self.showPreview(note.userInfo?["urls"] as? [URL] ?? self.model.selectedURLs)
                    case "HubDismissForExternalFileAction": self.hidePanel()
                    case "HubShare": self.share(note.userInfo?["urls"] as? [URL] ?? self.model.selectedURLs)
                    case "HubAirDrop": self.sendAirDrop(note.userInfo?["urls"] as? [URL] ?? self.model.selectedURLs)
                    case "HubAirDropFiles":
                        // A drop captures its own URLs. Never replace an empty
                        // or stale batch with the current selection or a picker.
                        guard let urls = note.userInfo?["urls"] as? [URL], !urls.isEmpty else { return }
                        self.sendAirDrop(urls)
                    case "HubSettings": self.showSettings()
                    case "HubMusicSettings":
                        self.showSettings()
                        DispatchQueue.main.async { NotificationCenter.default.post(name: Notification.Name("HubSelectMusicSettings"), object: nil) }
                    case "HubLaunchAtLogin": self.setLoginItem(note.userInfo?["enabled"] as? Bool ?? false)
                    case "HubShortcutRecording":
                        self.shortcutRecordingActive = note.userInfo?["active"] as? Bool ?? false
                        if self.shortcutRecordingActive { self.suspendHotKeys() }
                        else { self.configureHotKeys() }
                    default: self.showHelp()
                    }
                }
            }
            notificationTokens.append(token)
        }
        notificationTokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.hoverActivation.reset()
                self.hoverDismissal.reset()
                self.triggerSuppression.refresh()
                self.configureNotchDragGuard()
                guard self.desiredVisible else { return }
                if self.attachedToNotch { self.layoutAttachedPanel(on: self.attachmentScreen) }
                else if self.anchoredCorner != nil { self.layoutCornerPanel(on: self.attachmentScreen) }
            }
        })
        notificationTokens.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.updateSurfaceStyle()
                if self.reduceMotion, self.desiredVisible {
                    self.surface.cancelAnimationsAndShow()
                    self.bridgeView.cancelAnimationsAndShow()
                }
            }
        })
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didWakeNotification] {
            let token = NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if name == NSWorkspace.didWakeNotification {
                        self.hoverActivation.reset()
                        self.hoverDismissal.reset()
                        self.triggerSuppression.refresh()
                    }
                    self.model.refresh()
                }
            }
            notificationTokens.append(token)
        }
    }

    private func focusAfterExternalColorDrop(expectedFrontmostPID: pid_t) {
        let blocked = !desiredVisible || !presentation.previewVisible || shortcutRecordingActive || hasActiveDialog ||
            settingsWindow?.isVisible == true || NSMenuHasTrackingMenu() || HubInlineFileNameEditor.isEditing(in: panel) ||
            HubInlinePreviewFocus.contains(panel.firstResponder) || HubFileDragState.isDragging || HubWorkspaceDragState.isDragging ||
            (QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared()?.isVisible == true)
        _ = HubExternalDropFocus.restore(panel: panel, expectedFrontmostPID: expectedFrontmostPID,
            currentFrontmostPID: NSWorkspace.shared.frontmostApplication?.processIdentifier,
            ownPID: ProcessInfo.processInfo.processIdentifier, applicationIsActive: NSApp.isActive,
            keyWindow: NSApp.keyWindow, panelVisible: panel.isVisible, blocked: blocked,
            activate: { NSApp.activate(ignoringOtherApps: true) }, raise: { $0.makeKeyAndOrderFront(nil) })
    }

    private func configureKeyboard() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            var handled = false
            MainActor.assumeIsolated {
                handled = self?.handleKeyboard(event) ?? false
            }
            return handled ? nil : event
        }
    }

    var canCopyTodoAttachments: Bool { !todos.selectedAttachmentURLs.isEmpty }
    func copyTodoAttachments() { model.copyFiles(todos.selectedAttachmentURLs) }

    func pasteTodoClipboard() { todos.pasteClipboard(into: todos.clipboardTargetID) }

    var canUndoGlobal: Bool { operationHistory?.canUndo == true }
    var canRedoGlobal: Bool { operationHistory?.canRedo == true }
    @discardableResult func performHistory(redo: Bool) -> Bool {
        operationHistory?.perform(redo: redo) ?? false
    }

    private func handleKeyboard(_ event: NSEvent) -> Bool {
        if let grip = HubStagingColumnGrip.GripView.active, event.window === panel {
            if event.keyCode == UInt16(kVK_Escape) { grip.cancel() }
            return true
        }
        if let handle = HubStagingCardDragBridge.HandleView.active, event.window === panel {
            if event.keyCode == UInt16(kVK_Escape) { handle.cancel() }
            return true
        }
        if surface.isResizing {
            if event.keyCode == UInt16(kVK_Escape) { surface.cancelResize() }
            return true
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if panel.isKeyWindow, HubMarqueeSelectionState.isSelecting {
            if event.keyCode == UInt16(kVK_Escape) { HubMarqueeSelectionState.cancel() }
            return true
        }
        guard !shortcutRecordingActive, !hasActiveDialog, !HubFileDragState.isDragging, !HubWorkspaceDragState.isDragging, panel.isKeyWindow else { return false }
        if flags.contains(.command), event.charactersIgnoringModifiers == "," { showSettings(); return true }
        if flags.contains(.command), flags.contains(.shift),
           let character = event.charactersIgnoringModifiers, character == "[" || character == "]" {
            switchWorkspace(character == "[" ? -1 : 1); return true
        }
        if HubInlinePreviewFocus.contains(panel.firstResponder) || panel.firstResponder is NSTextView { return false }
        if event.window === panel, event.keyCode == UInt16(kVK_ANSI_Z) {
            let modifiers = flags.intersection([.command, .control, .option, .shift])
            if modifiers == .command { return performHistory(redo: false) }
            if modifiers == [.command, .shift] { return performHistory(redo: true) }
        }
        if event.keyCode == UInt16(kVK_Escape) { hidePanel(); return true }
        return false
    }

    private func switchWorkspace(_ delta: Int) {
        model.nextWorkspace(delta)
    }

    func showPanel(atCursor: Bool, screenPoint: NSPoint? = nil) {
        guard !hasActiveDialog else { return }
        fileDragReentry.reset()
        let pointer = screenPoint ?? NSEvent.mouseLocation
        let screens = NSScreen.screens
        let screen = screenContaining(pointer, among: screens) ?? NSScreen.main ?? screens.first
        guard let screen else { return }
        let wasVisible = panel.isVisible
        desiredVisible = true
        presentation.previewVisible = true
        music.setVisible(true)
        transitionGeneration += 1
        anchoredCorner = !atCursor && model.settings.hotCorner != "notch" ? model.settings.hotCorner : nil
        cornerKeepAliveFrame = nil
        attachedToNotch = !atCursor && anchoredCorner == nil
        if !atCursor { model.pinned = windowAttachment.didAttach(currentlyPinned: model.pinned) }
        panel.allowsScreenTopOverlap = embeddedAtNotch
        if atCursor {
            presentation.header = .init()
            updatePanelLevel()
            bridgePanel.orderOut(nil)
            bridgeView.setPresented(false, animated: false) {}
            let frame = screen.visibleFrame
            let width = min(requestedPanelSize.width, frame.width - 24)
            let height = min(requestedPanelSize.height, frame.height - 24)
            restoringSize = true
            setPanelLogicalFrame(NSRect(x: min(max(pointer.x - width / 2, frame.minX + 12), frame.maxX - width - 12),
                                  y: min(max(pointer.y - height - 14, frame.minY + 12), frame.maxY - height - 4),
                                  width: width, height: height), overscan: false)
            restoringSize = false
            updateSurfaceStyle()
        } else if anchoredCorner != nil { layoutCornerPanel(on: screen) }
        else { layoutAttachedPanel(on: screen) }
        if !wasVisible {
            surface.setPresented(false, animated: false) {}
            bridgeView.setPresented(false, animated: false) {}
        }
        panel.ignoresMouseEvents = false
        panel.alphaValue = 1
        panel.makeKeyAndOrderFront(nil)
        if attachedToNotch && !embeddedAtNotch {
            bridgePanel.alphaValue = 1
            bridgePanel.orderFrontRegardless()
            bridgeView.setPresented(true, animated: true) {}
        }
        surface.setPresented(true, animated: true) { [weak self] in
            guard let self, self.desiredVisible else { return }
            self.panel.invalidateShadow()
            // Show the existing snapshot immediately. File-system work must not
            // postpone the first animation frame after the hover deadline.
            guard !self.hasActiveDialog else { return }
            self.lastRefresh = Date()
            self.model.refreshInBackground(ifDue: true)
        }
        NSApp.activate(ignoringOtherApps: true)
        hoverDismissal.beginPresentation()
        panelInteractionGrace.reset()
        fileDragDismissal.reset()
    }

    func hidePanel() {
        HubStagingColumnGrip.GripView.active?.cancel()
        HubStagingCardDragBridge.HandleView.active?.cancel()
        guard desiredVisible, !hasActiveDialog else { return }
        fileDragReentry.reset()
        HubMarqueeSelectionState.cancel()
        desiredVisible = false
        cornerKeepAliveFrame = nil
        music.setVisible(false)
        transitionGeneration += 1
        let generation = transitionGeneration
        panel.ignoresMouseEvents = true
        var remainingSurfaces = 2
        let finish: () -> Void = { [weak self] in
            guard let self, self.transitionGeneration == generation, !self.desiredVisible else { return }
            remainingSurfaces -= 1
            guard remainingSurfaces == 0 else { return }
            self.panel.orderOut(nil)
            self.presentation.previewVisible = false
            self.bridgePanel.orderOut(nil)
            self.panel.ignoresMouseEvents = false
        }
        surface.setPresented(false, animated: true, completion: finish)
        bridgeView.setPresented(false, animated: attachedToNotch && !embeddedAtNotch, completion: finish)
        shownFromHover = false
        panelInteractionGrace.reset()
        hoverDismissal.reset()
        fileDragDismissal.reset()
        hoverActivation.dismiss(regionID: hoveredRegionID, now: ProcessInfo.processInfo.systemUptime)
    }

    private func togglePanel(atCursor: Bool) {
        guard !hasActiveDialog else { return }
        shownFromHover = false
        if desiredVisible { hidePanel() } else { showPanel(atCursor: atCursor) }
    }

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private var attachmentScreen: NSScreen? {
        NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber) == attachedScreenNumber }
            ?? panel.screen ?? NSScreen.main
    }

    private var bodyColor: NSColor {
        let dark = model.settings.resolvedAppearance == "dark" || (model.settings.resolvedAppearance == "system" && panel.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        if model.settings.resolvedBackgroundTheme == "liquidGlass" {
            return NSColor(calibratedWhite: dark ? 0.12 : 0.94, alpha: 1)
        }
        let text = (dark ? model.settings.darkBackgroundHex : model.settings.lightBackgroundHex).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard text.count == 6, let hex = UInt32(text, radix: 16) else { return .windowBackgroundColor }
        return NSColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    private func updateSurfaceStyle(sourceWidth: CGFloat? = nil) {
        // Auxiliary screen regions confirm a real cutout. Other screens keep
        // the existing embedded shape even when this preference is selected.
        let extensionAtNotch = embeddedAtNotch && model.settings.resolvedNotchIntegrationStyle == "extension" &&
            presentation.header.exclusionWidth > 0
        surface.configure(attached: attachedToNotch, sourceWidth: sourceWidth ?? bridgeView?.sourceWidth ?? 186,
                          bodyColor: bodyColor, reduceMotion: reduceMotion, animationSpeed: model.settings.resolvedAnimationSpeed,
                          embedded: embeddedAtNotch, liquidGlass: model.settings.resolvedBackgroundTheme == "liquidGlass",
                          notchExtension: extensionAtNotch)
        bridgeView?.configure(sourceWidth: sourceWidth ?? bridgeView?.sourceWidth ?? 186,
                              bodyColor: bodyColor, reduceMotion: reduceMotion, animationSpeed: model.settings.resolvedAnimationSpeed,
                              liquidGlass: model.settings.resolvedBackgroundTheme == "liquidGlass")
    }

    /// Native backing space is separate from the user's visible panel size.
    /// The spring can extend into this space without resizing the file view.
    private var logicalPanelFrame: NSRect {
        HubNotchMotion.extensionRestingBounds(in: panel.frame, enabled: surface.overscanEnabled)
    }

    private var requestedPanelSize: NSSize {
        NSSize(width: model.settings.width.isFinite ? min(1600, max(600, model.settings.width)) : 900,
               height: model.settings.height.isFinite ? min(1100, max(300, model.settings.height)) : 480)
    }

    private func panelResizeConfiguration(for event: NSEvent) -> HubPanelResizeConfiguration? {
        guard HubLocalFilePressDispatch.contains(event) else { return nil }
        return panelResizeConfiguration()
    }

    private func panelResizeConfiguration() -> HubPanelResizeConfiguration? {
        guard desiredVisible, !hasActiveDialog, windowDragSession == nil,
              !HubFileDragState.isDragging, !HubWorkspaceDragState.isDragging,
              !HubMarqueeSelectionState.isSelecting, !HubInlineFileNameEditor.isEditing(in: panel) else { return nil }
        let frame = logicalPanelFrame
        var config = HubPanelResizeConfiguration(frame: frame)
        if attachedToNotch {
            config.anchor = .topCenter
            config.allowedEdges = [.left, .right, .bottom]
        } else if let corner = anchoredCorner {
            switch corner {
            case "topLeft": config.anchor = .topLeft; config.allowedEdges = [.right, .bottom]
            case "topRight": config.anchor = .topRight; config.allowedEdges = [.left, .bottom]
            case "bottomLeft": config.anchor = .bottomLeft; config.allowedEdges = [.right, .top]
            case "bottomRight": config.anchor = .bottomRight; config.allowedEdges = [.left, .top]
            default: break
            }
        }
        if let screen = panel.screen ?? attachmentScreen {
            let visible = screen.visibleFrame
            let width = attachedToNotch ? 2 * min(frame.midX - visible.minX - 12, visible.maxX - frame.midX - 12) : visible.width - 24
            let height = attachedToNotch ? frame.maxY - visible.minY - 12 : visible.height - 24
            config.maximum = NSSize(width: min(1600, max(1, width)), height: min(1100, max(1, height)))
            config.minimum = NSSize(width: min(600, config.maximum.width), height: min(300, config.maximum.height))
        }
        return config
    }

    private func setPanelLogicalFrame(_ frame: NSRect, overscan: Bool) {
        let previousRestoring = restoringSize
        restoringSize = true
        defer { restoringSize = previousRestoring }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if surface.overscanEnabled != overscan, surface.isAnimating {
            surface.cancelAnimationsAndShow()
        }
        surface.setOverscanEnabled(overscan)
        panel.minSize = HubNotchMotion.extensionWindowFrame(for: NSRect(x: 0, y: 0, width: 600, height: 300), enabled: overscan).size
        panel.maxSize = HubNotchMotion.extensionWindowFrame(for: NSRect(x: 0, y: 0, width: 1600, height: 1100), enabled: overscan).size
        let outer = HubNotchMotion.extensionWindowFrame(for: frame, enabled: overscan)
        if panel.frame != outer { panel.setFrame(outer, display: false) }
        surface.layoutSubtreeIfNeeded()
        CATransaction.commit()
        panel.displayIfNeeded()
    }

    private func layoutAttachedPanel(on screen: NSScreen?) {
        guard let screen else { return }
        let wasEmbedded = presentation.header.embedded
        panel.allowsScreenTopOverlap = embeddedAtNotch
        if wasEmbedded != embeddedAtNotch && desiredVisible && panel.isVisible {
            surface.cancelAnimationsAndShow()
            bridgeView.setPresented(false, animated: false) {}
        }
        if embeddedAtNotch {
            attachedScreenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            updatePanelLevel()
            let placement = HubEmbeddedPlacement.make(screenFrame: screen.frame, visibleFrame: screen.visibleFrame,
                                                      safeTop: screen.safeAreaInsets.top,
                                                      leftAuxiliary: screen.auxiliaryTopLeftArea, rightAuxiliary: screen.auxiliaryTopRightArea,
                                                      requestedSize: requestedPanelSize)
            restoringSize = true
            setPanelLogicalFrame(placement.bodyFrame, overscan: model.settings.resolvedNotchIntegrationStyle == "extension" && placement.headerExclusionWidth > 0)
            restoringSize = false
            presentation.header = .init(embedded: true, exclusionWidth: placement.headerExclusionWidth,
                                        topInset: placement.topInset, split: placement.usesSplitHeader)
            bridgePanel.orderOut(nil)
            bridgeView.setPresented(false, animated: false) {}
            updateSurfaceStyle(sourceWidth: placement.sourceWidth)
            updatePanelLevel()
            return
        }
        presentation.header = .init()
        let placement = HubNotchPlacement.make(screenFrame: screen.frame, visibleFrame: screen.visibleFrame,
                                               safeTop: screen.safeAreaInsets.top,
                                               leftAuxiliary: screen.auxiliaryTopLeftArea, rightAuxiliary: screen.auxiliaryTopRightArea,
                                               requestedSize: requestedPanelSize)
        attachedScreenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        restoringSize = true
        setPanelLogicalFrame(placement.bodyFrame, overscan: false)
        if bridgePanel.frame != placement.bridgeFrame { bridgePanel.setFrame(placement.bridgeFrame, display: true) }
        restoringSize = false
        updateSurfaceStyle(sourceWidth: placement.sourceWidth)
        updatePanelLevel()
        if wasEmbedded && desiredVisible && panel.isVisible {
            bridgePanel.orderFrontRegardless()
            bridgeView.setPresented(true, animated: false) {}
        }
    }

    private func layoutCornerPanel(on screen: NSScreen?) {
        guard let screen, let corner = anchoredCorner,
              let placement = HubCornerPlacement.make(corner: corner, screenFrame: screen.frame,
                  visibleFrame: screen.visibleFrame,
                  requestedSize: requestedPanelSize) else { return }
        attachedToNotch = false
        panel.allowsScreenTopOverlap = false
        presentation.header = .init()
        attachedScreenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        cornerKeepAliveFrame = placement.keepAliveFrame
        bridgePanel.orderOut(nil)
        bridgeView.setPresented(false, animated: false) {}
        restoringSize = true
        setPanelLogicalFrame(placement.bodyFrame, overscan: false)
        restoringSize = false
        updateSurfaceStyle()
        updatePanelLevel()
    }

    private func updatePanelLevel() {
        guard panel != nil else { return }
        // The modal coordinator owns levels until its scoped restoration ends.
        guard !HubWindowPresentation.isPresentingDialog else { return }
        if updater?.sessionInProgress == true { setPanelLevel(.normal); return }
        let level = HubWindowPresentation.browserLevel(embedded: embeddedAtNotch)
        setPanelLevel(level)
    }

    private func setPanelLevel(_ level: NSWindow.Level) {
        let effective = embeddedAtNotch ? HubWindowPresentation.browserLevel(embedded: true) : level
        if panel.level != effective { panel.level = effective }
        synchronizeAuxiliaryWindows()
        if QLPreviewPanel.sharedPreviewPanelExists(), let preview = QLPreviewPanel.shared(), preview.isVisible {
            let previewLevel = HubWindowPresentation.previewLevel(browserLevel: effective)
            if preview.level != previewLevel { preview.level = previewLevel }
        }
    }

    private func synchronizeAuxiliaryWindows() {
        guard panel != nil, !HubWindowPresentation.isPresentingDialog else { return }
        var windows = [settingsWindow].compactMap { $0 }
        if NSColorPanel.sharedColorPanelExists { windows.append(NSColorPanel.shared) }
        windows.append(contentsOf: [NSApp.modalWindow, panel.attachedSheet, settingsWindow?.attachedSheet].compactMap { $0 })
        if updater?.sessionInProgress == true {
            windows.append(contentsOf: NSApp.windows.filter {
                $0.isVisible && $0 !== panel && $0 !== bridgePanel &&
                    !($0 is QLPreviewPanel)
            })
        }
        let excluded = [panel, bridgePanel, statusItem?.button?.window].compactMap { $0 }
        auxiliaryWindowLevels.synchronize(windows, excluding: excluded, above: panel.level)
    }

    func windowWillMove(_ notification: Notification) {
        guard !restoringSize, let window = notification.object as? NSWindow, window === panel,
              windowDragSession != nil, !hasActiveDialog,
              desiredVisible, !panel.inLiveResize, !surface.isResizing, attachedToNotch || anchoredCorner != nil else { return }
        attachedToNotch = false
        anchoredCorner = nil
        cornerKeepAliveFrame = nil
        presentation.beginWindowMove(pinned: model.pinned)
        model.pinned = windowAttachment.didDetach(currentlyPinned: model.pinned)
        hoverDismissal.reset()
        panel.allowsScreenTopOverlap = false
        updatePanelLevel()
        bridgePanel.orderOut(nil)
        bridgeView.setPresented(false, animated: false) {}
        surface.cancelAnimationsAndShow()
        updateSurfaceStyle()
    }

    private func finishWindowDragIfReleased() {
        guard let session = windowDragSession else {
            if presentation.windowMoving && NSEvent.pressedMouseButtons & 1 == 0 {
                presentation.endWindowMove(reduceMotion: reduceMotion)
                if !attachedToNotch, surface.overscanEnabled {
                    setPanelLogicalFrame(logicalPanelFrame, overscan: false)
                }
            }
            return
        }
        guard (NSEvent.pressedMouseButtons & 1) == 0 else { windowDragReleased = false; return }
        // performDrag returns immediately and may not deliver mouseUp. The
        // common-mode timer observes release, then lets the final frame settle.
        guard windowDragReleased else { windowDragReleased = true; return }
        windowDragSession = nil
        windowDragReleased = false
        presentation.endWindowMove(reduceMotion: reduceMotion)
        // Keep backing insets unchanged while AppKit owns the drag, then remove
        // them without moving any visible content when that drag is over.
        defer {
            if !attachedToNotch, surface.overscanEnabled {
                setPanelLogicalFrame(logicalPanelFrame, overscan: false)
            }
        }
        guard desiredVisible, !attachedToNotch, anchoredCorner == nil, !hasActiveDialog, let screen = panel.screen else { return }
        let moved = logicalPanelFrame.origin != session.origin
        if !moved, let corner = session.corner {
            anchoredCorner = corner
            model.pinned = windowAttachment.didAttach(currentlyPinned: model.pinned)
            hoverDismissal.reset()
            layoutCornerPanel(on: screen)
            return
        }
        guard (moved && model.settings.hotCorner == "notch" && HubWindowAttachmentPolicy.shouldReattach(frame: logicalPanelFrame,
                    screenVisibleFrame: screen.visibleFrame, sourceWidth: bridgeView.sourceWidth)) ||
                (!moved && session.wasAttached) else { return }
        attachedToNotch = true
        model.pinned = windowAttachment.didAttach(currentlyPinned: model.pinned)
        hoverDismissal.reset()
        layoutAttachedPanel(on: screen)
        if !embeddedAtNotch {
            bridgePanel.orderFrontRegardless()
            bridgeView.setPresented(true, animated: true) {}
        }
    }

    private func wakeFromTriggerClick(_ event: NSEvent) {
        guard HubTriggerClick.accepts(type: event.type, modifiers: event.modifierFlags),
              let model, model.settings.usesNotchClickToWake || model.settings.resolvedClickWakeWhenSuppressed,
              model.settings.triggerMode != "keyboard", !desiredVisible,
              windowDragSession == nil, settingsWindow?.isVisible != true,
              !hasActiveDialog, !NSMenuHasTrackingMenu(),
              !HubFileDragState.isDragging, !HubWorkspaceDragState.isDragging else { return }
        let pointer = HubTriggerClick.screenPoint(for: event)
        guard hoverActivationRegion(at: pointer).id != nil else { return }
        let suppressed = triggerSuppression.shouldSuppressHover(at: pointer,
            suppressFullScreen: model.settings.resolvedSuppressHoverInFullScreen)
        guard HubMouseWakeMode.resolve(mouseEnabled: true, normalClick: model.settings.usesNotchClickToWake,
            suppressed: suppressed, clickFallback: model.settings.resolvedClickWakeWhenSuppressed) == .click else { return }
        shownFromHover = true
        showPanel(atCursor: false, screenPoint: pointer)
    }

    private func tick() {
        HubStagingColumnGrip.GripView.active?.reconcile(mousePressed: NSEvent.pressedMouseButtons & 1 != 0,
                                                       now: ProcessInfo.processInfo.systemUptime)
        HubStagingCardDragBridge.HandleView.active?.reconcile(mousePressed: NSEvent.pressedMouseButtons & 1 != 0,
                                                             now: ProcessInfo.processInfo.systemUptime)
        HubFileDragState.reconcile(mousePressed: NSEvent.pressedMouseButtons & 1 != 0, now: ProcessInfo.processInfo.systemUptime)
        HubWorkspaceDragState.reconcile(mousePressed: NSEvent.pressedMouseButtons & 1 != 0, now: ProcessInfo.processInfo.systemUptime)
        guard let model, let panel else { return }
        surface.reconcileResize(mousePressed: NSEvent.pressedMouseButtons & 1 != 0)
        let uptime = ProcessInfo.processInfo.systemUptime
        surface.recoverStalledTransition(now: uptime)
        bridgeView.recoverStalledTransition(now: uptime)
        finishWindowDragIfReleased()
        updatePanelLevel()
        let fileDrag = HubFileDragState.isDragging || (presentation.fileDragActive && (NSEvent.pressedMouseButtons & 1) != 0)
        presentation.setFileDragActive(fileDrag)
        let now = Date()
        let pointer = NSEvent.mouseLocation
        let mousePressed = (NSEvent.pressedMouseButtons & 1) != 0
        notchDragGuard.update(enabled: model.settings.resolvedBlockMissionControlAtNotch &&
            model.settings.hotCorner == "notch" && model.settings.triggerMode != "keyboard",
            temporarilySuspended: windowDragSession != nil || settingsWindow?.isVisible == true || hasActiveDialog ||
                triggerSuppression.shouldSuppressHover(at: pointer,
                    suppressFullScreen: model.settings.resolvedSuppressHoverInFullScreen),
            now: ProcessInfo.processInfo.systemUptime)
        let regionID = hoveredRegionIdentifier(at: pointer)
        let hovering = regionID != nil
        let activationRegion = hoverActivationRegion(at: pointer)
        let fileSessionID = HubFileDragState.current?.id
        let canReturnFromFileDrag = fileDragReentry.isArmed && fileSessionID != nil && mousePressed &&
            model.settings.resolvedHideOnFileDragExit && model.settings.triggerMode != "keyboard" &&
            !desiredVisible && windowDragSession == nil && settingsWindow?.isVisible != true && !hasActiveDialog &&
            !HubWorkspaceDragState.isDragging &&
            !HubFileDragDismissal.menuBlocksDismissal(tracking: NSMenuHasTrackingMenu(), sessionID: fileSessionID, mousePressed: mousePressed)
        if fileDragReentry.update(sessionID: fileSessionID, mousePressed: mousePressed, regionID: activationRegion.id,
                                   now: ProcessInfo.processInfo.systemUptime, delay: model.settings.hoverDelay,
                                   strictDwell: activationRegion.strictDwell,
                                   enabled: canReturnFromFileDrag && !triggerSuppression.shouldSuppressHover(at: pointer,
                                    suppressFullScreen: model.settings.resolvedSuppressHoverInFullScreen)) {
            shownFromHover = true
            showPanel(atCursor: false)
        }
        let hoverEnabled = model.settings.triggerMode != "keyboard" && !desiredVisible && windowDragSession == nil &&
            settingsWindow?.isVisible != true && !hasActiveDialog && !NSMenuHasTrackingMenu() && !HubFileDragState.isDragging && !HubWorkspaceDragState.isDragging &&
            HubMouseWakeMode.resolve(mouseEnabled: true, normalClick: model.settings.usesNotchClickToWake,
                suppressed: triggerSuppression.shouldSuppressHover(at: pointer,
                    suppressFullScreen: model.settings.resolvedSuppressHoverInFullScreen),
                clickFallback: model.settings.resolvedClickWakeWhenSuppressed) == .hover
        if hoverActivation.update(regionID: activationRegion.id, now: ProcessInfo.processInfo.systemUptime,
                                  delay: model.settings.hoverDelay, enabled: hoverEnabled,
                                  strictDwell: activationRegion.strictDwell) {
            shownFromHover = true
            showPanel(atCursor: false)
        }
        guard !hasActiveDialog else { hoverDismissal.reset(); fileDragDismissal.reset(); return }
        if panel.isVisible, desiredVisible {
            guard !surface.blocksAutomaticDismissal(now: uptime), !bridgeView.isAnimating else { hoverDismissal.reset(); fileDragDismissal.reset(); return }
            let localPoint = surface.convert(panel.convertPoint(fromScreen: pointer), from: nil)
            let insideSurface = surface.containsVisiblePoint(localPoint)
            let bridgePoint = bridgeView.convert(bridgePanel.convertPoint(fromScreen: pointer), from: nil)
            let insideBridge = attachedToNotch && !embeddedAtNotch && bridgeView.containsVisiblePoint(bridgePoint)
            if insideSurface { hoverDismissal.notePointerEntered() }
            if !surface.isAnimating, !surface.isResizing, !HubFileDragState.isDragging, !HubWorkspaceDragState.isDragging, !HubMarqueeSelectionState.isSelecting, !panel.inLiveResize,
               HubStagingCardDragBridge.HandleView.active == nil, HubStagingColumnGrip.GripView.active == nil,
               windowDragSession == nil, now.timeIntervalSince(lastRefresh) > 2 {
                model.refreshInBackground(ifDue: true); lastRefresh = now
            }
            let menuOpen = HubFileDragDismissal.menuBlocksDismissal(tracking: NSMenuHasTrackingMenu(), sessionID: fileSessionID, mousePressed: mousePressed)
            let sheetOpen = hasActiveDialog || menuOpen || HubInlineFileNameEditor.isEditing(in: panel)
            let previewVisible = QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared()?.isVisible == true
            let insideCornerPath = cornerKeepAliveFrame.map { HubHoverGeometry.containsTriggerPoint(pointer, in: $0) } ?? false
            let outside = !insideSurface && !insideBridge && !insideCornerPath && !logicalPanelFrame.insetBy(dx: -12, dy: -12).contains(pointer) && !hovering
            let returningFromMenu = panelInteractionGrace.blocksDismissal(now: uptime, pointerInside: !outside)
            // Source ownership, pasteboard and native drag session remain alive
            // while the panel animates out. Never end/cancel the drag to hide it.
            // This explicit preference also allows pinned panels to make room.
            let dragOutside = !insideSurface && !insideBridge && !logicalPanelFrame.insetBy(dx: -12, dy: -12).contains(pointer)
            let canDismissDrag = model.settings.resolvedHideOnFileDragExit && !sheetOpen && !previewVisible &&
                settingsWindow?.isVisible != true && !HubWorkspaceDragState.isDragging && !HubMarqueeSelectionState.isSelecting &&
                !panel.inLiveResize && !surface.isResizing && windowDragSession == nil
            if fileDragDismissal.update(sessionID: fileSessionID, mousePressed: mousePressed, outside: dragOutside,
                                        now: ProcessInfo.processInfo.systemUptime, delay: model.settings.resolvedAutoHideDelay,
                                        enabled: canDismissDrag) {
                hidePanel()
                if !desiredVisible, let fileSessionID { fileDragReentry.arm(sessionID: fileSessionID) }
                return
            }
            // Keyboard/menu entry stays until focus leaves or the pointer has entered.
            // A drag or resize starts a fresh delay after it ends, never during it.
            let canDismiss = !returningFromMenu && !model.pinned && !sheetOpen && !previewVisible && settingsWindow?.isVisible != true &&
                !HubFileDragState.isDragging && !HubWorkspaceDragState.isDragging && !panel.inLiveResize && !surface.isResizing && (NSEvent.pressedMouseButtons & 1) == 0 &&
                hoverDismissal.mayDismissAfterOpening(shownFromHover: shownFromHover, panelIsKey: panel.isKeyWindow)
            if hoverDismissal.update(outside: outside, now: ProcessInfo.processInfo.systemUptime,
                                     delay: model.settings.resolvedAutoHideDelay, enabled: canDismiss) { hidePanel() }
        } else { hoverDismissal.reset(); fileDragDismissal.reset() }
    }

    private func hotspot(on screen: NSScreen) -> NSRect {
        let f = screen.frame
        switch model.settings.hotCorner {
        case "topLeft": return NSRect(x: f.minX, y: f.maxY - 12, width: 18, height: 12)
        case "topRight": return NSRect(x: f.maxX - 18, y: f.maxY - 12, width: 18, height: 12)
        case "bottomLeft": return NSRect(x: f.minX, y: f.minY, width: 18, height: 12)
        case "bottomRight": return NSRect(x: f.maxX - 18, y: f.minY, width: 18, height: 12)
        default:
            let left = screen.auxiliaryTopLeftArea, right = screen.auxiliaryTopRightArea
            let notchWidth = left.flatMap { l in right.map { $0.minX - l.maxX } } ?? 186
            let width = max(210, min(360, notchWidth + 32))
            let height = max(18, screen.safeAreaInsets.top + 10)
            return NSRect(x: f.midX - width / 2, y: f.maxY - height, width: width, height: height)
        }
    }

    private var hoveredRegionID: String? {
        hoveredRegionIdentifier(at: NSEvent.mouseLocation)
    }

    private func screenContaining(_ pointer: NSPoint, among screens: [NSScreen]) -> NSScreen? {
        // Prefer the normal half-open screen ownership at shared display edges;
        // include the exact outer top/right edge when the pointer is clamped there.
        // Determine ownership before eligibility, so an excluded display never
        // donates its shared boundary to an enabled neighbour.
        let allScreens = NSScreen.screens
        guard let owner = allScreens.first(where: { $0.frame.contains(pointer) })
            ?? allScreens.first(where: { HubHoverGeometry.containsTriggerPoint(pointer, in: $0.frame) }),
              screens.contains(where: { $0 === owner }) else { return nil }
        return owner
    }

    private func hoveredRegionIdentifier(at pointer: NSPoint) -> String? {
        let screens = model.settings.secondaryScreens ? NSScreen.screens : Array(NSScreen.screens.prefix(1))
        guard let screen = screenContaining(pointer, among: screens),
              HubHoverGeometry.containsTriggerPoint(pointer, in: hotspot(on: screen)) else { return nil }
        return hoverRegionIdentifier(on: screen)
    }

    /// Entry uses the actual notch and cursor footprint. The expanded hotspot
    /// remains a separate keep-alive area while the panel is already visible.
    private func hoverActivationRegion(at pointer: NSPoint) -> (id: String?, strictDwell: Bool) {
        let screens = model.settings.secondaryScreens ? NSScreen.screens : Array(NSScreen.screens.prefix(1))
        guard let screen = screenContaining(pointer, among: screens) else { return (nil, false) }
        let notch = model.settings.hotCorner == "notch" ? HubHoverGeometry.notchRect(
            screenFrame: screen.frame, safeTop: screen.safeAreaInsets.top,
            left: screen.auxiliaryTopLeftArea, right: screen.auxiliaryTopRightArea) : nil
        if model.settings.hotCorner == "notch", screen.safeAreaInsets.top > 0, notch == nil {
            // A temporarily unavailable notch geometry must not turn its
            // stricter entry rule back into a single-point trigger.
            return (nil, true)
        }
        guard HubHoverGeometry.containsTriggerPoint(pointer, in: hotspot(on: screen)) else { return (nil, notch != nil) }
        if let notch {
            // A fixed visible arrow footprint avoids transparent padding and
            // transient I-beam/resize cursors changing a stationary hover.
            guard let footprint = HubHoverCursor.footprint,
                  HubHoverGeometry.cursorQualifies(pointer: pointer, footprint: footprint, region: notch,
                      entryThreshold: CGFloat(model.settings.resolvedNotchEntryThreshold), screenTop: screen.frame.maxY) else { return (nil, true) }
        }
        return (hoverRegionIdentifier(on: screen), notch != nil)
    }

    private func hoverRegionIdentifier(on screen: NSScreen) -> String {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return "\(number?.stringValue ?? String(describing: screen.frame)):\(model.settings.hotCorner)"
    }

    private var hasActiveDialog: Bool {
        sharing.isBusy || updater?.sessionInProgress == true || HubWindowPresentation.isPresentingDialog || NSApp.modalWindow != nil || NSApp.windows.contains { $0.attachedSheet != nil }
    }

    private func configureNotchDragGuard() {
        let screens = NSScreen.screens
        let eligible = model.settings.secondaryScreens ? screens : Array(screens.prefix(1))
        let primaryTop = screens.first?.frame.maxY ?? 0
        let regions = eligible.compactMap { screen -> CGRect? in
            guard let notch = HubHoverGeometry.notchRect(screenFrame: screen.frame, safeTop: screen.safeAreaInsets.top,
                left: screen.auxiliaryTopLeftArea, right: screen.auxiliaryTopRightArea) else { return nil }
            return HubNotchDragFilter.quartzRect(notch, primaryTop: primaryTop)
        }
        notchDragGuard.configure(regions: regions)
    }

    private func applySettings() {
        guard model != nil, panel != nil else { return }
        configureNotchDragGuard()
        let language = model.settings.resolvedLanguage.resolved()
        if interfaceLanguage != language {
            interfaceLanguage = language
            configureMainMenu()
            settingsWindow?.title = L("FileDock 设置")
            let shortcut = model.settings.resolvedGlobalShortcuts.top.map { L(" · \($0.displayString) 显示 / 隐藏") } ?? ""
            statusItem?.button?.toolTip = L("FileDock\(shortcut) · 右键打开菜单")
        }
        music.setPlayerSelection(HubMusicPlayerSelection(rawValue: model.settings.resolvedMusicPlayer) ?? .automatic)
        music.setEnabled(model.settings.resolvedQQMusicEnabled)
        if registeredTriggerMode != model.settings.triggerMode || registeredShortcuts != model.settings.resolvedGlobalShortcuts { configureHotKeys() }
        preserveMenuBarAccess()
        let data = try? JSONEncoder().encode(model.settings)
        guard data != lastSettingsData else { return }
        lastSettingsData = data
        triggerSuppression.configure(enabled: model.settings.triggerMode != "keyboard",
                                     needsWindowProbe: model.settings.resolvedSuppressHoverInFullScreen,
                                     applicationRules: HubTriggerApplicationRules(
                                        blockedBundleIDs: model.settings.resolvedBlockedApplicationBundleIDs,
                                        allowedBundleIDs: model.settings.resolvedAllowedApplicationBundleIDs))
        let triggerSignature = [String(model.settings.usesNotchClickToWake), model.settings.triggerMode, model.settings.hotCorner,
                                String(model.settings.secondaryScreens), String(model.settings.hoverDelay), String(model.settings.resolvedNotchEntryThreshold),
                                String(model.settings.resolvedSuppressHoverInFullScreen),
                                "blocked", String(model.settings.resolvedBlockedApplicationBundleIDs.count)] + model.settings.resolvedBlockedApplicationBundleIDs +
                               ["allowed", String(model.settings.resolvedAllowedApplicationBundleIDs.count)] + model.settings.resolvedAllowedApplicationBundleIDs
        let signature = triggerSignature.joined(separator: "\u{0}")
        if signature != hoverSettingsSignature {
            hoverSettingsSignature = signature
            hoverActivation.cancelPendingDwell()
            fileDragReentry.cancelPendingDwell()
            triggerSuppression.refresh()
        }
        let appearance: NSAppearance?
        switch model.settings.resolvedAppearance {
        case "dark": appearance = NSAppearance(named: .darkAqua)
        case "light": appearance = NSAppearance(named: .aqua)
        default: appearance = nil
        }
        panel.appearance = appearance
        bridgePanel?.appearance = appearance
        settingsWindow?.appearance = appearance
        statusItem?.isVisible = model.settings.showMenuBarIcon
        updateSurfaceStyle()
        if surface.isResizing || panel.inLiveResize { return }
        if desiredVisible, panel.isVisible, let screen = panel.screen {
            if attachedToNotch || anchoredCorner != nil {
                if model.settings.hotCorner == "notch" {
                    anchoredCorner = nil; cornerKeepAliveFrame = nil; attachedToNotch = true
                    layoutAttachedPanel(on: attachmentScreen)
                    if desiredVisible && !embeddedAtNotch {
                        bridgePanel.orderFrontRegardless()
                        bridgeView.setPresented(true, animated: false) {}
                    }
                } else {
                    anchoredCorner = model.settings.hotCorner
                    layoutCornerPanel(on: attachmentScreen)
                }
                return
            }
            let visible = screen.visibleFrame
            let width = min(requestedPanelSize.width, visible.width - 24)
            let height = min(requestedPanelSize.height, visible.height - 24)
            if abs(logicalPanelFrame.width - width) > 1 || abs(logicalPanelFrame.height - height) > 1 {
                let top = logicalPanelFrame.maxY
                let x = min(max(logicalPanelFrame.minX, visible.minX + 12), visible.maxX - width - 12)
                let y = min(max(top - height, visible.minY + 12), visible.maxY - height - 4)
                restoringSize = true
                setPanelLogicalFrame(NSRect(x: x, y: y, width: width, height: height), overscan: surface.overscanEnabled)
                restoringSize = false
            }
        }
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === panel, desiredVisible else { return }
        beginPanelResize()
    }

    private func beginPanelResize() {
        presentation.setWindowResizing(true)
        model.beginInteractiveResize()
        surface.cancelAnimationsAndShow()
        if attachedToNotch && !embeddedAtNotch { bridgeView.cancelAnimationsAndShow() }
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === panel else { return }
        endPanelResize()
    }

    private func endPanelResize() {
        presentation.setWindowResizing(false)
        recordPanelSize()
        model.endInteractiveResize()
        guard desiredVisible else { return }
        if attachedToNotch { layoutAttachedPanel(on: attachmentScreen) }
        else if anchoredCorner != nil { layoutCornerPanel(on: attachmentScreen) }
    }

    func windowDidResize(_ notification: Notification) {
        guard desiredVisible, !restoringSize, let window = notification.object as? NSWindow, window === panel else { return }
        guard !surface.isResizing, !panel.inLiveResize else { return }
        recordPanelSize()
        if attachedToNotch { layoutAttachedPanel(on: attachmentScreen) }
        else if anchoredCorner != nil { layoutCornerPanel(on: attachmentScreen) }
    }

    private func recordPanelSize() {
        var settings = model.settings
        settings.width = logicalPanelFrame.width
        settings.height = logicalPanelFrame.height
        if settings != model.settings { model.settings = settings }
    }

    @objc private func checkForUpdates() {
        guard !hasActiveDialog else { return }
        if QLPreviewPanel.sharedPreviewPanelExists() { QLPreviewPanel.shared()?.orderOut(nil) }
        setPanelLevel(.normal)
        updater.checkForUpdates()
    }

    @objc func showSettings() {
        guard !hasActiveDialog else { return }
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 600),
                                  styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.title = L("FileDock 设置")
            window.level = .floating
            window.collectionBehavior = [.fullScreenAuxiliary]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentView = NSHostingView(rootView: HubSettingsView(model: model, music: music, updater: updater))
            window.center()
            settingsWindow = window
            settingsWindow?.appearance = panel.appearance
        }
        setPanelLevel(.floating)
        music.setConfigurationVisible(true)
        if settingsWindow?.isMiniaturized == true { settingsWindow?.deminiaturize(nil) }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === settingsWindow {
            music.setConfigurationVisible(false)
        }
    }

    func windowDidMiniaturize(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === settingsWindow { music.setConfigurationVisible(false) }
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === settingsWindow { music.setConfigurationVisible(true) }
    }

    private func setLoginItem(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            if SMAppService.mainApp.status == .requiresApproval {
                model.errorMessage = L("请在系统设置 → 通用 → 登录项中允许 FileDock。")
            }
        } catch { model.errorMessage = L("开机启动设置失败：\(error.localizedDescription)") }
        model.settings.launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func showPreview(_ urls: [URL]) {
        guard !hasActiveDialog else { return }
        previewURLs = HubInlinePreviewPolicy.quickLookURLs(urls)
        if previewURLs.isEmpty {
            if QLPreviewPanel.sharedPreviewPanelExists() { QLPreviewPanel.shared()?.orderOut(nil) }
            return
        }
        guard !previewURLs.isEmpty, let preview = QLPreviewPanel.shared() else { return }
        preview.dataSource = self
        preview.delegate = self
        preview.reloadData()
        updatePanelLevel()
        preview.level = HubWindowPresentation.previewLevel(browserLevel: panel.level)
        preview.makeKeyAndOrderFront(nil)
    }
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewURLs.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        guard previewURLs.indices.contains(index) else { return nil }
        return previewURLs[index] as NSURL
    }

    private func share(_ urls: [URL]) {
        guard !hasActiveDialog else { return }
        guard canStartSharing else { return }
        guard !urls.isEmpty, let view = panel.contentView else { return }
        sharing.showPicker(urls, securityScopedURLs: model.securityScopesForSharing(urls),
                           relativeTo: NSRect(x: view.bounds.midX, y: 30, width: 1, height: 1), of: view,
                           allowsAirDrop: model.settings.resolvedAirDropEnabled)
    }

    private func sendAirDrop(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard !hasActiveDialog else {
            model.errorMessage = L("请先完成或取消当前共享或对话框，再使用 AirDrop。")
            return
        }
        guard model.settings.resolvedAirDropEnabled else { return }
        guard canStartSharing else { return }
        sharing.send(urls, securityScopedURLs: model.securityScopesForSharing(urls), from: panel)
    }

    private var canStartSharing: Bool {
        guard model.fileOperationsInProgress == 0, !model.stagingTransferInProgress, !HubImportActivity.isBusy else {
            model.errorMessage = L("请等待当前文件操作完成后再共享。")
            return false
        }
        return true
    }

    private func setSharingPresentation(_ active: Bool) {
        hoverActivation.cancelPendingDwell()
        hoverDismissal.reset()
        if active {
            transitionGeneration += 1
            surface.cancelAnimationsAndShow()
            music.setVisible(false)
            // A Quick Look panel may own the same URLs. Closing it also avoids
            // restoring stale previews after the system sharing UI finishes.
            if QLPreviewPanel.sharedPreviewPanelExists() { QLPreviewPanel.shared()?.orderOut(nil) }
            var windows = [panel, bridgePanel, settingsWindow].compactMap { $0 }
            if NSColorPanel.sharedColorPanelExists { windows.append(NSColorPanel.shared) }
            sharingWindows.begin(windows)
        } else {
            let restore = !NSApp.isHidden && pendingTermination == nil
            sharingWindows.end(restoring: restore)
            if !restore { desiredVisible = false; presentation.previewVisible = false }
            music.setVisible(restore && desiredVisible)
            lastRefresh = Date()
        }
    }

    @objc private func showHelp() {
        guard !hasActiveDialog else { return }
        let alert = NSAlert()
        alert.messageText = "FileDock"
        let shortcuts = model.settings.resolvedGlobalShortcuts
        let topKey = shortcuts.top?.displayString ?? L("未设置")
        let cursorKey = shortcuts.cursor?.displayString ?? L("未设置")
        alert.informativeText = L("""
        将鼠标移至设置中选择的触发位置，或使用全局快捷键。在触发位置呼出：\(topKey)；光标旁呼出：\(cursorKey)。可在「设置 → 快捷键」中点击录制。

        文件夹工作区实时浏览目录；收藏工作区只保留文件引用。拖入文件夹默认移动，按住 Option 则复制；拖入收藏仅添加引用。通过「＋ → 固定最近使用到右上角」开启最近使用时钟入口，最近打开的文件排在前面。

        收藏旁的暂存区保存文件引用，可拖入、拖出，或批量复制／移动到指定文件夹；清空仅移除引用。设置 → 文件与工作区可关闭暂存入口；设置 → 呼出与交互可添加黑名单，或在全屏时暂停鼠标自动呼出；手动快捷键不受影响。

        右上角的收藏星标可右键隐藏，并可从「＋」菜单恢复。右键工作区标签可切换「仅显示图标」。

        ⌘↑ 返回上级并选中刚离开的文件夹；⌘↓ 进入所选文件夹，所选文件则由默认应用打开。⌘[ / ⌘] 或 ⌥← / ⌥→ 后退、前进。

        双击打开 · 空格预览 · ⌘C 复制 · ⌘⌥C 复制路径 · ⌘⌫ 移到废纸篓（确认后） · ⌘⇧[ / ] 切换工作区。

        面板可以拖动和调整大小。图钉使其保持显示。设置提供外观、触发位置、延迟、滚动和图标大小。
        """)
        alert.addButton(withTitle: L("知道了"))
        if panel.isVisible { alert.beginSheetModal(for: panel) } else { _ = HubWindowPresentation.runModal(alert) }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // File transfers run off-main. Quitting (including install-on-quit)
        // waits for actual writes instead of terminating halfway through a move.
        sharing.cancelPreparation()
        guard model != nil, hasPendingWrites else { return .terminateNow }
        if pendingTermination == nil {
            pendingTermination = Task { [weak self] in
                while let self, self.hasPendingWrites {
                    do { try await Task.sleep(nanoseconds: 100_000_000) } catch { return }
                }
                guard self != nil, !Task.isCancelled else { return }
                sender.reply(toApplicationShouldTerminate: true)
            }
        }
        return .terminateLater
    }

    private var hasPendingWrites: Bool {
        model.fileOperationsInProgress > 0 || model.stagingTransferInProgress || HubImportActivity.isBusy ||
            sharing.isBusy || todos.attaching || todoReminders?.isSynchronizing == true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel(atCursor: false)
        return true
    }
    func applicationWillTerminate(_ notification: Notification) {
        model?.save()
        music?.setVisible(false)
        timer?.invalidate()
        triggerSuppression.stop()
        notchDragGuard.stop()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        triggerClickMonitors.forEach { NSEvent.removeMonitor($0) }
        hotKeys.forEach { UnregisterEventHotKey($0) }
        if let hotKeyHandler { RemoveEventHandler(hotKeyHandler) }
        for token in notificationTokens {
            NotificationCenter.default.removeObserver(token)
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
    }
}

// NSMenu exposes no public global tracking flag. A visible menu is represented
// by the app's event loop mode, which also covers ordinary context menus.
@MainActor
private func NSMenuHasTrackingMenu() -> Bool { RunLoop.current.currentMode == .eventTracking }

@main
struct FileDockMain {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
