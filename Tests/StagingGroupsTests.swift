import AppKit

@main struct StagingGroupsTests {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("FileDock-Cards-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let files = ["A", "B", "C", "D"].map { root.appendingPathComponent($0 + ".txt").standardizedFileURL }
        for file in files { try Data(file.lastPathComponent.utf8).write(to: file) }
        try await stagingTabs(storage: root.appendingPathComponent("tabs.json"), files: files)
        try await projectLifecycle(storage: root.appendingPathComponent("projects.json"), files: files)
        try await legacyProjects(storage: root.appendingPathComponent("legacy.json"), files: files)
        try await emptyCards(storage: root.appendingPathComponent("empty.json"), files: files)
        try await cardArrangement(storage: root.appendingPathComponent("arrangement.json"), files: files)
        try await columnPreferences(storage: root.appendingPathComponent("columns.json"), files: files)
        try await cardRows(storage: root.appendingPathComponent("rows.json"), files: files)
        legacyEdgeColumns(storage: root.appendingPathComponent("legacy-edge.json"), files: files)
        let storage = root.appendingPathComponent("config.json")
        let model = makeTestModel(storageURL: storage)
        model.openStagingWorkspace()
        precondition(model.stageFiles(Array(files.prefix(3))))
        let legacy = makeTestModel(storageURL: storage)
        precondition(legacy.stagingCardsActive && legacy.stagingGroups.isEmpty && legacy.stagedURLs == Array(files.prefix(3)))
        precondition(legacy.visibleStagingBuckets[nil]?.map(\.url) == Array(files.prefix(3)))
        for name in [" ", "未分组", "UnGrouped", "two\nlines", String(repeating: "a", count: 81)] {
            precondition(model.createStagingGroup(named: name) == nil)
        }
        model.errorMessage = nil
        model.settings.removeEmptyStagingGroups = false
        let first = model.createStagingGroup(named: " Drafts ", urls: [files[1], files[1]])!
        let second = model.createStagingGroup(named: "Final")!
        precondition(model.stagingGroups.map(\.name) == ["Drafts", "Final"])
        precondition(!model.renameStagingGroup(second, to: "drafts"))
        model.errorMessage = nil
        precondition(model.renameStagingGroup(first, to: "Research"))
        model.setStagingGroupColor(first, color: HubFinderLabel.purple.rawValue)
        precondition(model.stagingGroups.first?.color == HubFinderLabel.purple.rawValue)
        precondition(FileEntry(url: files[1]).labelNumber == 0, "A card color must not change a Finder label")
        try await step(model)
        precondition(model.stagingGroups.first?.color == nil)
        try await step(model, redo: true)
        let writes = model.configurationWriteCount
        precondition(model.stageFiles([files[2], files[1], files[3], files[3]], in: second))
        precondition(model.configurationWriteCount == writes + 1 && model.stagedURLs == files)
        precondition(model.stagingGroups.first?.paths.isEmpty == true)
        precondition(model.stagingGroups.last?.paths == files.dropFirst().map(\.path))
        precondition(model.stageFiles([files[1]]) && model.stagingGroupID(for: files[1]) == second)
        try await step(model)
        precondition(model.stagedURLs == Array(files.prefix(3)) && model.stagingGroupID(for: files[1]) == first,
                     "Moving and adding in a single drop is one undo step")
        try await step(model, redo: true)
        precondition(model.stageFiles([files[3]], in: first))
        precondition(model.stageFiles([files[2]], in: nil))
        model.settings.groupsEnabled = true
        precondition(!model.groupingActive && model.visibleEntries.map(\.url) == [files[0], files[2], files[3], files[1]])
        precondition(model.visibleStagingBuckets[nil]?.map(\.url) == [files[0], files[2]])
        precondition(model.visibleStagingBuckets[first]?.map(\.url) == [files[3]])
        model.selectedIDs = Set(files)
        precondition(model.cardSelection(nil).urls == [files[0], files[2]])
        precondition(model.cardSelection(first).first?.url == files[3])
        model.selectedIDs.remove(files[0])
        precondition(model.cardSelection(nil).first?.url == files[2])
        model.search = "B.txt"
        precondition(model.cardSelection(first).urls.isEmpty)
        model.selectedIDs = Set(files)
        precondition(model.cardSelection(first).first == nil && model.cardSelection(second).urls == [files[1]])
        precondition(model.visibleEntries.map(\.url) == [files[1]])
        precondition(model.visibleStagingBuckets[first] == nil && model.visibleStagingBuckets[nil]?.isEmpty == true)
        model.search = ""
        model.moveStagingGroup(first, by: 1)
        precondition(model.visibleEntries.map(\.url) == [files[0], files[2], files[1], files[3]])
        let ordinary = model.viewMode
        model.activeFileView = .columns
        precondition(!model.groupingActive && model.viewMode == ordinary)
        precondition(model.visibleEntries.map(\.url) == [files[0], files[2], files[1], files[3]])
        let restored = makeTestModel(storageURL: storage)
        precondition(restored.stagingGroups == model.stagingGroups && restored.stagingCardsActive && restored.activeFileView == .columns)
        model.removeStagingGroup(second)
        precondition(model.stagingGroupID(for: files[1]) == nil && model.stagedURLs == files)
        precondition(!model.stageFiles([files[3]], in: second) && model.stagingGroupID(for: files[3]) == first,
                     "An obsolete drop target must not redirect the drop")
        try await step(model)
        precondition(model.stagingGroupID(for: files[1]) == second)
        model.removeStagedFiles([files[1]])
        precondition(model.stagingGroupID(for: files[1]) == nil)
        try await step(model)
        precondition(model.stagingGroupID(for: files[1]) == second)
        model.clearStagedFiles()
        precondition(model.stagingGroups.count == 2 && model.stagingGroups.allSatisfy { $0.paths.isEmpty })
        try await step(model)
        precondition(model.stagingGroups == restored.stagingGroups)
        precondition(files.allSatisfy { fm.fileExists(atPath: $0.path) })
        print("PASS: staging card upgrade, exclusive membership, atomic mixed drops, appearance, display order, filters, persistence, dissolution and undo")

        let renamed = root.appendingPathComponent("renamed.txt").standardizedFileURL
        model.rename(FileEntry(url: files[1]), to: renamed.lastPathComponent)
        try await settle(model)
        precondition(model.stagingGroupID(for: renamed) == second && model.stagingGroupID(for: files[1]) == nil)
        try await step(model)
        precondition(model.stagingGroupID(for: files[1]) == second)
        try await step(model, redo: true)
        precondition(model.stagingGroupID(for: renamed) == second)
        let destination = root.appendingPathComponent("Transfer")
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        _ = try await model.transferStagedFiles([renamed], to: destination, copy: false)
        precondition(model.stagingGroups.first?.paths.isEmpty == true)
        try await step(model)
        precondition(model.stagingGroupID(for: renamed) == second && fm.fileExists(atPath: renamed.path))
        try await step(model, redo: true)
        precondition(model.stagingGroupID(for: renamed) == nil && !fm.fileExists(atPath: renamed.path))
        try await step(model)
        let moved = root.appendingPathComponent("moved.txt").standardizedFileURL
        try fm.moveItem(at: renamed, to: moved)
        let reopened = makeTestModel(storageURL: storage)
        precondition(reopened.stagedURLs.contains(moved) && reopened.stagingGroupID(for: moved) == second,
                     "A bookmark resolved after an external rename must also update the card")
        print("PASS: rename, transfer, cross-domain undo/redo and bookmark relocation preserve card membership")
        try importGuards(storage, model: reopened, moved: moved)
    }

    @MainActor private static func emptyCards(storage: URL, files: [URL]) async throws {
        let model = makeTestModel(storageURL: storage)
        model.openStagingWorkspace()
        precondition(model.settings.resolvedRemoveEmptyStagingGroups)
        let a = model.createStagingGroup(named: "A", urls: Array(files.prefix(2)))!
        let b = model.createStagingGroup(named: "B")!
        let blank = model.createStagingGroup(named: "Blank")!
        let slots: [HubStagingSlot] = [.init(id: nil, column: 0), .init(id: a, column: 1),
                                      .init(id: b, column: 2), .init(id: blank, column: 2)]
        var layout = HubStagingColumns(count: 3, widths: [2, 3, 4])
        layout.setHeight(160, for: a)
        precondition(model.arrangeStagingCards(slots, columns: layout))
        precondition(model.stageFiles([files[0]], in: b) && model.stagingGroups.count == 3)
        precondition(model.stageFiles([files[1]], in: b))
        precondition(model.stagingGroups.map(\.id) == [b, blank])
        precondition(model.stagingColumns == .init(count: 2, widths: [2, 4]))
        try await step(model)
        precondition(model.stagingSlots == slots && model.stagingColumns == layout)
        precondition(model.stagingGroupID(for: files[1]) == a)
        try await step(model, redo: true)
        precondition(model.stagingGroups.map(\.id) == [b, blank])
        model.clearStagedFiles()
        precondition(model.stagingGroups.map(\.id) == [blank] && model.stagingSlots.first?.id == nil)
        precondition(files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        try await step(model)
        model.settings.removeEmptyStagingGroups = false
        model.clearStagedFiles()
        let reopened = makeTestModel(storageURL: storage)
        precondition(!reopened.settings.resolvedRemoveEmptyStagingGroups && reopened.stagingGroups.map(\.id) == [b, blank])
        print("PASS: empty card cleanup, layout, undo/redo, retained blank cards and persisted opt-out")
    }

    @MainActor private static func cardArrangement(storage: URL, files: [URL]) async throws {
        let model = makeTestModel(storageURL: storage)
        model.openStagingWorkspace()
        precondition(model.stageFiles([files[0], files[1]]))
        let baseName = model.nextStagingGroupName!
        let first = model.createStagingGroup(named: baseName, urls: [files[0]])!
        let second = model.createStagingGroup(named: model.nextStagingGroupName!, urls: [files[2]])!
        precondition(model.stagingGroups.map(\.name) == [baseName, "\(baseName) 2"])
        let original = [HubStagingSlot(id: nil), .init(id: first), .init(id: second)]
        precondition(model.stagingSlots == original)
        let custom = [HubStagingSlot(id: second, column: 1), .init(id: nil, column: 0), .init(id: first, column: 1)]
        precondition(model.arrangeStagingCards(custom))
        precondition(model.visibleEntries.map(\.url) == [files[2], files[1], files[0]])
        precondition(model.stagingGroups.map(\.id) == [second, first])
        let reload = makeTestModel(storageURL: storage)
        precondition(reload.stagingSlots == custom && reload.visibleEntries.map(\.url) == model.visibleEntries.map(\.url))
        let writes = model.configurationWriteCount
        precondition(model.arrangeStagingCards(custom))
        precondition(!model.arrangeStagingCards([custom[0], custom[0], custom[2]]))
        precondition(!model.arrangeStagingCards(Array(custom.dropLast())))
        precondition(!model.arrangeStagingCards([.init(id: UUID()), custom[1], custom[2]]))
        precondition(!model.arrangeStagingCards([.init(id: second, column: -1), custom[1], custom[2]]))
        precondition(model.createStagingGroup(named: "Invalid", urls: [files[3]], at: 4) == nil)
        precondition(model.createStagingGroup(named: "Invalid", urls: [files[3]], at: 0, column: -1) == nil)
        precondition(model.createStagingGroup(named: "Invalid", urls: [files[3]], arrangedSlots: original) == nil)
        precondition(model.configurationWriteCount == writes && model.stagingSlots == custom)
        try await step(model)
        precondition(model.stagingSlots == original, "No-op and invalid arrangements must not add undo entries")
        try await step(model, redo: true)
        var columnOnly = custom
        columnOnly[1].column = 2
        precondition(model.arrangeStagingCards(columnOnly))
        try await step(model)
        precondition(model.stagingSlots == custom, "Column-only moves have a distinct undo step")
        let replacement = model.createStagingGroup(named: "Replacement", urls: [files[0]], at: 1, column: 0)!
        precondition(model.stagingSlots.map(\.id) == [second, replacement, nil])
        try await step(model)
        precondition(model.stagingSlots == custom && model.stagingGroupID(for: files[0]) == first)
        // Keep empty cards for the manual rearrangement scenario below.
        model.settings.removeEmptyStagingGroups = false
        let preDropWrites = model.configurationWriteCount
        let captured = model.createStagingGroup(named: model.nextStagingGroupName!, urls: [files[0], files[3]], at: 1, column: 0)!
        var inserted = custom
        inserted.insert(.init(id: captured, column: 0), at: 1)
        precondition(model.configurationWriteCount == preDropWrites + 1 && model.stagingSlots == inserted)
        precondition(model.stagingGroupID(for: files[0]) == captured && model.stagingGroupID(for: files[3]) == captured)
        precondition(model.visibleEntries.map(\.url) == [files[2], files[0], files[3], files[1]])
        try await step(model)
        precondition(model.stagingSlots == custom && model.stagingGroupID(for: files[0]) == first && !model.stagedURLs.contains(files[3]),
                     "Drop-created group, layout, incoming references and regrouping undo in one step")
        try await step(model, redo: true)
        precondition(model.stagingSlots == inserted && model.stagingGroupID(for: files[3]) == captured)
        model.removeStagingGroup(captured)
        precondition(model.stagingSlots == custom && model.stagedURLs == files)
        model.moveStagingGroup(first, by: -1)
        let swapped = [HubStagingSlot(id: first, column: 1), .init(id: nil, column: 0), .init(id: second, column: 1)]
        precondition(model.stagingSlots == swapped)
        model.resetStagingArrangement()
        precondition(model.stagingSlots == original)
        try await step(model)
        precondition(model.stagingSlots == swapped)
        var payload = try JSONSerialization.jsonObject(with: Data(contentsOf: storage)) as! [String: Any]
        var workspaces = payload["workspaces"] as! [[String: Any]]
        let index = workspaces.firstIndex { $0["stagingSlots"] != nil }!
        var slots = workspaces[index]["stagingSlots"] as! [[String: Any]]
        slots[1] = slots[0]
        workspaces[index]["stagingSlots"] = slots
        payload["workspaces"] = workspaces
        do {
            try model.importConfiguration(data: JSONSerialization.data(withJSONObject: payload))
            preconditionFailure("An invalid layout must not displace the saved board")
        } catch HubFileError.corruptConfig {}
        precondition(model.stagingSlots == swapped)
        let fullBoard = (1...200).map { HubStagingGroup(name: $0 == 1 ? baseName : "\(baseName) \($0)") }
        workspaces[index].removeValue(forKey: "stagingSlots")
        workspaces[index]["stagingGroups"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(fullBoard))
        payload["workspaces"] = workspaces
        try model.importConfiguration(data: JSONSerialization.data(withJSONObject: payload))
        precondition(model.nextStagingGroupName == nil && model.stagingSlots.count == 201)
        precondition(model.createStagingGroup(named: "Overflow", urls: [files[3]]) == nil)
        var migrated = fullBoard
        for i in migrated.indices { migrated[i].paletteIndex = i }
        precondition(model.stagingGroups == migrated && model.stagingGroupID(for: files[3]) == nil)
        model.removeStagingGroup(fullBoard[1].id)
        precondition(model.nextStagingGroupName == "\(baseName) 2")
        print("PASS: persistent staging slot order and columns, ungrouped card moves, automatic naming, atomic gap drops, reset and protected import")
    }

    @MainActor private static func columnPreferences(storage: URL, files: [URL]) async throws {
        let model = makeTestModel(storageURL: storage)
        model.openStagingWorkspace()
        let first = model.createStagingGroup(named: "Design", urls: [files[0]])!
        let second = model.createStagingGroup(named: "Inbox", urls: [files[1]])!
        let slots = [HubStagingSlot(id: second, column: 1), .init(id: nil, column: 0), .init(id: first, column: 1)]
        precondition(model.arrangeStagingCards(slots))
        precondition(makeTestModel(storageURL: storage).stagingColumns == .init())
        let split = HubStagingColumns(count: 2, widths: [1.75, 1])
        let writes = model.configurationWriteCount
        precondition(model.setStagingColumns(split) && model.setStagingColumns(split))
        for invalid in [HubStagingColumns(count: 0), .init(count: 7), .init(widths: [1]),
                        .init(automaticBaseCount: 1), .init(count: 3, automaticBaseCount: 0),
                        .init(count: 3, automaticBaseCount: 3),
                        .init(widths: Array(repeating: 1, count: 7)), .init(widths: [-1, 1]),
                        .init(widths: [1, 0]), .init(widths: [.infinity, 1]), .init(widths: [1, .nan])] {
            precondition(!model.setStagingColumns(invalid, redistribute: true))
        }
        precondition(model.configurationWriteCount == writes + 1 && model.stagingSlots == slots)
        let persisted = makeTestModel(storageURL: storage)
        precondition(persisted.stagingColumns == split && persisted.stagingSlots == slots)
        try await step(model)
        precondition(model.stagingColumns == .init() && model.stagingSlots == slots)
        try await step(model, redo: true)
        precondition(model.stagingColumns == split && model.stagingSlots == slots)

        let edge = [HubStagingSlot(id: first, column: 0), .init(id: second, column: 2), .init(id: nil, column: 1)]
        let expanded = HubStagingColumns(count: 3, widths: [1, 1.75, 1])
        let edgeWrites = model.configurationWriteCount
        precondition(!model.arrangeStagingCards(edge, columns: .init(count: 7)))
        precondition(!model.arrangeStagingCards(edge, columns: .init(count: 3, widths: [1, 0, 1])))
        precondition(!model.arrangeStagingCards([edge[0], edge[0], edge[2]], columns: expanded))
        precondition(model.stagingColumns == split && model.stagingSlots == slots && model.configurationWriteCount == edgeWrites)
        precondition(model.arrangeStagingCards(edge, columns: expanded))
        precondition(model.arrangeStagingCards(edge, columns: expanded) && model.arrangeStagingCards(edge))
        precondition(model.configurationWriteCount == edgeWrites + 1)
        let afterDrop = makeTestModel(storageURL: storage)
        precondition(afterDrop.stagingSlots == edge && afterDrop.stagingColumns == expanded)
        precondition(afterDrop.visibleEntries.map(\.url) == [files[0], files[1]])
        try await step(model)
        precondition(model.stagingSlots == slots && model.stagingColumns == split, "Undo an edge drop as a single action")
        try await step(model, redo: true)
        precondition(model.stagingSlots == edge && model.stagingColumns == expanded)
        let beforeMerge = model.configurationWriteCount
        let merged = expanded.removingColumn(at: 0, visibleCount: 3)
        precondition(merged == split && model.arrangeStagingCards(slots, columns: merged))
        precondition(model.configurationWriteCount == beforeMerge + 1)
        try await step(model)
        precondition(model.stagingSlots == edge && model.stagingColumns == expanded)
        try await step(model, redo: true)
        precondition(model.stagingSlots == slots && model.stagingColumns == split)
        try await step(model)
        precondition(model.arrangeStagingCards(slots) && model.stagingColumns == expanded)
        precondition(model.arrangeStagingCards(slots, columns: split) && model.stagingColumns == split)
        print("PASS: edge drops store column count, widths and position together; invalid or repeated drops are side-effect free")

        precondition(model.setStagingColumns(.init(count: 2, widths: [1, 2]), redistribute: true))
        precondition(model.stagingSlots == slots, "A divider drag must not reassign cards")
        try await step(model)
        let before = model.configurationWriteCount
        let more = HubStagingColumns(count: 3)
        let automatic = slots.map { HubStagingSlot(id: $0.id) }
        precondition(model.setStagingColumns(more, redistribute: true))
        precondition(model.configurationWriteCount == before + 1 && model.stagingSlots == automatic)
        precondition(model.visibleEntries.map(\.url) == [files[1], files[0]])
        try await step(model)
        precondition(model.stagingColumns == split && model.stagingSlots == slots,
                     "A single undo restores both the old widths and the exact position of every card")
        try await step(model, redo: true)
        precondition(model.stagingColumns == more && model.stagingSlots == automatic)
        try await step(model)
        precondition(model.setStagingColumns(.init()) && model.stagingWorkspace?.stagingColumns == nil)
        precondition(model.stagingSlots == slots)
        try await step(model)

        var payload = try JSONSerialization.jsonObject(with: Data(contentsOf: storage)) as! [String: Any]
        var workspaces = payload["workspaces"] as! [[String: Any]]
        let index = workspaces.firstIndex { $0["stagingColumns"] != nil }!
        for invalid in [HubStagingColumns(count: 7), .init(widths: [0, 1]), .init(widths: [1])] {
            workspaces[index]["stagingColumns"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(invalid))
            payload["workspaces"] = workspaces
            do {
                try model.importConfiguration(data: JSONSerialization.data(withJSONObject: payload))
                preconditionFailure("Invalid column preferences must not replace the current board")
            } catch HubFileError.corruptConfig {}
            precondition(model.stagingColumns == split && model.stagingSlots == slots)
        }
        print("PASS: column count and relative widths persist, reject unsafe inputs and undo redistribution atomically")
    }

    @MainActor private static func legacyEdgeColumns(storage: URL, files: [URL]) {
        let seed = makeTestModel(storageURL: storage)
        seed.openStagingWorkspace()
        let first = seed.createStagingGroup(named: "First", urls: [files[0]])!
        let second = seed.createStagingGroup(named: "Second", urls: [files[1]])!
        let index = seed.workspaces.firstIndex { $0.id == seed.stagingWorkspace?.id }!
        let ids: [UUID?] = [second, nil, first]
        func slots(_ positions: [Int?]) -> [HubStagingSlot] {
            zip(ids, positions).map { HubStagingSlot(id: $0.0, column: $0.1) }
        }
        // Seed the stored workspace directly, independent of current drag rules.
        func reopen(_ positions: [Int?], _ columns: HubStagingColumns) -> HubModel {
            var workspace = seed.workspaces[index]
            workspace.stagingSlots = slots(positions)
            workspace.stagingColumns = columns
            seed.workspaces[index] = workspace
            return makeTestModel(storageURL: storage)
        }
        let left = reopen([1, 2, 2], .init(count: 3, widths: [360, 352, 368]))
        precondition(left.stagingColumns == .init(count: 2, widths: [352, 368]))
        precondition(left.stagingSlots == slots([0, 1, 1]) && left.visibleEntries.map(\.url) == [files[1], files[0]])
        precondition(!left.canUndoFileDrop && !left.canRedoFileOperation)
        let again = makeTestModel(storageURL: storage)
        precondition(again.stagingSlots == left.stagingSlots && again.stagingColumns == left.stagingColumns)
        let right = reopen([0, 1, 0], .init(count: 3))
        precondition(right.stagingColumns == .init(count: 2) && right.stagingSlots == slots([0, 1, 0]))

        func unchanged(_ positions: [Int?], _ columns: HubStagingColumns) {
            let board = reopen(positions, columns)
            precondition(board.stagingColumns == columns && board.stagingSlots == slots(positions))
        }
        unchanged([nil, nil, nil], .init(count: 3))
        unchanged([1, nil, 2], .init(count: 3))
        unchanged([1, 2, 3], .init(count: 3))
        let middle = reopen([0, 2, 2], .init(count: 3, widths: [0.25, 0.5, 0.25]))
        precondition(middle.stagingSlots == slots([0, 1, 1]))
        precondition(middle.stagingColumns == .init(count: 2, widths: [0.25, 0.25]))
        let single = reopen([1, 1, 1], .init(count: 3))
        precondition(single.stagingSlots == slots([0, 0, 0]) && single.stagingColumns.count == 1)
        let auto = reopen([1, 2, 2], .init(count: 3, automaticBaseCount: 2))
        precondition(auto.stagingColumns.count == nil && auto.stagingSlots == slots([0, 1, 1]))
        print("PASS: empty tracks compact while retaining occupied widths and order")
    }

    @MainActor private static func cardRows(storage: URL, files: [URL]) async throws {
        let model = makeTestModel(storageURL: storage)
        model.openStagingWorkspace()
        precondition(model.stageFiles(files))
        let a = model.createStagingGroup(named: "A", urls: [files[0], files[2], files[3]])!
        let b = model.createStagingGroup(named: "B", urls: [files[1]])!
        precondition(!model.reorderStagingRows([files[1]], in: a, before: nil))
        precondition(model.reorderStagingRows([files[3], files[2]], in: a, before: files[0]))
        let order = [files[2], files[1], files[3], files[0]]
        precondition(model.stagedURLs == order)
        try await step(model)
        precondition(model.stagedURLs == files)
        try await step(model, redo: true)
        precondition(model.stagedURLs == order)
        let slots: [HubStagingSlot] = [.init(id: a, column: 0), .init(id: b, column: 1), .init(id: nil, column: 2)]
        precondition(model.arrangeStagingCards(slots, columns: .init(count: 3, widths: [2, 3, 4])))
        model.removeStagingGroup(b)
        precondition(model.stagingColumns == .init(count: 2, widths: [2, 4]))
        model.removeStagingGroup(a)
        precondition(model.stagingColumns == .init() && model.stagingSlots == [.init(id: nil)])
        try await step(model)
        precondition(model.stagingColumns == .init(count: 2, widths: [2, 4]))
        try await step(model, redo: true)
        precondition(model.stagingColumns == .init() && model.stagedURLs == order)
        let index = model.workspaces.firstIndex { $0.id == model.stagingWorkspace?.id }!
        var broken = model.workspaces[index]
        broken.stagingColumns = .init(count: 2, widths: [0.42, 0.58])
        broken.stagingSlots = [.init(id: nil, column: 1)]
        model.workspaces[index] = broken
        let recovered = makeTestModel(storageURL: storage)
        precondition(recovered.stagingColumns == .init() && recovered.stagingSlots == [.init(id: nil)])
        precondition(recovered.stagedURLs == order)
        print("PASS: card row ordering, dissolution, undo, redo and single card recovery")
    }

    @MainActor private static func importGuards(_ storage: URL, model: HubModel, moved: URL) throws {
        model.save()
        var payload = try JSONSerialization.jsonObject(with: Data(contentsOf: storage)) as! [String: Any]
        var workspaces = payload["workspaces"] as! [[String: Any]]
        let index = workspaces.firstIndex { $0["stagingGroups"] != nil }!
        var groups = workspaces[index]["stagingGroups"] as! [[String: Any]]
        let original = model.stagingGroups
        workspaces[index]["stagingGroups"] = [groups[0], groups[0]]
        payload["workspaces"] = workspaces
        do {
            try model.importConfiguration(data: JSONSerialization.data(withJSONObject: payload))
            preconditionFailure("Duplicate card identities cannot be rendered safely")
        } catch HubFileError.corruptConfig {}
        precondition(model.stagingGroups == original)
        let missing = storage.deletingLastPathComponent().appendingPathComponent("not-on-shelf.txt").path
        groups[1]["paths"] = [moved.path, missing]
        workspaces[index]["stagingGroups"] = groups
        payload["workspaces"] = workspaces
        try model.importConfiguration(data: JSONSerialization.data(withJSONObject: payload))
        precondition(model.stagingGroups.last?.paths.isEmpty == true, "Stale membership cannot introduce a file or duplicate it across cards")
        precondition(model.renameStagingGroup(original[0].id, to: "Changed"))
        model.workspaces[index].stagingGroups?[0].name = "Concurrent edit"
        precondition(model.undoLastFileDrop() && model.errorMessage != nil && model.stagingGroups.first?.name == "Concurrent edit",
                     "A stale undo must never replace newer card metadata")
        print("PASS: malformed card identities, stale paths and conflicting undo snapshots are handled safely")
    }

    @MainActor private static func stagingTabs(storage: URL, files: [URL]) async throws {
        let model = makeTestModel(storageURL: storage)
        model.openStagingWorkspace()
        let pinned = model.stagingWorkspace!.id
        let fixedGroup = model.createStagingGroup(named: "Shared", urls: [files[0]])!
        let a = model.addStagingTab(named: " A ")!
        precondition(model.isStagingRoot && model.stagedURLs.isEmpty && a.name == "A")
        let group = model.createStagingGroup(named: "Shared", urls: [files[0], files[1]])!
        let layout = HubStagingColumns(count: 2, widths: [3, 2])
        precondition(model.setStagingColumns(layout))
        let b = model.addStagingTab(named: "B")!
        precondition(model.currentShelf?.id == b.id && model.stagingColumns != layout && model.stagingGroups.isEmpty)
        precondition(model.stagingGroupID(for: files[0]) == nil)
        precondition(model.stageFiles([files[0]]))
        precondition(model.stageOnFixedShelf([files[2]]))
        precondition(model.fixedStagedURLs == [files[0], files[2]] && model.stagedURLs == [files[0]])
        precondition(model.stageFiles([files[3]], in: group, on: a.id))
        precondition(model.acceptFileDrop([files[2]], workspaceID: a.id, directory: nil, copy: false))
        precondition(model.createDroppedCard([files[2]], on: a.id))
        precondition(model.stagedURLs == [files[0]] && model.selectedWorkspaceID == b.id)
        model.setStagingEnabled(false)
        precondition(model.selectedWorkspaceID == b.id && model.stageFiles([files[1]]))
        precondition(!model.stageOnFixedShelf([files[1]]))
        model.selectWorkspace(a.id)
        precondition(model.stagingGroups.count == 2 && model.stagingGroupID(for: files[3]) == group)
        precondition(model.stagingColumns == layout && !model.isFixedStagingSelected)
        precondition(model.setStagingColumns(.init(count: 1)))
        model.selectWorkspace(b.id)
        try await step(model)
        precondition(model.workspaces.first { $0.id == a.id }?.stagingColumns == layout)
        var edit = a
        edit.name = "Design"
        edit.symbol = "heart"
        model.updateWorkspace(edit)
        model.setWorkspaceIconOnly(id: a.id, enabled: true)
        model.reorderWorkspace(b.id, before: a.id)
        model.save()
        let restored = makeTestModel(storageURL: storage)
        let tabs = restored.tabWorkspaces.filter(\.isStagingTab)
        precondition(tabs.map(\.id) == [b.id, a.id] && tabs[1].name == "Design" && tabs[1].iconOnly == true)
        restored.selectWorkspace(a.id)
        precondition(restored.stagingColumns == layout && restored.stagingGroupID(for: files[0]) == group)
        restored.removeWorkspace(a.id)
        precondition(!restored.stageFiles([files[3]], in: nil, on: a.id))
        try await step(restored)
        precondition(restored.selectedWorkspaceID == a.id && restored.stagingGroupID(for: files[0]) == group)
        restored.setStagingEnabled(true)
        restored.openStagingWorkspace()
        precondition(restored.isFixedStagingSelected && restored.stagingWorkspace?.id == pinned)
        precondition(restored.stagingGroupID(for: files[0]) == fixedGroup)
        restored.selectWorkspace(b.id)
        restored.clearFixedShelf()
        precondition(restored.fixedStagedURLs.isEmpty && restored.stagedURLs == [files[0], files[1]])
        let destination = storage.deletingLastPathComponent().appendingPathComponent("Export", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let copied = try await restored.transferStagedFiles([files[0]], to: destination, copy: true, from: a.id)
        precondition(copied.count == 1 && restored.stagedURLs == [files[0], files[1]])
        restored.selectWorkspace(a.id)
        precondition(restored.stagingGroupID(for: files[0]) == group && restored.stagedURLs.contains(files[1]))
        precondition(restored.stagingColumns == layout && restored.currentShelf?.retainsStagedFiles == true)
        try await step(restored)
        precondition(!FileManager.default.fileExists(atPath: copied[0].path) && restored.stagingGroupID(for: files[0]) == group)
        precondition(files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    }

    @MainActor private static func projectLifecycle(storage: URL, files: [URL]) async throws {
        let model = makeTestModel(storageURL: storage)
        let root = storage.deletingLastPathComponent()
        let source = root.appendingPathComponent("Project.txt")
        try Data("project".utf8).write(to: source)
        let destination = root.appendingPathComponent("Project export", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        model.openStagingWorkspace()
        let fixed = model.stagingWorkspace!
        precondition(!fixed.retainsStagedFiles && !model.setProjectRetainsFiles(fixed.id, enabled: true))
        precondition(!model.setProjectArchived(fixed.id, archived: true) && !model.convertCollectionToProject(fixed.id))
        if let favorite = model.favoriteWorkspace { precondition(!model.convertCollectionToProject(favorite.id)) }
        let collection = model.addWorkspace(name: "Notes", symbol: "pencil", mode: .references, urls: [source, files[1]])!
        precondition(!model.setProjectArchived(collection.id, archived: true))
        precondition(model.convertCollectionToProject(collection.id) && model.isStagingRoot)
        precondition(model.stagedURLs == [source, files[1]] && model.currentShelf?.retainsStagedFiles == true)
        let editor = model.currentShelf!
        try await step(model)
        model.updateWorkspace(editor)
        precondition(model.selectedWorkspace == collection && !model.isStagingRoot)
        try await step(model, redo: true)
        precondition(model.currentShelf?.symbol == collection.symbol && !model.convertCollectionToProject(collection.id))
        let id = collection.id
        let group = model.createStagingGroup(named: "Notes", urls: [source])!
        let layout = HubStagingColumns(count: 2, widths: [3, 2])
        precondition(model.setStagingColumns(layout))
        let second = model.addStagingTab(named: "Second")!
        let shared = model.createStagingGroup(named: "Shared", urls: [source])!
        let order = model.tabWorkspaces.map(\.id)
        model.selectWorkspace(id)
        precondition(model.setProjectArchived(id, archived: true))
        precondition(model.selectedWorkspaceID == second.id && !model.tabWorkspaces.contains { $0.id == id })
        try await step(model)
        precondition(model.selectedWorkspaceID == id && model.archivedProjects.isEmpty)
        try await step(model, redo: true)
        model.save()

        let reopened = makeTestModel(storageURL: storage)
        let archived = reopened.archivedProjects.first!
        precondition(archived.id == id && archived.stagingColumns == layout && archived.retainsStagedFiles)
        reopened.selectWorkspace(id)
        precondition(reopened.selectedWorkspaceID == second.id && !reopened.setProjectRetainsFiles(id, enabled: false))
        precondition(!reopened.acceptFileDrop([files[2]], workspaceID: id, directory: nil, copy: false))
        precondition(!reopened.stageFiles([files[2]], in: group, on: id) && !reopened.createDroppedCard([files[2]], on: id))
        reopened.removeStagedFiles([source], from: id)
        reopened.setWorkspaceIconOnly(id: id, enabled: true)
        reopened.removeWorkspace(id)
        let blocked = try await reopened.transferStagedFiles([source], to: destination, copy: false, from: id)
        precondition(blocked.isEmpty && reopened.archivedProjects == [archived])
        let moved = try await reopened.transferStagedFiles([source], to: destination, copy: false)
        precondition(moved.count == 1 && reopened.stagingGroupID(for: moved[0]) == shared)
        precondition(reopened.archivedProjects.first?.referencePaths == [moved[0].path, files[1].path])
        try await step(reopened)
        precondition(reopened.stagingGroupID(for: source) == shared && reopened.archivedProjects == [archived])
        try await step(reopened, redo: true)
        precondition(reopened.setProjectArchived(id, archived: false))
        precondition(reopened.selectedWorkspaceID == id && reopened.tabWorkspaces.map(\.id) == order)
        precondition(reopened.stagingGroupID(for: moved[0]) == group && reopened.stagingColumns == layout)
        reopened.removeStagedFiles(moved)
        precondition(reopened.stagingGroups.isEmpty && FileManager.default.fileExists(atPath: moved[0].path))
        try await step(reopened)
        reopened.settings.removeEmptyStagingGroups = false
        reopened.removeStagedFiles(moved)
        precondition(reopened.stagingGroups.first?.id == group && reopened.stagingGroups.first?.paths.isEmpty == true)
        print("PASS: project conversion, archive visibility, stale actions, linked moves, restore and explicit removal")
    }

    @MainActor private static func legacyProjects(storage: URL, files: [URL]) async throws {
        let model = makeTestModel(storageURL: storage)
        model.openStagingWorkspace()
        let pinned = model.stagingWorkspace!.id
        let id = model.addStagingTab(named: "Legacy")!.id
        let group = model.createStagingGroup(named: "Legacy", urls: [files[0]])!
        model.save()
        var payload = try JSONSerialization.jsonObject(with: Data(contentsOf: storage)) as! [String: Any]
        var records = payload["workspaces"] as! [[String: Any]]
        let tabIndex = records.firstIndex { $0["id"] as? String == id.uuidString }!
        let pinnedIndex = records.firstIndex { $0["id"] as? String == pinned.uuidString }!
        records[tabIndex]["retainAfterTransfer"] = nil
        payload["workspaces"] = records
        try model.importConfiguration(data: JSONSerialization.data(withJSONObject: payload))
        precondition(model.currentShelf?.retainsStagedFiles == false && model.archivedProjects.isEmpty)
        for key in ["projectArchived", "retainAfterTransfer"] {
            var corrupt = records
            corrupt[pinnedIndex][key] = true
            payload["workspaces"] = corrupt
            do {
                try model.importConfiguration(data: JSONSerialization.data(withJSONObject: payload))
                preconditionFailure("Pinned tray must reject project-only options")
            } catch HubFileError.corruptConfig {}
        }
        let destination = storage.deletingLastPathComponent().appendingPathComponent("Legacy export", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let copied = try await model.transferStagedFiles([files[0]], to: destination, copy: true)
        precondition(copied.count == 1 && model.stagedURLs.isEmpty && model.stagingGroups.isEmpty)
        try await step(model)
        precondition(model.stagingGroupID(for: files[0]) == group)
        precondition(model.setProjectRetainsFiles(id, enabled: true))
        try await step(model)
        precondition(model.currentShelf?.retainsStagedFiles == false)
        try await step(model, redo: true)
        model.save()
        let restored = makeTestModel(storageURL: storage)
        precondition(restored.currentShelf?.retainsStagedFiles == true && restored.stagingGroupID(for: files[0]) == group)
        precondition(restored.setProjectRetainsFiles(id, enabled: false))
        precondition(restored.currentShelf?.retainsStagedFiles == false)
        print("PASS: old tray transfer behavior, opt-in, undo/redo, persisted project policy and malformed configuration")
    }

    @MainActor private static func step(_ model: HubModel, redo: Bool = false) async throws {
        precondition(redo ? model.redoLastFileOperation() : model.undoLastFileDrop())
        try await settle(model)
    }
    @MainActor private static func settle(_ model: HubModel) async throws {
        let deadline = Date().addingTimeInterval(10)
        while model.historyBusy && Date() < deadline { try await Task.sleep(nanoseconds: 5_000_000) }
        precondition(!model.historyBusy && model.errorMessage == nil, model.errorMessage ?? "File operation timed out")
    }
}
