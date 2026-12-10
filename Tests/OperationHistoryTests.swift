import AppKit

@main struct OperationHistoryTests {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("FileDock-GlobalHistory-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("original.txt")
        try Data("keep original".utf8).write(to: file)
        let model = makeTestModel(storageURL: root.appendingPathComponent("config.json"))
        let first = Workspace(name: "First", mode: .references, referencePaths: [])
        let second = Workspace(name: "Second", mode: .references, referencePaths: [])
        model.workspaces = [first, second]
        model.selectWorkspace(first.id)
        let todos = HubTodoStore(url: root.appendingPathComponent("todos.json"))
        let history = HubOperationHistory(model: model, todos: todos)
        model.appendReferences([file])
        let task = todos.create(title: "New task", tag: nil, deadline: nil)!
        model.removeWorkspace(first.id)
        precondition(model.workspaces.map(\.id) == [second.id])
        precondition(history.perform(redo: false))
        precondition(model.workspaces.map(\.id) == [first.id, second.id] && model.workspaces[0].referencePaths == [file.path])
        precondition(model.selectedWorkspaceID == first.id && todos.task(task) != nil)
        model.selectWorkspace(second.id)
        precondition(history.perform(redo: false))
        precondition(todos.task(task) == nil && model.selectedWorkspaceID == second.id)
        precondition(history.perform(redo: false))
        try await settle(model)
        precondition(model.workspaces[0].referencePaths.isEmpty)
        precondition(history.perform(redo: true))
        try await settle(model)
        precondition(model.workspaces[0].referencePaths == [file.path])
        precondition(history.perform(redo: true))
        precondition(todos.task(task) != nil)
        precondition(history.perform(redo: true))
        precondition(model.workspaces.map(\.id) == [second.id])
        precondition(history.perform(redo: false))
        _ = todos.edit(task, title: "Changed", note: "Note")
        precondition(!history.canRedo, "A new to-do edit invalidates workspace redo")
        precondition(history.perform(redo: false))
        precondition(todos.task(task)?.title == "New task")
        model.setWorkspaceIconOnly(id: first.id, enabled: true)
        precondition(!history.canRedo, "A new workspace edit invalidates to-do redo")
        precondition(history.perform(redo: false))
        precondition(model.workspaces[0].iconOnly != true)
        model.reorderWorkspace(first.id, relativeTo: second.id, after: true)
        precondition(model.workspaces.map(\.id) == [second.id, first.id])
        precondition(history.perform(redo: false))
        precondition(model.workspaces.map(\.id) == [first.id, second.id])
        model.settings.appearance = "light"
        precondition(history.perform(redo: true))
        precondition(model.settings.appearance == "light", "Undoing tab layout must not roll back unrelated settings")
        model.externalFileWorkInProgress = { true }
        precondition(!history.canUndo && history.perform(redo: false))
        precondition(model.workspaces.map(\.id) == [second.id, first.id])
        model.externalFileWorkInProgress = { false }
        model.removeWorkspace(first.id)
        model.removeWorkspace(second.id)
        precondition(model.workspaces.isEmpty)
        precondition(history.perform(redo: false))
        precondition(model.workspaces.map(\.id) == [second.id])
        precondition(history.perform(redo: false))
        precondition(model.workspaces.map(\.id) == [second.id, first.id])
        let persisted = makeTestModel(storageURL: root.appendingPathComponent("config.json"))
        precondition(persisted.workspaces.map(\.id) == model.workspaces.map(\.id))
        precondition(persisted.workspaces.map(\.name) == model.workspaces.map(\.name))
        for (saved, current) in zip(persisted.workspaces, model.workspaces) {
            let canonical: (String) -> String = { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
            precondition(saved.referencePaths.map(canonical) == current.referencePaths.map(canonical))
        }
        let original = try String(contentsOf: file, encoding: .utf8)
        precondition(original == "keep original")
        print("PASS: global chronological undo/redo across references, tasks and removed tabs; cross-tab routing, branching, busy gating, tab order, persistence and source-file preservation")
    }

    @MainActor private static func settle(_ model: HubModel) async throws {
        for _ in 0..<400 {
            if !model.historyBusy { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        preconditionFailure("History did not settle")
    }
}
