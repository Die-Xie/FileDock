import Combine
import Foundation

struct HubTodoDeadline: Codable, Equatable {
    // Keep a date-only deadline on the same local calendar day when travelling.
    static var localCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    var day: DateComponents
    var minuteOfDay: Int?

    init(_ date: Date, timed: Bool, calendar: Calendar = HubTodoDeadline.localCalendar) {
        day = calendar.dateComponents([.year, .month, .day], from: date)
        minuteOfDay = timed ? calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date) : nil
    }

    func dayStart(in calendar: Calendar) -> Date? { calendar.date(from: day) }

    func reminderComponents(before minutes: Int, in calendar: Calendar) -> DateComponents? {
        guard let minuteOfDay, (0..<1440).contains(minuteOfDay), let day = dayStart(in: calendar),
              let due = calendar.date(bySettingHour: minuteOfDay / 60, minute: minuteOfDay % 60, second: 0, of: day),
              let fire = calendar.date(byAdding: .minute, value: -minutes, to: due) else { return nil }
        return calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fire)
    }

    func displayDate(in calendar: Calendar) -> Date? {
        guard let day = dayStart(in: calendar) else { return nil }
        guard let minuteOfDay else { return day }
        return calendar.date(bySettingHour: minuteOfDay / 60, minute: minuteOfDay % 60, second: 0, of: day)
    }
}

enum HubTodoTagColor: String, CaseIterable, Codable, Identifiable {
    case blue, purple, green, orange, red, gray
    var id: Self { self }
    var title: String {
        switch self {
        case .blue: return L("蓝色")
        case .purple: return L("紫色")
        case .green: return L("绿色")
        case .orange: return L("橙色")
        case .red: return L("红色")
        case .gray: return L("灰色")
        }
    }
}

struct HubTodoTag: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var color: HubTodoTagColor
}

struct HubTodoAttachment: Codable, Identifiable, Equatable {
    var id = UUID()
    var path: String
    var bookmark: Data?
    var name: String { (path as NSString).lastPathComponent }

    init?(url: URL) {
        guard url.isFileURL else { return nil }
        let url = url.standardizedFileURL
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        path = url.path
        var keys = Set<URLResourceKey>()
        if #available(macOS 13.3, *) { keys = [.fileIdentifierKey, .volumeUUIDStringKey] }
        bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: keys, relativeTo: nil)
    }

    func resolve() -> URL? {
        if let bookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                  relativeTo: nil, bookmarkDataIsStale: &stale),
               FileManager.default.fileExists(atPath: url.path) {
                if #available(macOS 13.3, *), stale { return Self.recoverOriginal(url, bookmark: bookmark) }
                return url
            }
            // A bookmark represents the original item. If it no longer resolves,
            // a different item using its old filename must not be opened.
            return nil
        }
        let url = URL(fileURLWithPath: path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // A stale bookmark can resolve by *name* after another file takes the
    // original path. Only attempt ID lookup on the original local volume.
    @available(macOS 13.3, *)
    private static func recoverOriginal(_ url: URL, bookmark: Data) -> URL? {
        let keys: Set<URLResourceKey> = [.fileIdentifierKey, .volumeUUIDStringKey, .creationDateKey]
        guard let saved = URL.resourceValues(forKeys: keys, fromBookmarkData: bookmark),
              let id = saved.fileIdentifier, let volume = saved.volumeUUIDString else { return url }
        guard let current = try? url.resourceValues(forKeys: keys.union([.volumeIsLocalKey])),
              current.volumeUUIDString == volume else { return nil }
        if current.fileIdentifier == id { return url }
        guard current.volumeIsLocal == true else { return nil }
        var fs = statfs()
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard statfs(url.path, &fs) == 0, fsgetpath(&buffer, buffer.count, &fs.f_fsid, id) > 0 else { return nil }
        let original = URL(fileURLWithPath: String(cString: buffer))
        guard let found = try? original.resourceValues(forKeys: keys),
              found.volumeUUIDString == volume, found.fileIdentifier == id,
              saved.creationDate == nil || saved.creationDate == found.creationDate else { return nil }
        return original
    }
}

struct HubTodo: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var note = ""
    var deadline: HubTodoDeadline?
    var reminderLead: Int?
    var tags: Set<UUID> = []
    var attachments: [HubTodoAttachment] = []
    var completedAt: Date?
}

struct HubTodoDraft {
    var title = ""
    var note = ""
    var deadline: HubTodoDeadline?
    var reminderLead: Int?
    var tagIDs: Set<UUID> = []
    var newTags: [HubTodoTag] = []
    var files: [URL] = []
}


struct HubTodoSelection {
    private(set) var ids = Set<UUID>()
    private var anchor: UUID?

    mutating func remember(_ id: UUID) { anchor = id }

    mutating func toggle(_ id: UUID, extending: Bool, in order: [UUID]) {
        guard let end = order.firstIndex(of: id) else { return }
        if extending, let anchor, let start = order.firstIndex(of: anchor) {
            ids.formUnion(order[min(start, end)...max(start, end)])
        } else {
            if ids.remove(id) == nil { ids.insert(id) }
            anchor = id
        }
    }

    mutating func selectAll(_ order: [UUID]) { ids = Set(order); anchor = order.first }

    mutating func restrict(to order: [UUID]) {
        ids.formIntersection(order)
        if let anchor, !order.contains(anchor) { self.anchor = nil }
    }

    mutating func clear() { ids = []; anchor = nil }
}


enum HubTodoPeriod: CaseIterable, Identifiable {
    case all, today, upcoming
    var id: Self { self }
    var title: String {
        switch self {
        case .all: return L("全部")
        case .today: return L("今天")
        case .upcoming: return L("即将到期")
        }
    }

    func includes(_ todo: HubTodo, now: Date, calendar: Calendar) -> Bool {
        guard self != .all else { return true }
        guard let day = todo.deadline?.dayStart(in: calendar) else { return false }
        let today = calendar.startOfDay(for: now)
        if self == .today { return day == today }
        guard let end = calendar.date(byAdding: .day, value: 7, to: today) else { return false }
        return day >= today && day < end
    }

    func defaultDeadline(now: Date, calendar: Calendar = HubTodoDeadline.localCalendar) -> HubTodoDeadline? {
        guard self != .all else { return nil }
        let date = self == .upcoming ? calendar.date(byAdding: .day, value: 1, to: now) ?? now : now
        return HubTodoDeadline(date, timed: false, calendar: calendar)
    }
}

@MainActor
final class HubTodoStore: ObservableObject {
    struct Document: Codable, Equatable {
        var version = 1
        var tasks: [HubTodo] = []
        var tags: [HubTodoTag] = []
        var manualOrder: [UUID]? = nil
    }

    static let attachmentLimit = 64
    static let reminderLeads = [0, 5, 10, 30, 60, 1440]
    private static let maximumBytes = 16 * 1024 * 1024
    private static let maximumTasks = 5_000
    private static let maximumTags = 256

    @Published private(set) var document = Document()
    @Published private(set) var loadFailed = false
    @Published private(set) var attaching = false
    @Published private(set) var undoTitle: String?
    @Published var message: String?
    struct Reveal: Equatable {
        let id: UUID
        var editTitle = false
        var scrollToTask = true
    }
    @Published var revealRequest: Reveal?
    let reopenedTasks = PassthroughSubject<Set<UUID>, Never>()
    @Published var period = HubTodoPeriod.all
    @Published var tagFilter: UUID?
    var remindersChanged: (() -> Void)?
    var clipboardTargetID: UUID?
    var clipboardAttachmentIDs = Set<UUID>()
    var selectedAttachmentURLs: [URL] {
        guard let id = clipboardTargetID, let task = task(id) else { return [] }
        return task.attachments.filter { clipboardAttachmentIDs.contains($0.id) }.compactMap { $0.resolve() }
    }
    var clipboardImportsURL: URL { url.deletingPathExtension().appendingPathComponent("Clipboard", isDirectory: true) }

    var tasks: [HubTodo] { document.tasks }
    var tags: [HubTodoTag] { document.tags }
    var orderedTasks: [HubTodo] {
        let ranks = Dictionary((document.manualOrder ?? []).enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        return tasks.enumerated().sorted { lhs, rhs in
            if !ranks.isEmpty {
                let l = ranks[lhs.element.id], r = ranks[rhs.element.id]
                if l != r { return (l ?? -1) < (r ?? -1) }
            }
            if (lhs.element.completedAt == nil) != (rhs.element.completedAt == nil) { return lhs.element.completedAt == nil }
            if let l = lhs.element.completedAt, let r = rhs.element.completedAt, l != r { return l > r }
            let l = lhs.element.deadline?.displayDate(in: HubTodoDeadline.localCalendar) ?? .distantFuture
            let r = rhs.element.deadline?.displayDate(in: HubTodoDeadline.localCalendar) ?? .distantFuture
            return l == r ? lhs.offset < rhs.offset : l < r
        }.map(\.element)
    }

    @discardableResult
    func reorder(_ source: UUID, relativeTo target: UUID, after: Bool, visibleIDs: [UUID]) -> Bool {
        let visible = Set(visibleIDs)
        guard source != target, visible.count == visibleIDs.count, visible.contains(source), visible.contains(target),
              let sourceTask = task(source), let targetTask = task(target),
              (sourceTask.completedAt == nil) == (targetTask.completedAt == nil) else { return false }
        var full = orderedTasks.map(\.id)
        var rows = full.filter { visible.contains($0) }
        guard rows == visibleIDs, let index = rows.firstIndex(of: source) else { return false }
        rows.remove(at: index)
        guard let targetIndex = rows.firstIndex(of: target) else { return false }
        rows.insert(source, at: targetIndex + (after ? 1 : 0))
        guard rows != visibleIDs else { return false }
        var position = 0
        for index in full.indices where visible.contains(full[index]) {
            full[index] = rows[position]; position += 1
        }
        return commit { $0.manualOrder = full }
    }

    private let url: URL
    private struct HistoryEntry {
        var document: Document
        var timestamp = ProcessInfo.processInfo.systemUptime
        var bytes: Int
    }
    private var undoHistory: [HistoryEntry] = []
    private var redoHistory: [HistoryEntry] = []
    private var restoringHistory = false
    var historyDidChange: (() -> Void)?
    var globalUndo: (() -> Void)?
    var undoTimestamp: TimeInterval? { undoHistory.last?.timestamp }
    var redoTimestamp: TimeInterval? { redoHistory.last?.timestamp }
    var canUndo: Bool { !loadFailed && !attaching && !undoHistory.isEmpty }
    var canRedo: Bool { !loadFailed && !attaching && !redoHistory.isEmpty }
    func discardRedoHistory() { redoHistory.removeAll(); clearUndo() }
    func undoFromInterface() { if let globalUndo { globalUndo() } else { undoLastChange() } }

    private func trimHistory(_ entries: inout [HistoryEntry]) {
        var bytes = entries.reduce(0) { $0 + $1.bytes }
        while entries.count > 20 || bytes > 64 * 1024 * 1024 {
            bytes -= entries.removeFirst().bytes
        }
    }
    private var undoTask: Task<Void, Never>?

    init(url: URL) {
        self.url = url
        reload()
    }

    func reload() {
        guard !attaching else { return }
        do {
            let data: Data
            do { data = try Data(contentsOf: url, options: .mappedIfSafe) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                if loadFailed { throw error }
                return
            }
            guard data.count <= Self.maximumBytes else { throw CocoaError(.fileReadCorruptFile) }
            let loaded = try JSONDecoder().decode(Document.self, from: data)
            guard Set(loaded.manualOrder ?? []).count == (loaded.manualOrder ?? []).count,
                  (loaded.manualOrder?.count ?? 0) <= Self.maximumTasks, loaded.version == 1, loaded.tasks.count <= Self.maximumTasks, loaded.tags.count <= Self.maximumTags,
                  Set(loaded.tasks.map(\.id)).count == loaded.tasks.count,
                  Set(loaded.tags.map(\.id)).count == loaded.tags.count,
                  loaded.tasks.allSatisfy({ task in
                task.attachments.count <= Self.attachmentLimit &&
                    Set(task.attachments.map(\.id)).count == task.attachments.count &&
                    task.attachments.allSatisfy { $0.path.hasPrefix("/") }
            }) else { throw CocoaError(.fileReadCorruptFile) }
            let wasFailed = loadFailed
            if loaded != document { clearUndo(); undoHistory.removeAll(); redoHistory.removeAll(); document = loaded }
            loadFailed = false
            if wasFailed { message = nil }
            remindersChanged?()
        } catch {
            loadFailed = true
            message = L("无法读取待办，原数据已保留。")
        }
    }

    func task(_ id: UUID) -> HubTodo? { tasks.first { $0.id == id } }

    private static func clean(_ text: String, limit: Int) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
    }

    @discardableResult
    func create(title: String, tag: UUID?, deadline: HubTodoDeadline?, attachments: [HubTodoAttachment] = []) -> UUID? {
        insert(HubTodoDraft(title: title, deadline: deadline, tagIDs: tag.map { [$0] } ?? []),
               attachments: attachments)
    }

    /// Prepare every attachment before publishing the task and its new tags.
    /// A cancelled or failed draft cannot leave a partially created task.
    func create(_ draft: HubTodoDraft) async -> UUID? {
        let files = Self.uniqueFileURLs(draft.files)
        guard !loadFailed, !Task.isCancelled else { return nil }
        guard !files.isEmpty else { return insert(draft, attachments: []) }
        guard !attaching, files.count <= Self.attachmentLimit else {
            message = L("无法添加这些附件，请检查项目数或稍后重试。")
            return nil
        }
        attaching = true
        defer { attaching = false }
        let attachments = await Task.detached(priority: .userInitiated) {
            files.compactMap { HubTodoAttachment(url: $0) }
        }.value
        guard !Task.isCancelled else { return nil }
        guard attachments.count == files.count else {
            message = L("有文件已不可用，未添加附件。")
            return nil
        }
        return insert(draft, attachments: attachments)
    }

    static func uniqueFileURLs(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        return urls.filter(\.isFileURL).map(\.standardizedFileURL).filter { seen.insert($0.path).inserted }
    }

    private func insert(_ draft: HubTodoDraft, attachments: [HubTodoAttachment]) -> UUID? {
        let title = Self.clean(draft.title, limit: 250)
        guard !title.isEmpty else { return nil }
        var task = HubTodo(title: title)
        task.note = Self.clean(draft.note, limit: 10_000)
        task.deadline = draft.deadline
        task.reminderLead = Self.validReminder(draft.reminderLead, for: draft.deadline)
        task.attachments = attachments
        let saved = commit { document in
            task.tags = draft.tagIDs.intersection(document.tags.map(\.id))
            for var newTag in draft.newTags {
                newTag.name = Self.clean(newTag.name, limit: 32)
                guard !newTag.name.isEmpty else { continue }
                if let existing = Self.findTag(named: newTag.name, in: document.tags) {
                    task.tags.insert(existing.id)
                } else {
                    document.tags.append(newTag)
                    task.tags.insert(newTag.id)
                }
            }
            document.tasks.insert(task, at: 0)
        }
        return saved ? task.id : nil
    }

    static func findTag(named name: String, in tags: [HubTodoTag]) -> HubTodoTag? {
        tags.first { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    private static func validReminder(_ lead: Int?, for deadline: HubTodoDeadline?) -> Int? {
        guard deadline?.minuteOfDay != nil, let lead, reminderLeads.contains(lead) else { return nil }
        return lead
    }

    @discardableResult
    func edit(_ id: UUID, title: String, note: String) -> Bool {
        let title = Self.clean(title, limit: 250)
        guard !title.isEmpty else { return false }
        return update(id) {
            $0.title = title
            $0.note = Self.clean(note, limit: 10_000)
        }
    }

    @discardableResult
    func setDeadline(_ id: UUID, _ deadline: HubTodoDeadline?, reminderLead: Int?) -> Bool {
        update(id) {
            $0.deadline = deadline
            $0.reminderLead = Self.validReminder(reminderLead, for: deadline)
        }
    }

    func toggleTag(_ id: UUID, tag: UUID) {
        guard tags.contains(where: { $0.id == tag }) else { return }
        update(id) { if $0.tags.remove(tag) == nil { $0.tags.insert(tag) } }
    }

    @discardableResult
    func addTag(_ id: UUID, name: String, color: HubTodoTagColor) -> Bool {
        let name = Self.clean(name, limit: 32)
        guard !name.isEmpty, let index = tasks.firstIndex(where: { $0.id == id }) else { return false }
        if let existing = Self.findTag(named: name, in: tags) {
            return update(id) { $0.tags.insert(existing.id) }
        }
        let tag = HubTodoTag(name: name, color: color)
        return commit {
            $0.tags.append(tag)
            $0.tasks[index].tags.insert(tag.id)
        }
    }

    func toggleCompletion(_ id: UUID, now: Date = Date()) {
        guard let task = task(id) else { return }
        setCompletion([id], completed: task.completedAt == nil, now: now)
    }

    @discardableResult
    func setCompletion(_ ids: Set<UUID>, completed: Bool, now: Date = Date()) -> Bool {
        let previous = tasks.filter { ids.contains($0.id) && ($0.completedAt != nil) != completed }
        guard !previous.isEmpty else { return false }
        let changed = Set(previous.map(\.id))
        guard commit({ document in
            for index in document.tasks.indices where changed.contains(document.tasks[index].id) {
                document.tasks[index].completedAt = completed ? now : nil
            }
        }) else { return false }
        let title = completed
            ? (changed.count == 1 ? L("已完成待办") : L("已完成 \(changed.count) 项待办"))
            : (changed.count == 1 ? L("已恢复待办") : L("已恢复 \(changed.count) 项待办"))
        offerUndo(title)
        if !completed { reopenedTasks.send(changed) }
        return true
    }

    func delete(_ id: UUID) { delete([id]) }

    @discardableResult
    func delete(_ ids: Set<UUID>) -> Bool {
        let removed = tasks.enumerated().filter { ids.contains($0.element.id) }
        guard !removed.isEmpty, commit({ $0.tasks.removeAll { ids.contains($0.id) } }) else { return false }
        offerUndo(removed.count == 1 ? L("已删除待办") : L("已删除 \(removed.count) 项待办"))
        return true
    }

    @discardableResult
    func setTag(_ tag: UUID, on ids: Set<UUID>, assigned: Bool) -> Bool {
        guard tags.contains(where: { $0.id == tag }) else { return false }
        let changed = Set(tasks.filter { ids.contains($0.id) && $0.tags.contains(tag) != assigned }.map(\.id))
        guard !changed.isEmpty, commit({ Self.assign(tag, to: changed, in: &$0, assigned: assigned) }) else { return false }
        offerUndo(assigned ? L("已添加标签") : L("已移除标签"))
        return true
    }

    private static func assign(_ tag: UUID, to changed: Set<UUID>, in document: inout Document, assigned: Bool) {
        for index in document.tasks.indices where changed.contains(document.tasks[index].id) {
            if assigned { document.tasks[index].tags.insert(tag) }
            else { document.tasks[index].tags.remove(tag) }
        }
    }

    @discardableResult func undoLastChange() -> Bool { restoreHistory(redo: false) }
    @discardableResult func redoLastChange() -> Bool { restoreHistory(redo: true) }

    private func restoreHistory(redo: Bool) -> Bool {
        guard !attaching, !loadFailed, let entry = redo ? redoHistory.last : undoHistory.last else { return false }
        let current = document
        let completed = Set(tasks.filter { $0.completedAt != nil }.map(\.id))
        restoringHistory = true
        defer { restoringHistory = false }
        guard commit({ $0 = entry.document }) else { return false }
        let inverse = HistoryEntry(document: current, bytes: (try? JSONEncoder().encode(current).count) ?? Self.maximumBytes)
        if redo { redoHistory.removeLast(); undoHistory.append(inverse); trimHistory(&undoHistory) }
        else { undoHistory.removeLast(); redoHistory.append(inverse); trimHistory(&redoHistory) }
        clearUndo()
        let restored = Set(tasks.filter { $0.completedAt == nil && completed.contains($0.id) }.map(\.id))
        if !restored.isEmpty { reopenedTasks.send(restored) }
        return true
    }

    private func offerUndo(_ title: String) {
        clearUndo()
        undoTitle = title
        undoTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 8_000_000_000) } catch { return }
            self?.clearUndo()
        }
    }

    private func clearUndo() {
        undoTask?.cancel()
        undoTask = nil
        undoTitle = nil
    }

    func removeAttachment(_ attachment: UUID, from taskID: UUID) {
        removeAttachments([attachment], from: taskID)
    }

    func removeAttachments(_ attachments: Set<UUID>, from taskID: UUID) {
        update(taskID) { $0.attachments.removeAll { attachments.contains($0.id) } }
    }

    /// Read and bookmark files off the drag callback; commit against the current
    /// task state so concurrent title, date, and completion edits are retained.
    @discardableResult
    func attach(_ urls: [URL], to taskID: UUID?, replacing: UUID? = nil, tag: UUID? = nil,
                deadline: HubTodoDeadline? = nil, onCommit: ((UUID) -> Void)? = nil) -> Bool {
        let unique = Self.uniqueFileURLs(urls)
        guard !loadFailed, !attaching, !unique.isEmpty, unique.count <= Self.attachmentLimit,
              taskID == nil || taskID.flatMap(task) != nil,
              replacing == nil || (taskID != nil && unique.count == 1) else { return false }
        let previous = taskID.flatMap(task)?.attachments ?? []
        attaching = true
        Task { [weak self] in
            let (attachments, previousPaths) = await Task.detached(priority: .userInitiated) {
                let added = unique.compactMap { HubTodoAttachment(url: $0) }
                let resolved = previous.compactMap { item in
                    item.resolve().map { (item.id, $0.standardizedFileURL.path) }
                }
                return (added, Dictionary(uniqueKeysWithValues: resolved))
            }.value
            guard let self else { return }
            defer { self.attaching = false }
            guard attachments.count == unique.count else { self.message = L("有文件已不可用，未添加附件。"); return }
            if let taskID {
                guard self.applyAttachments(attachments, to: taskID, replacing: replacing, previousPaths: previousPaths) else { return }
                onCommit?(taskID)
            } else {
                let title = unique[0].deletingPathExtension().lastPathComponent
                if let id = self.create(title: title.isEmpty ? unique[0].lastPathComponent : title,
                                        tag: tag, deadline: deadline, attachments: attachments) {
                    onCommit?(id)
                }
            }
        }
        return true
    }

    private func applyAttachments(_ attachments: [HubTodoAttachment], to id: UUID, replacing: UUID?,
                                  previousPaths: [UUID: String]) -> Bool {
        guard let current = task(id) else { message = L("待办已删除，未添加附件。"); return false }
        var result = current.attachments
        if let replacing {
            guard let index = result.firstIndex(where: { $0.id == replacing }), var replacement = attachments.first else { return false }
            if result.contains(where: { $0.id != replacing && previousPaths[$0.id] == replacement.path }) {
                result.remove(at: index)
            } else {
                replacement.id = replacing
                result[index] = replacement
            }
        } else {
            let existing = Set(result.compactMap { previousPaths[$0.id] })
            result += attachments.filter { !existing.contains($0.path) }
        }
        guard result.count <= Self.attachmentLimit else {
            message = L("每个待办最多附加 \(Self.attachmentLimit) 个项目。")
            return false
        }
        return update(id) { $0.attachments = result }
    }

    @discardableResult
    private func update(_ id: UUID, _ change: (inout HubTodo) -> Void) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return false }
        return commit { change(&$0.tasks[index]) }
    }

    @discardableResult
    private func commit(_ change: (inout Document) -> Void) -> Bool {
        guard !loadFailed else { return false }
        var updated = document
        change(&updated)
        let liveIDs = Set(updated.tasks.map(\.id))
        updated.manualOrder = updated.manualOrder?.filter { liveIDs.contains($0) }
        guard updated != document else { return true }
        guard updated.tasks.count <= Self.maximumTasks, updated.tags.count <= Self.maximumTags else {
            message = L("待办存储已满。")
            return false
        }
        do {
            let data = try JSONEncoder().encode(updated)
            guard data.count <= Self.maximumBytes else { message = L("待办存储已满。"); return false }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try data.write(to: url, options: .atomic)
            // Compare configurations even if a reminder has just become due.
            // The scheduler then uses the real clock to discard old requests.
            let before = Self.reminderPlan(document.tasks, now: .distantPast)
            if !restoringHistory {
                undoHistory.append(HistoryEntry(document: document,
                    bytes: (try? JSONEncoder().encode(document).count) ?? Self.maximumBytes))
                trimHistory(&undoHistory)
                redoHistory.removeAll()
                historyDidChange?()
                clearUndo()
            }
            document = updated
            if message != nil { message = nil }
            if Self.reminderPlan(updated.tasks, now: .distantPast) != before { remindersChanged?() }
            return true
        } catch {
            message = L("无法保存待办：\(error.localizedDescription)")
            return false
        }
    }

    /// A task's own identifier is kept stable when its title or time changes.
    static func reminderPlan(_ tasks: [HubTodo], now: Date = Date(), calendar: Calendar = HubTodoDeadline.localCalendar) -> [UUID: HubTodoReminder] {
        var result: [UUID: HubTodoReminder] = [:]
        for task in tasks {
            guard task.completedAt == nil, let lead = task.reminderLead, reminderLeads.contains(lead),
                  let components = task.deadline?.reminderComponents(before: lead, in: calendar),
                  let fire = calendar.date(from: components), fire > now else { continue }
            result[task.id] = HubTodoReminder(title: task.title, components: components)
        }
        return result
    }
}

struct HubTodoReminder: Equatable {
    let title: String
    let components: DateComponents
}
