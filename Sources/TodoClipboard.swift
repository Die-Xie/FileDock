import AppKit
import UniformTypeIdentifiers

extension HubTodoStore {
    /// Capture the destination at invocation; navigating while IPC is pending
    /// must not redirect an image into a different task.
    func pasteClipboard(into target: UUID?, from board: NSPasteboard = .general) {
        guard !loadFailed, !attaching else { return }
        let tag = tagFilter, deadline = period.defaultDeadline(now: Date(), calendar: .current)
        let accepted = HubClipboardReader.receive(from: board,
            read: { try HubClipboardContents.read(name: $0, cancelled: $1, allowText: true) }) { [weak self] result in
                guard let self else { return }
                switch result {
                case .failure(let error): self.message = error.localizedDescription
                case .success(let contents):
                    self.receiveClipboard(contents, into: target, tag: tag, deadline: deadline,
                        imports: HubStagingImportStore(rootURL: self.clipboardImportsURL))
                }
            }
        if !accepted { message = L("已有剪贴板或导入任务正在进行，请稍后重试。") }
    }

    func receiveClipboard(_ contents: HubClipboardContents, into target: UUID?, tag: UUID? = nil,
                          deadline: HubTodoDeadline? = nil, imports: HubStagingImportStore) {
        guard !loadFailed, !attaching else { return }
        var texts: [String] = []
        var providers: [NSItemProvider] = []
        for item in contents.items {
            switch item {
            case .file(let url): providers.append(NSItemProvider(object: url as NSURL))
            case .data(let data, let type, let name):
                if type == UTType.utf8PlainText.identifier || type == UTType.utf16PlainText.identifier {
                    guard let text = String(data: data, encoding: type == UTType.utf8PlainText.identifier ? .utf8 : .utf16) else {
                        message = L("暂时无法读取剪贴板，请重新复制后再试。"); return
                    }
                    texts.append(text)
                } else {
                    let provider = NSItemProvider(); provider.suggestedName = name
                    provider.registerDataRepresentation(forTypeIdentifier: type, visibility: .all) { completion in
                        completion(data, nil); return nil
                    }
                    providers.append(provider)
                }
            }
        }
        let text = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= 10_000, providers.count <= Self.attachmentLimit else {
            message = L("请分批粘贴：文字最多 10000 字，附件最多 64 项。"); return
        }
        guard !providers.isEmpty else {
            if !text.isEmpty { commitClipboard(text: text, files: [], target: target, tag: tag, deadline: deadline) }
            return
        }
        let accepted = HubStagingDropReceiver.receive(providers, store: imports) { [weak self] urls, failures in
            guard let self else { return }
            guard failures.isEmpty else { self.message = failures.joined(separator: "\n"); return }
            self.commitClipboard(text: text, files: urls, target: target, tag: tag, deadline: deadline)
        }
        if !accepted { message = L("已有导入任务正在进行，或剪贴板项目过多，请稍后分批粘贴。") }
    }

    private func commitClipboard(text: String, files: [URL], target: UUID?, tag: UUID?, deadline: HubTodoDeadline?) {
        if text.isEmpty {
            if !attach(files, to: target, tag: tag, deadline: deadline, onCommit: { [weak self] id in
                self?.revealRequest = .init(id: id)
            }) { message = L("无法添加这些附件，请检查项目数或稍后重试。") }
            return
        }
        let lines = text.components(separatedBy: .newlines)
        let title = String((lines.first ?? text).prefix(250))
        let note = (lines.first?.count ?? 0) > 250 ? text : lines.dropFirst().joined(separator: "\n")
        guard let ticket = HubImportActivity.begin() else {
            message = L("已有剪贴板或导入任务正在进行，请稍后重试。"); return
        }
        Task { [weak self] in
            defer { HubImportActivity.end(ticket) }
            guard let self else { return }
            let draft = HubTodoDraft(title: title, note: note, deadline: deadline,
                tagIDs: tag.map { [$0] } ?? [], files: files)
            if let id = await self.create(draft) { self.revealRequest = .init(id: id) }
        }
    }
}
