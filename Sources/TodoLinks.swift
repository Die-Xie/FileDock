import SwiftUI

private struct HubLinkedFileKey: EnvironmentKey {
    static let defaultValue: ((UUID, URL) -> Void)? = nil
}

extension EnvironmentValues {
    var hubRevealLinkedFile: ((UUID, URL) -> Void)? {
        get { self[HubLinkedFileKey.self] }
        set { self[HubLinkedFileKey.self] = newValue }
    }
}

extension HubFileDropRegion {
    var todoPeriod: HubTodoPeriod? {
        guard case .todoPeriod(let id) = self else { return nil }
        return HubTodoPeriod.hoverIDs.first(where: { $0.value == id })?.key
    }
}

extension HubTodoPeriod {
    var scheduleLabel: String {
        switch self {
        case .all: return L("无日期")
        case .today: return L("今天")
        case .upcoming: return L("明天")
        }
    }

    @MainActor func reschedule(_ id: UUID, in store: HubTodoStore, now: Date) -> Bool {
        guard let task = store.task(id), task.completedAt == nil else { return false }
        var deadline = defaultDeadline(now: now)
        deadline?.minuteOfDay = task.deadline?.minuteOfDay
        guard task.deadline == deadline || store.setDeadline(id, deadline, reminderLead: task.reminderLead) else { return false }
        // Keep a rescheduled task visible even when it leaves today's filter.
        if let current = store.task(id), !store.period.includes(current, now: now, calendar: HubTodoDeadline.localCalendar) {
            store.period = self
        }
        return true
    }
}

/// Only mounted during a title drag. File drops continue to use the panel's
/// native file receiver, and a hover by itself never edits a task.
@MainActor struct HubTodoDateDrop: NSViewRepresentable {
    let taskID: UUID
    let period: HubTodoPeriod
    let targeted: (Bool) -> Void
    let perform: (UUID) -> Bool

    func makeNSView(context: Context) -> DateView {
        let view = DateView()
        view.registerForDraggedTypes([hubWorkspaceDragType])
        return view
    }
    func updateNSView(_ view: DateView, context: Context) { view.destination = self }
    static func dismantleNSView(_ view: DateView, coordinator: ()) { view.destination = nil }

    final class DateView: NSView {
        var destination: HubTodoDateDrop?
        private var highlighted = false {
            didSet { if highlighted != oldValue { destination?.targeted(highlighted) } }
        }

        private func accepts(_ sender: NSDraggingInfo) -> Bool {
            guard let destination, !isHiddenOrHasHiddenAncestor, sender.draggingSourceOperationMask.contains(.move),
                  let source = sender.draggingSource as? HubWorkspaceDragBridge.WorkspaceDragView,
                  let payload = HubWorkspaceDragState.localPayload(source: source, pasteboard: sender.draggingPasteboard),
                  payload.domain == .todo, payload.workspaceID == destination.taskID else { return false }
            return bounds.intersection(visibleRect).contains(convert(sender.draggingLocation, from: nil))
        }
        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            highlighted = accepts(sender)
            return highlighted ? .move : []
        }
        override func draggingExited(_ sender: NSDraggingInfo?) { highlighted = false }
        override func draggingEnded(_ sender: NSDraggingInfo) { highlighted = false }
        override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { accepts(sender) }
        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            highlighted = false
            guard accepts(sender), let destination else { return false }
            return destination.perform(destination.taskID)
        }
    }
}
