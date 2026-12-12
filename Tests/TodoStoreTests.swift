import Combine
import Foundation

@main struct TodoStoreTests {
    @MainActor static func main() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("FileDock-Todo-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let state = root.appendingPathComponent("config.todos.json")
        let store = HubTodoStore(url: state)
        precondition(!store.loadFailed && store.tasks.isEmpty)
        let blank = store.create(title: " \n ", tag: nil, deadline: nil)
        precondition(blank == nil, "No empty tasks")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let now = calendar.date(from: DateComponents(year: 2030, month: 3, day: 9, hour: 8))!
        let due = calendar.date(from: DateComponents(year: 2030, month: 3, day: 10, hour: 0, minute: 5))!
        let task = store.create(title: "  Review files  ", tag: nil, deadline: nil)!
        let tagged = store.addTag(task, name: " Design ", color: .blue)
        let duplicate = store.addTag(task, name: "design", color: .red)
        precondition(tagged && duplicate && store.tags.count == 1 && store.tags[0].color == .blue)
        let saved = store.setDeadline(task, HubTodoDeadline(due, timed: true, calendar: calendar), reminderLead: 10)
        precondition(saved)
        let plan = HubTodoStore.reminderPlan(store.tasks, now: now, calendar: calendar)
        precondition(plan[task]?.components.day == 9 && plan[task]?.components.hour == 23 && plan[task]?.components.minute == 55)
        precondition(HubTodoPeriod.upcoming.includes(store.task(task)!, now: now, calendar: calendar))
        precondition(!HubTodoPeriod.today.includes(store.task(task)!, now: now, calendar: calendar))
        let file = root.appendingPathComponent("draft.pdf")
        let movedFile = root.appendingPathComponent("revised.pdf")
        try Data("source data".utf8).write(to: file)
        let accepted = store.attach([file, file], to: task)
        precondition(accepted && store.attaching)
        let edited = store.edit(task, title: "Review revision", note: "Keep both edits")
        precondition(edited)
        try await waitForAttachments(store)
        precondition(store.task(task)?.attachments.count == 1 && store.task(task)?.note == "Keep both edits")
        let reopened = HubTodoStore(url: state)
        precondition(reopened.document == store.document && reopened.task(task)?.title == "Review revision")
        let attachment = reopened.task(task)!.attachments[0]
        try fm.moveItem(at: file, to: movedFile)
        precondition(attachment.resolve()?.standardizedFileURL == movedFile, "A bookmark follows the original file after a rename")
        let repeatedAfterRename = reopened.attach([movedFile], to: task)
        precondition(repeatedAfterRename)
        try await waitForAttachments(reopened)
        precondition(reopened.task(task)?.attachments.count == 1, "Do not add a second reference to a renamed attachment")

        reopened.toggleCompletion(task, now: now)
        precondition(HubTodoStore.reminderPlan(reopened.tasks, now: now, calendar: calendar).isEmpty)
        let completed = reopened.task(task)?.completedAt != nil
        precondition(completed && reopened.undoTitle != nil)
        reopened.undoLastChange()
        precondition(HubTodoStore.reminderPlan(reopened.tasks, now: now, calendar: calendar)[task] != nil)
        let removedDate = reopened.setDeadline(task, nil, reminderLead: 5)
        precondition(removedDate && reopened.task(task)?.reminderLead == nil)
        reopened.delete(task)
        precondition(reopened.task(task) == nil && fm.fileExists(atPath: movedFile.path))
        reopened.undoLastChange()
        precondition(reopened.task(task)?.attachments == [attachment])
        reopened.removeAttachment(attachment.id, from: task)
        precondition(reopened.task(task)?.attachments.isEmpty == true && fm.fileExists(atPath: movedFile.path))

        let secondFile = root.appendingPathComponent("second.txt")
        try Data("second source".utf8).write(to: secondFile)
        precondition(reopened.attach([movedFile, secondFile], to: task))
        try await waitForAttachments(reopened)
        let batchAttachments = reopened.task(task)!.attachments
        precondition(batchAttachments.count == 2)
        reopened.removeAttachments(Set(batchAttachments.map(\.id)), from: task)
        precondition(reopened.task(task)!.attachments.isEmpty)
        precondition(HubTodoStore(url: state).task(task)!.attachments.isEmpty)
        precondition(fm.fileExists(atPath: movedFile.path) && fm.fileExists(atPath: secondFile.path))
        precondition(reopened.undoLastChange())
        precondition(reopened.task(task)!.attachments == batchAttachments)
        precondition(reopened.redoLastChange())
        precondition(reopened.task(task)!.attachments.isEmpty)

        let missing = root.appendingPathComponent("missing.txt")
        let missingBatch = reopened.attach([movedFile, missing], to: task)
        precondition(missingBatch)
        try await waitForAttachments(reopened)
        precondition(reopened.task(task)?.attachments.isEmpty == true && reopened.message != nil)
        let createdWithFile = reopened.attach([movedFile], to: nil, tag: reopened.tags[0].id,
            deadline: HubTodoPeriod.today.defaultDeadline(now: now, calendar: calendar))
        precondition(createdWithFile)
        try await waitForAttachments(reopened)
        precondition(reopened.tasks.first?.title == "revised" && reopened.tasks.first?.tags == [reopened.tags[0].id])
        precondition(reopened.tasks.first?.deadline?.minuteOfDay == nil)

        let rich = HubTodoDraft(title: "  Send report  ", note: "  Include revision  ",
            deadline: HubTodoDeadline(due, timed: true, calendar: calendar), reminderLead: 30,
            tagIDs: [reopened.tags[0].id], newTags: [HubTodoTag(name: "Urgent", color: .orange)],
            files: [movedFile, movedFile])
        let richID = await reopened.create(rich)!
        let persistedRichStore = HubTodoStore(url: state)
        let richTask = persistedRichStore.task(richID)!
        precondition(richTask.title == "Send report" && richTask.note == "Include revision")
        precondition(richTask.deadline == rich.deadline && richTask.reminderLead == 30)
        precondition(richTask.attachments.count == 1 && richTask.attachments[0].resolve()?.standardizedFileURL == movedFile.standardizedFileURL)
        precondition(richTask.tags == Set(persistedRichStore.tags.map(\.id)) && richTask.tags.count == 2)
        let beforeFailure = reopened.document
        var missingDraft = rich
        missingDraft.newTags = [HubTodoTag(name: "Not saved", color: .red)]
        missingDraft.files += [missing]
        let rejected = await reopened.create(missingDraft)
        precondition(rejected == nil && reopened.document == beforeFailure,
                     "An unavailable attachment must not leave behind a task or a tag")

        let order = reopened.tasks.map(\.id)
        var selection = HubTodoSelection()
        selection.toggle(order[0], extending: false, in: order)
        selection.toggle(order[2], extending: true, in: order)
        precondition(selection.ids == Set(order.prefix(3)))
        selection.restrict(to: [order[1], order[2]])
        precondition(selection.ids == [order[1], order[2]])
        selection.clear()
        selection.selectAll(order)
        precondition(selection.ids == Set(order))

        let batch = Set(order.prefix(2))
        var reopenedIDs: [Set<UUID>] = []
        let observer = reopened.reopenedTasks.sink { reopenedIDs.append($0) }
        defer { observer.cancel() }
        precondition(reopened.setCompletion(batch, completed: true, now: now))
        reopened.undoLastChange()
        precondition(reopenedIDs.last == batch, "Undoing completion identifies the tasks that should be visible again")
        precondition(reopened.setCompletion(batch, completed: true, now: now))
        precondition(reopened.tasks.filter { batch.contains($0.id) }.allSatisfy { $0.completedAt == now })
        precondition(reopened.setCompletion([order[0]], completed: false))
        precondition(reopenedIDs.last == [order[0]])
        precondition(reopened.task(order[0])?.completedAt == nil && reopened.task(order[1])?.completedAt == now)
        reopened.undoLastChange()
        precondition(reopened.task(order[0])?.completedAt == now)
        let tag = reopened.tags.last!.id
        let tagSnapshot = reopened.tasks.map(\.tags)
        precondition(reopened.setTag(tag, on: batch, assigned: true))
        precondition(reopened.tasks.filter { batch.contains($0.id) }.allSatisfy { $0.tags.contains(tag) })
        reopened.undoLastChange()
        precondition(reopened.tasks.map(\.tags) == tagSnapshot, "Undo keeps pre-existing tags")
        let beforeDelete = reopened.document
        precondition(reopened.delete(batch))
        precondition(batch.isDisjoint(with: reopened.tasks.map(\.id)) && fm.fileExists(atPath: movedFile.path))
        reopened.undoLastChange()
        precondition(reopened.document == beforeDelete, "Undo restores the whole batch in its original order")

        let timedTask = reopened.create(title: "Keep history after feedback", tag: nil, deadline: nil)!
        reopened.toggleCompletion(timedTask)
        // Wait for the feedback task itself, allowing scheduler jitter on busy builds.
        precondition(reopened.undoTitle != nil && reopened.canUndo)
        let timeout = ContinuousClock.now.advanced(by: .seconds(12))
        while reopened.undoTitle != nil && ContinuousClock.now < timeout {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        precondition(reopened.undoTitle == nil && reopened.canUndo, "Expiring a feedback message must not discard undo history")
        precondition(reopened.undoLastChange() && reopened.task(timedTask)?.completedAt == nil)
        precondition(reopened.redoLastChange() && reopened.task(timedTask)?.completedAt != nil)
        precondition(reopened.undoLastChange())
        _ = reopened.edit(timedTask, title: "New branch", note: "Keep new edit")
        precondition(!reopened.canRedo, "A new edit discards the previous redo branch")

        let corrupted = Data("incomplete document".utf8)
        try corrupted.write(to: state, options: .atomic)
        let failed = HubTodoStore(url: state)
        let overwriteAttempt = failed.create(title: "Couldn't overwrite this", tag: nil, deadline: nil)
        let content = try Data(contentsOf: state)
        precondition(failed.loadFailed && overwriteAttempt == nil && content == corrupted)
        print("PASS: to-do persistence, reminder planning, tags, atomic file batches, bookmark relocation, undo, corrupt-data preservation")
    }

    @MainActor private static func waitForAttachments(_ store: HubTodoStore) async throws {
        for _ in 0..<400 {
            if !store.attaching { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        preconditionFailure("Attachment worker did not settle")
    }
}
