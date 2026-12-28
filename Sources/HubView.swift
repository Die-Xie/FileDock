import SwiftUI
import AppKit
import UniformTypeIdentifiers
import os

private let hubFileDropLogger = Logger(subsystem: "local.diexie.filedock", category: "FileDrop")

struct HubMenuButton: View {
    var title: String
    var systemImage: String
    var role: ButtonRole?
    var action: () -> Void
    init(_ title: String, systemImage: String, role: ButtonRole? = nil, action: @escaping () -> Void) { self.title = title; self.systemImage = systemImage; self.role = role; self.action = action }
    var body: some View {
        Button(role: role) { HubWindowPresentation.performMenuAction(action) } label: {
            Label(title, systemImage: systemImage)
        }
    }
}

/// Retain the one-click command until the user adds a staging tab.
@MainActor struct HubStageMenu: View {
    let model: HubModel
    let urls: [URL]

    var body: some View {
        let tabs = model.tabWorkspaces.filter { $0.isStagingTab && !(model.isStagingRoot && $0.id == model.selectedWorkspaceID) }
        let fixed = model.settings.resolvedStagingEnabled && !(model.isStagingRoot && model.isFixedStagingSelected)
        if !tabs.isEmpty {
            Menu {
                if fixed {
                    HubMenuButton(L("固定暂存区"), systemImage: "tray") { model.stageOnFixedShelf(urls) }
                    Divider()
                }
                ForEach(tabs) { tab in
                    HubMenuButton(tab.name.isEmpty ? L("暂存区") : tab.name, systemImage: tab.symbol) {
                        model.acceptFileDrop(urls, workspaceID: tab.id, directory: nil, copy: false)
                    }
                }
            } label: { Label(L("添加到暂存区或项目"), systemImage: "tray.and.arrow.down") }
        } else if fixed {
            HubMenuButton(L("添加到暂存区"), systemImage: "tray.and.arrow.down") { model.stageOnFixedShelf(urls) }
        }
    }
}

/// A shallow full-width tint gives the notch join a shared surface; the
/// cutout itself stays black until it clears the hardware safe area.
private struct HubNotchFusionGradient: View {
    let cutoutWidth: CGFloat
    let topInset: CGFloat
    let split: Bool
    let height: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        GeometryReader { geometry in
            let width = HubNotchFusionGeometry.width(container: geometry.size.width, cutout: cutoutWidth,
                                                      protectSideControls: colorScheme == .light)
            let half = HubNotchFusionGeometry.opaqueFraction(width: width, cutout: cutoutWidth)
            let left = 0.5 - half
            let right = 0.5 + half
            let baseOpacity = colorScheme == .dark ? 0.34 : 0.12
            ZStack(alignment: .top) {
                LinearGradient(stops: [.init(color: .black.opacity(baseOpacity), location: 0),
                                       .init(color: .black.opacity(baseOpacity * 0.55), location: 0.35),
                                       .init(color: .black.opacity(baseOpacity * 0.08), location: 0.75),
                                       .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                                                 .init(color: .white, location: 0.05),
                                                 .init(color: .white, location: 0.95),
                                                 .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
                LinearGradient(stops: HubNotchFusionGeometry.verticalStops(topInset: topInset, height: height, split: split).map {
                    .init(color: .black.opacity($0.opacity), location: $0.location)
                }, startPoint: .top, endPoint: .bottom)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                                             .init(color: .white.opacity(0.10), location: left * 0.28),
                                             .init(color: .white.opacity(0.45), location: left * 0.70),
                                             .init(color: .white, location: left),
                                             .init(color: .white, location: right),
                                             .init(color: .white.opacity(0.45), location: right + (1 - right) * 0.30),
                                             .init(color: .white.opacity(0.10), location: right + (1 - right) * 0.72),
                                             .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
                .frame(width: width, height: height)
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }.frame(height: height).allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct HubShortcutReorderRegions {
    var frames: [UUID: Anchor<CGRect>] = [:]
    var viewports: [Anchor<CGRect>] = []
}

private struct HubShortcutReorderRegionKey: PreferenceKey {
    static var defaultValue = HubShortcutReorderRegions()
    static func reduce(value: inout HubShortcutReorderRegions, nextValue: () -> HubShortcutReorderRegions) {
        let next = nextValue()
        value.frames.merge(next.frames, uniquingKeysWith: { _, new in new })
        value.viewports += next.viewports
    }
}

/// Publish the clip once for both private-icon sorting and the shared file
/// destination. Reuse tab viewport identifiers rather than adding a receiver.
private struct HubShortcutViewport: ViewModifier {
    let items: [HubShortcutItem]
    let favoriteID: UUID?
    let recentID: UUID?

    func body(content: Content) -> some View {
        content
            .transformAnchorPreference(key: HubShortcutReorderRegionKey.self, value: .bounds) { regions, anchor in
                regions.viewports.append(anchor)
            }
            .transformAnchorPreference(key: HubFileDropRegionKey.self, value: .bounds) { regions, anchor in
                for item in items {
                    regions[.tabViewport(item.dragID)] = anchor
                    if item == .favorite, let favoriteID { regions[.tabViewport(favoriteID)] = anchor }
                    if item == .recents, let recentID { regions[.tabViewport(recentID)] = anchor }
                }
            }
    }
}

// Keep stable file identities and alternating row indices without copying
// every FileEntry each time a lazy list redraws.
private struct HubListRows: RandomAccessCollection {
    let entries: [FileEntry]
    var startIndex: Int { entries.startIndex }
    var endIndex: Int { entries.endIndex }
    subscript(index: Int) -> (offset: Int, element: FileEntry) { (index, entries[index]) }
}

@MainActor
struct HubView: View {
    @ObservedObject var model: HubModel
    @ObservedObject var presentation: HubPresentationState
    let music: HubQQMusicController
    private var locale: Locale { model.settings.resolvedLanguage.locale }
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var viewModeSelection
    var onSettings: () -> Void
    var onClose: () -> Void
    var todos: HubTodoStore? = nil
    var onFileDropFeedbackChanged: ((HubFileDropFeedback?) -> Void)? = nil
    @State private var creatingStagingTab = false
    @State private var editingWorkspace: Workspace?
    @State private var folderStyleEntry: FileEntry?
    @State private var newFolder = false
    @State private var folderName = L("新建文件夹")
    @State private var pendingTrash: [URL] = []
    private struct Removal: Identifiable {
        let id: UUID
        let urls: [URL]
    }
    @State private var pendingRemoval: Removal?
    @State private var dropTargeted = false
    @State private var stagingDropTargeted = false
    @State private var stagingEdit: HubStagingGroupEdit?
    @State private var stagingReveal: HubStagingReveal?
    @State private var searchingWorkspaces = false
    @State private var linkedTodoURLs: [URL] = []
    @State private var chosenSearchTarget: HubSearchTarget?
    @State private var pendingSearchFile: HubSearchFile?
    @State private var removingProject: Workspace?
    @State private var stagingSurface = HubStagingSurface()
    @State private var stagingFolds: [UUID: HubStagingFolds] = [:]
    @State private var stagingProviderFeedback: HubFileDropFeedback?
    @State private var airDropTargeted = false
    @State private var showsAirDropHint = false
    @State private var fileDropTarget: URL?
    @State private var fileDropFeedback: HubFileDropFeedback?
    @State private var todoScroll = HubTodoScrollPosition()
    @State private var fileDragScroll = HubFileDragScroll()
    @State private var todoDropTarget = HubTodoDropTarget.idle
    @State private var nativeColorDropHint: (label: HubFinderLabel, text: String)?
    @State private var contentDropSize: CGSize = .zero
    @State private var workspaceHover = HubWorkspaceHoverController()
    @StateObject private var parentDirectory = HubParentDirectory()
    @StateObject private var workspaceSpringLoader = HubWorkspaceSpringLoader()
    @State private var workspaceRevealPointer: NSPoint?
    @State private var hoverSelection = HubWorkspaceHoverSelection()
    @State private var musicControlsFocused = false
    @StateObject private var activityVisibility = HubActivityVisibility()
    @State private var workspaceReordering = false
    @State private var tabRevealTask: Task<Void, Never>?
    @State private var renameEntry: FileEntry?
    @State private var renameName = ""
    @State private var renameSessionID = UUID()
    @State private var extensionRename: (entry: FileEntry, name: String)?

    var body: some View {
        VStack(spacing: 0) {
            workspaceBar
                .transformAnchorPreference(key: HubHeaderDragRegionKey.self, value: .bounds) { $0[.header] = $1 }
            Divider().opacity(0.55)
            if model.isTodoWorkspace, let todos {
                let dropMotion = HubInterfaceMotion(enabled: !reduceMotion && presentation.previewVisible &&
                    !presentation.surfaceAnimating && !presentation.windowResizing && !presentation.layoutChanging,
                    speed: model.settings.resolvedAnimationSpeed)
                HubTodoView(store: todos, fileModel: model, isPresented: presentation.previewVisible, dropTarget: todoDropTarget,
                            scrollPosition: todoScroll, dropMotion: dropMotion, hoverDelay: model.settings.switchDelay,
                            hoverEnabled: model.settings.resolvedHoverSwitchingEnabled &&
                                !presentation.defersFileRendering && !presentation.windowResizing && !workspaceReordering,
                            musicBar: { bottomMusicBar }) {
                    iconButton("arrow.clockwise", L("刷新")) { todos.reload() }
                    windowControls
                }
                .environment(\.hubRevealLinkedFile, { id, url in
                    guard model.isTodoWorkspace else { return }
                    prepareWorkspaceHover()
                    navigateToTarget(.file(workspace: id, url: url))
                })
                .modifier(HubContentRevealModifier(enabled: interfaceMotion.enabled,
                    speed: model.settings.resolvedAnimationSpeed, revealsOnAppear: true))
            } else {
                VStack(spacing: 0) { fileBrowser }
                    .coordinateSpace(name: HubStagingSpace.browser)
            }
        }
        .font(.system(size: model.settings.fontSize))
        .environment(\.locale, model.settings.resolvedLanguage.locale)
        .environment(\.hubInterfaceMotion, interfaceMotion)
        .background(alignment: .top) {
            if notchFusionActive {
                HubNotchFusionGradient(cutoutWidth: presentation.header.exclusionWidth,
                                       topInset: presentation.header.topInset, split: presentation.header.split,
                                       height: notchFusionHeight)
            }
        }
        .background(backgroundColor)
        .background(HubKeyMonitor(handler: handleKey))
        .overlayPreferenceValue(HubFileDropRegionKey.self) { anchors in
            GeometryReader { geometry in
                let regions = anchors.mapValues { geometry[$0] }
                nativeWorkspaceReorderDrop(regions: regions, size: geometry.size)
                    .frame(width: geometry.size.width, height: geometry.size.height)
                if let feedback = fileDropFeedback, feedback.action != .createStagingGroup,
                   !model.isTodoWorkspace || (feedback.action != .todoCreate && feedback.action != .todoAttach) {
                    feedback.overlay(in: geometry.size)
                }
                if model.stagingCardsActive { stagingPreview(fileDropFeedback, size: geometry.size) }
            }
        }
        .overlayPreferenceValue(HubShortcutReorderRegionKey.self) { regions in
            GeometryReader { geometry in
                nativeShortcutReorderDrop(regions: regions, geometry: geometry)
                    .frame(width: geometry.size.width, height: geometry.size.height)
            }
        }
        .overlayPreferenceValue(HubHeaderDragRegionKey.self) { anchors in
            GeometryReader { geometry in
                HubWindowDragHandle(dragRects: HubHeaderDragGeometry.rectangles(
                    in: CGRect(origin: .zero, size: geometry.size), regions: anchors.mapValues { geometry[$0] }))
                    .frame(width: geometry.size.width, height: geometry.size.height)
            }
        }
        // One native file destination owns the graph. Its hitTest passes
        // ordinary clicks, window movement and private workspace drags through.
        .overlayPreferenceValue(HubFileDropRegionKey.self) { anchors in
            GeometryReader { geometry in
                let regions = anchors.mapValues { geometry[$0] }
                let frames = Dictionary(uniqueKeysWithValues: regions.compactMap { key, frame -> (URL, CGRect)? in
                    if case .item(let url) = key { return (url, frame) }; return nil
                })
                nativeFileDrop(regions: regions, frames: frames, size: geometry.size)
                    .frame(width: geometry.size.width, height: geometry.size.height)
            }
        }
        .overlay(alignment: .bottom) {
            ZStack {
                if showsAirDropHint || (airDropTargeted && fileDropFeedback == nil) {
                    Text(showsAirDropHint ? L("将文件拖到 AirDrop 图标，或先选中文件再点按") : L("松开以通过 AirDrop 发送"))
                        .font(.caption).multilineTextAlignment(.center)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.horizontal, 12).padding(.bottom, 52)
                        .transition(.opacity)
                }
            }
            .animation(interfaceMotion.feedback, value: showsAirDropHint || airDropTargeted)
            .allowsHitTesting(false)
        }
        .task(id: showsAirDropHint) {
            guard showsAirDropHint else { return }
            do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { return }
            showsAirDropHint = false
        }
        .onReceive(NotificationCenter.default.publisher(for: hubFileDragDidEnd)) { _ in
            fileDragScroll.stop()
            presentation.setFileDragActive(false)
            workspaceSpringLoader.cancel()
            fileDropTarget = nil
            setTodoDropTarget(.idle)
            updateFileDropFeedback(nil)
            dropTargeted = false
            stagingDropTargeted = false
            airDropTargeted = false
            showsAirDropHint = false
        }
        .onReceive(NotificationCenter.default.publisher(for: hubWorkspaceDragDidEnd)) { _ in
            workspaceReordering = false
            workspaceSpringLoader.cancel()
            workspaceHover.cancel()
            workspaceRevealPointer = NSEvent.mouseLocation
        }
        .onReceive(NotificationCenter.default.publisher(for: hubWorkspaceDragDidBegin)) { _ in
            workspaceReordering = true
            tabRevealTask?.cancel()
        }
        .onChange(of: presentation.previewVisible) {
            activityVisibility.update(active: activityActive, presented: $0)
            prepareWorkspaceHover()
            if !$0 { clearFileDrop(); nativeColorDropHint = nil; showsAirDropHint = false; tabRevealTask?.cancel(); renameEntry = nil }
        }
        .onChange(of: presentation.fileDragActive) { if !$0 { nativeColorDropHint = nil } }
        .onChange(of: presentation.header) { _ in prepareWorkspaceHover() }
        .onChange(of: model.settings.resolvedHoverSwitchingEnabled) { _ in workspaceHover.cancel() }
        .onChange(of: model.settings.switchDelay) { _ in workspaceHover.cancel() }
        .onChange(of: canReceiveAirDrop) { if !$0 { showsAirDropHint = false; if airDropTargeted { clearFileDrop() } } }
        .onDisappear {
            clearFileDrop(); showsAirDropHint = false; workspaceHover.cancel(); tabRevealTask?.cancel()
            renameEntry = nil
            activityVisibility.update(active: false, presented: false)
        }
        .onAppear {
            prepareWorkspaceHover()
            activityVisibility.update(active: activityActive, presented: presentation.previewVisible)
        }
        .onChange(of: activityActive) { activityVisibility.update(active: $0, presented: presentation.previewVisible) }
        .onChange(of: model.search) { _ in renameEntry = nil }
        .onChange(of: model.selectedIDs) { selection in
            if let entry = renameEntry, !selection.contains(entry.url) { renameEntry = nil }
        }
        .onReceive(model.$entries) { entries in
            if let entry = renameEntry, !entries.contains(where: { $0.url == entry.url }) { renameEntry = nil }
        }
        .onChange(of: model.selectedWorkspaceID) { _ in
            renameEntry = nil
            stagingProviderFeedback = nil
            if stagingReveal?.workspace != model.selectedWorkspaceID { stagingReveal = nil }
            stagingEdit = nil
            fileDragScroll.stop()
            stagingSurface = HubStagingSurface()
            let current = model.selectedWorkspaceID
            if current == nil || hoverSelection.needsReveal(current) { workspaceHover.cancel() }
            hoverSelection.observe(current: current)
        }
        .onChange(of: model.currentURL) { _ in renameEntry = nil }
        .onChange(of: model.activeFileView) { _ in renameEntry = nil }
        .onChange(of: model.stagingCardsActive) { _ in renameEntry = nil; stagingProviderFeedback = nil }
        .sheet(isPresented: $searchingWorkspaces, onDismiss: finishWorkspaceSearch) {
            HubWorkspaceSearch(model: model, todos: todos, linkedFiles: linkedTodoURLs, onChoose: {
                chosenSearchTarget = $0
                searchingWorkspaces = false
            }, onDismiss: { searchingWorkspaces = false })
        }
        .onChange(of: model.directoryLoading) { loading in
            if !loading { finishSearchFileReveal() }
        }
        .onChange(of: model.selectionContext) { context in
            if let pendingSearchFile, pendingSearchFile.context != context { self.pendingSearchFile = nil }
        }
        .onChange(of: pendingSearchFile) { _ in finishSearchFileReveal() }
        .sheet(item: $stagingEdit) { edit in
            HubStagingGroupEditor(model: model, edit: edit) { id in
                renameEntry = nil
                stagingReveal = .init(workspace: model.selectedWorkspaceID, group: id)
            }
        }
        .onChange(of: dropTargeted) { if $0 { presentation.setFileDragActive(true) } }
        .sheet(item: $editingWorkspace) { WorkspaceEditor(model: model, workspace: $0, creating: false) }
        .sheet(isPresented: $creatingStagingTab) {
            WorkspaceEditor(model: model, workspace: Workspace(name: "", symbol: "tray.full", mode: .references, stagingTab: true), creating: true)
        }
        .sheet(item: $folderStyleEntry) { entry in
            HubFolderStyleEditor(entry: entry) { label, icon in model.performFinderAction(.folderStyle(label, icon), urls: [entry.url]) }
        }
        .alert(L("新建文件夹"), isPresented: $newFolder) {
            TextField(L("名称"), text: $folderName)
            Button(L("取消"), role: .cancel) { }
            Button(L("创建")) { model.createFolder(named: folderName) }
        }
        .alert(L("更改文件扩展名？"), isPresented: Binding(get: { extensionRename != nil }, set: { if !$0 { extensionRename = nil } })) {
            Button(L("取消"), role: .cancel) { extensionRename = nil }
            Button(L("保留原扩展名")) {
                if let request = extensionRename {
                    model.rename(request.entry, to: HubFileNameEditing.keepingExtension(from: request.entry.url.lastPathComponent, in: request.name))
                }
                extensionRename = nil
            }
            Button(L("使用新名称")) { if let request = extensionRename { model.rename(request.entry, to: request.name) }; extensionRename = nil }
                .keyboardShortcut(.defaultAction)
        } message: { Text(L("更改扩展名可能导致原来的应用无法识别文件，不会转换文件格式。")) }
        .alert(L("移除项目空间？"), isPresented: Binding(get: { removingProject != nil }, set: { if !$0 { removingProject = nil } }), presenting: removingProject) { project in
            Button(L("取消"), role: .cancel) {}
            Button(L("归档项目")) { model.setProjectArchived(project.id, archived: true) }
            Button(L("移除项目"), role: .destructive) { model.removeWorkspace(project.id) }
        } message: { project in
            Text(L("移除「\(project.name)」会清除分组和引用，原文件不受影响。归档可保留全部内容，稍后从加号菜单恢复。"))
        }
        .alert(L("移除暂存引用？"), isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }), presenting: pendingRemoval) { request in
            Button(L("取消"), role: .cancel) {}
            Button(L("移除引用"), role: .destructive) {
                model.removeStagedFiles(request.urls, from: request.id)
            }
        } message: { request in
            let name = model.workspaces.first { $0.id == request.id }?.name ?? L("暂存区")
            Text(L("将从「\(name)」移除 \(request.urls.count) 个引用。原文件保留在原处。"))
        }
        .alert(L("移到废纸篓？"), isPresented: Binding(get: { !pendingTrash.isEmpty }, set: { if !$0 { pendingTrash = [] } })) {
            Button(L("取消"), role: .cancel) { pendingTrash = [] }
            Button(L("移到废纸篓"), role: .destructive) { let urls = pendingTrash; pendingTrash = []; model.trash(urls) }
        } message: { Text(L("将 \(pendingTrash.count) 个项目移到系统废纸篓。可以在访达中恢复。")) }
        .alert(L("操作未完成"), isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button(L("好")) { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }

    @ViewBuilder private var fileBrowser: some View {
        browserBar.overlay {
            if model.stagingCardsActive { HubStagingDissolveHint(target: stagingSurface.dissolve) }
        }
        Divider().opacity(0.45)
        if let message = model.directoryLoadMessage {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                Text(message).font(.caption).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(L("重试")) { model.retryDirectoryLoad() }.controlSize(.small)
            }.padding(.horizontal, 16).padding(.vertical, 8)
        }
        if let notice = model.dropUndoNotice {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                Text(notice).font(.caption).lineLimit(2)
                Spacer(minLength: 0)
                Button { model.dropUndoNotice = nil } label: {
                    Image(systemName: "xmark")
                }.buttonStyle(.plain).accessibilityLabel(L("关闭"))
            }.padding(.horizontal, 16).padding(.vertical, 8)
        }
        content
            // Only the card layout moves between resting positions. Native
            // drag targets and ordinary directory rows keep fixed geometry.
            .transaction {
                if !model.stagingCardsActive || !stagingMotion.enabled {
                    $0.animation = nil
                    $0.disablesAnimations = true
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(HubContentRevealModifier(revisions: model.$contentRevision.eraseToAnyPublisher(),
                filterRevisions: model.$filterRevision.eraseToAnyPublisher(),
                enabled: interfaceMotion.enabled && !presentation.windowResizing && renameEntry == nil,
                speed: model.settings.resolvedAnimationSpeed))
            .overlay(alignment: .topTrailing) {
                activityIndicator
            }
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(dropTargeted && fileDropFeedback == nil && !model.isRecentsRoot && !model.stagingCardsActive ? Color.accentColor : .clear, lineWidth: 2).padding(4))
            .overlay {
                if model.stagingCardsActive {
                    stagingPreview(dropTargeted && fileDropFeedback == nil ? stagingProviderFeedback : nil, size: contentDropSize)
                }
            }
            .background(GeometryReader { geometry in Color.clear.preference(key: HubContentDropSizeKey.self, value: geometry.size) })
            .onPreferenceChange(HubContentDropSizeKey.self) { contentDropSize = $0 }
            .onDrop(of: HubWorkspaceFileDropDelegate.contentTypes, delegate: browserDropDelegate)
            .transformAnchorPreference(key: HubFileDropRegionKey.self, value: .bounds) { regions, anchor in regions[.content] = anchor }
        Divider().opacity(0.45)
        bottomMusicBar
        footer
    }

    private func stagingPreview(_ feedback: HubFileDropFeedback?, size: CGSize) -> some View {
        let motion = HubInterfaceMotion(enabled: !reduceMotion && presentation.previewVisible && !presentation.windowResizing,
                                        speed: model.settings.resolvedAnimationSpeed)
        return ZStack {
            if let feedback, feedback.action == .createStagingGroup {
                feedback.overlay(in: size).transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .animation(motion.feedback, value: feedback?.action == .createStagingGroup)
    }

    private var browserDropDelegate: HubContentFileDropDelegate {
        var delegate = HubContentFileDropDelegate(
            size: contentDropSize, types: HubWorkspaceFileDropDelegate.contentTypes,
            targeted: { dropTargeted = $0 }, receive: { receiveDrop($0, destination: model.currentURL) },
            accepts: { !model.groupingActive || model.colorLabelFilter != nil || !(HubFileDragState.current.map { HubFileDragData.shouldReorder($0, in: fileDragContext) } ?? false) })
        if model.stagingCardsActive {
            delegate.hoverPoint = { point in previewStagingProvider(point) }
            delegate.receiveAt = { point, providers in receiveStagingProvider(at: point, providers: providers) }
        }
        return delegate
    }

    @ViewBuilder private var bottomMusicBar: some View {
        if embeddedMusicLayout.placement == .bottom {
            HubQQMusicBar(controller: music, isPresented: presentation.previewVisible)
            Divider().opacity(0.45)
        }
    }

    private var interfaceMotion: HubInterfaceMotion {
        HubInterfaceMotion(enabled: !reduceMotion && !presentation.defersFileRendering && !presentation.windowResizing && !workspaceReordering,
                           speed: model.settings.resolvedAnimationSpeed)
    }

    // The thumbnail throttle lasts until the next mouse poll. The board can
    // settle immediately on release, but never move a destination under a drag.
    private var stagingMotion: HubInterfaceMotion {
        let dragging = presentation.fileDragActive && (NSEvent.pressedMouseButtons & 1) != 0
        return HubInterfaceMotion(enabled: !reduceMotion && presentation.previewVisible && !dragging &&
            fileDropFeedback == nil && !presentation.windowMoving && !presentation.windowResizing &&
            !presentation.surfaceAnimating && !presentation.layoutChanging && !workspaceReordering,
            speed: model.settings.resolvedAnimationSpeed)
    }

    private var activityActive: Bool { model.directoryLoading || model.fileOperationsInProgress > 0 }

    private var activityIndicator: some View {
        ZStack(alignment: .topTrailing) {
            if activityVisibility.visible {
                HStack(spacing: 7) {
                    ZStack {
                        ProgressView().controlSize(.small).opacity(activityActive ? 1 : 0)
                        Image(systemName: "checkmark").font(.caption).opacity(activityActive ? 0 : 1)
                    }.frame(width: 14, height: 14)
                    Text(!activityActive ? L("已完成") : model.fileOperationsInProgress > 0 ? L("正在处理文件…") : model.entries.isEmpty ? L("正在读取…") : L("已读取 \(model.entries.count) 项…"))
                        .font(.caption)
                }.padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule()).padding(10)
                    .transition(.opacity)
            }
        }
        .animation(interfaceMotion.feedback, value: activityVisibility.visible)
        .animation(interfaceMotion.feedback, value: activityActive)
        .allowsHitTesting(false)
    }

    private var embeddedMusicLayout: HubEmbeddedMusicLayout {
        HubEmbeddedMusicLayout.make(enabled: model.settings.resolvedQQMusicEnabled,
                                    embedded: presentation.header.embedded, split: presentation.header.split,
                                    exclusionWidth: presentation.header.exclusionWidth,
                                    topInset: presentation.header.topInset, fontSize: model.settings.fontSize)
    }

    private var compactMusicBar: some View {
        HubQQMusicBar(controller: music, compact: true,
                      compactWidth: embeddedMusicLayout.displayWidth, isPresented: presentation.previewVisible,
                      onControlFocusChange: { musicControlsFocused = $0 })
            .environment(\.colorScheme, notchFusionActive ? .dark : colorScheme)
            .background(Color.black.opacity(notchFusionActive ? 0.72 : 0), in: RoundedRectangle(cornerRadius: 7))
            .anchorPreference(key: HubHeaderDragRegionKey.self, value: .bounds) { [.music: $0] }
            .transformAnchorPreference(key: HubFileDropRegionKey.self, value: .bounds) { $0[.headerMusic] = $1 }
    }

    @ViewBuilder private var workspaceBar: some View {
        VStack(spacing: 0) {
            workspaceHeader
                .transformAnchorPreference(key: HubFileDropRegionKey.self, value: .bounds) { $0[.header] = $1 }
            if embeddedMusicLayout.placement == .headerRow {
                compactMusicBar
                    .frame(maxWidth: .infinity)
                    .frame(height: HubEmbeddedMusicLayout.rowHeight)
            }
        }
    }

    @ViewBuilder private var workspaceHeader: some View {
        if presentation.header.embedded && presentation.header.split {
            GeometryReader { geometry in
                let sideWidth = max(0, (geometry.size.width - presentation.header.exclusionWidth - 24) / 2)
                let layout = HubWorkspaceHeaderLayout.make(tabWidths: model.tabWorkspaces.map(workspaceTabWidth),
                                                           sideWidth: sideWidth,
                                                           measuredControlsWidth: workspaceControlsNaturalWidth)
                let leftWorkspaces = Array(model.tabWorkspaces.prefix(layout.splitIndex))
                let rightWorkspaces = Array(model.tabWorkspaces.dropFirst(layout.splitIndex))
                HStack(spacing: 0) {
                    workspaceLeading(leftWorkspaces, availableWidth: sideWidth)
                        .frame(width: sideWidth, alignment: .leading).clipped()
                    VStack(spacing: 0) {
                        if embeddedMusicLayout.placement == .notch {
                            Color.clear.frame(height: embeddedMusicLayout.controlTop)
                                .allowsHitTesting(false).accessibilityHidden(true)
                            compactMusicBar
                            Spacer(minLength: 4)
                        } else {
                            Color.clear.allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }.frame(width: presentation.header.exclusionWidth, height: geometry.size.height)
                    HStack(spacing: 0) {
                        if !rightWorkspaces.isEmpty {
                            workspaceLeading(rightWorkspaces, availableWidth: layout.rightViewportWidth)
                                .frame(width: layout.rightViewportWidth, alignment: .leading).clipped()
                        }
                        HubWindowDragHandle().frame(width: layout.dragWidth, height: 30).help(L("拖动窗口"))
                        workspaceHeaderControls(availableWidth: layout.controlsWidth)
                            .transformAnchorPreference(key: HubHeaderDragRegionKey.self, value: .bounds) { $0[.controls] = $1 }
                            .transformAnchorPreference(key: HubFileDropRegionKey.self, value: .bounds) { $0[.headerControls] = $1 }
                    }.frame(width: sideWidth).clipped()
                }.padding(.horizontal, 12).frame(height: geometry.size.height)
            }.frame(height: embeddedMusicLayout.headerHeight)
        } else {
            HStack(spacing: 8) {
                workspaceLeading(model.tabWorkspaces)
                HubWindowDragHandle().frame(minWidth: 32, maxWidth: .infinity, minHeight: 30, maxHeight: 30).help(L("拖动窗口"))
                workspaceHeaderControls(availableWidth: workspaceControlsNaturalWidth).fixedSize()
                    .transformAnchorPreference(key: HubHeaderDragRegionKey.self, value: .bounds) { $0[.controls] = $1 }
                    .transformAnchorPreference(key: HubFileDropRegionKey.self, value: .bounds) { $0[.headerControls] = $1 }
            }.padding(.horizontal, 12).padding(.vertical, 10)
                .padding(.top, presentation.header.embedded ? presentation.header.topInset +
                         (notchFusionActive ? HubNotchFusionGeometry.narrowToolbarClearance : 0) : 0)
        }
    }

    private func workspaceLeading(_ workspaces: [Workspace], availableWidth: CGFloat? = nil) -> some View {
        let tabWidthLimit = availableWidth.map { max(48, $0) }
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: HubWorkspaceHeaderLayout.tabSpacing) {
                    ForEach(workspaces) { workspace in
                        workspaceTab(workspace, maximumWidth: tabWidthLimit).id(workspace.id)
                    }
                }.padding(.vertical, 3)
                    .animation(interfaceMotion.selection, value: model.selectedWorkspaceID)
                    .animation(nil, value: interfaceMotion.enabled)
                    .backgroundPreferenceValue(HubHeaderDragRegionKey.self) { anchors in
                        GeometryReader { geometry in
                            let frame = model.selectedWorkspaceID.flatMap { anchors[.tab($0)] }.map { geometry[$0] }
                            headerSelectionPlate(frame: frame,
                                cornerRadius: model.selectedWorkspace?.iconOnly == true || model.selectedWorkspace?.name.isEmpty == true ? 6 : 8)
                        }
                    }
            }
            .contentShape(Rectangle()).clipped()
            .transformAnchorPreference(key: HubFileDropRegionKey.self, value: .bounds) { regions, anchor in
                for workspace in workspaces { regions[.tabViewport(workspace.id)] = anchor }
            }
            .transformAnchorPreference(key: HubHeaderDragRegionKey.self, value: .bounds) { regions, anchor in
                for workspace in workspaces { regions[.viewport(workspace.id)] = anchor }
            }
            .onHover { if !$0 { workspaceRevealPointer = nil } }
            .onAppear { revealSelectedWorkspace(in: workspaces, using: proxy) }
            .onChange(of: model.selectedWorkspaceID) { _ in
                if hoverSelection.needsReveal(model.selectedWorkspaceID) { revealSelectedWorkspace(in: workspaces, using: proxy) }
            }
            .onChange(of: workspaces.map(\.id)) { _ in revealSelectedWorkspace(in: workspaces, using: proxy) }
            .onChange(of: workspaces.map(\.name)) { _ in revealSelectedWorkspace(in: workspaces, using: proxy) }
            .onChange(of: workspaces.map(\.iconOnly)) { _ in revealSelectedWorkspace(in: workspaces, using: proxy) }
            .onChange(of: model.settings.fontSize) { _ in revealSelectedWorkspace(in: workspaces, using: proxy) }
            .onChange(of: availableWidth) { _ in revealSelectedWorkspace(in: workspaces, using: proxy) }
        }.frame(maxWidth: min(workspaceTabsWidth(workspaces), tabWidthLimit ?? workspaceTabsWidth(workspaces))).layoutPriority(1)
    }

    private func revealSelectedWorkspace(in workspaces: [Workspace], using proxy: ScrollViewProxy) {
        guard !HubWorkspaceDragState.isDragging, !HubFileDragState.isDragging,
              let id = model.selectedWorkspaceID, workspaces.contains(where: { $0.id == id }) else { return }
        workspaceHover.cancel()
        // Position after SwiftUI has laid out new/renamed tabs. Use minimal
        // scrolling so a tab already under the pointer stays in place.
        tabRevealTask?.cancel()
        tabRevealTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled, presentation.previewVisible, model.selectedWorkspaceID == id,
                  !HubWorkspaceDragState.isDragging, !HubFileDragState.isDragging else { return }
            workspaceRevealPointer = NSEvent.mouseLocation
            withAnimation(interfaceMotion.selection) { proxy.scrollTo(id) }
        }
    }

    @State private var stagingHoverID = UUID()
    private func prepareWorkspaceHover() {
        workspaceHover.cancel()
        hoverSelection.reset()
        workspaceRevealPointer = NSEvent.mouseLocation
    }

    private func commitWorkspaceHover(_ id: UUID, action: () -> Void) {
        tabRevealTask?.cancel()
        hoverSelection.record(id)
        action()
        // Opening staging for the first time can create its real workspace ID.
        if model.selectedWorkspaceID != id { hoverSelection.record(model.selectedWorkspaceID) }
    }

    private func selectWorkspaceFromClick(_ id: UUID) {
        prepareWorkspaceHover()
        model.selectWorkspace(id)
    }

    private func canHoverWorkspace(_ target: UUID) -> Bool {
        let ready = model.settings.resolvedHoverSwitchingEnabled && !searchingWorkspaces && renameEntry == nil && presentation.previewVisible && !presentation.windowMoving && !presentation.layoutChanging &&
            !presentation.surfaceAnimating && !HubWorkspaceDragState.isDragging && !HubFileDragState.isDragging &&
            NSEvent.pressedMouseButtons == 0
        guard HubWorkspaceHoverActivation.permits(target: target, current: model.selectedWorkspaceID, ready: ready,
            pointer: NSEvent.mouseLocation, origin: workspaceRevealPointer) else { return false }
        if workspaceRevealPointer != nil { workspaceRevealPointer = nil }
        return true
    }

    private func shortcutHover(_ phase: HoverPhase, key: UUID, action: @escaping () -> Void) {
        switch phase {
        case .ended:
            workspaceHover.cancel(target: key)
        case .active:
            guard canHoverWorkspace(key) else {
                workspaceHover.cancel(target: key); return
            }
            tabRevealTask?.cancel()
            workspaceHover.update(target: key, pointer: NSEvent.mouseLocation, delay: model.settings.switchDelay,
                                  canActivate: { canHoverWorkspace(key) }, activate: { commitWorkspaceHover(key, action: action) })
        }
    }

    @ViewBuilder private func fixedShortcut(_ item: HubShortcutItem) -> some View {
        switch item {
        case .favorite:
            if let favorite = model.fixedFavoriteWorkspace {
                Button { activateShortcut(.favorite) } label: {
                    HubWorkspaceShortcutLabel(symbol: model.selectedWorkspaceID == favorite.id ? "star.fill" : "star",
                                              selected: model.selectedWorkspaceID == favorite.id,
                                              targeted: workspaceSpringLoader.target == favorite.id)
                }.buttonStyle(.plain)
                    .accessibilityLabel(L("收藏：\(model.displayName(for: favorite))"))
                    .help(L("\(model.displayName(for: favorite)) · 右键可隐藏快捷入口"))
                    .onContinuousHover(coordinateSpace: CoordinateSpace.local) { shortcutHover($0, key: favorite.id, action: { model.selectWorkspace(favorite.id) }) }
                    .onDrop(of: HubWorkspaceFileDropDelegate.contentTypes, delegate: workspaceFileDrop(favorite))
                    .anchorPreference(key: HubFileDropRegionKey.self, value: .bounds) { [.workspace(favorite.id): $0] }
                    .contextMenu {
                        HubMenuButton(L("编辑收藏…"), systemImage: "pencil") { editingWorkspace = favorite }
                        HubMenuButton(L("隐藏收藏快捷入口"), systemImage: "eye.slash") { model.setFavoriteShortcutVisible(false) }
                    }
            }
        case .airDrop:
            if model.settings.resolvedAirDropEnabled {
                Button { activateShortcut(.airDrop) } label: { HubWorkspaceShortcutLabel(symbol: "airplayaudio", targeted: airDropTargeted) }
                    .buttonStyle(.plain)
                    .disabled(!canReceiveAirDrop || resolvingSearchFile)
                    .accessibilityLabel("AirDrop")
                    .help(airDropHelp)
                    .onDrop(of: HubAirDropFileDropDelegate.contentTypes, delegate: HubAirDropFileDropDelegate(
                        canReceive: { presentation.previewVisible && canReceiveAirDrop && !HubWorkspaceDragState.isDragging },
                        targeted: { active in
                            if active {
                                if !airDropTargeted {
                                    clearFileDrop()
                                    airDropTargeted = true
                                    showsAirDropHint = false
                                    workspaceHover.cancel()
                                    presentation.setFileDragActive(true)
                                }
                            } else {
                                airDropTargeted = false
                                if fileDropFeedback?.action == .airDrop { updateFileDropFeedback(nil) }
                            }
                        }, receive: receiveAirDropFiles))
                    .anchorPreference(key: HubFileDropRegionKey.self, value: .bounds) { [.airDrop: $0] }
            }
        case .recents:
            if let recent = model.fixedRecentWorkspace {
                Button { activateShortcut(.recents) } label: {
                    HubWorkspaceShortcutLabel(symbol: "clock",
                                              selected: model.selectedWorkspaceID == recent.id,
                                              targeted: workspaceSpringLoader.target == recent.id)
                }.buttonStyle(.plain)
                    .accessibilityLabel(L("最近使用：\(model.displayName(for: recent))"))
                    .help(L("\(model.displayName(for: recent)) · 右键可隐藏快捷入口"))
                    .onContinuousHover(coordinateSpace: CoordinateSpace.local) { shortcutHover($0, key: recent.id, action: { model.selectWorkspace(recent.id) }) }
                    .onDrop(of: HubWorkspaceFileDropDelegate.contentTypes, delegate: workspaceFileDrop(recent))
                    .anchorPreference(key: HubFileDropRegionKey.self, value: .bounds) { [.workspace(recent.id): $0] }
                    .contextMenu {
                        HubMenuButton(L("隐藏最近使用快捷入口"), systemImage: "eye.slash") { model.setRecentShortcutVisible(false) }
                    }
            }
        case .todo:
            Button { activateShortcut(.todo) } label: {
                HubWorkspaceShortcutLabel(symbol: "checkmark.circle", selected: model.isTodoWorkspace,
                    targeted: workspaceSpringLoader.target == item.dragID)
            }
            .buttonStyle(.plain).help(L("待办 · 拖入文件创建待办"))
            .accessibilityLabel(L("待办"))
            .anchorPreference(key: HubFileDropRegionKey.self, value: .bounds) { [.todoShortcut: $0] }
            .onContinuousHover(coordinateSpace: .local) {
                shortcutHover($0, key: item.dragID, action: { model.selectWorkspace(item.dragID) })
            }
            .contextMenu {
                HubMenuButton(L("隐藏待办入口"), systemImage: "eye.slash") { model.setTodoShortcutVisible(false) }
            }
        case .staging:
            if model.settings.resolvedStagingEnabled {
                Button { activateShortcut(.staging) } label: {
                    HubWorkspaceShortcutLabel(symbol: model.fixedStagedURLs.isEmpty ? "tray" : "tray.full.fill",
                                              count: model.fixedStagedURLs.count, selected: model.isFixedStagingSelected,
                                              targeted: stagingDropTargeted)
                }.buttonStyle(.plain)
                    .accessibilityLabel(L("暂存区，\(model.fixedStagedURLs.count) 个项目"))
                    .help(L("暂存区 · 拖入文件暂存引用，点击查看，右键快速转移"))
                    .onContinuousHover(coordinateSpace: CoordinateSpace.local) { shortcutHover($0, key: model.settings.stagingWorkspaceID ?? stagingHoverID, action: { model.openStagingWorkspace() }) }
                    .onDrop(of: HubWorkspaceFileDropDelegate.contentTypes, delegate: HubWorkspaceFileDropDelegate(
                        id: model.settings.stagingWorkspaceID ?? stagingHoverID, loader: workspaceSpringLoader,
                        delay: model.settings.switchDelay,
                        canActivate: { presentation.previewVisible && model.settings.resolvedStagingEnabled && !HubWorkspaceDragState.isDragging },
                        activate: { if !model.isFixedStagingSelected { model.openStagingWorkspace() } },
                        targeted: { stagingDropTargeted = $0; if $0 { presentation.setFileDragActive(true) } }, receive: { receiveStagingDrop($0, fixed: true) }))
                    .anchorPreference(key: HubFileDropRegionKey.self, value: .bounds) { [.staging: $0] }
                    .contextMenu {
                        HubMenuButton(L("打开暂存区"), systemImage: "tray") { model.openStagingWorkspace() }
                        if model.currentURL != nil {
                            HubMenuButton(L("复制全部到当前文件夹"), systemImage: "doc.on.doc") { model.transferStagingToCurrentFolder(copy: true) }
                                .disabled(model.fixedStagedURLs.isEmpty || model.stagingTransferInProgress)
                            HubMenuButton(L("移动全部到当前文件夹"), systemImage: "folder") { model.transferStagingToCurrentFolder(copy: false) }
                                .disabled(model.fixedStagedURLs.isEmpty || model.stagingTransferInProgress)
                        }
                        HubMenuButton(L("复制全部到…"), systemImage: "doc.on.doc") { model.chooseStagingTransfer(copy: true, urls: model.fixedStagedURLs, fixed: true) }
                            .disabled(model.fixedStagedURLs.isEmpty || model.stagingTransferInProgress)
                        HubMenuButton(L("移动全部到…"), systemImage: "folder") { model.chooseStagingTransfer(copy: false, urls: model.fixedStagedURLs, fixed: true) }
                            .disabled(model.fixedStagedURLs.isEmpty || model.stagingTransferInProgress)
                        Divider()
                        HubMenuButton(L("清空暂存引用"), systemImage: "minus.circle") {
                            if let id = model.stagingWorkspace?.id, !model.fixedStagedURLs.isEmpty {
                                pendingRemoval = Removal(id: id, urls: model.fixedStagedURLs)
                            }
                        }
                            .disabled(model.fixedStagedURLs.isEmpty || model.stagingTransferInProgress)
                        HubMenuButton(L("关闭暂存区"), systemImage: "eye.slash") { model.setStagingEnabled(false) }
                    }
            }
        }
    }

    private func shortcutTitle(_ item: HubShortcutItem) -> String {
        switch item {
        case .favorite: return model.fixedFavoriteWorkspace.map { model.displayName(for: $0) } ?? L("收藏")
        case .airDrop: return "AirDrop"
        case .recents: return model.fixedRecentWorkspace.map { model.displayName(for: $0) } ?? L("最近使用")
        case .staging: return L("暂存区")
        case .todo: return L("待办")
        }
    }

    private func shortcutSymbol(_ item: HubShortcutItem) -> String {
        switch item {
        case .favorite: return model.fixedFavoriteWorkspace?.id == model.selectedWorkspaceID ? "star.fill" : "star"
        case .airDrop: return "airplayaudio"
        case .recents: return "clock"
        case .staging: return model.fixedStagedURLs.isEmpty ? "tray" : "tray.full.fill"
        case .todo: return "checkmark.circle"
        }
    }

    private var airDropHelp: String {
        if resolvingSearchFile { return L("正在读取文件信息…") }
        if model.isStagingRoot && model.selectedIDs.isEmpty {
            if stagingFiltered {
                return model.visibleEntries.isEmpty ? L("没有匹配的项目") : L("AirDrop · 分享匹配的 \(model.visibleEntries.count) 项")
            }
            return L("AirDrop · 分享全部 \(model.stagedURLs.count) 项")
        }
        return L("AirDrop · 拖入文件，或先选择文件后点按")
    }

    private func activateShortcut(_ item: HubShortcutItem) {
        guard model.visibleShortcutItems.contains(item) else { return }
        prepareWorkspaceHover()
        switch item {
        case .favorite:
            if let favorite = model.fixedFavoriteWorkspace { model.selectWorkspace(favorite.id) }
        case .airDrop:
            guard canReceiveAirDrop, !resolvingSearchFile else { return }
            let urls = model.shortcutShareURLs
            guard !urls.isEmpty else { showsAirDropHint = true; return }
            queueAirDropFiles(urls)
        case .recents:
            if let recent = model.fixedRecentWorkspace { model.selectWorkspace(recent.id) }
        case .staging: model.openStagingWorkspace()
        case .todo: model.selectWorkspace(item.dragID)
        }
    }

    private var workspaceCloseVisible: Bool {
        presentation.windowMoving ? presentation.movingPinned : model.pinned
    }

    private var workspaceControlsNaturalWidth: CGFloat {
        HubWorkspaceControlsLayout.make(shortcutCount: model.visibleShortcutItems.count,
            closeVisible: workspaceCloseVisible, availableWidth: .greatestFiniteMagnitude).naturalWidth
    }

    @ViewBuilder private func workspaceHeaderControls(availableWidth: CGFloat) -> some View {
        let layout = HubWorkspaceControlsLayout.make(shortcutCount: model.visibleShortcutItems.count,
            closeVisible: workspaceCloseVisible, availableWidth: availableWidth)
        if layout.scrollsWholeStrip {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: HubWorkspaceHeaderLayout.tabSpacing) {
                        if !model.visibleShortcutItems.isEmpty { workspaceShortcutStrip }
                        workspaceActionControls
                    }.fixedSize()
                }.frame(width: layout.width, height: HubWorkspaceShortcutLabel.height).clipped()
                    .modifier(HubShortcutViewport(items: model.visibleShortcutItems,
                        favoriteID: model.fixedFavoriteWorkspace?.id, recentID: model.fixedRecentWorkspace?.id))
                    .task(id: [layout.width, layout.naturalWidth]) {
                        await Task.yield()
                        guard !Task.isCancelled, !HubWorkspaceDragState.isDragging, !HubFileDragState.isDragging else { return }
                        proxy.scrollTo("filedock.header.add", anchor: .trailing)
                    }
            }
        } else {
            HStack(spacing: model.visibleShortcutItems.isEmpty ? 0 : HubWorkspaceHeaderLayout.tabSpacing) {
                if !model.visibleShortcutItems.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        workspaceShortcutStrip
                    }.frame(width: layout.shortcutViewportWidth, height: HubWorkspaceShortcutLabel.height).clipped()
                        .modifier(HubShortcutViewport(items: model.visibleShortcutItems,
                            favoriteID: model.fixedFavoriteWorkspace?.id, recentID: model.fixedRecentWorkspace?.id))
                }
                HStack(spacing: HubWorkspaceHeaderLayout.tabSpacing) { workspaceActionControls }.fixedSize()
            }.frame(width: layout.width, height: HubWorkspaceShortcutLabel.height)
        }
    }

    private var workspaceShortcutStrip: some View {
        HStack(spacing: HubWorkspaceHeaderLayout.tabSpacing) { workspaceShortcutControls }
            .animation(interfaceMotion.selection, value: model.selectedWorkspaceID)
            .animation(nil, value: interfaceMotion.enabled)
            .backgroundPreferenceValue(HubShortcutReorderRegionKey.self) { regions in
                GeometryReader { geometry in
                    let frame = selectedShortcutID.flatMap { regions.frames[$0] }.map { geometry[$0] }
                    headerSelectionPlate(frame: frame, cornerRadius: 6)
                }
            }
            .fixedSize()
    }

    private var selectedShortcutID: UUID? {
        guard let selected = model.selectedWorkspaceID else { return nil }
        if model.fixedFavoriteWorkspace?.id == selected { return HubShortcutItem.favorite.dragID }
        if model.fixedRecentWorkspace?.id == selected { return HubShortcutItem.recents.dragID }
        if model.isFixedStagingSelected { return HubShortcutItem.staging.dragID }
        if model.isTodoWorkspace { return HubShortcutItem.todo.dragID }
        return nil
    }

    private func headerSelectionPlate(frame: CGRect?, cornerRadius: CGFloat) -> some View {
        HubSelectionPlate(selectionFrame: frame, cornerRadius: cornerRadius,
            motion: HubInterfaceMotion(enabled: interfaceMotion.enabled && !presentation.windowResizing,
                                       speed: model.settings.resolvedAnimationSpeed))
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    @ViewBuilder private var workspaceShortcutControls: some View {
        ForEach(model.visibleShortcutItems) { item in
            fixedShortcut(item)
                .overlay(HubWorkspaceDragBridge(
                    workspaceID: item.dragID, title: shortcutTitle(item),
                    domain: .shortcut, symbol: shortcutSymbol(item),
                    acceptsReorderDrops: false,
                    onSelect: { activateShortcut(item) },
                    onReorder: { source, target, after in
                        model.reorderShortcut(sourceID: source, targetID: target, after: after)
                    },
                    onDragStateChanged: { _ in
                        clearFileDrop()
                        workspaceHover.cancel()
                        workspaceRevealPointer = NSEvent.mouseLocation
                    }))
                .anchorPreference(key: HubShortcutReorderRegionKey.self, value: .bounds) {
                    HubShortcutReorderRegions(frames: [item.dragID: $0])
                }
        }
    }

    @ViewBuilder private var workspaceActionControls: some View {
        Menu {
            HubMenuButton(L("新建项目空间…"), systemImage: "tray.full") { creatingStagingTab = true }
            HubMenuButton(L("文件夹工作区…"), systemImage: "folder.badge.plus") { model.chooseWorkspace(mode: .folder) }
            HubMenuButton(L("文件与文件夹合集…"), systemImage: "square.stack.3d.up") { model.chooseWorkspace(mode: .references) }
            Divider()
            HubMenuButton(L("全局搜索"), systemImage: "magnifyingglass", action: openWorkspaceSearch)
            if !model.archivedProjects.isEmpty {
                Menu(L("已归档的项目")) {
                    ForEach(model.archivedProjects) { project in
                        HubMenuButton(project.name.isEmpty ? L("项目空间") : project.name, systemImage: "arrow.uturn.backward") {
                            model.setProjectArchived(project.id, archived: false)
                        }.disabled(model.historyBusy)
                    }
                }
            }
            Menu(L("管理快捷入口")) {
                Toggle(L("固定收藏到右上角"), isOn: Binding(
                    get: { model.fixedFavoriteWorkspace != nil },
                    set: { model.setFavoriteShortcutVisible($0) }))
                Toggle(L("固定最近使用到右上角"), isOn: Binding(
                    get: { model.settings.resolvedRecentShortcutEnabled },
                    set: { model.setRecentShortcutVisible($0) }))
                Toggle(L("显示固定暂存区"), isOn: Binding(
                    get: { model.settings.resolvedStagingEnabled },
                    set: { model.setStagingEnabled($0) }))
                Toggle(L("显示待办"), isOn: Binding(
                    get: { model.settings.resolvedTodoShortcutEnabled },
                    set: { model.setTodoShortcutVisible($0) }))
                Toggle(L("启用 AirDrop"), isOn: Binding(
                    get: { model.settings.resolvedAirDropEnabled },
                    set: { model.settings.airDropEnabled = $0 }))
            }
        } label: { Image(systemName: "plus").font(.system(size: 14, weight: .medium)).frame(width: HubWorkspaceShortcutLabel.width, height: HubWorkspaceShortcutLabel.height) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden)
            .frame(width: HubWorkspaceShortcutLabel.width, height: HubWorkspaceShortcutLabel.height).clipped()
            .id("filedock.header.add")
            .accessibilityLabel(L("添加工作区")).help(L("添加工作区"))
        if workspaceCloseVisible {
            Button { onClose() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).frame(width: HubWorkspaceShortcutLabel.width, height: HubWorkspaceShortcutLabel.height) }.buttonStyle(.plain).foregroundStyle(.secondary).help(L("收起 (Esc)"))
        }
    }

    private var stagingActions: some View {
        let selected = !model.selectedIDs.isEmpty
        let matches = !selected && model.stagingCardsActive && stagingFiltered
        let context = model.selectionContext
        let unavailable = resolvingSearchFile || model.stagedURLs.isEmpty || (matches && model.visibleEntries.isEmpty)
        let add = Button {
            guard context == model.selectionContext else { return }
            stagingEdit = .init(workspaceID: context.workspaceID)
        } label: {
            Label(L("新建分组"), systemImage: "plus")
        }.help(L("新建分组（⇧⌘N）"))
        let removeTitle = selected ? L("移除所选引用") : matches ? L("移除匹配的引用") : L("清空暂存引用")
        let clear = Button {
            guard context == model.selectionContext, !resolvingSearchFile else { return }
            let files = model.stagingActionURLs
            if let id = model.currentShelf?.id, !files.isEmpty {
                pendingRemoval = Removal(id: id, urls: files)
            }
        } label: {
            Label(removeTitle, systemImage: "minus.circle")
        }.disabled(unavailable).help(removeTitle)
        let transfers = HStack(spacing: 5) {
            stagingTransferButton(copy: true, matches: matches)
            stagingTransferButton(copy: false, matches: matches)
        }.disabled(unavailable)
        return HStack(spacing: 6) {
            if model.stagingTransferInProgress {
                ProgressView().controlSize(.small).help(L("正在转移文件…"))
                ViewThatFits(in: .horizontal) {
                    Text(L("正在转移文件…")).font(.caption).fixedSize()
                    Color.clear.frame(width: 0, height: 1)
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        add
                        if selected { stagingGroupMenu(model.selectedURLs) }
                        transfers.labelStyle(.titleOnly)
                        clear.labelStyle(.iconOnly)
                    }.fixedSize()
                    HStack(spacing: 6) {
                        add
                        if selected { stagingGroupMenu(model.selectedURLs) }
                        transfers.labelStyle(.iconOnly)
                        clear.labelStyle(.iconOnly)
                    }.fixedSize()
                    HStack(spacing: 5) {
                        add.labelStyle(.iconOnly)
                        Menu {
                            if selected { stagingGroupMenu(model.selectedURLs) }
                            stagingTransferButton(copy: true, matches: matches).disabled(unavailable)
                            stagingTransferButton(copy: false, matches: matches).disabled(unavailable)
                            Divider()
                            clear
                        } label: { Label(L("批量操作"), systemImage: "ellipsis.circle") }
                        .labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden)
                        .fixedSize().help(L("批量操作"))
                    }.fixedSize()
                }
            }
        }
        .controlSize(.small).buttonStyle(.bordered)
        .frame(minWidth: 68, maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain).accessibilityLabel(L("暂存区"))
    }

    private func stagingTransferButton(copy: Bool, matches: Bool) -> some View {
        let title: String
        if matches { title = copy ? L("复制匹配项到…") : L("移动匹配项到…") }
        else if model.selectedIDs.isEmpty { title = copy ? L("复制全部到…") : L("移动全部到…") }
        else { title = copy ? L("复制所选到…") : L("移动所选到…") }
        let context = model.selectionContext
        return Button {
            guard context == model.selectionContext, !resolvingSearchFile else { return }
            model.chooseStagingTransfer(copy: copy, urls: model.stagingActionURLs)
        } label: {
            Label(title, systemImage: copy ? "doc.on.doc" : "folder")
        }.help(title)
    }

    private func stagingGroupMenu(_ urls: [URL]) -> some View {
        let request = HubStagingGroupEdit(workspaceID: model.selectedWorkspaceID, urls: urls)
        return Menu(L("移至分组")) {
            HubMenuButton(L("用所选项新建分组…"), systemImage: "plus") {
                if request.isCurrent(in: model) { stagingEdit = request }
            }
            Divider()
            HubMenuButton(L("未分组"), systemImage: "tray") {
                guard request.isCurrent(in: model) else { return }
                model.stageFiles(urls, in: nil, on: request.workspaceID)
            }
            ForEach(model.stagingGroups) { group in
                HubMenuButton(group.name, systemImage: "rectangle.stack") {
                    guard request.isCurrent(in: model) else { return }
                    if model.stageFiles(urls, in: group.id, on: request.workspaceID) {
                        stagingReveal = .init(workspace: request.workspaceID, group: group.id)
                    }
                }
            }
        }
    }

    private func workspaceTabWidth(_ workspace: Workspace) -> CGFloat {
        let font = NSFont.systemFont(ofSize: model.settings.fontSize)
        if workspace.iconOnly == true || workspace.name.isEmpty { return HubWorkspaceShortcutLabel.width }
        return 40 + 6 + (model.displayName(for: workspace) as NSString).size(withAttributes: [.font: font]).width
    }

    private func workspaceTabsWidth(_ workspaces: [Workspace]) -> CGFloat {
        workspaces.reduce(CGFloat(0)) { $0 + workspaceTabWidth($1) }
            + CGFloat(max(0, workspaces.count - 1)) * HubWorkspaceHeaderLayout.tabSpacing
    }

    private var fileDragContext: HubFileDragContext {
        HubFileDragContext(workspaceID: model.selectedWorkspaceID, directory: model.currentURL)
    }

    private func workspaceTab(_ workspace: Workspace, maximumWidth: CGFloat? = nil) -> some View {
        let iconOnly = workspace.iconOnly == true || workspace.name.isEmpty
        return Button { selectWorkspaceFromClick(workspace.id) } label: {
            HStack(spacing: 6) {
                workspaceIcon(workspace).frame(width: 16, height: 16)
                    .animation(interfaceMotion.feedback, value: model.selectedWorkspaceID)
                    .animation(nil, value: interfaceMotion.enabled)
                if workspace.iconOnly != true && !workspace.name.isEmpty { Text(model.displayName(for: workspace)).lineLimit(1).truncationMode(.tail) }
            }
            .frame(maxWidth: iconOnly ? nil : maximumWidth.map { max(24, $0 - 24) }, alignment: .leading)
            .padding(.horizontal, iconOnly ? (HubWorkspaceShortcutLabel.width - 16) / 2 : 12).padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(workspace.name.isEmpty ? workspace.mode.title : model.displayName(for: workspace))
        .help(model.displayName(for: workspace) + "\n" + (workspace.mode == .recents ? L("自动更新最近使用的文件") : workspace.isStagingTab ? L("项目空间") : workspace.rootPath ?? L("文件与文件夹合集")))
        .onContinuousHover(coordinateSpace: CoordinateSpace.local) { phase in
            shortcutHover(phase, key: workspace.id, action: { model.selectWorkspace(workspace.id) })
        }
        .contextMenu {
            HubMenuButton(L("编辑工作区…"), systemImage: "pencil") { editingWorkspace = workspace }
            Toggle(L("仅显示图标"), isOn: Binding(
                get: { model.workspaces.first(where: { $0.id == workspace.id })?.iconOnly == true },
                set: { model.setWorkspaceIconOnly(id: workspace.id, enabled: $0) }))
            if let index = model.tabWorkspaces.firstIndex(where: { $0.id == workspace.id }) {
                HubMenuButton(L("向左移动"), systemImage: "arrow.left") {
                    let tabs = model.tabWorkspaces
                    if let current = tabs.firstIndex(where: { $0.id == workspace.id }), current > 0 {
                        model.reorderWorkspace(workspace.id, relativeTo: tabs[current - 1].id, after: false)
                    }
                }.disabled(index == 0)
                HubMenuButton(L("向右移动"), systemImage: "arrow.right") {
                    let tabs = model.tabWorkspaces
                    if let current = tabs.firstIndex(where: { $0.id == workspace.id }), current + 1 < tabs.count {
                        model.reorderWorkspace(workspace.id, relativeTo: tabs[current + 1].id, after: true)
                    }
                }.disabled(index == model.tabWorkspaces.count - 1)
            }
            Divider()
            if workspace.isStagingTab {
                Toggle(L("转移后保留引用"), isOn: Binding(
                    get: { model.workspaces.first(where: { $0.id == workspace.id })?.retainsStagedFiles == true },
                    set: { model.setProjectRetainsFiles(workspace.id, enabled: $0) }))
                    .disabled(model.historyBusy)
                HubMenuButton(L("归档项目"), systemImage: "archivebox") {
                    model.setProjectArchived(workspace.id, archived: true)
                }.disabled(model.historyBusy)
                HubMenuButton(L("移除项目…"), systemImage: "minus.circle") { removingProject = workspace }
                    .disabled(model.historyBusy)
            } else {
                if model.canConvertCollectionToProject(workspace) {
                    HubMenuButton(L("转为项目空间"), systemImage: "tray.full") {
                        model.convertCollectionToProject(workspace.id)
                    }.disabled(model.historyBusy)
                }
                HubMenuButton(L("移除工作区"), systemImage: "minus.circle") { model.removeWorkspace(workspace.id) }
            }
        }
        .overlay(HubWorkspaceDragBridge(
            workspaceID: workspace.id,
            title: workspace.name.isEmpty ? L("工作区") : model.displayName(for: workspace),
            acceptsReorderDrops: false,
            onSelect: { selectWorkspaceFromClick(workspace.id) },
            onReorder: { source, target, after in model.reorderWorkspace(source, relativeTo: target, after: after) },
            onDragStateChanged: { _ in
                workspaceSpringLoader.cancel()
                workspaceHover.cancel()
                workspaceRevealPointer = NSEvent.mouseLocation
            }
        ))
        .onDrop(of: HubWorkspaceFileDropDelegate.contentTypes, delegate: workspaceFileDrop(workspace))
        .anchorPreference(key: HubFileDropRegionKey.self, value: .bounds) { [.workspace(workspace.id): $0] }
        .anchorPreference(key: HubHeaderDragRegionKey.self, value: .bounds) { [.tab(workspace.id): $0] }
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(workspaceSpringLoader.target == workspace.id ? Color.accentColor : .clear, lineWidth: 2).allowsHitTesting(false))
    }

    /// Each strip is clipped independently so the notch and hidden tabs never
    /// become reorder targets. Blank space at either end remains usable.
    private func reorderDropBounds(for viewport: CGRect, size: CGSize) -> CGRect {
        var safe = CGRect(origin: .zero, size: size)
        if presentation.header.embedded && presentation.header.split {
            let exclusion = presentation.header.exclusionWidth
            if viewport.midX < size.width / 2 {
                safe.size.width = max(0, (size.width - exclusion) / 2)
            } else {
                safe.origin.x = min(size.width, (size.width + exclusion) / 2)
                safe.size.width = max(0, size.width - safe.minX)
            }
        }
        return viewport.insetBy(dx: -32, dy: -6).intersection(safe)
    }

    private func nativeWorkspaceReorderDrop(regions: [HubFileDropRegion: CGRect], size: CGSize) -> some View {
        let tabs = model.tabWorkspaces
        var frames: [UUID: CGRect] = [:]
        var viewports: [CGRect] = []
        for tab in tabs {
            guard let frame = regions[.workspace(tab.id)], let viewport = regions[.tabViewport(tab.id)] else { continue }
            let visible = frame.intersection(viewport)
            if !visible.isNull && !visible.isEmpty { frames[tab.id] = visible }
            if !viewports.contains(viewport) { viewports.append(viewport) }
        }
        return HubShortcutReorderDropBridge(frames: frames, domain: .workspace,
            enabled: presentation.previewVisible,
            dropBounds: viewports.map { reorderDropBounds(for: $0, size: size) },
            orderedIDs: tabs.map(\.id),
            onHover: { HubWorkspaceDragBridge.autoscrollWorkspace(id: $0) },
            onReorder: { source, target, after in model.reorderWorkspace(source, relativeTo: target, after: after) })
    }

    private func nativeShortcutReorderDrop(regions: HubShortcutReorderRegions, geometry: GeometryProxy) -> some View {
        let viewports = regions.viewports.map { geometry[$0] }
        var frames: [UUID: CGRect] = [:]
        for (id, anchor) in regions.frames {
            let frame = geometry[anchor]
            for viewport in viewports {
                let visible = frame.intersection(viewport)
                if !visible.isNull && !visible.isEmpty { frames[id] = visible; break }
            }
        }
        return HubShortcutReorderDropBridge(frames: frames, domain: .shortcut,
            enabled: presentation.previewVisible,
            dropBounds: viewports.map { reorderDropBounds(for: $0, size: geometry.size) },
            orderedIDs: model.visibleShortcutItems.map(\.dragID),
            onReorder: { source, target, after in model.reorderShortcut(sourceID: source, targetID: target, after: after) })
    }

    /// A single native destination survives spring-loaded navigation. Header
    /// and file cells only publish geometry; neither owns the file session.
    private func nativeFileDrop(regions: [HubFileDropRegion: CGRect], frames: [URL: CGRect], size: CGSize) -> some View {
        var regions = regions
        // Only expose the space below the last row. Section headers, editor
        // margins, scroll gutters and the footer must not create a task.
        if let viewport = regions[.todoViewport] {
            let top = max(viewport.minY, regions[.todoList]?.maxY ?? viewport.minY)
            if viewport.maxY - top >= 18 {
                regions[.todoBlank] = CGRect(x: viewport.minX + 10, y: top, width: max(0, viewport.width - 20),
                                              height: viewport.maxY - top)
            }
        }
        // Scrolling fixed shortcuts shares the same visible-viewport contract
        // as ordinary tabs. Offscreen AirDrop/staging icons cannot receive a
        // file through the notch or through the always-visible add action.
        for (region, item) in [(HubFileDropRegion.airDrop, HubShortcutItem.airDrop), (.staging, .staging), (.todoShortcut, .todo)] {
            if let viewport = regions[.tabViewport(item.dragID)], let frame = regions[region] {
                regions[region] = frame.intersection(viewport)
            }
        }
        // Geometry and ordering belong to the same layout snapshot. Do not
        // locale-sort the directory again for every draggingUpdated event.
        let order = model.fileOrderURLs
        let snapshotID = model.selectedWorkspaceID
        let cardsWereActive = model.stagingCardsActive
        let board = cardsWereActive ? HubStagingPlacement(regions: regions, slots: model.stagingSlots, preference: model.stagingColumns) : nil
        let tabs = model.tabWorkspaces
        let tabFrames = Dictionary(uniqueKeysWithValues: tabs.compactMap { tab -> (UUID, CGRect)? in
            guard let frame = regions[.workspace(tab.id)], let viewport = regions[.tabViewport(tab.id)] else { return nil }
            let visible = frame.intersection(viewport)
            return visible.isNull || visible.isEmpty ? nil : (tab.id, visible)
        })
        let exclusion = presentation.header.embedded && presentation.header.split
            ? CGRect(x: (size.width - presentation.header.exclusionWidth) / 2, y: 0,
                     width: presentation.header.exclusionWidth, height: regions[.header]?.height ?? 0) : nil
        func insertion(at point: CGPoint) -> HubWorkspaceTabInsertion? {
            guard let header = regions[.header], let controls = regions[.headerControls] else { return nil }
            return HubWorkspaceTabInsertion.resolve(at: point, header: header, controls: controls,
                music: regions[.headerMusic], exclusion: exclusion, frames: tabFrames, order: tabs.map(\.id))
        }
        func creationPlan(_ slot: HubWorkspaceTabInsertion, urls: [URL], payload: HubFileDragPayload?) -> HubFileDropPlan? {
            guard model.canOfferFolderWorkspaceDrop(urls, knownFolderURLs: payload?.folderURLs) else { return nil }
            return HubFileDropPlan(workspaceID: nil, directory: nil, item: nil, title: L("新标签"),
                action: .createWorkspace, workspaceInsertion: slot)
        }
        return HubNativeFileDropBridge(enabled: presentation.previewVisible,
            contains: { point in
                return insertion(at: point) != nil || HubFileDropRegion.at(point, in: regions) != nil ||
                    (model.isTodoWorkspace && regions[.todoViewport]?.contains(point) == true)
            },
            operation: { point, urls, payload, copy in
                let copy = copy || payload?.copyOnly == true
                let slot = insertion(at: point).flatMap { model.isKnownNonFolderDrop(urls, knownFolderURLs: payload?.folderURLs) ? nil : $0 }
                let region = slot == nil ? HubFileDropRegion.at(point, in: regions) : nil
                let inTodoViewport = model.isTodoWorkspace && regions[.todoViewport]?.contains(point) == true
                guard slot != nil || region != nil || inTodoViewport else { clearFileDrop(); return [] }
                presentation.setFileDragActive(true)
                let plan: HubFileDropPlan?
                if let slot { plan = creationPlan(slot, urls: urls, payload: payload) }
                else { plan = region.flatMap {
                    fileDropPlan(region: $0, point: point, frames: frames, regions: regions, order: order, payload: payload, copy: copy, urls: urls)
                } }
                let period = region?.todoPeriod
                if model.isTodoWorkspace, canReceiveTodoDrop(urls) {
                    let viewport = region == .todoCreate || region == .todoArchive ? nil : regions[.todoViewport]
                    let speed = viewport.flatMap { HubFileDragScroll.edgeSpeed(at: point, in: $0) }
                    fileDragScroll.track(speed: speed, view: todoScroll.probe)
                    if let period { setTodoDropTarget(.period(period)) }
                    else if region == .todoShortcut { setTodoDropTarget(.shortcut) }
                    else if case .todoTask(let id)? = region, plan?.action == .todoAttach { setTodoDropTarget(.task(id)) }
                    else if region == .todoArchive { setTodoDropTarget(.archive) }
                    else if region == .todoBlank, let first = urls.first, plan != nil {
                        setTodoDropTarget(.blank(first.deletingPathExtension().lastPathComponent, urls.count))
                    } else if region == .todoCreate && plan != nil { setTodoDropTarget(.create) }
                    else { setTodoDropTarget(inTodoViewport ? .browsing : .idle) }
                } else {
                    setTodoDropTarget(.idle)
                    updateStagingDragScroll(at: point, region: region, action: plan?.action, regions: regions)
                }
                if case .workspace(let id)? = region {
                    workspaceSpringLoader.enter(id, delay: model.settings.switchDelay,
                        canActivate: { presentation.previewVisible && model.workspaces.contains(where: { $0.id == id && !$0.isArchived }) },
                        activate: { if model.selectedWorkspaceID != id { model.selectWorkspace(id) } })
                } else if region == .staging {
                    let id = model.settings.stagingWorkspaceID ?? stagingHoverID
                    workspaceSpringLoader.enter(id, delay: model.settings.switchDelay,
                        canActivate: { model.settings.resolvedStagingEnabled },
                        activate: { if !model.isFixedStagingSelected { model.openStagingWorkspace() } })
                } else if case .todoPeriod(let id)? = region, let period, let todos, plan != nil {
                    workspaceSpringLoader.enter(id, delay: model.settings.switchDelay,
                        canActivate: { presentation.previewVisible && model.isTodoWorkspace && todos.period != period },
                        activate: { todos.period = period })
                } else if region == .todoShortcut, plan != nil {
                    let id = HubShortcutItem.todo.dragID
                    workspaceSpringLoader.enter(id, delay: model.settings.switchDelay,
                        canActivate: { presentation.previewVisible && model.settings.resolvedTodoShortcutEnabled },
                        activate: { model.selectWorkspace(id) })
                } else { workspaceSpringLoader.cancel() }
                if region == .airDrop { workspaceHover.cancel(); showsAirDropHint = false }
                if stagingDropTargeted != (region == .staging) { stagingDropTargeted = region == .staging }
                let airDropActive = plan?.action == .airDrop
                if airDropTargeted != airDropActive { airDropTargeted = airDropActive }
                let item = region == .content ? plan?.item : nil
                if fileDropTarget != item { fileDropTarget = item }
                let targeted = region == .content && plan != nil
                if dropTargeted != targeted { dropTargeted = targeted }
                let feedback: HubFileDropFeedback? = plan.map { plan in
                    if plan.action == .createStagingGroup, let board, let target = board.target(at: point) {
                        return board.feedback(for: target, name: plan.title, urls: urls)
                    }
                    let rect = plan.workspaceInsertion?.marker ?? plan.slot?.rect ?? plan.item.flatMap { frames[$0] } ?? region?.visibleFrame(in: regions) ?? .zero
                    return HubFileDropFeedback(rect: rect, title: plan.title, count: urls.count,
                        action: plan.action, insertion: plan.slot != nil || plan.workspaceInsertion != nil)
                }
                if case .colorLabel(let value)? = region, let label = HubFinderLabel(rawValue: value), let feedback {
                    if nativeColorDropHint?.label != label || nativeColorDropHint?.text != feedback.prompt {
                        nativeColorDropHint = (label, feedback.prompt)
                    }
                } else { nativeColorDropHint = nil }
                updateFileDropFeedback(feedback)
                return plan?.action == .move || plan?.action == .colorLabelMove || plan?.action == .reorder ? .move :
                    plan == nil || plan?.action == .groupedReorderBlocked ? [] : .copy
            }, exited: clearFileDrop,
            receive: { urls, payload, point, copy in
                let copy = copy || payload?.copyOnly == true
                if let region = HubFileDropRegion.at(point, in: regions) {
                    switch region {
                    case .todoTask, .todoPeriod, .todoCreate, .todoBlank:
                        guard model.isTodoWorkspace, model.selectedWorkspaceID == snapshotID else { return false }
                    case .stagingGroup where cardsWereActive, .content where cardsWereActive:
                        guard model.selectedWorkspaceID == snapshotID else { return false }
                    default: break
                    }
                }
                if let slot = insertion(at: point), !model.isKnownNonFolderDrop(urls, knownFolderURLs: payload?.folderURLs) { return model.addFolderWorkspaces(urls, before: slot.before) }
                guard let region = HubFileDropRegion.at(point, in: regions),
                      region != .content || cardsWereActive == model.stagingCardsActive,
                      let plan = fileDropPlan(region: region, point: point, frames: frames, regions: regions, order: order, payload: payload, copy: copy, urls: urls) else { return false }
                if plan.action == .todoCreate || plan.action == .todoAttach {
                    guard let todos else { return false }
                    let target: UUID?
                    if case .todoTask(let id) = region { target = id } else { target = nil }
                    let tag = todos.tagFilter
                    let deadline = (region.todoPeriod ?? todos.period).defaultDeadline(now: Date())
                    let accepted = todos.attach(urls, to: target, tag: tag, deadline: deadline) { id in
                        guard model.settings.resolvedTodoShortcutEnabled else { return }
                        // Do not switch back over an intentional navigation
                        // while bookmark creation was running.
                        if model.isTodoWorkspace {
                            todos.revealRequest = .init(id: id, editTitle: target == nil, scrollToTask: target == nil)
                        }
                    }
                    if accepted, let period = region.todoPeriod { todos.period = period }
                    if accepted && region == .todoShortcut { model.selectWorkspace(HubShortcutItem.todo.dragID) }
                    return finishExternalColorDrop(accepted, payload: payload)
                }
                if plan.action == .groupedReorderBlocked { return false }
                if case .stagingGroup(let id) = region {
                    if plan.action == .reorder {
                        return model.reorderStagingRows(urls, in: id, before: plan.slot?.before)
                    }
                    return finishExternalColorDrop(model.stageFiles(urls, in: id), payload: payload)
                }
                if plan.action == .createStagingGroup {
                    guard let board, board.slots == model.stagingSlots, let target = board.target(at: point) else { return false }
                    return finishExternalColorDrop(createDroppedGroup(urls, target: target), payload: payload)
                }
                if plan.action == .airDrop { return queueAirDropFiles(urls) }
                if case .colorLabel(let value) = region {
                    guard let label = HubFinderLabel(rawValue: value) else { return false }
                    return acceptNativeColorDrop(label, urls: urls, payload: payload, copy: copy)
                }
                if region == .content, plan.action == .colorLabel, let label = model.colorLabelFilter {
                    return model.applyDroppedColorLabel(label.rawValue, urls: urls)
                }
                if plan.action == .reorder {
                    if let groupID = plan.groupID {
                        return model.reorderGroupedEntries(urls, before: plan.slot?.before, groupID: groupID)
                    }
                    if let label = model.colorLabelFilter {
                        return model.acceptFileDrop(urls, workspaceID: plan.workspaceID, directory: plan.directory, copy: false,
                            insertionOrder: order, before: plan.slot?.before, labelOnDrop: label)
                    }
                    model.reorderEntries(urls, before: plan.slot?.before)
                    return true
                }
                if region == .staging { return finishExternalColorDrop(model.stageOnFixedShelf(urls), payload: payload) }
                let label = region == .content && plan.item == nil ? model.colorLabelFilter : nil
                let accepted = model.acceptFileDrop(urls, workspaceID: plan.workspaceID, directory: plan.directory, copy: copy,
                    insertionOrder: plan.slot == nil ? nil : order, before: plan.slot?.before, labelOnDrop: label)
                if region == .content { hubFileDropLogger.notice("route=native-content color=\(label?.rawValue ?? -1, privacy: .public) folder=\(plan.item != nil, privacy: .public) accepted=\(accepted, privacy: .public)") }
                if !accepted && model.errorMessage == nil { model.errorMessage = L("目标暂时不可用，文件尚未转移。请等待正在进行的操作完成后重试。") }
                return finishExternalColorDrop(accepted, payload: payload)
            })
    }

    private func finishExternalColorDrop(_ accepted: Bool, payload: HubFileDragPayload?, frontmostPID: pid_t? = nil) -> Bool {
        guard accepted, payload == nil, let pid = frontmostPID ?? NSWorkspace.shared.frontmostApplication?.processIdentifier else { return accepted }
        NotificationCenter.default.post(name: hubExternalColorDropAccepted, object: nil,
                                        userInfo: ["frontmostPID": pid])
        return true
    }

    private func acceptNativeColorDrop(_ label: HubFinderLabel, urls: [URL], payload: HubFileDragPayload?, copy: Bool) -> Bool {
        // The receiver can outlive its last hover update while SwiftUI tears
        // down the footer or a concurrent operation starts.
        guard presentation.previewVisible, canReceiveColorLabelDrop else {
            hubFileDropLogger.notice("route=native-color color=\(label.rawValue, privacy: .public) accepted=false")
            return false
        }
        let accepted: Bool
        if let directory = model.currentURL, model.selectedWorkspace?.mode != .recents {
            accepted = model.acceptFileDrop(urls, workspaceID: model.selectedWorkspaceID, directory: directory,
                copy: copy, labelOnDrop: label, preserveLocalInPlace: true)
        } else { accepted = model.applyDroppedColorLabel(label.rawValue, urls: urls) }
        hubFileDropLogger.notice("route=native-color color=\(label.rawValue, privacy: .public) accepted=\(accepted, privacy: .public)")
        return finishExternalColorDrop(accepted, payload: payload)
    }

    private func updateFileDropFeedback(_ feedback: HubFileDropFeedback?) {
        guard fileDropFeedback != feedback else { return }
        fileDropFeedback = feedback
        #if FILEDOCK_DRAG_DIAGNOSTICS
        if let feedback {
            HubDragDiagnostics.log("feedback", "present=true insertion=\(feedback.insertion) width=\(Int(feedback.rect.width.rounded())) height=\(Int(feedback.rect.height.rounded()))")
        } else { HubDragDiagnostics.log("feedback", "present=false") }
        #endif
        onFileDropFeedbackChanged?(feedback)
    }

    private func setTodoDropTarget(_ target: HubTodoDropTarget) {
        if target != todoDropTarget { todoDropTarget = target }
    }

    private func updateStagingDragScroll(at point: CGPoint, region: HubFileDropRegion?, action: HubFileDropPlan.Action?,
                                         regions: [HubFileDropRegion: CGRect]) {
        guard model.stagingCardsActive, let board = regions[.content], board.contains(point),
              !model.stagingTransferInProgress else { fileDragScroll.stop(); return }
        // A partially clipped card must not acquire an artificial scrolling
        // edge at the board boundary. Only its actual file pane can scroll.
        if case .stagingGroup(let id) = region, action == .reorder,
           let pane = regions[.stagingRows(id)], let view = stagingSurface.dragPanes[.stagingRows(id)]?.view,
           let speed = HubFileDragScroll.edgeSpeed(at: point, in: pane) {
            fileDragScroll.track(speed: speed, view: view)
        } else if action == .stageInGroup || action == .createStagingGroup || action == .reorder {
            let speed = HubFileDragScroll.edgeSpeed(at: point, in: board)
            fileDragScroll.track(speed: speed, view: stagingSurface.dragPanes[.content]?.view)
        } else { fileDragScroll.stop() }
    }

    private func clearFileDrop() {
        fileDragScroll.stop()
        setTodoDropTarget(.idle)
        fileDropTarget = nil; updateFileDropFeedback(nil); nativeColorDropHint = nil; dropTargeted = false; stagingDropTargeted = false; airDropTargeted = false
        workspaceSpringLoader.cancel()
    }

    private func canReceiveTodoDrop(_ urls: [URL]) -> Bool {
        guard let todos else { return false }
        return !todos.loadFailed && !todos.attaching && !urls.isEmpty && urls.count <= HubTodoStore.attachmentLimit
    }

    private var canReceiveAirDrop: Bool {
        model.settings.resolvedAirDropEnabled && !model.sharingInProgress &&
            !model.stagingTransferInProgress && model.fileOperationsInProgress == 0 && !HubImportActivity.isBusy
    }

    private func receiveAirDropFiles(_ providers: [NSItemProvider]) -> Bool {
        clearFileDrop()
        return HubAirDropFileDropReceiver.receive(providers: providers,
            canReceive: { canReceiveAirDrop },
            completion: { _ = queueAirDropFiles($0) },
            onError: { model.errorMessage = $0 })
    }

    @discardableResult private func queueAirDropFiles(_ urls: [URL]) -> Bool {
        guard canReceiveAirDrop else { return false }
        let files: [URL]
        do { files = try HubAirDropPolicy.uniqueFiles(urls) }
        catch { model.errorMessage = error.localizedDescription; return false }
        clearFileDrop()
        showsAirDropHint = false
        // Let AppKit finish the native drag and provider batches release their
        // activity tickets before presenting the system sharing window.
        DispatchQueue.main.async {
            guard canReceiveAirDrop else {
                model.errorMessage = L("AirDrop 暂时不可用，请等待文件操作完成后重试。")
                return
            }
            NotificationCenter.default.post(name: Notification.Name("HubAirDropFiles"), object: nil, userInfo: ["urls": files])
        }
        return true
    }

    private func fileDropPlan(region: HubFileDropRegion, point: CGPoint, frames: [URL: CGRect], regions: [HubFileDropRegion: CGRect], order: [URL],
                              payload: HubFileDragPayload?, copy: Bool, urls: [URL]) -> HubFileDropPlan? {
        let content = regions[.content] ?? .zero
        switch region {
        case .todoTask(let id):
            guard model.isTodoWorkspace, payload?.sourceTodoID != id, canReceiveTodoDrop(urls), let task = todos?.task(id) else { return nil }
            return HubFileDropPlan(workspaceID: nil, directory: nil, item: nil, title: task.title, action: .todoAttach)
        case .todoShortcut, .todoCreate, .todoBlank, .todoPeriod:
            guard model.settings.resolvedTodoShortcutEnabled, canReceiveTodoDrop(urls),
                  region == .todoShortcut || model.isTodoWorkspace else { return nil }
            let title = region == .todoShortcut ? L("松开新建，停留选择已有待办") : region.todoPeriod?.creationHint ?? L("松开以创建待办")
            return HubFileDropPlan(workspaceID: nil, directory: nil, item: nil, title: title, action: .todoCreate)
        case .colorLabel(let value):
            guard canReceiveColorLabelDrop, let label = HubFinderLabel(rawValue: value),
                  !urls.isEmpty, urls.count <= HubModel.maximumReferences else { return nil }
            let directory = model.currentURL
            let hasDirectory = directory != nil && model.selectedWorkspace?.mode != .recents
            // Compare normalized paths without filesystem I/O on the drag tracking path.
            let hasExternal = hasDirectory && urls.contains { $0.deletingLastPathComponent().standardizedFileURL != directory?.standardizedFileURL }
            let action: HubFileDropPlan.Action = !hasExternal ? .colorLabel : copy ? .colorLabelCopy : .colorLabelMove
            return HubFileDropPlan(workspaceID: nil, directory: nil, item: nil, title: label.name, action: action)
        case .airDrop:
            return HubFileDropPlan.airDrop(urls: urls, allowed: presentation.previewVisible && canReceiveAirDrop)
        case .workspace(let id):
            guard let workspace = model.workspaces.first(where: { $0.id == id && !$0.isArchived }), workspace.mode != .recents else { return nil }
            return HubFileDropPlan(workspaceID: id, directory: workspace.rootURL, item: nil,
                title: model.displayName(for: workspace), action: workspace.mode == .references ? .reference : copy ? .copy : .move)
        case .staging:
            guard model.settings.resolvedStagingEnabled, !model.stagingTransferInProgress else { return nil }
            return HubFileDropPlan(workspaceID: model.settings.stagingWorkspaceID, directory: nil, item: nil, title: L("暂存区"), action: .reference)
        case .stagingGroup(let groupID):
            guard model.stagingCardsActive, !model.stagingTransferInProgress, !urls.isEmpty else { return nil }
            let group = groupID.flatMap { id in model.stagingGroups.first { $0.id == id } }
            guard groupID == nil || group != nil else { return nil }
            if let payload, HubFileDragData.shouldReorder(payload, in: fileDragContext),
               urls.allSatisfy({ model.stagingGroupID(for: $0) == groupID }) {
                guard let viewport = regions[.stagingRows(groupID)]?.intersection(content),
                      viewport.contains(point), let rows = model.visibleStagingBuckets[groupID] else { return nil }
                let moving = Set(urls.map(\.standardizedFileURL))
                let order = rows.lazy.map(\.url)
                guard let slot = HubFileInsertionSlot.resolve(at: point, frames: frames, order: order,
                    content: viewport, horizontal: model.activeFileView != .grid, excluding: moving) else { return nil }
                return HubFileDropPlan(workspaceID: model.selectedWorkspaceID, directory: nil, item: nil,
                    title: group?.name ?? L("未分组"), action: .reorder, slot: slot)
            }
            return HubFileDropPlan(workspaceID: model.selectedWorkspaceID, directory: nil, item: nil,
                title: group?.name ?? L("未分组"), action: .stageInGroup)
        case .content:
            guard let id = model.selectedWorkspaceID, !model.isRecentsRoot else { return nil }
            if model.stagingCardsActive {
                guard !model.stagingTransferInProgress, !urls.isEmpty, let name = model.nextStagingGroupName else { return nil }
                return HubFileDropPlan(workspaceID: id, directory: nil, item: nil, title: name, action: .createStagingGroup)
            }
            let hit = frames.first(where: { $0.value.contains(point) })?.key
            let reorder = payload.map { HubFileDragData.shouldReorder($0, in: fileDragContext) } ?? false
            // The middle of a folder is a filesystem destination, even when
            // the source comes from this same collection. Resolve it before
            // presentation reordering (including grouped/reference lists).
            // Rows reserve only their top/bottom edges for insertion so the
            // folder icon and name remain natural targets in wide list rows.
            if let target = hit,
               let frame = frames[target],
               frame.insetBy(dx: model.activeFileView == .grid ? frame.width * 0.24 : 0,
                             dy: frame.height * 0.18).contains(point), model.isFolderDropTarget(target) {
                let directory = target.standardizedFileURL
                // No filesystem work while tracking the pointer. The worker
                // repeats this check with canonical paths before transferring,
                // which also covers aliases reached through symbolic links.
                guard !urls.contains(where: { source in
                    let source = source.standardizedFileURL
                    return directory.path == source.path || directory.path.hasPrefix(source.path.hasSuffix("/") ? source.path : source.path + "/")
                }) else { return nil }
                return HubFileDropPlan(workspaceID: id, directory: directory, item: target,
                    title: target.lastPathComponent, action: copy ? .copy : .move)
            }
            // Group membership is determined by metadata. Reordering may
            // change presentation only and cannot move files across groups.
            if model.groupingActive && reorder {
                if let label = model.colorLabelFilter {
                    return HubFileDropPlan(workspaceID: id, directory: model.currentURL, item: nil, title: label.name, action: .colorLabel)
                }
                let blocked = HubFileDropPlan(workspaceID: id, directory: model.currentURL, item: nil,
                                              title: "", action: .groupedReorderBlocked)
                guard let payload, let first = payload.urls.first, let group = model.visibleGroup(containing: first),
                      payload.urls.allSatisfy({ model.visibleGroup(containing: $0)?.id == group.id }) else { return blocked }
                let moving = Set(payload.urls.map(\.standardizedFileURL))
                guard let closest = HubFileInsertionSlot.nearestItem(at: point, frames: frames, content: content, candidates: order, excluding: moving),
                      model.visibleGroup(containing: closest)?.id == group.id,
                      let slot = HubFileInsertionSlot.resolve(at: point, frames: frames, order: group.entries.lazy.map(\.url),
                          content: content, horizontal: model.activeFileView != .grid || model.settings.horizontalScroll, excluding: moving) else { return blocked }
                return HubFileDropPlan(workspaceID: id, directory: model.currentURL, item: nil,
                    title: group.title, action: .reorder, slot: slot, groupID: group.id)
            }
            let reference = model.isReferenceRoot || model.isStagingRoot
            let slot = !model.groupingActive ? HubFileInsertionSlot.resolve(at: point, frames: frames, order: order,
                content: content, horizontal: model.activeFileView != .grid || model.settings.horizontalScroll,
                excluding: reorder ? Set(payload?.urls ?? []) : []) : nil
            return HubFileDropPlan(workspaceID: id, directory: reference ? nil : model.currentURL,
                item: nil,
                title: model.currentURL?.lastPathComponent ?? model.selectedWorkspace.map { model.displayName(for: $0) } ?? L("当前工作区"),
                action: reorder ? .reorder : reference ? .reference : copy ? .copy : .move, slot: slot)
        case .item, .stagingRows, .tabViewport, .header, .headerControls, .headerMusic, .todoViewport, .todoArchive, .todoList: return nil
        }
    }

    private func workspaceFileDrop(_ workspace: Workspace) -> HubWorkspaceFileDropDelegate {
        HubWorkspaceFileDropDelegate(
            id: workspace.id, loader: workspaceSpringLoader, delay: model.settings.switchDelay,
            canActivate: { presentation.previewVisible && !HubWorkspaceDragState.isDragging && model.workspaces.contains(where: { $0.id == workspace.id && !$0.isArchived }) },
            activate: { if model.selectedWorkspaceID != workspace.id { model.selectWorkspace(workspace.id) } },
            acceptsDrop: workspace.mode != .recents,
            movesFiles: workspace.mode == .folder,
            targeted: { if $0 { presentation.setFileDragActive(true) } },
            receive: { providers in
                guard workspace.mode != .recents else { return false }
                // Releasing on a tab targets its root, never a stale directory
                // retained by the workspace that was visible before the dwell.
                model.selectWorkspace(workspace.id)
                guard model.selectedWorkspaceID == workspace.id else { return false }
                return receiveDrop(providers, destination: workspace.rootURL, reorderLocal: false)
            })
    }

    @ViewBuilder private func workspaceIcon(_ workspace: Workspace) -> some View {
        if let path = workspace.customIconPath {
            HubWorkspaceCustomIcon(path: path, fallbackSymbol: workspace.symbol,
                                   tint: model.selectedWorkspaceID == workspace.id ? .accentColor : .secondary,
                                   isVisible: presentation.previewVisible)
        }
        else { Image(systemName: workspace.symbol.isEmpty ? "folder" : workspace.symbol).foregroundStyle(model.selectedWorkspaceID == workspace.id ? Color.accentColor : Color.secondary) }
    }

    private var browserBar: some View {
        HStack(spacing: 8) {
            iconButton("chevron.left", L("后退"), disabled: !model.canGoBack) { model.goBack() }
            iconButton("chevron.right", L("前进"), disabled: !model.canGoForward) { model.goForward() }
            if model.isStagingRoot {
                stagingActions.layoutPriority(1)
            } else {
                HubPathBar(model: model)
                    .frame(minWidth: 40, maxWidth: .infinity)
                    .layoutPriority(1)
            }
            HStack(spacing: 5) {
                Button(action: openWorkspaceSearch) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        .frame(width: 18, height: 16).contentShape(Rectangle())
                }.buttonStyle(.plain).help(L("全局搜索")).accessibilityLabel(L("全局搜索"))
                    .accessibilityIdentifier("filedock.open-search")
                TextField(model.isStagingRoot ? (model.isFixedStagingSelected ? L("搜索暂存区") : L("搜索项目")) : model.isRecentsRoot ? L("搜索最近使用") : L("搜索当前文件夹"), text: $model.search).textFieldStyle(.plain).font(.system(size: 11))
                if !model.search.isEmpty { Button { model.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain) }
            }.padding(.horizontal, 8).padding(.vertical, 6).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6)).frame(minWidth: 100, maxWidth: 210).layoutPriority(2)
            HStack(spacing: 1) {
                viewButton(.grid, symbol: "square.grid.2x2", label: L("图标视图"))
                viewButton(.list, symbol: "list.bullet", label: L("列表视图"))
                viewButton(.columns, symbol: "rectangle.split.3x1", label: L("分栏视图"))
            }.padding(2).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                .animation(interfaceMotion.selection, value: model.activeFileView)
                .animation(interfaceMotion.selection, value: model.stagingCardsActive)
                .animation(nil, value: interfaceMotion.enabled)
            Menu {
                Picker(L("排序方式"), selection: $model.sortKey) {
                    Text(L("名称")).tag(SortKey.name); Text(L("种类")).tag(SortKey.kind); Text(L("大小")).tag(SortKey.size)
                    Text(L("修改日期")).tag(SortKey.modified); Text(L("创建日期")).tag(SortKey.created); Text(L("添加日期")).tag(SortKey.added)
                }
                Divider()
                Toggle(L("升序"), isOn: $model.ascending)
                Toggle(L("文件夹优先"), isOn: Binding(get: { model.settings.resolvedFoldersFirst },
                    set: { model.settings.foldersFirst = $0 })).disabled(model.isManualEntryOrder && (!model.groupingActive || ![.kind, .size].contains(model.sortKey)))
                Toggle(L("按手动顺序显示"), isOn: Binding(get: { model.isManualEntryOrder }, set: { model.setManualEntryOrder($0) }))
                    .disabled(model.groupingActive)
            } label: { Image(systemName: "arrow.up.arrow.down").frame(width: 28, height: 27) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(model.isRecentsRoot ? L("按最近使用时间排序") : L("排序"))
                .help(model.isRecentsRoot ? L("最近使用按最近打开时间排列，最新的在前") : L("排序"))
                .disabled(model.isRecentsRoot)
        }.buttonStyle(.plain).padding(.horizontal, 14).padding(.vertical, 9)
    }

    @ViewBuilder private var content: some View {
        if model.selectedWorkspace == nil {
            VStack(spacing: 15) {
                Image(systemName: "folder.badge.plus").font(.system(size: 46, weight: .light)).foregroundStyle(.secondary)
                Text(L("把常用文件放到触手可及的地方")).font(.system(size: 16, weight: .medium))
                Text(L("添加文件夹，或创建只保存文件引用的合集。")).foregroundStyle(.secondary)
                HStack { Button(L("添加文件夹…")) { model.chooseWorkspace(mode: .folder) }; Button(L("创建合集…")) { model.chooseWorkspace(mode: .references) } }
                Text(L("可通过触发位置、菜单栏或自定义快捷键呼出")).font(.system(size: 11)).foregroundStyle(.tertiary).padding(.top, 8)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.stagingCardsActive && (!model.visibleEntries.isEmpty || !stagingFiltered) {
            HubStagingBoard(model: model, edit: $stagingEdit, reveal: $stagingReveal,
                            folds: $stagingFolds, filtered: stagingFiltered, surface: stagingSurface, receive: { id, providers in
                receiveStagingDrop(providers, staging: .group(id))
            }, row: stagingRow, lightweight: presentation.defersFileRendering, quickLook: { preview([$0]) })
            .id(model.selectedWorkspaceID)
            .environment(\.hubInterfaceMotion, stagingMotion)
            .contextMenu { backgroundMenu }
        } else if model.visibleEntries.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: model.fileTypeFilter != nil ? "line.3.horizontal.decrease.circle" : model.colorLabelFilter != nil ? "tag" : model.search.isEmpty ? model.isRecentsRoot ? "clock" : "tray" : "magnifyingglass").font(.system(size: 38, weight: .light)).foregroundStyle(.secondary)
                Text(emptyTitle).font(.system(size: 14, weight: .medium))
                Text(emptyDetail).foregroundStyle(.secondary)
                if model.fileTypeFilter != nil || model.colorLabelFilter != nil {
                    HStack {
                        if model.fileTypeFilter != nil { Button(L("清除类型筛选")) {
                            NotificationCenter.default.post(name: Notification.Name("HubPanelFilterInteraction"), object: nil)
                            model.setFileTypeFilter(nil)
                        } }
                        if model.colorLabelFilter != nil { Button(L("清除颜色筛选")) { model.setColorLabelFilter(nil) } }
                    }
                }
                else if model.search.isEmpty && model.selectedWorkspace?.mode == .references && model.currentURL == nil { Button(L("添加项目…")) { model.addReferences() } }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(model.directoryLoading && !activityVisibility.visible ? 0 : 1)
                .animation(interfaceMotion.feedback, value: activityVisibility.visible)
                .contentShape(Rectangle())
                .contextMenu { backgroundMenu }
        } else {
            Group {
                switch model.activeFileView {
                case .grid: grid
                case .list: list
                case .columns: columns
                }
            }
        }
    }

    private var stagingFiltered: Bool { model.stagingFiltered }

    private func stagingRow(_ entry: FileEntry) -> some View {
        let mode = model.activeFileView
        return Group {
            if mode == .grid {
                VStack(spacing: 5) {
                    HubFileIcon(entry: entry, size: model.settings.iconSize, allowsThumbnail: !model.isCloudPlaceholder(entry),
                                lightweight: presentation.defersFileRendering).opacity(entry.exists ? 1 : 0.4)
                    fileName(entry, grid: true)
                }
                .padding(.horizontal, 4)
                .frame(height: model.stagingTileHeight)
            } else {
                stagingListRow(entry, showSize: mode == .list)
            }
        }
        .modifier(HubFileContentLift(distance: 3))
        .modifier(HubStagingRowFeedback(selected: model.selectedIDs.contains(entry.url)))
        .contentShape(Rectangle())
        .fileNameHoverArea(entry.url.lastPathComponent, enabled: renameEntry?.url != entry.url)
        .contextMenu { fileMenu(entry) }
        .overlay(fileInteraction(for: entry))
        .fileSelectionBounds(entry.url)
    }

    private func stagingListRow(_ entry: FileEntry, showSize: Bool) -> some View {
        HStack(spacing: 8) {
            HubFileIcon(entry: entry, size: 21, allowsThumbnail: !model.isCloudPlaceholder(entry), lightweight: presentation.defersFileRendering)
                .opacity(entry.exists ? 1 : 0.4)
            fileName(entry)
            if !entry.exists {
                Image(systemName: "exclamationmark.circle").foregroundStyle(.orange).help(L("文件不可用"))
            } else {
                if let label = HubFinderLabel(rawValue: entry.labelNumber), label != .none {
                    Circle().fill(Color(nsColor: label.color)).frame(width: 7, height: 7)
                }
                if entry.canNavigate {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .medium)).foregroundStyle(.tertiary)
                } else if showSize {
                    Text(entry.sizeText).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize()
                }
            }
        }
        .padding(.horizontal, 7).frame(minHeight: 30)
    }

    private var emptyTitle: String {
        if model.directoryLoading { return L("正在读取文件信息…") }
        if model.directoryLoadMessage != nil { return L("暂时无法读取内容") }
        if model.fileTypeFilter != nil || model.colorLabelFilter != nil { return L("没有匹配的项目") }
        if !model.search.isEmpty { return L("没有匹配的项目") }
        if model.isRecentsRoot { return model.recentFilesLoading ? L("正在读取最近使用…") : L("暂无最近使用的文件") }
        return L("这里还没有项目")
    }

    private var emptyDetail: String {
        if model.directoryLoading { return L("文件读取在后台进行，你可以随时切换工作区。") }
        if model.directoryLoadMessage != nil { return L("请稍后重试，或通过上方标签切换到其他工作区。") }
        if model.fileTypeFilter != nil { return L("试试其他类型，或清除筛选。类型与颜色和名称搜索共同生效。") }
        if model.colorLabelFilter != nil { return L("试试其他颜色，或清除颜色筛选。") }
        if !model.search.isEmpty { return L("试试其他名称") }
        if model.isRecentsRoot { return model.recentFilesMessage ?? L("最近打开的文件会自动出现在这里。结果取决于系统索引。") }
        return model.isReferenceRoot ? L("拖入文件或文件夹以添加引用") : L("拖入文件以移动，按住 ⌥ 键以复制")
    }

    private var grid: some View {
        ScrollView(model.settings.horizontalScroll ? .horizontal : .vertical, showsIndicators: model.settings.showScrollbar) {
            if model.settings.horizontalScroll {
                if model.groupingActive {
                    LazyHStack(alignment: .top, spacing: 20) {
                        ForEach(model.visibleGroups) { group in
                            VStack(alignment: .leading, spacing: 8) {
                                groupHeader(group)
                                LazyHGrid(rows: [GridItem(.adaptive(minimum: model.settings.iconSize + 46), spacing: 8)], alignment: .top, spacing: 8) {
                                    ForEach(group.entries) { entry in gridCell(entry).frame(width: model.settings.iconSize + 52) }
                                }
                            }.frame(maxHeight: .infinity, alignment: .top)
                        }
                    }.padding(14)
                } else {
                    LazyHGrid(rows: [GridItem(.adaptive(minimum: model.settings.iconSize + 46), spacing: 8)], alignment: .top, spacing: 8) {
                        ForEach(model.visibleEntries) { entry in gridCell(entry).frame(width: model.settings.iconSize + 52) }
                    }.padding(14)
                }
            } else {
                if model.groupingActive {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(model.visibleGroups) { group in
                            VStack(alignment: .leading, spacing: 8) {
                                groupHeader(group)
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: model.settings.iconSize + 52), spacing: 10)], alignment: .leading, spacing: 12) {
                                    ForEach(group.entries) { entry in gridCell(entry) }
                                }
                            }
                        }
                    }.padding(14)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: model.settings.iconSize + 52), spacing: 10)], alignment: .leading, spacing: 12) {
                        ForEach(model.visibleEntries) { entry in gridCell(entry) }
                    }.padding(14)
                }
            }
        }
        .marqueeFileSelection(context: fileDragContext, selection: model.selectedIDs) { model.selectedIDs = $0 }
        .contentShape(Rectangle())
        .contextMenu { backgroundMenu }
    }

    private func groupHeader(_ group: HubEntryGroup) -> some View {
        Text(group.title).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    private func gridCell(_ entry: FileEntry) -> some View {
        VStack(spacing: 7) {
            HubFileIcon(entry: entry, size: model.settings.iconSize, allowsThumbnail: !model.isCloudPlaceholder(entry),
                        lightweight: presentation.defersFileRendering).opacity(entry.exists ? 1 : 0.4)
            fileName(entry, grid: true)
        }
        .modifier(HubFileContentLift(distance: 6))
        .padding(.horizontal, 5).padding(.vertical, 9)
        .background(model.selectedIDs.contains(entry.url) ? Color.accentColor.opacity(0.20) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .fileNameHoverArea(entry.url.lastPathComponent, enabled: renameEntry?.url != entry.url)
        .contextMenu { fileMenu(entry) }
        .overlay(fileInteraction(for: entry))
        .overlay(dropIndicator(for: entry, beforeOnTop: model.settings.horizontalScroll))
        .onDrop(of: [hubFileDragType, .fileURL, .image, .url], isTargeted: dropBinding(for: entry.url)) { receiveItemDrop($0, entry: entry) }
        .fileSelectionBounds(entry.url)
    }

    private var list: some View {
        VStack(spacing: 0) {
            HStack {
                listSortColumn(L("名称"), key: .name).frame(maxWidth: .infinity, alignment: .leading)
                listSortColumn(model.isRecentsRoot ? L("最近使用") : L("修改日期"), key: .modified).frame(width: 120)
                listSortColumn(L("种类"), key: .kind).frame(width: 80)
                listSortColumn(L("大小"), key: .size, alignment: .trailing).frame(width: 66)
            }.font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 24).padding(.vertical, 7).background(Color.primary.opacity(0.025))
            ScrollView(.vertical, showsIndicators: model.settings.showScrollbar) {
                LazyVStack(spacing: 1) {
                    if model.groupingActive {
                        ForEach(model.visibleGroups) { group in
                            groupHeader(group).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.top, 8)
                            ForEach(HubListRows(entries: group.entries), id: \.element.id) { index, entry in listRow(entry, index: index) }
                        }
                    } else {
                        ForEach(HubListRows(entries: model.visibleEntries), id: \.element.id) { index, entry in listRow(entry, index: index) }
                    }
                }.padding(.horizontal, 10).padding(.vertical, 5)
            }
            .marqueeFileSelection(context: fileDragContext, selection: model.selectedIDs) { model.selectedIDs = $0 }
            .contentShape(Rectangle())
            .contextMenu { backgroundMenu }
        }
    }

    private func listRow(_ entry: FileEntry, index: Int) -> some View {
        let cloud = model.isCloudPlaceholder(entry)
        return HStack(spacing: 9) {
            HubFileIcon(entry: entry, size: 22, allowsThumbnail: false, lightweight: presentation.defersFileRendering)
            fileName(entry)
            Text((model.isRecentsRoot ? model.lastUsedDate(for: entry.url) : entry.modified)?.formatted(.dateTime.locale(locale).year().month(.abbreviated).day().hour().minute()) ?? "—").font(.system(size: 10)).foregroundStyle(.secondary).frame(width: 120, alignment: .leading)
            Text(cloud ? L("仅在云端") : entry.kind).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).frame(width: 80, alignment: .leading)
            Text(entry.isDirectory || cloud ? "—" : ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file)).font(.system(size: 10)).foregroundStyle(.secondary).frame(width: 66, alignment: .trailing)
        }
        .modifier(HubFileContentLift(distance: 3))
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(model.selectedIDs.contains(entry.url) ? Color.accentColor.opacity(0.20) : Color.primary.opacity(index.isMultiple(of: 2) ? 0 : 0.025), in: RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
        .fileNameHoverArea(entry.url.lastPathComponent, enabled: renameEntry?.url != entry.url)
        .contextMenu { fileMenu(entry) }
        .overlay(fileInteraction(for: entry))
        .overlay(dropIndicator(for: entry, beforeOnTop: true))
        .onDrop(of: [hubFileDragType, .fileURL, .image, .url], isTargeted: dropBinding(for: entry.url)) { receiveItemDrop($0, entry: entry) }
        .fileSelectionBounds(entry.url)
    }

    private func listSortColumn(_ title: String, key: SortKey, alignment: Alignment = .leading) -> some View {
        let active = !model.isRecentsRoot && (!model.isManualEntryOrder || model.groupingActive) && model.sortKey == key
        return Button { model.sortByColumn(key) } label: {
            HStack(spacing: 4) {
                Text(title)
                Image(systemName: model.ascending ? "chevron.up" : "chevron.down")
                    .font(.system(size: 8, weight: .semibold)).frame(width: 8).opacity(active ? 1 : 0)
            }.frame(maxWidth: .infinity, alignment: alignment).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(model.isRecentsRoot)
            .accessibilityLabel(L("按\(title)排序"))
            .accessibilityValue(active ? model.ascending ? L("升序") : L("降序") : L("未排序"))
            .help(model.isRecentsRoot ? L("最近使用按最近打开时间排列") : L("按\(title)排序，再次点击切换升降序"))
    }

    private var columns: some View {
        GeometryReader { geometry in
            let hasParent = model.currentURL.map { $0.path != "/" } ?? false
            let layout = HubColumnsLayout.make(availableWidth: geometry.size.width, hasParent: hasParent)
            ScrollView(.horizontal, showsIndicators: model.settings.showScrollbar) {
                HStack(spacing: 0) {
                    if let current = model.currentURL, current.path != "/" {
                        let parent = current.deletingLastPathComponent()
                        VStack(alignment: .leading, spacing: 0) {
                            Text(parent.lastPathComponent.isEmpty ? "Macintosh HD" : parent.lastPathComponent).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).padding(10)
                            Divider()
                            ScrollView(showsIndicators: model.settings.showScrollbar) {
                                LazyVStack(spacing: 1) {
                                    ForEach(parentDirectory.entries) { entry in
                                        let url = entry.url
                                        Button { model.navigate(to: url) } label: {
                                            HStack(spacing: 7) { HubFileIcon(entry: entry, size: 18, allowsThumbnail: false, lightweight: presentation.defersFileRendering); Text(entry.name).lineLimit(1).fileNameTooltip(entry.url.lastPathComponent, displayName: entry.name, fontSize: model.settings.fontSize); Spacer(); Image(systemName: "chevron.right").font(.system(size: 8)) }.padding(.horizontal, 9).padding(.vertical, 6).contentShape(Rectangle())
                                                .background(url == current ? Color.primary.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 5))
                                        }.buttonStyle(.plain).fileNameHoverArea(entry.url.lastPathComponent)
                                    }
                                }.padding(5)
                            }
                            if let message = parentDirectory.message {
                                Text(message).font(.caption).foregroundStyle(.secondary).padding(8)
                            }
                        }.frame(width: layout.parentWidth)
                            .task(id: parent.path) { parentDirectory.load(parent) }
                            .onDisappear { parentDirectory.clear() }
                        Divider().frame(width: layout.separatorWidth)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(model.currentURL?.lastPathComponent ?? model.selectedWorkspace.map { model.displayName(for: $0) } ?? L("项目")).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).padding(10)
                        Divider()
                        ScrollView(showsIndicators: model.settings.showScrollbar) {
                            LazyVStack(spacing: 1) {
                                if model.groupingActive {
                                    ForEach(model.visibleGroups) { group in
                                        groupHeader(group).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 9).padding(.top, 8)
                                        ForEach(group.entries) { entry in columnRow(entry) }
                                    }
                                } else {
                                    ForEach(model.visibleEntries) { entry in columnRow(entry) }
                                }
                            }.padding(5)
                        }
                        .marqueeFileSelection(context: fileDragContext, selection: model.selectedIDs) { model.selectedIDs = $0 }
                        .contentShape(Rectangle())
                        .contextMenu { backgroundMenu }
                    }.frame(width: layout.directoryWidth)
                    Divider().frame(width: layout.separatorWidth)
                    if let entry = model.visibleEntries.first(where: { model.selectedIDs.contains($0.url) }) {
                        inlinePreview(entry).frame(width: layout.previewWidth)
                    } else {
                        VStack(spacing: 9) {
                            Image(systemName: "doc.text.magnifyingglass").font(.system(size: 32, weight: .light))
                            Text(L("选择文件以预览"))
                        }.foregroundStyle(.tertiary).frame(width: layout.previewWidth, height: geometry.size.height)
                    }
                }
                .frame(width: layout.totalWidth, height: geometry.size.height)
            }
        }
    }

    private func columnRow(_ entry: FileEntry) -> some View {
        HStack(spacing: 7) {
            HubFileIcon(entry: entry, size: 20, allowsThumbnail: false, lightweight: presentation.defersFileRendering)
            fileName(entry)
            Spacer()
            if entry.isDirectory && !entry.isPackage { Image(systemName: "chevron.right").font(.system(size: 8)).foregroundStyle(.secondary) }
        }.modifier(HubFileContentLift(distance: 3))
            .padding(.horizontal, 9).padding(.vertical, 6)
            .background(model.selectedIDs.contains(entry.url) ? Color.accentColor.opacity(0.20) : .clear, in: RoundedRectangle(cornerRadius: 5)).contentShape(Rectangle())
            .fileNameHoverArea(entry.url.lastPathComponent, enabled: renameEntry?.url != entry.url)
            .contextMenu { fileMenu(entry) }
            .overlay(fileInteraction(for: entry, navigateOnClick: true))
            .overlay(dropIndicator(for: entry, beforeOnTop: true))
            .onDrop(of: [hubFileDragType, .fileURL, .image, .url], isTargeted: dropBinding(for: entry.url)) { receiveItemDrop($0, entry: entry) }
            .fileSelectionBounds(entry.url)
    }

    private func inlinePreview(_ entry: FileEntry) -> some View {
        let candidate = HubInlinePreviewCandidate(url: entry.url, exists: entry.exists && !model.isCloudPlaceholder(entry),
                                                 isDirectory: entry.isDirectory, isPackage: entry.isPackage,
                                                 size: entry.size, modified: entry.modified)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name).font(.system(size: 11, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        .fileNameTooltip(entry.url.lastPathComponent, displayName: entry.name, fontSize: 11)
                    Text(model.isCloudPlaceholder(entry) ? L("仅在云端") : entry.isDirectory ? entry.kind : "\(entry.kind) · \(entry.sizeText)")
                        .font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button { preview([entry.url]) } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 24, height: 24)
                }.buttonStyle(.plain).help(L("在独立窗口快速查看")).accessibilityLabel(L("放大预览")).disabled(!entry.exists || model.isCloudPlaceholder(entry) || HubInlinePreviewPolicy.isExecutableBundle(entry.url))
                Button { model.openExternally(entry.url) } label: {
                    Image(systemName: "arrow.up.right.square").frame(width: 24, height: 24)
                }.buttonStyle(.plain).help(L("在默认应用中打开")).accessibilityLabel(L("打开文件")).disabled(!model.canOpen(entry))
            }.padding(.horizontal, 12).padding(.vertical, 7)
            Divider()
            switch HubInlinePreviewPolicy.disposition(for: candidate) {
            case .file(let identity):
                HubInlinePreview(item: presentation.previewVisible ? identity : nil)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .application:
                VStack(spacing: 12) {
                    HubFileIcon(entry: entry, size: 96, allowsThumbnail: false, lightweight: presentation.defersFileRendering)
                    Text(entry.name).font(.headline).lineLimit(2)
                        .fileNameTooltip(entry.url.lastPathComponent, displayName: entry.name, fontSize: 13, lines: 2)
                    Text(L("应用程序")).font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            case .directory:
                previewPlaceholder("folder", title: entry.name, detail: L("在左侧选择文件以预览内容"))
            case .unavailable:
                if model.isCloudPlaceholder(entry) {
                    previewPlaceholder("icloud.and.arrow.down", title: L("文件尚未下载"), detail: L("点击右上角打开文件，由系统下载后查看"))
                } else {
                    previewPlaceholder("doc.badge.ellipsis", title: L("文件暂时不可用"), detail: L("文件可能已移动，或当前无法访问"))
                }
            case .empty:
                previewPlaceholder("doc.text.magnifyingglass", title: L("选择文件以预览"), detail: "")
            }
        }
    }

    private func previewPlaceholder(_ symbol: String, title: String, detail: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 36, weight: .light))
            Text(title).fontWeight(.medium).lineLimit(2)
            if !detail.isEmpty { Text(detail).font(.system(size: 11)) }
        }.foregroundStyle(.secondary).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            iconButton("arrow.up", L("上一级"), disabled: !model.canGoUp) { model.goUp() }
            if model.settings.resolvedColorLabelFilterEnabled {
                HubColorLabelFilterBar(selection: model.colorLabelFilter, onSelect: model.setColorLabelFilter,
                    nativeDropHint: { nativeColorDropHint?.label == $0 ? nativeColorDropHint?.text : nil },
                    movesDroppedFilesToCurrentDirectory: model.currentURL != nil && model.selectedWorkspace?.mode != .recents,
                    hoverDelay: model.settings.switchDelay,
                    hoverEnabled: model.settings.resolvedHoverSwitchingEnabled && presentation.previewVisible && !presentation.defersFileRendering && !presentation.windowMoving &&
                        !presentation.layoutChanging && !presentation.surfaceAnimating && renameEntry == nil,
                    canHover: { model.settings.resolvedHoverSwitchingEnabled && !HubFileDragState.isDragging && !HubWorkspaceDragState.isDragging &&
                        NSEvent.pressedMouseButtons == 0 && NSApp.modalWindow == nil })
                    .disabled(model.selectedWorkspace == nil)
            }
            HubFileTypeFilterBar(shortcuts: model.settings.resolvedFileTypeShortcuts,
                                 selection: model.fileTypeFilter, available: model.availableFileTypes,
                                 totalCount: model.entries.count,
                                 onSelect: model.setFileTypeFilter,
                                 onUpdateShortcuts: { model.settings.fileTypeShortcuts = $0 })
                .frame(minWidth: 28, maxWidth: .infinity, alignment: .trailing)
                .layoutPriority(-1)
                .disabled(model.selectedWorkspace == nil)
            footerItemCount
            iconButton("arrow.clockwise", L("刷新")) { model.refresh() }
            windowControls
        }.padding(.horizontal, 13).padding(.vertical, 7)
    }

    @ViewBuilder private var windowControls: some View {
        Button { model.pinned.toggle() } label: {
            Image(systemName: model.pinned ? "pin.fill" : "pin")
                .foregroundStyle(model.pinned ? Color.accentColor : Color.secondary)
                .frame(width: 24, height: 23)
        }.buttonStyle(.plain).help(model.pinned ? L("取消固定") : L("固定窗口"))
        iconButton("gearshape", L("设置")) { onSettings() }
    }

    /// Reserve the largest count for this loaded panel, rather than its filtered
    /// subset. Count digits and selection text must not move the type-menu anchor.
    private var footerItemCount: some View {
        let total = model.entries.count
        return ZStack(alignment: .trailing) {
            Text(L("\(total) 个项目")).hidden().accessibilityHidden(true)
            Text(L("已选 \(total) / \(total)")).hidden().accessibilityHidden(true)
            if model.isStagingRoot {
                Text(L("匹配 \(total) / \(total)")).hidden().accessibilityHidden(true)
            }
            if model.isStagingRoot && stagingFiltered && model.selectedIDs.isEmpty {
                Text(L("匹配 \(model.visibleEntries.count) / \(total)"))
            } else {
                Text(model.selectedIDs.isEmpty ? L("\(model.visibleEntries.count) 个项目") : L("已选 \(model.selectedIDs.count) / \(model.visibleEntries.count)"))
            }
        }.font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
    }

    private var canReceiveColorLabelDrop: Bool {
        model.settings.resolvedColorLabelFilterEnabled && model.selectedWorkspace != nil && !model.stagingTransferInProgress &&
            !model.sharingInProgress && model.fileOperationsInProgress == 0 && !HubImportActivity.isBusy
    }

    @ViewBuilder private var backgroundMenu: some View {
        if model.isStagingRoot {
            let request = HubStagingGroupEdit(workspaceID: model.selectedWorkspaceID)
            HubMenuButton(L("新建分组…"), systemImage: "rectangle.stack.badge.plus") {
                if request.isCurrent(in: model) { stagingEdit = request }
            }
            if model.stagingCardsActive && model.currentShelf?.stagingSlots != nil {
                HubMenuButton(L("自动排列"), systemImage: "rectangle.grid.2x2") {
                    if request.isCurrent(in: model) { model.resetStagingArrangement() }
                }
            }
        }
        if let directory = model.currentURL {
            HubMenuButton(L("新建文件夹…"), systemImage: "folder.badge.plus") { folderName = L("新建文件夹"); newFolder = true }
                .disabled(model.fileOperationsInProgress > 0 || model.stagingTransferInProgress || model.sharingInProgress)
            HubMenuButton(L("显示简介"), systemImage: "info.circle") { model.performFinderAction(.information, urls: [directory]) }
                .disabled(model.fileOperationsInProgress > 0 || model.stagingTransferInProgress || model.sharingInProgress)
            Divider()
        }
        if model.canPasteFiles { HubMenuButton(L("粘贴"), systemImage: "doc.on.clipboard") { model.pasteFiles() } }
        if model.selectedWorkspace?.mode == .references && model.currentURL == nil { HubMenuButton(L("添加项目…"), systemImage: "plus") { model.addReferences() } }
        Menu(L("显示")) {
            Picker(L("显示"), selection: $model.activeFileView) {
                Text(L("图标视图")).tag(HubViewMode.grid)
                Text(L("列表视图")).tag(HubViewMode.list)
                Text(L("分栏视图")).tag(HubViewMode.columns)
            }
        }
        if !model.stagingCardsActive {
            Toggle(L("使用群组"), isOn: Binding(get: { model.settings.resolvedGroupsEnabled }, set: { model.settings.groupsEnabled = $0 }))
                .disabled(model.isRecentsRoot)
                .help(L("可在同一群组内拖动排序；关闭群组后保留调整后的手动顺序。"))
        }
        Menu(L("排序方式")) {
            Picker(L("排序方式"), selection: $model.sortKey) {
                ForEach(SortKey.allCases) { key in Text(key.title).tag(key) }
            }
            Divider()
            Toggle(L("升序"), isOn: $model.ascending)
            Toggle(L("文件夹优先"), isOn: Binding(get: { model.settings.resolvedFoldersFirst }, set: { model.settings.foldersFirst = $0 }))
                .disabled(model.isManualEntryOrder && (!model.groupingActive || ![.kind, .size].contains(model.sortKey)))
            Toggle(L("按手动顺序显示"), isOn: Binding(get: { model.isManualEntryOrder }, set: { model.setManualEntryOrder($0) }))
                .disabled(model.groupingActive)
        }.disabled(model.isRecentsRoot)
        Divider()
        if let directory = model.currentURL {
            HubMenuButton(L("在访达中打开"), systemImage: "folder") { NSWorkspace.shared.open(directory) }
            HubMenuButton(L("在终端中打开"), systemImage: "terminal") { model.openTerminal(at: directory) }
        }
        HubMenuButton(L("刷新"), systemImage: "arrow.clockwise") { model.refresh() }
        HubMenuButton(L("显示选项…"), systemImage: "gearshape") {
            onSettings()
            DispatchQueue.main.async { NotificationCenter.default.post(name: Notification.Name("HubSelectAppearanceSettings"), object: nil) }
        }
    }

    @ViewBuilder private func fileMenu(_ entry: FileEntry) -> some View {
        let source = fileDragContext
        let urls = model.selectedIDs.contains(entry.url) && model.selectedIDs.count > 1 ? model.selectedURLs : [entry.url]
        let busy = model.stagingTransferInProgress || model.sharingInProgress || model.fileOperationsInProgress > 0
        HubMenuButton(L("打开"), systemImage: "arrow.up.forward.square") {
            guard source == fileDragContext else { return }
            if urls.count == 1 { model.open(entry) }
            else { urls.forEach { NSWorkspace.shared.open($0) } }
        }
        if !entry.isDirectory || entry.isPackage {
            Menu(L("打开方式")) {
                ForEach(NSWorkspace.shared.urlsForApplications(toOpen: entry.url), id: \.self) { application in
                    Button { NSWorkspace.shared.open([entry.url], withApplicationAt: application, configuration: NSWorkspace.OpenConfiguration()) } label: { Text(application.deletingPathExtension().lastPathComponent) }
                }
                Button(L("其他应用…")) {
                    HubWindowPresentation.performMenuAction { chooseApplication(for: entry.url) }
                }
            }
        }
        HubMenuButton(L("快速查看"), systemImage: "eye") { preview(urls) }.disabled(HubInlinePreviewPolicy.quickLookURLs(urls).isEmpty)
        HubMenuButton(L("在访达中显示"), systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting(urls) }
        HubMenuButton(L("显示简介"), systemImage: "info.circle") { model.performFinderAction(.information, urls: urls) }.disabled(busy || urls.count > 20)
        if urls.count == 1 {
            HubMenuButton(L("重新命名…"), systemImage: "pencil") {
                if source == fileDragContext { beginRename(entry) }
            }.disabled(model.isStagingRoot && model.stagingTransferInProgress)
        }
        Divider()
        HubMenuButton(L("压缩"), systemImage: "archivebox") { model.performFinderAction(.compress, urls: urls) }.disabled(busy)
        HubMenuButton(HubFinderAction.duplicateMenuTitle, systemImage: "plus.square.on.square") { model.performFinderAction(.duplicate, urls: urls) }.disabled(busy)
        HubMenuButton(L("制作替身"), systemImage: "arrowshape.turn.up.right") { model.performFinderAction(.alias, urls: urls) }.disabled(busy)
        Divider()
        HubMenuButton(L("拷贝"), systemImage: "doc.on.doc") { model.copyFiles(urls) }
        HubMenuButton(L("复制路径"), systemImage: "link") { model.copyPath(urls) }
        HubStageMenu(model: model, urls: urls).disabled(model.stagingTransferInProgress)
        if model.settings.resolvedTodoShortcutEnabled, let todos {
            HubMenuButton(L("查看关联待办…"), systemImage: "checkmark.circle") {
                guard source == fileDragContext, model.settings.resolvedTodoShortcutEnabled,
                      !todos.loadFailed, !urls.isEmpty else { return }
                let visible = Set(model.visibleEntries.map(\.url))
                guard urls.allSatisfy(visible.contains) else { return }
                showSearch(linkedFiles: urls)
            }.disabled(todos.loadFailed)
        }
        if model.isStagingRoot {
            stagingGroupMenu(urls).disabled(model.stagingTransferInProgress)
            HubMenuButton(L("复制到文件夹…"), systemImage: "doc.on.doc") {
                guard source == fileDragContext, model.isStagingRoot else { return }
                model.chooseStagingTransfer(copy: true, urls: urls)
            }.disabled(model.stagingTransferInProgress)
            HubMenuButton(L("移动到文件夹…"), systemImage: "folder") {
                guard source == fileDragContext, model.isStagingRoot else { return }
                model.chooseStagingTransfer(copy: false, urls: urls)
            }.disabled(model.stagingTransferInProgress)
        }
        HubMenuButton(L("共享…"), systemImage: "square.and.arrow.up") { NotificationCenter.default.post(name: Notification.Name("HubShare"), object: nil, userInfo: ["urls": urls]) }
            .disabled(model.sharingInProgress || model.stagingTransferInProgress || model.fileOperationsInProgress > 0)
        if model.settings.resolvedAirDropEnabled {
            HubMenuButton("AirDrop…", systemImage: "airplayaudio") { NotificationCenter.default.post(name: Notification.Name("HubAirDrop"), object: nil, userInfo: ["urls": urls]) }
            .disabled(model.sharingInProgress || model.stagingTransferInProgress || model.fileOperationsInProgress > 0)
        }
        Divider()
        Menu(L("颜色标签")) {
            ForEach(HubFinderLabel.colors) { label in
                Button { model.performFinderAction(.label(label.rawValue), urls: urls) } label: {
                    Label { Text(label.name) } icon: { Image(nsImage: label.menuIcon(selected: urls.count == 1 && entry.labelNumber == label.rawValue)) }
                }
            }
            Divider()
            Button(L("移除颜色标签")) { model.performFinderAction(.label(0), urls: urls) }
        }.disabled(busy)
        if urls.count == 1 && entry.canNavigate {
            HubMenuButton(L("自定义文件夹…"), systemImage: "paintpalette") { folderStyleEntry = entry }.disabled(busy)
        }
        if urls.count == 1 {
            HubMenuButton(L("在终端中打开"), systemImage: "terminal") { model.openTerminal(at: entry.canNavigate ? entry.url : entry.url.deletingLastPathComponent()) }
        }
        if model.selectedWorkspace?.mode == .references && model.currentURL == nil {
            Divider()
            if !model.stagingCardsActive, let paths = model.selectedWorkspace?.referencePaths, let index = paths.firstIndex(of: entry.url.path) {
                HubMenuButton(L("向前移动"), systemImage: "arrow.left") {
                    guard source == fileDragContext, index > 0 else { return }
                    model.reorderReference(entry.url, before: URL(fileURLWithPath: paths[index - 1]))
                }.disabled(index == 0 || model.groupingActive)
                HubMenuButton(L("向后移动"), systemImage: "arrow.right") {
                    guard source == fileDragContext, index + 1 < paths.count else { return }
                    model.reorderReference(URL(fileURLWithPath: paths[index + 1]), before: entry.url)
                }.disabled(index + 1 >= paths.count || model.groupingActive)
            }
            HubMenuButton(model.isStagingRoot ? L("从暂存区移除引用") : L("从合集中移除引用"), systemImage: "minus.circle") {
                guard source == fileDragContext, model.isReferenceRoot else { return }
                model.removeReferences(urls)
            }.disabled(model.isStagingRoot && model.stagingTransferInProgress)
        }
        if !model.isStagingRoot {
            Divider()
            HubMenuButton(L("移到废纸篓…"), systemImage: "trash", role: .destructive) { pendingTrash = urls }
        }
    }

    private func fileInteraction(for entry: FileEntry, navigateOnClick: Bool = false) -> some View {
        HubFileDragBridge(entryURL: entry.url, context: fileDragContext,
                          interactionEnabled: renameEntry?.url != entry.url,
                          selectedURLs: { model.selectedURLs }, folderURLsForDrag: { model.folderURLsForDrag($0, including: entry) },
                          selectEntry: { selectForDrag(entry) },
                          onClick: { flags in
                              select(entry, flags: flags)
                              if navigateOnClick && entry.isDirectory && !entry.isPackage { model.navigate(to: entry.url) }
                          }, onOpen: { model.open(entry) }, onTrash: { model.trashDraggedFiles($0) })
    }

    private func select(_ entry: FileEntry, flags: NSEvent.ModifierFlags) {
        if flags.contains(.command) {
            if model.selectedIDs.contains(entry.url) { model.selectedIDs.remove(entry.url) } else { model.selectedIDs.insert(entry.url) }
        } else if flags.contains(.shift), let anchor = model.visibleEntries.firstIndex(where: { model.selectedIDs.contains($0.url) }), let target = model.visibleEntries.firstIndex(where: { $0.url == entry.url }) {
            model.selectedIDs.formUnion(model.visibleEntries[min(anchor, target)...max(anchor, target)].map(\.url))
        } else { model.selectedIDs = [entry.url] }
    }

    private func selectForDrag(_ entry: FileEntry) { if !model.selectedIDs.contains(entry.url) { model.selectedIDs = [entry.url] } }
    private func preview(_ urls: [URL]) { NotificationCenter.default.post(name: Notification.Name("HubPreview"), object: nil, userInfo: ["urls": urls]) }
    private func chooseApplication(for url: URL) {
        let panel = NSOpenPanel(); panel.canChooseFiles = true; panel.canChooseDirectories = false; panel.allowedContentTypes = [.application]; panel.directoryURL = URL(fileURLWithPath: "/Applications"); panel.prompt = L("打开")
        if HubWindowPresentation.runModal(panel) == .OK, let application = panel.url { NSWorkspace.shared.open([url], withApplicationAt: application, configuration: NSWorkspace.OpenConfiguration()) }
    }

    private func dropBinding(for url: URL) -> Binding<Bool> {
        Binding(get: { !model.isRecentsRoot && fileDropTarget == url }, set: { targeted in
            guard !model.isRecentsRoot else { return }
            if targeted { fileDropTarget = url }
            else if fileDropTarget == url { fileDropTarget = nil }
        })
    }

    @ViewBuilder private func dropIndicator(for entry: FileEntry, beforeOnTop: Bool) -> some View {
        if fileDropFeedback == nil && !model.isRecentsRoot && fileDropTarget == entry.url {
            if let payload = HubFileDragState.current, HubFileDragData.shouldReorder(payload, in: fileDragContext) {
                if !model.groupingActive && beforeOnTop {
                    Rectangle().fill(Color.accentColor).frame(height: 2).frame(maxHeight: .infinity, alignment: .top).allowsHitTesting(false)
                } else if !model.groupingActive {
                    Rectangle().fill(Color.accentColor).frame(width: 2).frame(maxWidth: .infinity, alignment: .leading).allowsHitTesting(false)
                }
            } else if entry.isDirectory && !entry.isPackage {
                RoundedRectangle(cornerRadius: 5).stroke(Color.accentColor, lineWidth: 2).allowsHitTesting(false)
            }
        }
    }

    private func receiveItemDrop(_ providers: [NSItemProvider], entry: FileEntry) -> Bool {
        guard !model.isRecentsRoot else { return false }
        guard !HubFileDragState.isDragging || HubFileDragState.localPayload(for: providers) != nil else { return false }
        if let payload = HubFileDragState.localPayload(for: providers), HubFileDragData.shouldReorder(payload, in: fileDragContext) {
            if model.groupingActive {
                if let label = model.colorLabelFilter { return model.applyDroppedColorLabel(label.rawValue, urls: payload.urls) }
                model.errorMessage = L("无法确定插入位置，请重新拖动并在插入线出现后松开。")
                return false
            }
            // A folder is also an ordering target for a local drag. Never turn
            // rearrangement into a filesystem move into that folder or itself.
            if let label = model.colorLabelFilter {
                return model.acceptFileDrop(payload.urls, workspaceID: model.selectedWorkspaceID, directory: model.currentURL,
                    copy: false, insertionOrder: model.fileOrderURLs, before: entry.url, labelOnDrop: label)
            }
            model.reorderEntries(payload.urls, before: entry.url)
            fileDropTarget = nil
            return true
        }
        if model.isStagingRoot { return receiveStagingDrop(providers, labelCurrentContext: true) }
        if model.isReferenceRoot { return receiveDrop(providers, destination: nil, reorderLocal: false) }
        guard entry.isDirectory && !entry.isPackage else { return false }
        return receiveDrop(providers, destination: entry.url, reorderLocal: false)
    }

    func receiveDrop(_ providers: [NSItemProvider], destination: URL?, reorderLocal: Bool = true) -> Bool {
        guard !model.isRecentsRoot else { return false }
        guard !HubFileDragState.isDragging || HubFileDragState.localPayload(for: providers) != nil else { return false }
        if model.stagingCardsActive && reorderLocal {
            return receiveStagingDrop(providers, createGroup: true)
        }
        if reorderLocal, let payload = HubFileDragState.localPayload(for: providers), HubFileDragData.shouldReorder(payload, in: fileDragContext) {
            if let label = model.colorLabelFilter {
                return model.applyDroppedColorLabel(label.rawValue, urls: payload.urls)
            }
            // This provider-only content fallback has no reliable item frames
            // or insertion marker. Never silently move a local item to the end.
            model.errorMessage = L("无法确定放置位置，请重试拖动排序。")
            return false
        }
        if model.isStagingRoot { return receiveStagingDrop(providers, labelCurrentContext: true) }
        let label = destination?.standardizedFileURL == model.currentURL?.standardizedFileURL ? model.colorLabelFilter : nil
        hubFileDropLogger.notice("route=swiftui-content color=\(label?.rawValue ?? -1, privacy: .public)")
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        if fileProviders.isEmpty { return receiveImageDrop(providers, destination: destination, label: label) }
        guard fileProviders.count <= 20000, let ticket = HubImportActivity.begin() else { return false }
        // The provider-only path cannot inspect the source's operation mask.
        // Preserve external originals when AppKit did not supply that mask.
        let payload = HubFileDragState.localPayload(for: providers)
        let copy = payload?.copyOnly != false || NSEvent.modifierFlags.contains(.option)
        let workspaceID = model.selectedWorkspaceID
        let batch = HubDropBatch(count: fileProviders.count) { urls in
            HubImportActivity.end(ticket)
            guard !urls.isEmpty else { model.errorMessage = L("无法读取拖入的文件地址。"); return }
            if !model.acceptFileDrop(urls, workspaceID: workspaceID, directory: destination, copy: copy, labelOnDrop: label) {
                model.errorMessage = L("目标工作区已不可用，或已有多个文件传输正在进行。")
            }
        }
        for (index, provider) in fileProviders.enumerated() {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL?
                if let data = item as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
                else if let value = item as? URL { url = value }
                else if let text = item as? String { url = URL(string: text) }
                else { url = nil }
                batch.finish(index: index, url: url)
            }
        }
        return true
    }
    private var providerBoard: HubStagingPlacement {
        stagingSurface.placement ?? HubStagingPlacement(viewport: CGRect(origin: .zero, size: contentDropSize),
                                                       cards: [:], slots: model.stagingSlots, preference: model.stagingColumns)
    }
    private func previewStagingProvider(_ point: CGPoint?) {
        let board = providerBoard
        guard model.stagingCardsActive, let point, !board.cards.values.contains(where: { $0.contains(point) }),
              let target = board.target(at: point), let name = model.nextStagingGroupName else {
            if stagingProviderFeedback != nil { stagingProviderFeedback = nil }
            return
        }
        let feedback = board.feedback(for: target, name: name)
        if stagingProviderFeedback != feedback { stagingProviderFeedback = feedback }
    }
    private func receiveStagingProvider(at point: CGPoint, providers: [NSItemProvider]) -> Bool {
        let board = providerBoard
        guard model.stagingCardsActive, board.slots == model.stagingSlots else { return false }
        if let card = board.cards.first(where: { $0.value.contains(point) }) {
            return receiveStagingDrop(providers, staging: .group(card.key))
        }
        guard let target = board.target(at: point) else { return false }
        return receiveStagingDrop(providers, createGroup: true, target: target)
    }
    private func createDroppedGroup(_ urls: [URL], target: HubStagingPlacement.Target?) -> Bool {
        // A promised file can arrive after an unrelated edit. Never overwrite
        // the newer order or persist positions measured in a filtered subset.
        let placement = target.flatMap { $0.original == model.stagingSlots && !stagingFiltered ? $0 : nil }
        guard !urls.isEmpty, let name = model.nextStagingGroupName,
              let id = model.createStagingGroup(named: name, urls: urls,
                  at: placement?.index, column: placement?.column, arrangedSlots: placement?.proposal) else { return false }
        if model.stagingCardsActive {
            if stagingFiltered {
                model.search = ""
                model.setColorLabelFilter(nil)
                model.setFileTypeFilter(nil)
            }
            stagingReveal = .init(workspace: model.selectedWorkspaceID, group: id)
        }
        return true
    }

    private func receiveStagingDrop(_ providers: [NSItemProvider], labelCurrentContext: Bool = false,
                                    staging: HubStagingDestination = .shelf, createGroup: Bool = false,
                                    target: HubStagingPlacement.Target? = nil, fixed: Bool = false) -> Bool {
        guard fixed ? model.settings.resolvedStagingEnabled : model.stagingAvailable, !model.stagingTransferInProgress else { return false }
        if createGroup && (!model.stagingCardsActive || model.nextStagingGroupName == nil) { return false }
        if case .group = staging, !model.stagingCardsActive { return false }
        let shelfID = model.currentShelf?.id
        let label = labelCurrentContext ? model.colorLabelFilter : nil
        let workspaceID = labelCurrentContext ? model.selectedWorkspaceID : nil
        func store(_ urls: [URL]) -> Bool {
            if createGroup {
                guard let shelfID else { return false }
                if model.selectedWorkspaceID != shelfID || !model.stagingCardsActive {
                    return model.createDroppedCard(urls, on: shelfID)
                }
                return createDroppedGroup(urls, target: target)
            }
            if case .group(let id) = staging {
                guard let shelfID else { return false }
                return model.stageFiles(urls, in: id, on: shelfID)
            }
            if labelCurrentContext { return model.acceptFileDrop(urls, workspaceID: workspaceID, directory: nil, copy: false, labelOnDrop: label) }
            return model.stageOnFixedShelf(urls)
        }
        if let payload = HubFileDragState.localPayload(for: providers) {
            return store(payload.urls)
        }
        guard !HubFileDragState.isDragging else { return false }
        return HubStagingDropReceiver.receive(providers) { urls, failures in
            if !urls.isEmpty, !store(urls) {
                model.errorMessage = L("暂存区当前不可用。导入的文件已保留，请重新开启暂存区后添加。")
            } else if !failures.isEmpty {
                model.errorMessage = failures.joined(separator: "\n")
            }
        }
    }
    private func receiveImageDrop(_ providers: [NSItemProvider], destination: URL?, label: HubFinderLabel?) -> Bool {
        let workspaceID = model.selectedWorkspaceID
        // One bounded importer handles images, SVG, promises and web images.
        // As with native files, collection roots accept references to imported
        // content and a captured folder remains the target after navigation.
        return HubStagingDropReceiver.receive(providers) { urls, failures in
            if !urls.isEmpty, !model.acceptFileDrop(urls, workspaceID: workspaceID, directory: destination, copy: true, labelOnDrop: label) {
                model.errorMessage = L("目标工作区已不可用。导入内容已保留在本机暂存目录。")
            } else if !failures.isEmpty { model.errorMessage = failures.joined(separator: "\n") }
        }
    }
    private var notchExtensionActive: Bool {
        presentation.header.embedded && presentation.header.exclusionWidth > 0 &&
            model.settings.resolvedNotchIntegrationStyle == "extension"
    }
    private var notchFusionActive: Bool { notchExtensionActive && colorScheme == .dark }
    private var notchFusionHeight: CGFloat {
        HubNotchFusionGeometry.height(topInset: presentation.header.topInset, split: presentation.header.split,
                                      headerHeight: embeddedMusicLayout.headerHeight, fontSize: model.settings.fontSize)
    }
    private var backgroundColor: Color {
        if model.settings.resolvedBackgroundTheme == "liquidGlass" { return .clear }
        let dark = model.settings.appearance == "dark" || (model.settings.appearance == "system" && colorScheme == .dark)
        let value = (dark ? model.settings.darkBackgroundHex : model.settings.lightBackgroundHex).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard let number = UInt32(value, radix: 16), value.count == 6 else { return Color(nsColor: .windowBackgroundColor) }
        return Color(red: Double((number >> 16) & 255) / 255, green: Double((number >> 8) & 255) / 255, blue: Double(number & 255) / 255)
    }
    private func iconButton(_ symbol: String, _ help: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 11, weight: .medium)).frame(width: 23, height: 23) }
            .buttonStyle(HubToolbarButtonStyle()).disabled(disabled).help(help)
    }
    private func viewButton(_ mode: HubViewMode, symbol: String, label: String) -> some View {
        Button { model.activeFileView = mode } label: {
            Image(systemName: symbol).font(.system(size: 11)).frame(width: 24, height: 22)
                .background(HubSelectionBackdrop(selected: model.activeFileView == mode, namespace: viewModeSelection, cornerRadius: 4))
        }.buttonStyle(HubToolbarButtonStyle()).help(label)
    }
    private func beginRename(_ entry: FileEntry) {
        guard renameEntry == nil, extensionRename == nil, !HubFileDragState.isDragging, !HubWorkspaceDragState.isDragging,
              !(model.isStagingRoot && model.stagingTransferInProgress) else { return }
        model.selectedIDs = [entry.url]
        workspaceHover.cancel()
        renameName = entry.url.lastPathComponent
        renameSessionID = UUID()
        renameEntry = entry
    }

    private func fileName(_ entry: FileEntry, grid: Bool = false) -> some View {
        let editing = renameEntry?.url == entry.url
        let context = fileDragContext, mode = model.activeFileView, session = renameSessionID
        let source = model.sourceHint(for: entry)
        let lines = grid && source == nil ? 2 : 1
        return VStack(alignment: grid ? .center : .leading, spacing: 0) {
            Text(entry.name).font(.system(size: model.settings.fontSize))
                .lineLimit(lines).multilineTextAlignment(grid ? .center : .leading)
                .fileNameTooltip(entry.url.lastPathComponent, displayName: entry.name, fontSize: model.settings.fontSize, lines: lines, enabled: !editing)
            if let source {
                Text(verbatim: source).font(.system(size: 10)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(entry.url.path)
            }
        }
            .frame(maxWidth: .infinity, minHeight: grid ? 29 : nil, alignment: grid ? .top : .leading)
            .opacity(editing ? 0 : 1).accessibilityHidden(editing)
            .overlay {
                if editing {
                    HubInlineFileNameEditor(name: renameName, isDirectory: entry.isDirectory, isPackage: entry.isPackage,
                                            fontSize: model.settings.fontSize, centered: grid,
                                            onCommit: { name in
                                                guard renameSessionID == session else { return }
                                                guard fileDragContext == context, model.activeFileView == mode else { renameEntry = nil; return }
                                                finishRename(name, entry: entry)
                                            }, onCancel: { if renameSessionID == session { renameEntry = nil } })
                        .id(session)
                }
            }
    }

    private func finishRename(_ name: String, entry: FileEntry) {
        guard renameEntry?.url == entry.url else { return }
        renameEntry = nil
        guard model.selectedIDs == [entry.url], !(model.isStagingRoot && model.stagingTransferInProgress) else { return }
        guard name != entry.url.lastPathComponent else { return }
        do { try HubFileOperations.validateName(name) }
        catch { model.errorMessage = error.localizedDescription; return }
        if HubFileNameEditing.changesExtension(from: entry.url.lastPathComponent, to: name, isDirectory: entry.isDirectory, isPackage: entry.isPackage) {
            extensionRename = (entry, name)
        } else { model.rename(entry, to: name) }
    }

    private func openWorkspaceSearch() { showSearch(linkedFiles: []) }

    private func showSearch(linkedFiles: [URL]) {
        guard !searchingWorkspaces, !HubFileDragState.isDragging, !HubWorkspaceDragState.isDragging else { return }
        prepareWorkspaceHover()
        chosenSearchTarget = nil
        linkedTodoURLs = linkedFiles
        searchingWorkspaces = true
    }

    // No selection usually means “the entire board”. While locating one file,
    // never let an accelerator or toolbar action silently expand to that scope.
    private var resolvingSearchFile: Bool { pendingSearchFile?.context == model.selectionContext }

    private func finishSearchFileReveal() {
        guard !model.directoryLoading, let pending = pendingSearchFile else { return }
        pendingSearchFile = nil
        if let target = pending.select(in: model) { stagingReveal = target }
    }

    private func finishWorkspaceSearch() {
        linkedTodoURLs = []
        prepareWorkspaceHover()
        guard let target = chosenSearchTarget else { return }
        chosenSearchTarget = nil
        navigateToTarget(target)
    }

    private func navigateToTarget(_ target: HubSearchTarget) {
        pendingSearchFile = nil
        switch target {
        case .todo(let id):
            guard let todos, todos.task(id) != nil, model.settings.resolvedTodoShortcutEnabled else { return }
            model.selectWorkspace(HubShortcutItem.todo.dragID)
            todos.revealRequest = .init(id: id)
        case .workspace(let id):
            if model.archivedProjects.contains(where: { $0.id == id }) {
                model.setProjectArchived(id, archived: false)
            } else { model.selectWorkspace(id) }
        case .group(let id, let group):
            guard model.availableWorkspaces.contains(where: { $0.id == id && $0.stagingGroups?.contains(where: { $0.id == group }) == true }) else { return }
            model.selectWorkspace(id)
            model.setColorLabelFilter(nil)
            model.setFileTypeFilter(nil)
            stagingReveal = .init(workspace: id, group: group)
        case .file(let id, let url):
            let request = HubSearchFile(workspace: id, url: url)
            guard request.navigate(in: model) else { return }
            if model.directoryLoading { pendingSearchFile = request.pending(in: model) }
            else if let target = request.select(in: model) { stagingReveal = target }
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        if let grip = HubStagingColumnGrip.GripView.active {
            if event.keyCode == 53 { grip.cancel() }
            return true
        }
        if let handle = HubStagingCardDragBridge.HandleView.active {
            if event.keyCode == 53 { handle.cancel() }
            return true
        }
        if HubPanelResizeState.isResizing { return false }
        if HubMarqueeSelectionState.isSelecting {
            if event.keyCode == 53 { HubMarqueeSelectionState.cancel() }
            return true
        }
        guard !HubFileDragState.isDragging, !HubWorkspaceDragState.isDragging, !musicControlsFocused else { return false }
        guard !model.isTodoWorkspace else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let command = flags.contains(.command)
        if command && event.charactersIgnoringModifiers == "a" { model.selectedIDs = Set(model.visibleEntries.map(\.url)); return true }
        if let action = HubClipboardShortcut.resolve(keyCode: event.keyCode, modifiers: flags) {
            switch action {
            case .copy: model.copySelectedFiles()
            case .copyPaths: model.copySelectedPaths()
            case .paste: model.pasteFiles()
            }
            return true
        }
        if let action = HubFinderAction.shortcut(keyCode: event.keyCode, modifiers: flags), !model.selectedURLs.isEmpty {
            model.performFinderAction(action, urls: model.selectedURLs); return true
        }
        if command && event.keyCode == 51 {
            if model.isStagingRoot {
                if !model.selectedIDs.isEmpty { model.removeStagedFiles(model.stagingActionURLs) }
            } else { pendingTrash = model.selectedURLs }
            return true
        }
        if command && event.keyCode == 125 { model.openSelected(); return true }
        if command && event.keyCode == 126 { model.goUp(); return true }
        let plainCommand = flags.intersection([.command, .shift, .option, .control]) == .command
        if plainCommand && (event.charactersIgnoringModifiers == "[" || event.keyCode == 33) { model.goBack(); return true }
        if plainCommand && (event.charactersIgnoringModifiers == "]" || event.keyCode == 30) { model.goForward(); return true }
        if command && event.charactersIgnoringModifiers == "r" { model.refresh(); return true }
        if command && flags.contains(.shift) && event.keyCode == 45 {
            if model.isStagingRoot { stagingEdit = .init(workspaceID: model.selectedWorkspaceID) }
            else { folderName = L("新建文件夹"); newFolder = true }
            return true
        }
        if flags.contains(.option) && !command && event.keyCode == 123 { model.goBack(); return true }
        if flags.contains(.option) && !command && event.keyCode == 124 { model.goForward(); return true }
        guard !command && !flags.contains(.control) && !flags.contains(.option) else { return false }
        if event.keyCode == 49 { if !model.selectedURLs.isEmpty { preview(model.selectedURLs) }; return true }
        if [36, 76].contains(event.keyCode), !flags.contains(.shift) {
            if model.selectedIDs.count == 1, let entry = model.selectedEntries.first { beginRename(entry) }
            return true
        }
        if event.keyCode == 53 { onClose(); return true }
        if [123,124,125,126].contains(event.keyCode), !model.visibleEntries.isEmpty {
            let current = model.visibleEntries.firstIndex(where: { model.selectedIDs.contains($0.url) }) ?? -1
            let step = (event.keyCode == 123 || event.keyCode == 126) ? -1 : 1
            let next = min(max(current + step, 0), model.visibleEntries.count - 1)
            if flags.contains(.shift) { model.selectedIDs.insert(model.visibleEntries[next].url) } else { model.selectedIDs = [model.visibleEntries[next].url] }
            return true
        }
        return false
    }
}

/// A directory can finish loading after the search sheet has closed.
/// Discard a pending reveal if the user has since navigated, filtered or selected.
@MainActor struct HubSearchFile: Equatable {
    let workspace: UUID
    let url: URL
    var context: HubModel.SelectionContext? = nil

    func pending(in model: HubModel) -> Self {
        Self(workspace: workspace, url: url, context: model.selectionContext)
    }

    func navigate(in model: HubModel) -> Bool {
        guard let board = model.availableWorkspaces.first(where: { $0.id == workspace }) else { return false }
        // A file can also be visible inside a real folder on this board.
        // Prefer its root reference so Delete retains reference-only semantics.
        let direct = board.mode == .references && board.referencePaths.contains(url.path)
        let here = model.selectedWorkspaceID == workspace && (!direct || model.isReferenceRoot)
            && model.entries.contains { $0.url.path == url.path }
        if !here {
            guard direct else { return false }
            model.selectWorkspace(workspace)
        }
        model.setColorLabelFilter(nil)
        model.setFileTypeFilter(nil)
        model.search = ""
        model.selectedIDs = []
        return true
    }

    func select(in model: HubModel) -> HubStagingReveal? {
        if let context, context != model.selectionContext { return nil }
        guard model.selectedWorkspaceID == workspace, !model.stagingFiltered, model.selectedIDs.isEmpty,
              let entry = model.entries.first(where: { $0.url.path == url.path }) else { return nil }
        if !model.isStagingRoot { model.search = entry.name }
        model.selectedIDs = [entry.url]
        guard model.isStagingRoot else { return nil }
        return .init(workspace: workspace, group: model.stagingGroupID(for: entry.url))
    }
}

struct HubKeyMonitor: NSViewRepresentable {
    var handler: (NSEvent) -> Bool
    func makeNSView(context: Context) -> KeyboardView { let view = KeyboardView(); view.handler = handler; return view }
    func updateNSView(_ view: KeyboardView, context: Context) { view.handler = handler }
    final class KeyboardView: NSView {
        var handler: ((NSEvent) -> Bool)?
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            if window != nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    guard let self else { return event }
                    return self.route(event)
                }
            }
        }
        func route(_ event: NSEvent) -> NSEvent? {
            guard let window, event.window === window, window.attachedSheet == nil, NSApp.modalWindow == nil else { return event }
            if HubInlinePreviewFocus.contains(window.firstResponder) { return event }
            if let text = window.firstResponder as? NSTextView, text.isEditable { return event }
            return handler?(event) == true ? nil : event
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}

@MainActor private struct WorkspaceEditor: View {
    @ObservedObject var model: HubModel
    @Environment(\.dismiss) private var dismiss
    @State var workspace: Workspace
    let creating: Bool
    @State private var symbolSearch = ""
    private let symbols = ["folder", "folder.fill", "folder.badge.gearshape", "tray.and.arrow.down", "desktopcomputer", "doc", "doc.text", "doc.richtext", "photo", "photo.on.rectangle", "music.note", "play.rectangle", "hammer", "terminal", "chevron.left.forwardslash.chevron.right", "book", "books.vertical", "pencil", "paintpalette", "briefcase", "archivebox", "square.stack.3d.up", "star", "heart", "bookmark", "house", "globe", "paperplane", "cloud", "externaldrive", "internaldrive", "server.rack", "person", "person.2", "lightbulb", "sparkles", "calendar", "clock", "checkmark.circle", "flag", "bolt", "leaf", "pawprint", "gamecontroller", "graduationcap", "brain", "chart.bar", "chart.pie", "camera", "film", "gift", "cart", "building.2", "network", "link", "shippingbox", "note.text", "list.bullet", "square.grid.2x2", "rectangle.stack", "cube", "atom", "app", "gearshape", "wrench.and.screwdriver", "scissors", "paperclip", "tag", "pin", "map", "location", "airplane", "car", "bicycle", "figure.walk", "sun.max", "moon", "flame", "drop", "snowflake", "tree", "mountain.2", "waveform", "headphones", "mic", "keyboard", "display", "iphone", "ipad", "laptopcomputer", "printer", "scanner", "wifi", "antenna.radiowaves.left.and.right", "lock", "key", "shield", "hand.thumbsup", "face.smiling", "cup.and.saucer", "fork.knife", "bed.double", "cross.case", "stethoscope"]
    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text(creating ? L("新建项目空间") : L("编辑工作区")).font(.title3.bold())
            HStack(spacing: 12) {
                if let path = workspace.customIconPath { HubWorkspaceCustomIcon(path: path, fallbackSymbol: workspace.symbol, tint: .accentColor).frame(width: 36, height: 36) } else { Image(systemName: workspace.symbol).font(.system(size: 30)).foregroundStyle(Color.accentColor).frame(width: 42) }
                TextField(L("工作区名称"), text: $workspace.name).textFieldStyle(.roundedBorder)
            }
            let projectDetail = creating || workspace.retainsStagedFiles
                ? L("用卡片分组整理文件。复制后保留引用，移动后跟随新位置。")
                : L("成功转移后会移除引用。可右键点击项目标签，开启「转移后保留引用」。")
            Text(workspace.isStagingTab ? projectDetail : workspace.mode == .folder ? L("文件夹：\(workspace.rootPath ?? L("未选择"))") : workspace.mode == .recents ? L("最近使用 · 自动更新最近打开的文件") : L("文件与文件夹合集 · \(workspace.referencePaths.count) 个引用")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            TextField(L("搜索图标名称，或直接输入 SF Symbol 名称"), text: $symbolSearch).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 9), spacing: 9) {
                    ForEach(symbols.filter { symbolSearch.isEmpty || $0.localizedCaseInsensitiveContains(symbolSearch) }, id: \.self) { symbol in
                        Button { workspace.symbol = symbol; workspace.customIconPath = nil } label: { Image(systemName: symbol).font(.system(size: 19)).frame(width: 36, height: 32).background(workspace.symbol == symbol && workspace.customIconPath == nil ? Color.accentColor.opacity(0.17) : .clear, in: RoundedRectangle(cornerRadius: 6)) }.buttonStyle(.plain).help(symbol)
                    }
                }
            }.frame(height: 165)
            HStack {
                Button(L("自定义图片…")) { chooseImage() }
                if !symbolSearch.isEmpty, NSImage(systemSymbolName: symbolSearch, accessibilityDescription: nil) != nil { Button(L("使用此符号")) { workspace.symbol = symbolSearch; workspace.customIconPath = nil } }
                Spacer()
                Button(L("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(creating ? L("新建项目空间") : L("保存")) {
                    workspace.name = workspace.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if creating {
                        model.addStagingTab(named: workspace.name, symbol: workspace.symbol, icon: workspace.customIconPath)
                    } else {
                        model.updateWorkspace(workspace)
                    }
                    dismiss()
                }.keyboardShortcut(.defaultAction)
                    .disabled(workspace.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                              (creating || (workspace.symbol.isEmpty && workspace.customIconPath == nil)))
            }
        }.padding(24).frame(width: 460)
    }
    private func chooseImage() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.image]; panel.canChooseDirectories = false
        if HubWindowPresentation.runModal(panel) == .OK, let url = panel.url { workspace.customIconPath = url.path }
    }
}
