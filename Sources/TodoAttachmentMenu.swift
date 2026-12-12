import AppKit
import SwiftUI

/// Uses the same file-operation service and undo history as the file workspaces.
@MainActor struct HubTodoAttachmentMenu: View {
    @ObservedObject var model: HubModel
    let urls: [URL]
    let onRename: () -> Void
    let onTrash: () -> Void
    let onFolderStyle: (FileEntry) -> Void
    private var busy: Bool { model.fileOperationsInProgress > 0 || model.stagingTransferInProgress || model.sharingInProgress }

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
            Button(L("显示简介")) { model.performFinderAction(.information, urls: urls) }.disabled(busy || urls.count > 20)
            if urls.count == 1 { Button(L("重新命名…"), action: onRename).disabled(busy) }
            Divider()
            Button(L("压缩")) { model.performFinderAction(.compress, urls: urls) }.disabled(busy)
            Button(HubFinderAction.duplicateMenuTitle) { model.performFinderAction(.duplicate, urls: urls) }.disabled(busy)
            Button(L("制作替身")) { model.performFinderAction(.alias, urls: urls) }.disabled(busy)
            Divider()
            Button(L("拷贝")) { model.copyFiles(urls) }
            Button(L("复制路径")) { model.copyPath(urls) }
            if model.settings.resolvedStagingEnabled {
                Button(L("添加到暂存区")) { model.stageFiles(urls) }.disabled(busy)
            }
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
