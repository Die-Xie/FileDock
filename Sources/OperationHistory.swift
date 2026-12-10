import Foundation

/// One chronological route across model/file and task histories. Navigation is
/// deliberately not recorded; moving to another tab cannot change the target.
@MainActor
final class HubOperationHistory {
    private let model: HubModel
    private let todos: HubTodoStore

    init(model: HubModel, todos: HubTodoStore) {
        self.model = model
        self.todos = todos
        model.historyDidChange = { [weak todos] in todos?.discardRedoHistory() }
        todos.historyDidChange = { [weak model] in model?.discardRedoHistory() }
        todos.globalUndo = { [weak self] in _ = self?.perform(redo: false) }
    }

    private var busy: Bool { model.historyBusy || todos.attaching }
    var canUndo: Bool { !busy && (model.canUndoFileDrop || todos.canUndo) }
    var canRedo: Bool { !busy && (model.canRedoFileOperation || todos.canRedo) }

    @discardableResult func perform(redo: Bool) -> Bool {
        guard !busy else { return true }
        let fileTime = redo ? model.redoTimestamp : model.undoTimestamp
        let todoTime = redo ? todos.redoTimestamp : todos.undoTimestamp
        guard fileTime != nil || todoTime != nil else { return false }
        if (todoTime ?? -.infinity) > (fileTime ?? -.infinity) {
            return redo ? todos.redoLastChange() : todos.undoLastChange()
        }
        return redo ? model.redoLastFileOperation() : model.undoLastFileDrop()
    }
}
