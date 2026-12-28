import AppKit
import SwiftUI

struct HubTodoFileLocation: Identifiable {
    let id: UUID
    let title: String
    let symbol: String

    // The tile resolves the attachment when it builds its context menu. Only
    // inspect saved references here, never folders or another task's bookmarks.
    @MainActor static func matches(for url: URL, in model: HubModel) -> [Self] {
        guard url.isFileURL else { return [] }
        let path = url.standardizedFileURL.path
        let fixed = model.stagingWorkspace?.id
        let favorite = model.favoriteWorkspace?.id
        var usedTitles: [String: Int] = [:]
        return model.availableWorkspaces.compactMap { workspace in
            guard workspace.mode == .references, workspace.referencePaths.contains(path) else { return nil }
            var title = model.displayName(for: workspace)
            if title.isEmpty { title = workspace.isStagingTab ? L("项目空间") : L("文件合集") }
            if workspace.isStagingTab || workspace.id == fixed {
                let group = workspace.stagingGroups?.first { $0.paths.contains(path) }
                title += " › " + (group?.name ?? L("未分组"))
            }
            let base = title
            var ordinal = usedTitles[base] ?? 1
            while usedTitles[title] != nil {
                ordinal += 1
                title = "\(base) (\(ordinal))"
            }
            usedTitles[base] = ordinal
            usedTitles[title] = 1
            var symbol = workspace.symbol.isEmpty ? "folder" : workspace.symbol
            if workspace.id == fixed { symbol = "tray" }
            else if workspace.id == favorite { symbol = "star" }
            return Self(id: workspace.id, title: title, symbol: symbol)
        }
    }

    @MainActor func isAvailable(for url: URL, in model: HubModel) -> Bool {
        guard model.isTodoWorkspace, model.settings.resolvedTodoShortcutEnabled, url.isFileURL,
              let workspace = model.availableWorkspaces.first(where: { $0.id == id }) else { return false }
        return workspace.mode == .references && workspace.referencePaths.contains(url.standardizedFileURL.path)
    }
}

/// Uses the same file-operation service and undo history as the file workspaces.
@MainActor struct HubTodoAttachmentMenu: View {
    @ObservedObject var model: HubModel
    @Environment(\.hubRevealLinkedFile) private var revealLinkedFile
    let urls: [URL]
    var allowsLinkedReveal = true
    let onRename: () -> Void
    let onTrash: () -> Void
    let onFolderStyle: (FileEntry) -> Void
    private var busy: Bool { model.fileOperationsInProgress > 0 || model.stagingTransferInProgress || model.sharingInProgress }

    @ViewBuilder private var linkedWorkspaces: some View {
        if allowsLinkedReveal, urls.count == 1, let url = urls.first, let revealLinkedFile {
            let locations = HubTodoFileLocation.matches(for: url, in: model)
            let reveal: (HubTodoFileLocation) -> Void = { location in
                guard location.isAvailable(for: url, in: model) else { return }
                revealLinkedFile(location.id, url.standardizedFileURL)
            }
            if locations.count == 1, let location = locations.first {
                HubMenuButton(L("在「\(location.title)」中显示"), systemImage: location.symbol) { reveal(location) }
            } else if !locations.isEmpty {
                Menu {
                    ForEach(locations) { location in
                        HubMenuButton(location.title, systemImage: location.symbol) { reveal(location) }
                    }
                } label: { Label(L("在工作区中显示"), systemImage: "rectangle.stack") }
            }
        }
    }

    var body: some View {
        Group {
            Button(L("打开")) { urls.forEach { NSWorkspace.shared.open($0) } }
            if let url = urls.first, urls.count == 1 {
                Menu(L("打开方式")) {
                    ForEach(NSWorkspace.shared.urlsForApplications(toOpen: url), id: \.self) { app in
                        Button(app.deletingPathExtension().lastPathComponent) {
                            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
                        }
                    }
                }
            }
            Button(L("快速查看")) { NotificationCenter.default.post(name: Notification.Name("HubPreview"), object: nil, userInfo: ["urls": urls]) }
            Button(L("在访达中显示")) { NSWorkspace.shared.activateFileViewerSelecting(urls) }
            linkedWorkspaces
            Button(L("显示简介")) { model.performFinderAction(.information, urls: urls) }.disabled(busy || urls.count > 20)
            if urls.count == 1 { Button(L("重新命名…"), action: onRename).disabled(busy) }
            Divider()
            Button(L("压缩")) { model.performFinderAction(.compress, urls: urls) }.disabled(busy)
            Button(HubFinderAction.duplicateMenuTitle) { model.performFinderAction(.duplicate, urls: urls) }.disabled(busy)
            Button(L("制作替身")) { model.performFinderAction(.alias, urls: urls) }.disabled(busy)
            Divider()
            Button(L("拷贝")) { model.copyFiles(urls) }
            Button(L("复制路径")) { model.copyPath(urls) }
            HubStageMenu(model: model, urls: urls).disabled(busy)
            Button(L("共享…")) { NotificationCenter.default.post(name: Notification.Name("HubShare"), object: nil, userInfo: ["urls": urls]) }.disabled(busy)
            if model.settings.resolvedAirDropEnabled {
                Button("AirDrop…") { NotificationCenter.default.post(name: Notification.Name("HubAirDrop"), object: nil, userInfo: ["urls": urls]) }.disabled(busy)
            }
            Divider()
            Menu(L("颜色标签")) {
                ForEach(HubFinderLabel.colors) { label in
                    Button { model.performFinderAction(.label(label.rawValue), urls: urls) } label: {
                        Label { Text(label.name) } icon: { Image(nsImage: label.menuIcon(selected: urls.count == 1 && FileEntry(url: urls[0]).labelNumber == label.rawValue)) }
                    }
                }
                Divider()
                Button(L("移除颜色标签")) { model.performFinderAction(.label(0), urls: urls) }
            }.disabled(busy)
            if urls.count == 1, let url = urls.first {
                let entry = FileEntry(url: url)
                if entry.canNavigate { Button(L("自定义文件夹…")) { onFolderStyle(entry) }.disabled(busy) }
                Button(L("在终端中打开")) { model.openTerminal(at: entry.canNavigate ? url : url.deletingLastPathComponent()) }
            }
            Divider()
            Button(L("移到废纸篓…"), role: .destructive, action: onTrash).disabled(busy)
        }.disabled(urls.isEmpty)
    }
}
