import AppKit
import SwiftUI

enum HubSearchTarget: Hashable, Sendable {
    case workspace(UUID)
    case group(workspace: UUID, group: UUID)
    case file(workspace: UUID, url: URL)
    case todo(UUID)
}

/// One snapshot per presentation. Copy-on-write arrays keep all indexing off
/// the main thread. Never enumerate a folder or resolve a security bookmark.
struct HubSearchIndex: Sendable {
    struct Snapshot: Sendable {
        let workspaces: [Workspace]
        let currentID: UUID?
        let pinnedID: UUID?
        let entries: [FileEntry]
        let tasks: [HubTodo]
        let tags: [HubTodoTag]

        @MainActor init(model: HubModel, todos: HubTodoStore?) {
            currentID = model.selectedWorkspaceID
            let favorite = model.favoriteWorkspace?.id
            let staging = model.stagingWorkspace?.id
            pinnedID = staging
            let settings = model.settings
            workspaces = model.workspaces.compactMap { workspace in
                if workspace.id == favorite && !settings.resolvedFavoriteShortcutEnabled ||
                    workspace.id == staging && !settings.resolvedStagingEnabled ||
                    workspace.mode == .recents && !settings.resolvedRecentShortcutEnabled { return nil }
                var item = workspace
                item.name = model.displayName(for: workspace)
                if item.name.isEmpty { item.name = L("工作区") }
                return item
            }
            entries = model.currentURL != nil || model.isRecentsRoot ? model.entries : []
            tasks = settings.resolvedTodoShortcutEnabled ? todos?.tasks ?? [] : []
            tags = settings.resolvedTodoShortcutEnabled ? todos?.tags ?? [] : []
        }
    }

    struct Hit: Identifiable, Sendable {
        let id: HubSearchTarget
        let title: String
        var detail: String
        let symbol: String
        var archived = false
    }

    struct Results: Sendable {
        var hits: [Hit] = []
        var truncated = false
    }

    private struct Record: Sendable {
        var hit: Hit
        let title: String
        let other: String
    }

    static let limit = 80
    private var records: [Record] = []
    private var linkedOnly = false

    private static func key(_ string: String) -> String {
        string.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
    }

    private mutating func add(_ hit: Hit, other: String = "") {
        records.append(Record(hit: hit, title: Self.key(hit.title), other: Self.key(other)))
    }

    /// Resolve bookmarks only for an explicit file lookup, off the main actor.
    /// A task appears once even when it contains several of the selected files.
    static func linkedTodos(_ tasks: [HubTodo], files: [URL]) async throws -> Self {
        var index = Self()
        index.linkedOnly = true
        let paths = Set(files.map { $0.standardizedFileURL.path })
        for task in tasks {
            try Task.checkCancellation()
            var names = [String]()
            for item in task.attachments {
                try Task.checkCancellation()
                guard let url = item.resolve(), paths.contains(url.standardizedFileURL.path) else { continue }
                names.append(url.lastPathComponent)
            }
            guard !names.isEmpty else { continue }
            let detail = ([task.completedAt == nil ? L("待办") : L("已完成")] + names).joined(separator: " · ")
            index.add(Hit(id: .todo(task.id), title: task.title, detail: detail,
                          symbol: task.completedAt == nil ? "paperclip" : "checkmark.circle"),
                      other: task.note + " " + detail)
        }
        return index
    }

    static func build(_ snapshot: Snapshot) async throws -> Self {
        var index = Self()
        var boards = snapshot.workspaces
        if let i = boards.firstIndex(where: { $0.id == snapshot.currentID }) {
            let current = boards.remove(at: i)
            boards.insert(current, at: 0)
        }
        for board in boards {
            try Task.checkCancellation()
            let kind: String
            if board.isArchived { kind = L("已归档") }
            else if board.isStagingTab { kind = L("项目空间") }
            else if board.id == snapshot.pinnedID { kind = L("固定暂存区") }
            else if board.mode == .references { kind = L("文件与文件夹合集") }
            else { kind = board.rootPath ?? L("工作区") }
            index.add(Hit(id: .workspace(board.id), title: board.name, detail: kind,
                          symbol: board.symbol.isEmpty ? "folder" : board.symbol, archived: board.isArchived))
        }
        for board in boards where !board.isArchived {
            for group in board.stagingGroups ?? [] {
                index.add(Hit(id: .group(workspace: board.id, group: group.id), title: group.name,
                              detail: board.name, symbol: "rectangle.stack"), other: board.name)
            }
        }
        let tags = Dictionary(snapshot.tags.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        for task in snapshot.tasks {
            try Task.checkCancellation()
            let tagNames = task.tags.compactMap { tags[$0] }.sorted()
            let attachments = task.attachments.map { ($0.path as NSString).lastPathComponent }
            let detail = ([task.completedAt == nil ? L("待办") : L("已完成")] + tagNames).joined(separator: " · ")
            index.add(Hit(id: .todo(task.id), title: task.title, detail: detail,
                          symbol: task.completedAt == nil ? "circle" : "checkmark.circle"),
                      other: ([task.note] + tagNames + attachments).joined(separator: " "))
        }

        // Prefer the active location. A second reference adds provenance, not
        // another indistinguishable result or a second copy of the file.
        var fileIndices: [String: Int] = [:]
        func addFile(path: String, location: String, board: UUID, entry: FileEntry? = nil) {
            if let offset = fileIndices[path] {
                index.records[offset].hit.detail += " · " + location
                return
            }
            let url = entry?.url ?? URL(fileURLWithPath: path, isDirectory: false)
            let title = entry?.name ?? url.lastPathComponent
            fileIndices[path] = index.records.count
            index.add(Hit(id: .file(workspace: board, url: url), title: title,
                          detail: location,
                          symbol: entry?.isDirectory == true ? "folder" : "doc"),
                      other: title == url.lastPathComponent ? "" : url.lastPathComponent)
        }
        for board in boards where !board.isArchived {
            let name = board.name
            if board.id == snapshot.currentID {
                for (i, entry) in snapshot.entries.enumerated() {
                    if i.isMultiple(of: 128) { try Task.checkCancellation() }
                    addFile(path: entry.url.path, location: name, board: board.id, entry: entry)
                }
            }
            var groups: [String: String] = [:]
            for group in board.stagingGroups ?? [] {
                let context = name + " › " + group.name
                for path in group.paths { groups[path] = context }
            }
            for (i, path) in board.referencePaths.enumerated() {
                if i.isMultiple(of: 128) { try Task.checkCancellation() }
                addFile(path: path, location: groups[path] ?? name, board: board.id)
            }
        }
        return index
    }

    /// Bounded stable buckets keep exact matches ahead of broader results,
    /// including an exact hit at the end of a large directory.
    func search(_ query: String) async throws -> Results {
        let key = Self.key(query.trimmingCharacters(in: .whitespacesAndNewlines))
        var buckets = [[Hit]](repeating: [], count: 4)
        var count = 0
        for (i, record) in records.enumerated() {
            if i.isMultiple(of: 128) { try Task.checkCancellation() }
            let rank: Int
            if key.isEmpty {
                if !linkedOnly { guard case .workspace = record.hit.id else { break } }
                rank = 0
            } else if record.title == key { rank = 0 }
            else if record.title.hasPrefix(key) { rank = 1 }
            else if record.title.contains(key) { rank = 2 }
            else if record.other.contains(key) { rank = 3 }
            else { continue }
            if buckets[rank].count < Self.limit { buckets[rank].append(record.hit) }
            count += 1
            if key.isEmpty && count > Self.limit { break }
        }
        var hits = Array(buckets.joined().prefix(Self.limit))
        // Only split the paths that can actually appear in this result set.
        let files: [(String, URL)] = hits.compactMap { hit in
            guard case .file(_, let url) = hit.id else { return nil }
            return (hit.title, url)
        }
        let hints = HubSourceHints.resolve(files)
        for i in hits.indices {
            guard case .file(_, let url) = hits[i].id else { continue }
            let parent = hints[url] ?? url.deletingLastPathComponent().lastPathComponent
            if !parent.isEmpty { hits[i].detail += " · " + parent }
        }
        return Results(hits: hits, truncated: count > Self.limit)
    }
}

@MainActor struct HubWorkspaceSearch: View {
    let model: HubModel
    let todos: HubTodoStore?
    var linkedFiles: [URL] = []
    let onChoose: (HubSearchTarget) -> Void
    let onDismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    @State private var index: HubSearchIndex?
    @State private var results = HubSearchIndex.Results()
    @State private var shownQuery: String?
    @State private var pendingReturn: String?
    @State private var selected = 0
    @State private var hovered: HubSearchTarget?

    private var motion: HubInterfaceMotion {
        HubInterfaceMotion(enabled: !reduceMotion, speed: model.settings.resolvedAnimationSpeed)
    }
    private var ready: Bool { shownQuery == query }
    private var placeholder: String {
        if !linkedFiles.isEmpty { return L("搜索关联待办") }
        return model.settings.resolvedTodoShortcutEnabled
            ? L("搜索工作区、分组、文件和待办") : L("搜索工作区、分组和文件")
    }
    private var scope: String {
        if results.truncated { return L("仅显示前 \(HubSearchIndex.limit) 项，请缩小搜索范围") }
        if linkedFiles.count == 1 { return linkedFiles[0].lastPathComponent }
        if !linkedFiles.isEmpty { return L("已选 \(linkedFiles.count) 个文件") }
        return L("仅搜索已加入的内容和当前目录")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                HubSearchField(text: Binding(get: { query }, set: {
                    pendingReturn = nil
                    query = $0
                }), placeholder: placeholder,
                               move: move, confirm: confirm, cancel: onDismiss)
                    .frame(height: 24)
                Button(L("取消"), action: onDismiss).buttonStyle(.plain).foregroundStyle(.secondary)
            }.padding(16)
            Divider()
            ZStack {
                if results.hits.isEmpty {
                    if ready {
                        if !linkedFiles.isEmpty && query.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "paperclip").font(.title2).foregroundStyle(.secondary)
                                Text(L("尚未关联待办")).fontWeight(.medium)
                                Text(L("把文件拖到顶部待办图标新建，停留后可拖到已有待办。"))
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                        } else { Text(L("没有匹配的项目")).foregroundStyle(.secondary) }
                    } else {
                        ProgressView().controlSize(.small)
                    }
                } else {
                    matches
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 10) {
                Text(scope).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Text("↑ ↓  " + L("选择"))
                Text("↩  " + L("打开"))
            }.foregroundStyle(.secondary).font(.caption).padding(.horizontal, 16).frame(height: 34)
        }
        .frame(width: 520, height: 350)
        .task {
            if linkedFiles.isEmpty {
                index = try? await HubSearchIndex.build(.init(model: model, todos: todos))
            } else {
                index = try? await HubSearchIndex.linkedTodos(todos?.tasks ?? [], files: linkedFiles)
            }
        }
        .task(id: index == nil ? nil : query) {
            guard let index else { return }
            let request = query
            do {
                if !request.isEmpty { try await Task.sleep(nanoseconds: 55_000_000) }
                let found = try await index.search(request)
                try Task.checkCancellation()
                guard request == query else { return }
                results = found
                selected = 0
                shownQuery = request
                if pendingReturn == request { confirm(request) }
            } catch { return }
        }
    }

    private var matches: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(Array(results.hits.enumerated()), id: \.element.id) { i, hit in
                        Button {
                            if ready { onChoose(hit.id) }
                        } label: {
                            HStack(spacing: 11) {
                                Image(systemName: hit.symbol).frame(width: 22).foregroundStyle(Color.accentColor)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(hit.title).fontWeight(.medium).truncationMode(.middle)
                                    Text(hit.detail).font(.caption).foregroundStyle(.secondary).truncationMode(.middle)
                                }.lineLimit(1)
                                Spacer(minLength: 5)
                                if hit.archived { Text(L("恢复并打开")).font(.caption).foregroundStyle(.secondary) }
                                else if selected == i { Image(systemName: "return").foregroundStyle(.secondary) }
                            }
                            .padding(.horizontal, 11).frame(height: 44)
                            .background(RoundedRectangle(cornerRadius: 8)
                                .fill(selected == i ? Color.accentColor.opacity(0.17) :
                                        Color.primary.opacity(hovered == hit.id ? 0.07 : 0)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { inside in
                            withAnimation(motion.feedback) {
                                if inside { hovered = hit.id } else if hovered == hit.id { hovered = nil }
                            }
                        }
                        .accessibilityAddTraits(selected == i ? .isSelected : [])
                    }
                }.padding(7)
            }
            // Use the same stable IDs as ForEach. Index-based row IDs can
            // retain stale views when a different query reuses a position.
            .onChange(of: selected) { i in
                if results.hits.indices.contains(i) { reader.scrollTo(results.hits[i].id) }
            }
            .onChange(of: shownQuery) { _ in
                if let first = results.hits.first { reader.scrollTo(first.id, anchor: .top) }
            }
        }
    }

    private func move(_ delta: Int) {
        guard ready, !results.hits.isEmpty else { return }
        withAnimation(motion.feedback) {
            selected = min(results.hits.count - 1, max(0, selected + delta))
        }
    }

    private func confirm(_ value: String) {
        guard value == query else { return }
        guard ready else { pendingReturn = value; return }
        pendingReturn = nil
        if results.hits.indices.contains(selected) { onChoose(results.hits[selected].id) }
    }
}

/// Keep editing and keyboard navigation local to the sheet, including when
/// an input method is using arrow keys and Return to compose Chinese text.
private struct HubSearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let move: (Int) -> Void
    let confirm: (String) -> Void
    let cancel: () -> Void

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.delegate = field
        field.font = .systemFont(ofSize: 16)
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.cell?.isScrollable = true
        field.usesSingleLineMode = true
        field.setAccessibilityLabel(L("全局搜索"))
        field.setAccessibilityIdentifier("filedock.workspace-search")
        return field
    }
    func updateNSView(_ field: Field, context: Context) {
        field.owner = self
        field.placeholderString = placeholder
    }
    static func dismantleNSView(_ field: Field, coordinator: ()) { field.owner = nil }

    final class Field: NSTextField, NSTextFieldDelegate {
        var owner: HubSearchField?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                window.makeFirstResponder(self)
            }
        }
        func controlTextDidChange(_ obj: Notification) {
            owner?.text = stringValue
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard !textView.hasMarkedText(), let owner else { return false }
            switch NSStringFromSelector(selector) {
            case "moveUp:": owner.move(-1)
            case "moveDown:": owner.move(1)
            case "insertNewline:", "insertNewlineIgnoringFieldEditor:": owner.confirm(stringValue)
            case "cancelOperation:": owner.cancel()
            default: return false
            }
            return true
        }
    }
}
