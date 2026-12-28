import AppKit
import SwiftUI

struct HubStagingGroupEdit: Identifiable {
    let id = UUID()
    let workspaceID: UUID?
    var group: HubStagingGroup? = nil
    var urls: [URL] = []

    // Native menu actions run on the next turn. The same URL may be on two boards.
    @MainActor func isCurrent(in model: HubModel) -> Bool {
        guard let workspaceID, model.selectedWorkspaceID == workspaceID, model.isStagingRoot,
              !model.stagingTransferInProgress else { return false }
        if let group, !model.stagingGroups.contains(where: { $0.id == group.id }) { return false }
        return urls.isEmpty || Set(model.visibleEntries.lazy.map(\.url)).isSuperset(of: urls)
    }
}

@MainActor
struct HubStagingGroupEditor: View {
    @ObservedObject var model: HubModel
    let edit: HubStagingGroupEdit
    let onSave: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @FocusState private var focused: Bool

    private var title: String { edit.group == nil ? L("新建分组") : L("重命名分组") }
    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var validation: String? {
        trimmed.isEmpty ? nil : model.stagingGroupNameIssue(trimmed, excluding: edit.group?.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: "rectangle.stack").font(.headline)
            TextField(L("分组名称"), text: $name).textFieldStyle(.roundedBorder).focused($focused)
            if let validation {
                Text(validation).foregroundStyle(.orange).font(.callout)
            } else if !edit.urls.isEmpty {
                Text(L("将所选的 \(edit.urls.count) 项归入新分组，原文件保留在原位置。"))
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button(L("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(edit.group == nil ? L("创建") : L("保存"), action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty || validation != nil || model.stagingTransferInProgress)
            }
        }
        .padding(20).frame(width: 340)
        .onAppear { name = edit.group?.name ?? ""; focused = true }
    }

    private func save() {
        guard edit.isCurrent(in: model), !trimmed.isEmpty, validation == nil else { return }
        if let group = edit.group {
            guard model.renameStagingGroup(group.id, to: trimmed) else { return }
            onSave(group.id)
        } else {
            guard let id = model.createStagingGroup(named: trimmed, urls: edit.urls) else { return }
            if edit.urls.isEmpty {
                model.search = ""
                model.setColorLabelFilter(nil)
                model.setFileTypeFilter(nil)
            }
            onSave(id)
        }
        dismiss()
    }
}

/// Buttons do not participate in the blank-space rubber band. File rows keep
/// the normal native selection/drag bridge and the same menu as the browser.
private struct StagingSelectionRegion {
    var items: [URL: Anchor<CGRect>] = [:]
    var controls: [Anchor<CGRect>] = []
    var clips: [URL: Anchor<CGRect>] = [:]
}

private struct StagingSelectionKey: PreferenceKey {
    static var defaultValue = StagingSelectionRegion()
    static func reduce(value: inout StagingSelectionRegion, nextValue: () -> StagingSelectionRegion) {
        let next = nextValue()
        value.items.merge(next.items, uniquingKeysWith: { _, new in new })
        value.controls += next.controls
        value.clips.merge(next.clips, uniquingKeysWith: { _, new in new })
    }
}

private extension View {
    func stagingControl() -> some View {
        anchorPreference(key: StagingSelectionKey.self, value: .bounds) { StagingSelectionRegion(controls: [$0]) }
    }
}

/// Fade the fill only. Keep the AppKit drag source, click target and text
/// layout at their actual positions even during quick pointer sweeps.
struct HubStagingRowFeedback: ViewModifier {
    let selected: Bool
    @Environment(\.hubInterfaceMotion) private var motion
    @State private var hovered = false

    func body(content: Content) -> some View {
        content.background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(hovered ? 0.055 : 0))
                .animation(motion.feedback, value: hovered)
                .animation(motion.feedback, value: selected)
                .allowsHitTesting(false)
        }
        .onHover { hovered = $0 }
    }
}

/// Preserve the order and identity of the card views while placing each one
/// under the shortest column. Use measured heights, including the disclosure,
/// so a tall neighbour never reserves empty space under a shorter card.
private struct StagingColumn: LayoutValueKey {
    static let defaultValue: Int? = nil
}

enum HubStagingSpace: Hashable { case browser }

private struct StagingEdgeHighlight: View {
    let destination: Int
    let movesColumn: Bool
    let tracks: HubStagingTracks
    let height: CGFloat

    var body: some View {
        let column = min(destination, tracks.count - 1)
        let outline = RoundedRectangle(cornerRadius: 15, style: .continuous)
        outline.fill(Color.accentColor.opacity(0.075))
            .overlay(outline.strokeBorder(Color.accentColor.opacity(0.85),
                style: StrokeStyle(lineWidth: 1.25, lineCap: .round, dash: [5, 5])))
            .overlay(alignment: .bottom) {
                Label(movesColumn ? L("松开移动此列") : L("松开新增一列"),
                      systemImage: movesColumn ? "arrow.left.and.right" : "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Color.accentColor, in: Capsule())
                    .shadow(color: .black.opacity(0.16), radius: 5, y: 2)
                    .padding(.bottom, 12)
            }
            .frame(width: tracks.widths[column] + 8, height: max(0, height - 6))
            .offset(x: HubStagingPlacement.inset + tracks.offsets[column] - 4, y: 1)
            .allowsHitTesting(false)
    }
}

private struct HubStagingCardLayout: Layout {
    let preference: HubStagingColumns
    let gap = HubStagingTracks.gap

    // Reuse the measurement pass for placement. SwiftUI invalidates the
    // cache on subview changes, including disclosure and thumbnail sizing.
    struct Cache {
        var width: CGFloat = -1
        var preference: HubStagingColumns?
        var frames: [CGRect] = []
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    private func arrange(width: CGFloat, subviews: Subviews) -> (frames: [CGRect], height: CGFloat) {
        let tracks = HubStagingTracks(width: width, cards: subviews.count, preference: preference)
        var bottoms = Array(repeating: CGFloat.zero, count: tracks.count)
        var frames = [CGRect]()
        for view in subviews {
            let preferred = view[StagingColumn.self].flatMap { bottoms.indices.contains($0) ? $0 : nil }
            let column = preferred ?? bottoms.indices.min { bottoms[$0] < bottoms[$1] } ?? 0
            let columnWidth = tracks.widths[column]
            let height = view.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height
            let frame = CGRect(x: tracks.offsets[column], y: bottoms[column],
                               width: columnWidth, height: height)
            frames.append(frame)
            bottoms[column] = frame.maxY + gap
        }
        return (frames, max(0, (bottoms.max() ?? 0) - gap))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? 268
        let layout = arrange(width: width, subviews: subviews)
        cache = Cache(width: width, preference: preference, frames: layout.frames)
        return CGSize(width: width, height: layout.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let frames = cache.width == bounds.width && cache.preference == preference && cache.frames.count == subviews.count
            ? cache.frames : arrange(width: bounds.width, subviews: subviews).frames
        for (view, frame) in zip(subviews, frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       anchor: .topLeading, proposal: ProposedViewSize(width: frame.width, height: nil))
        }
    }
}

extension HubModel {
    var stagingTileHeight: CGFloat { settings.iconSize + max(32, ceil(settings.fontSize * 2.6)) + 15 }
}

struct HubStagingReveal: Equatable {
    let workspace: UUID?
    let group: UUID?
}

/// Temporary presentation state. Folding must not change saved column
/// assignments, custom heights, the selection or the file undo history.
struct HubStagingFolds {
    private(set) var groups = Set<UUID?>()
    private var tracks = 0
    private var slots: [HubStagingSlot] = []
    private var automatic: [UUID?: Int] = [:]

    func columns(for order: [HubStagingSlot], count: Int) -> [UUID?: Int] {
        count == tracks && order == slots ? automatic : [:]
    }

    mutating func toggle(_ group: UUID?, placement: HubStagingPlacement?) {
        if groups.remove(group) != nil {
            if groups.isEmpty { self = .init() }
            return
        }
        // Keep the next automatic card in its own column. Only cards
        // below this header should move when its files are hidden.
        if let placement {
            let layout = placement.tracks
            tracks = layout.count
            slots = placement.slots
            automatic = placement.cards.mapValues {
                layout.column(at: $0.midX - placement.viewport.minX - HubStagingPlacement.inset)
            }
        }
        groups.insert(group)
    }
}

@MainActor
struct HubStagingBoard<Row: View>: View {
    @ObservedObject var model: HubModel
    @Binding var edit: HubStagingGroupEdit?
    @Binding var reveal: HubStagingReveal?
    @Binding var folds: [UUID: HubStagingFolds]
    @State private var filteredFolds = HubStagingFolds()
    let filtered: Bool
    @ObservedObject var surface: HubStagingSurface
    @State private var boardWidth: CGFloat = 0
    let receive: (UUID?, [NSItemProvider]) -> Bool
    let row: (FileEntry) -> Row
    let lightweight: Bool
    let quickLook: (URL) -> Void
    @Environment(\.hubInterfaceMotion) private var motion

    private var currentFolds: HubStagingFolds {
        filtered ? filteredFolds : model.selectedWorkspaceID.flatMap { folds[$0] } ?? .init()
    }

    private func toggle(_ id: UUID?) {
        guard let workspace = model.selectedWorkspaceID, model.stagingCardsActive,
              !model.stagingTransferInProgress, model.stagingSlots.contains(where: { $0.id == id }) else { return }
        var next = currentFolds
        next.toggle(id, placement: surface.placement)
        if filtered { filteredFolds = next }
        else { folds[workspace] = next.groups.isEmpty ? nil : next }
    }

    var body: some View {
        let folded = currentFolds
        let buckets = model.visibleStagingBuckets
        let groups = Dictionary(uniqueKeysWithValues: model.stagingGroups.enumerated().map { ($0.element.id, $0) })
        let slots = model.stagingSlots
        let edge = surface.edgePreview
        // Preview only the proposed track. Rebuilding row and preview panes
        // while crossing the edge interrupts the drag and resets inner scrolling.
        let visibleSlots = surface.resizingSlots ?? slots
        let preference = surface.preview ?? model.stagingColumns
        // Pinned grid cards know their destination width before the old
        // geometry callback fires. Avoid laying out the old grid at a new width.
        let count = filtered ? buckets.values.lazy.filter { !$0.isEmpty }.count : visibleSlots.count
        let tracks = HubStagingTracks(width: boardWidth, cards: count, preference: preference)
        let columns = folded.columns(for: visibleSlots, count: tracks.count)
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: model.settings.showScrollbar) {
                HubStagingCardLayout(preference: preference) {
                    ForEach(visibleSlots, id: \.id) { slot in
                        if !filtered || buckets[slot.id]?.isEmpty == false {
                            let group = slot.id.flatMap { groups[$0] }
                            let column = (filtered ? nil : slot.column) ?? columns[slot.id]
                            let width = column.flatMap { tracks.widths.indices.contains($0) ? tracks.widths[$0] : nil }
                            card(group?.element, entries: buckets[slot.id] ?? [], position: group?.offset,
                                 gridWidth: filtered || boardWidth == 0 ? nil : width,
                                 collapsed: folded.groups.contains(slot.id))
                                .id(slot.id)
                                .layoutValue(key: StagingColumn.self, value: column)
                        }
                    }
                }
                .background(GeometryReader { geometry in
                    Color.clear.onAppear { boardWidth = geometry.size.width }
                        .onChange(of: geometry.size.width) { boardWidth = $0 }
                })
                .animation(motion.selection, value: preference.count)
                .animation(motion.selection, value: slots)
                .animation(motion.selection, value: folded.groups)
                .animation(motion.selection, value: model.activeFileView)
                .animation(motion.selection, value: buckets.mapValues(\.count))
                .animation(nil, value: motion.enabled)
                // Keep an accessible drop area even when both columns are full.
                .padding(.horizontal, HubStagingPlacement.inset).padding(.top, 5).padding(.bottom, 62)
                .background(HubStagingScrollProbe(surface: surface, region: .content).allowsHitTesting(false))
            }
            .overlayPreferenceValue(StagingSelectionKey.self) { region in
                GeometryReader { geometry in
                    HubMarqueeSelectionBridge(context: .init(workspaceID: model.selectedWorkspaceID, directory: nil),
                        frames: region.items.reduce(into: [:]) { result, pair in
                            let frame = geometry[pair.value]
                            let visible = region.clips[pair.key].map { frame.intersection(geometry[$0]) } ?? frame
                            if !visible.isEmpty { result[pair.key] = visible }
                        }, selection: model.selectedIDs,
                        setSelection: { model.selectedIDs = $0 }, excludedFrames: region.controls.map { geometry[$0] })
                }
            }
            .overlayPreferenceValue(HubFileDropRegionKey.self) { regions in
                GeometryReader { geometry in
                    let frames = regions.reduce(into: [UUID?: CGRect]()) { result, pair in
                        if case .stagingGroup(let id) = pair.key { result[id] = geometry[pair.value] }
                    }
                    let placement = HubStagingPlacement(viewport: CGRect(origin: .zero, size: geometry.size),
                        cards: frames, slots: slots, preference: preference)
                    HubStagingCardDragBridge(model: model, placement: placement, surface: surface, filtered: filtered,
                        grid: model.activeFileView == .grid ? HubStagingGridFrames(regions, in: geometry) : nil,
                        toolbarHeight: geometry.frame(in: .named(HubStagingSpace.browser)).minY, toggle: toggle)
                    HubStagingColumnDividers(model: model, surface: surface, tracks: placement.tracks)
                    ZStack(alignment: .topLeading) {
                        if let edge {
                            StagingEdgeHighlight(destination: edge.destination, movesColumn: edge.movesColumn,
                                                 tracks: HubStagingTracks(width: geometry.size.width - 2 * HubStagingPlacement.inset,
                                                                          cards: edge.slots.count, preference: edge.columns),
                                                 height: geometry.size.height)
                                .transition(.opacity)
                        }
                    }
                    .allowsHitTesting(false)
                    .animation(motion.feedback, value: edge?.edge)
                }
            }
            // Matches start expanded without overwriting the normal board.
            .onChange(of: model.search) { _ in filteredFolds = .init() }
            .onChange(of: model.fileTypeFilter) { _ in filteredFolds = .init() }
            .onChange(of: model.colorLabelFilter) { _ in filteredFolds = .init() }
            .task(id: reveal) {
                guard let target = reveal, target.workspace == model.selectedWorkspaceID else { return }
                if currentFolds.groups.contains(target.group) { toggle(target.group) }
                await Task.yield()
                guard !Task.isCancelled else { return }
                withAnimation(motion.selection) { proxy.scrollTo(target.group, anchor: .center) }
                reveal = nil
            }
        }
    }

    private func card(_ group: HubStagingGroup?, entries: [FileEntry], position: Int?, gridWidth: CGFloat?, collapsed: Bool) -> some View {
        HubStagingCard(model: model, surface: surface,
                       group: group, position: position, gridWidth: gridWidth, entries: entries,
                       selection: model.cardSelection(group?.id), filtered: filtered,
                       collapsed: collapsed, toggle: { toggle(group?.id) },
                       edit: $edit, receive: receive, row: row, lightweight: lightweight, quickLook: quickLook)
    }
}

enum HubStagingHeaderMetrics {
    static let stackWidth: CGFloat = 34
    static let height: CGFloat = 38
    static let controlsWidth: CGFloat = 70
    static let disclosureThreshold: CGFloat = 208
    static let dragHintThreshold: CGFloat = 264
}

@MainActor
private struct HubStagingCard<Row: View>: View {
    @ObservedObject var model: HubModel
    let surface: HubStagingSurface
    @State private var liveHeight: CGFloat?
    private var customHeight: CGFloat? { liveHeight ?? model.stagingColumns.height(for: group?.id) }
    let group: HubStagingGroup?
    let position: Int?
    let gridWidth: CGFloat?
    let entries: [FileEntry]
    let selection: HubModel.CardSelection
    let filtered: Bool
    let collapsed: Bool
    let toggle: () -> Void
    @Binding var edit: HubStagingGroupEdit?
    let receive: (UUID?, [NSItemProvider]) -> Bool
    let row: (FileEntry) -> Row
    let lightweight: Bool
    let quickLook: (URL) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.hubInterfaceMotion) private var motion
    @State private var dropSize: CGSize = .zero
    @State private var targeted = false
    @State private var hovered = false
    @State private var confirmDissolve = false

    private var title: String { group?.name ?? L("未分组") }
    private var tint: Color {
        guard let group else { return .secondary }
        if let color = group.color.flatMap(HubFinderLabel.init(rawValue:)) { return Color(nsColor: color.color) }
        let palette: [Color] = [.blue, .teal, .orange, .purple, .pink, .indigo]
        return palette[max(0, group.paletteIndex ?? position ?? 0) % palette.count]
    }
    private var gridColumns: Int {
        max(1, Int(((gridWidth ?? dropSize.width) - 8) / max(84, model.settings.iconSize + 44)))
    }
    private var previewCount: Int { model.activeFileView == .grid ? gridColumns * 2 : 4 }
    private var previewHeight: CGFloat { model.activeFileView == .grid ? model.stagingTileHeight * 2 + 4 : 123 }

    // Header, divider, row padding and bottom grip.
    private var paneHeight: CGFloat { customHeight.map { $0 - 57 } ?? previewHeight }

    private var cells: some View {
        ForEach(entries) { entry in
            row(entry)
                .transition(.opacity)
                .anchorPreference(key: StagingSelectionKey.self, value: .bounds) {
                    StagingSelectionRegion(items: [entry.url: $0])
                }
        }
    }

    @ViewBuilder private var fileRows: some View {
        if model.activeFileView == .grid {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: gridColumns), spacing: 4) { cells }
        } else {
            LazyVStack(spacing: 1) { cells }
        }
    }

    private var previewPane: some View {
        let width = min(240, max(62, (gridWidth ?? dropSize.width) * 0.38))
        let iconSize = min(76, width - 16, max(16, paneHeight - 44))
        return VStack(spacing: 6) {
            if let entry = selection.first {
                Button { quickLook(entry.url) } label: {
                    HubFileIcon(entry: entry, size: 76, allowsThumbnail: !model.isCloudPlaceholder(entry),
                                lightweight: lightweight)
                        .scaleEffect(iconSize / 76)
                        .frame(width: iconSize, height: iconSize)
                }.buttonStyle(.plain).disabled(!entry.exists || model.isCloudPlaceholder(entry))
                    .help(L("在独立窗口快速查看"))
                Text(entry.name).font(.system(size: 11, weight: .medium)).truncationMode(.middle).lineLimit(1)
                Text(entry.isDirectory ? entry.kind : entry.sizeText).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            } else {
                Image(systemName: "doc.text.magnifyingglass").font(.title2)
                Text(L("选择文件以预览")).font(.system(size: 10)).multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 5)
        .frame(width: width, height: paneHeight)
        .clipped()
        .foregroundStyle(.secondary)
    }

    private var compactRows: some View {
        let selected = selection.urls
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: model.settings.showScrollbar) {
                fileRows
                    .background(HubStagingScrollProbe(surface: surface, region: .stagingRows(group?.id)).allowsHitTesting(false))
            }
            .frame(height: paneHeight)
            // Moving selected files into a short card can mount this scroller
            // for the first time without changing the selection.
            .task(id: selected) {
                guard let url = selected.last, selected.count < entries.count else { return }
                await Task.yield()
                if !Task.isCancelled { proxy.scrollTo(url) }
            }
        }
        .transformAnchorPreference(key: StagingSelectionKey.self, value: .bounds) { selection, clip in
            for url in selection.items.keys { selection.clips[url] = clip }
        }
    }
    // Menu actions can run after dismissal. Use exactly the visible group
    // from the originating shelf, or cancel if that snapshot is now stale.
    // Only resolve the full batch on demand, never on layout or hover.
    private func batchURLs(in workspaceID: UUID?) -> [URL] {
        guard model.isStagingRoot, model.selectedWorkspaceID == workspaceID, !model.stagingTransferInProgress,
              let current = model.visibleStagingBuckets[group?.id],
              current.elementsEqual(entries, by: { $0.url == $1.url }) else { return [] }
        return entries.map(\.url)
    }

    private func selectBatch(in workspaceID: UUID?) {
        let urls = batchURLs(in: workspaceID)
        if !urls.isEmpty { model.selectedIDs = Set(urls) }
    }

    @ViewBuilder private var fileStack: some View {
        let icon = Image(systemName: group == nil ? "tray.fill" : "rectangle.stack.fill")
            .font(.system(size: 14)).foregroundStyle(tint)
        if let first = entries.first {
            let workspaceID = model.selectedWorkspaceID
            let hint = filtered ? L("拖出组内匹配项，点按全选") : L("拖出整组文件，点按全选")
            Button { selectBatch(in: workspaceID) } label: {
                icon.frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(HubToolbarButtonStyle())
            .frame(width: HubStagingHeaderMetrics.stackWidth, height: HubStagingHeaderMetrics.height)
            .overlay {
                HubFileDragBridge(entryURL: first.url, context: .init(workspaceID: workspaceID, directory: nil),
                    interactionEnabled: !model.stagingTransferInProgress, isFileStack: true,
                    selectedURLs: { batchURLs(in: workspaceID) },
                    folderURLsForDrag: { _ in Set(entries.lazy.filter { $0.exists && $0.canNavigate }.map(\.url)) },
                    selectEntry: {}, onClick: { _ in selectBatch(in: workspaceID) }, onOpen: {})
                    .accessibilityHidden(true)
            }
            .accessibilityLabel(title + " · " + hint)
            .help(hint)
        } else {
            icon.frame(width: HubStagingHeaderMetrics.stackWidth, height: HubStagingHeaderMetrics.height)
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(spacing: 0) {
            header
                .padding(.trailing, 10).frame(height: HubStagingHeaderMetrics.height)
                .background(tint.opacity((scheme == .dark ? 0.095 : 0.07) + (hovered ? 0.055 : 0))
                    .animation(motion.feedback, value: hovered))
                .contentShape(Rectangle())
                .contextMenu { groupCommands }
                .stagingControl()
            if !collapsed {
                bodyContent
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background {
            shape.fill(scheme == .dark ? Color.white.opacity(0.055) : Color.white.opacity(0.50))
            shape.fill(tint.opacity(0.022))
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(targeted ? Color.accentColor : hovered ? tint.opacity(0.34) : Color.primary.opacity(0.105),
                                    lineWidth: targeted ? 2 : 1)
            .animation(motion.feedback, value: hovered)
            .allowsHitTesting(false))
        .contentShape(shape)
        .onHover { hovered = $0 }
        .transformAnchorPreference(key: HubFileDropRegionKey.self, value: .bounds) {
            $0[.stagingGroup(group?.id)] = $1
        }
        .background(GeometryReader { geometry in
            // Row layouts need drop bounds only after the drag. Avoid feeding
            // each intermediate size back through another state/layout pass.
            let resizing = liveHeight != nil || surface.preview != nil
            Color.clear.onAppear { dropSize = geometry.size }
                .onChange(of: geometry.size) { size in
                    if !resizing || (model.activeFileView != .list && gridWidth == nil && size.width != dropSize.width) {
                        dropSize = size
                    }
                }
                .onChange(of: resizing) { active in if !active { dropSize = geometry.size } }
        })
        .onDrop(of: HubWorkspaceFileDropDelegate.contentTypes, delegate: HubContentFileDropDelegate(
            size: dropSize, types: HubWorkspaceFileDropDelegate.contentTypes,
            targeted: { targeted = $0 }, receive: { receive(group?.id, $0) },
            accepts: { model.stagingCardsActive && !model.stagingTransferInProgress }))
        .alert(L("解散「\(title)」？"), isPresented: $confirmDissolve) {
            Button(L("取消"), role: .cancel) {}
            Button(L("解散分组")) { if let group { model.removeStagingGroup(group.id) } }
        } message: { Text(L("组内项目将回到「未分组」，原文件保留在原位置。")) }
    }

    private var bodyContent: some View {
        VStack(spacing: 0) {
            Divider().opacity(0.45)
            if entries.isEmpty && group == nil && !model.stagingGroups.isEmpty && customHeight == nil {
                // Match the 94pt minimum so a first grip drag doesn't jump.
                Label(L("拖入文件或文件夹"), systemImage: "tray.and.arrow.down")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 49)
            } else if entries.isEmpty {
                VStack(spacing: 7) {
                    Image(systemName: "tray.and.arrow.down").font(.system(size: 21, weight: .light))
                    Text(L("拖入文件或文件夹")).font(.callout)
                }.foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: customHeight.map { $0 - 45 } ?? 84)
            } else {
                HStack(alignment: .top, spacing: 4) {
                    Group {
                        if customHeight != nil || entries.count > previewCount { compactRows }
                        else { fileRows }
                    }
                    .transformAnchorPreference(key: HubFileDropRegionKey.self, value: .bounds) { $0[.stagingRows(group?.id)] = $1 }
                    .clipped()
                    if model.activeFileView == .columns {
                        Divider().frame(height: paneHeight)
                        previewPane
                    }
                }
                .padding(6)
            }
        }
        .padding(.bottom, 6)
        .overlay(alignment: .bottom) {
            HubStagingColumnGrip(model: model, surface: surface, dividerIndex: -1, card: HubStagingSlot(id: group?.id),
                                 liveHeight: $liveHeight)
                .frame(maxWidth: .infinity).frame(height: 11)
                .padding(.horizontal, 10)
                .stagingControl()
                .help(L("拖动调整卡片高度，双击恢复自动高度"))
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            fileStack
            let selected = selection.urls.count
            HStack(spacing: 0) {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle).help(title)
                Text(selected == 0 ? "\(entries.count)" : "\(selected)/\(entries.count)")
                    .font(.system(size: 10, weight: .medium)).monospacedDigit()
                    .foregroundStyle(selected == 0 ? Color.secondary : Color.accentColor)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(selected > 0 ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.06), in: Capsule())
                    .animation(motion.feedback, value: selected > 0)
                    .fixedSize()
                    .padding(.leading, 7)
                Spacer(minLength: 7)
                let width = gridWidth ?? dropSize.width
                if width >= HubStagingHeaderMetrics.dragHintThreshold && !filtered && !model.stagingGroups.isEmpty {
                    Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                        .frame(width: 22)
                        .opacity(hovered ? 1 : 0)
                        .animation(motion.feedback, value: hovered)
                        .help(L("拖动标题调整卡片位置"))
                        .accessibilityHidden(true)
                }
                if width >= HubStagingHeaderMetrics.disclosureThreshold {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(collapsed ? 0 : 90))
                        .opacity(collapsed || hovered ? 1 : 0.55)
                        .animation(motion.feedback, value: hovered)
                        .frame(width: 22)
                        .padding(.trailing, 4)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(collapsed ? L("已收起") : L("已展开"))
            .accessibilityAction { toggle() }
            .help(collapsed ? L("展开卡片") : L("收起卡片"))
            Button { addFiles(to: .init(workspaceID: model.selectedWorkspaceID, group: group)) } label: {
                Image(systemName: "plus").frame(width: 23, height: 23).contentShape(Rectangle())
            }.buttonStyle(HubToolbarButtonStyle()).help(L("添加项目…")).accessibilityLabel(L("添加项目…"))
                .padding(.trailing, 7)
            Menu { groupCommands } label: {
                Image(systemName: "ellipsis").frame(width: 23, height: 23)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(L("分组操作")).help(L("分组操作"))
        }
        .disabled(model.stagingTransferInProgress)
    }

    @ViewBuilder private var groupCommands: some View {
        let workspaceID = model.selectedWorkspaceID
        let target = HubStagingGroupEdit(workspaceID: workspaceID, group: group)
        HubMenuButton(L("添加项目…"), systemImage: "plus") { addFiles(to: target) }
        HubMenuButton(L("粘贴到此分组"), systemImage: "doc.on.clipboard") {
            guard target.isCurrent(in: model) else { return }
            model.pasteFiles(staging: .group(group?.id))
        }.disabled(!model.canPasteFiles)
        if !entries.isEmpty {
            let busy = model.stagingTransferInProgress || model.sharingInProgress || model.fileOperationsInProgress > 0
            Divider()
            HubMenuButton(filtered ? L("选择组内匹配项") : L("全选组内项目"), systemImage: "checkmark.circle") {
                selectBatch(in: workspaceID)
            }
            HubMenuButton(filtered ? L("拷贝组内匹配项") : L("拷贝整组文件"), systemImage: "doc.on.doc") {
                model.copyFiles(batchURLs(in: workspaceID))
            }
            HubMenuButton(filtered ? L("共享组内匹配项…") : L("共享整组文件…"), systemImage: "square.and.arrow.up") {
                let urls = batchURLs(in: workspaceID)
                guard !urls.isEmpty else { return }
                NotificationCenter.default.post(name: Notification.Name("HubShare"), object: nil, userInfo: ["urls": urls])
            }.disabled(busy)
            HubMenuButton(filtered ? L("压缩组内匹配项") : L("压缩整组文件"), systemImage: "archivebox") {
                let urls = batchURLs(in: workspaceID)
                guard !urls.isEmpty else { return }
                model.performFinderAction(.compress, urls: urls)
            }.disabled(busy)
            Divider()
            HubMenuButton(filtered ? L("复制组内匹配项到…") : L("复制整组到…"), systemImage: "doc.on.doc") {
                let urls = batchURLs(in: workspaceID)
                guard !urls.isEmpty else { return }
                model.chooseStagingTransfer(copy: true, urls: urls)
            }
            HubMenuButton(filtered ? L("移动组内匹配项到…") : L("移动整组到…"), systemImage: "folder") {
                let urls = batchURLs(in: workspaceID)
                guard !urls.isEmpty else { return }
                model.chooseStagingTransfer(copy: false, urls: urls)
            }
        }
        if model.currentShelf?.stagingSlots != nil {
            Divider()
            HubMenuButton(L("自动排列"), systemImage: "rectangle.grid.2x2") { if target.isCurrent(in: model) { model.resetStagingArrangement() } }
        }
        if let group, let position {
            Divider()
            HubMenuButton(L("重命名分组…"), systemImage: "pencil") { if target.isCurrent(in: model) { edit = target } }
            Menu(L("卡片颜色")) {
                Button(L("自动选择")) { model.setStagingGroupColor(group.id, color: nil) }
                Divider()
                ForEach(HubFinderLabel.colors) { label in
                    Button { model.setStagingGroupColor(group.id, color: label.rawValue) } label: {
                        Label { Text(label.name) } icon: { Image(nsImage: label.menuIcon(selected: group.color == label.rawValue)) }
                    }
                }
            }
            HubMenuButton(L("向前移动"), systemImage: "arrow.left") {
                guard target.isCurrent(in: model) else { return }
                model.moveStagingGroup(group.id, by: -1)
            }.disabled(position == 0)
            HubMenuButton(L("向后移动"), systemImage: "arrow.right") {
                guard target.isCurrent(in: model) else { return }
                model.moveStagingGroup(group.id, by: 1)
            }.disabled(position == model.stagingGroups.count - 1)
            Divider()
            HubMenuButton(L("解散分组…"), systemImage: "rectangle.stack.badge.minus") { if target.isCurrent(in: model) { confirmDissolve = true } }
        }
    }

    private func addFiles(to target: HubStagingGroupEdit) {
        guard target.isCurrent(in: model) else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        guard HubWindowPresentation.runModal(panel) == .OK, target.isCurrent(in: model) else { return }
        if !model.stageFiles(panel.urls, in: target.group?.id, on: target.workspaceID), model.errorMessage == nil {
            model.errorMessage = L("暂存分组已不可用，请重试。")
        }
    }
}
