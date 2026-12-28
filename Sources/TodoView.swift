import AppKit
import Combine
import SwiftUI

enum HubTodoDropTarget: Equatable {
    case idle, browsing, create, task(UUID), archive, shortcut, period(HubTodoPeriod), blank(String, Int)

    var hint: String? {
        switch self {
        case .idle, .task: return nil
        case .browsing: return L("拖到空白处新建，拖到任务附加")
        case .archive: return L("停留展开已完成的待办")
        case .shortcut: return L("松开新建，或拖到下方任务附加")
        case .period(let period): return period.creationHint
        case .create: return L("松开以创建待办")
        case .blank(let name, let count):
            return count == 1 ? L("松开新建「\(name)」") : L("松开新建待办，附加 \(count) 项")
        }
    }
}

private struct HubTodoReorderRegion {
    var rows: [UUID: Anchor<CGRect>] = [:]
    var viewport: Anchor<CGRect>?
}
private struct HubTodoReorderKey: PreferenceKey {
    static var defaultValue = HubTodoReorderRegion()
    static func reduce(value: inout HubTodoReorderRegion, nextValue: () -> HubTodoReorderRegion) {
        let next = nextValue()
        value.rows.merge(next.rows, uniquingKeysWith: { _, new in new })
        if let viewport = next.viewport { value.viewport = viewport }
    }
}

/// Anchor only the visible paperclip and filename, leaving the rest of the
/// collapsed row available for reordering the task itself.
private struct HubTodoStackBounds: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

@MainActor private struct HubTodoAttachmentStack: View {
    let taskID: UUID
    let urls: @MainActor () -> [URL]
    let expand: @MainActor () -> Void
    @Environment(\.hubInterfaceMotion) private var motion
    @State private var hovered = false

    var body: some View {
        // The press identity is stable across a rename. Only the live URLs
        // from the resolver are ever written to the pasteboard.
        HubFileDragBridge(entryURL: URL(fileURLWithPath: "/filedock-todo-stack/" + taskID.uuidString, isDirectory: false),
            context: HubFileDragContext(workspaceID: HubShortcutItem.todo.dragID, directory: nil),
            isFileStack: true, sourceTodoID: taskID, selectedURLs: urls,
            selectEntry: {}, onClick: { _ in expand() }, onOpen: {})
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(Color.accentColor.opacity(hovered ? 0.12 : 0))
                .animation(motion.feedback, value: hovered))
            .onHover { hovered = $0 }
            .help(L("拖动以送出全部附件，点按展开待办"))
    }
}

private struct HubTodoAttachmentSelectionRegion {
    var items: [URL: Anchor<CGRect>] = [:]
    var controls: [Anchor<CGRect>] = []
    var viewport: Anchor<CGRect>?
    var clip: Anchor<CGRect>?
    var taskID: UUID?
    var extendsToBottom = false
    var selected: Set<URL> = []
    var update: ((Set<URL>) -> Void)?
}

private struct HubTodoAttachmentSelectionKey: PreferenceKey {
    static var defaultValue = HubTodoAttachmentSelectionRegion()
    static func reduce(value: inout HubTodoAttachmentSelectionRegion,
                       nextValue: () -> HubTodoAttachmentSelectionRegion) {
        let next = nextValue()
        value.items.merge(next.items, uniquingKeysWith: { _, new in new })
        value.controls.append(contentsOf: next.controls)
        if let clip = next.clip { value.clip = clip }
        if next.viewport != nil {
            value.extendsToBottom = next.extendsToBottom
            value.viewport = next.viewport
            value.taskID = next.taskID
            value.selected = next.selected
            value.update = next.update
        }
    }
}

private extension View {
    func todoAttachmentControl(_ enabled: Bool = true) -> some View {
        transformAnchorPreference(key: HubTodoAttachmentSelectionKey.self, value: .bounds) { region, anchor in
            if enabled { region.controls.append(anchor) }
        }
    }
}

/// Keep the editor top anchored while its clip grows or shrinks. Its controls
/// retain their natural positions throughout a partially visible frame.
private struct HubTodoDisclosureLayout: Layout {
    var fraction: CGFloat
    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: proposal.width ?? size.width, height: size.height * min(1, max(0, fraction)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                              proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

private struct HubTodoDisclosure<Content: View>: View {
    var expanded: Bool
    var motion: HubInterfaceMotion
    @ViewBuilder var content: () -> Content
    @State private var retainEditor = false

    var body: some View {
        HubTodoDisclosureLayout(fraction: expanded ? 1 : 0) {
            if expanded || retainEditor { content() }
        }
        .clipped()
        .opacity(expanded ? 1 : 0)
        .allowsHitTesting(expanded)
        .accessibilityHidden(!expanded)
        .animation(motion.selection, value: expanded)
        .task(id: expanded) {
            if expanded { retainEditor = true }
            else {
                if motion.enabled && retainEditor {
                    do { try await Task.sleep(nanoseconds: UInt64(motion.selectionDuration * 1_000_000_000)) }
                    catch { return }
                }
                retainEditor = false
            }
        }
    }
}

/// Read the native scroll position only at the start of a contraction. A
/// shortened document can otherwise clamp a scrolled viewport back up, which
/// makes the rows already on screen appear to slide down.
@MainActor
final class HubTodoScrollPosition {
    weak var probe: NSView?
    weak var archiveHeader: NSView?

    var roomBelowArchiveHeader: CGFloat {
        guard let archiveHeader, let clip = probe?.enclosingScrollView?.contentView else { return .infinity }
        let frame = archiveHeader.convert(archiveHeader.bounds, to: clip)
        return clip.isFlipped ? clip.bounds.maxY - frame.maxY : frame.minY - clip.bounds.minY
    }

    var remaining: CGFloat {
        guard let scroll = probe?.enclosingScrollView, let document = scroll.documentView else { return .infinity }
        let visible = scroll.documentVisibleRect
        let distance = document.isFlipped ? document.bounds.maxY - visible.maxY : visible.minY - document.bounds.minY
        return max(0, distance)
    }
}

private struct HubTodoScrollProbe: NSViewRepresentable {
    let position: HubTodoScrollPosition
    var archiveHeader = false

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        if archiveHeader { position.archiveHeader = view } else { position.probe = view }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

private struct HubTodoEditorHeightKey: PreferenceKey {
    static var defaultValue: [UUID: CGFloat] = [:]
    static func reduce(value: inout [UUID: CGFloat], nextValue: () -> [UUID: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

private struct HubTodoCompletionMove {
    let startsFading: TimeInterval
    let removes: TimeInterval
}

private struct HubTodoRestoreFocus: Equatable {
    let id: UUID
    private let token = UUID()
}

private enum HubTodoListItem: Identifiable {
    enum ID: Hashable {
        case section(String), completedHeader, task(UUID, archived: Bool)
    }

    case section(String)
    case completedHeader
    case task(HubTodo, archived: Bool)

    var id: ID {
        switch self {
        case .section(let title): return .section(title)
        case .completedHeader: return .completedHeader
        case .task(let task, let archived): return .task(task.id, archived: archived)
        }
    }
}

extension HubTodoPeriod {
    var creationHint: String {
        switch self {
        case .all: return L("松开以创建无日期待办")
        case .today: return L("松开以创建今天的待办")
        case .upcoming: return L("松开以创建明天的待办")
        }
    }

    static let hoverIDs = Dictionary(uniqueKeysWithValues: allCases.map { ($0, UUID()) })
}

@MainActor
struct HubTodoView<MusicBar: View, Controls: View>: View {
    @ObservedObject var store: HubTodoStore
    @ObservedObject var fileModel: HubModel
    var isPresented: Bool
    var dropTarget: HubTodoDropTarget
    let scrollPosition: HubTodoScrollPosition
    var dropMotion: HubInterfaceMotion
    var hoverDelay: TimeInterval
    var hoverEnabled: Bool
    @ViewBuilder var musicBar: () -> MusicBar
    @ViewBuilder var controls: () -> Controls
    @Environment(\.hubInterfaceMotion) private var motion
    @Namespace private var periodSelection
    @State private var periodHover = HubWorkspaceHoverController()
    @State private var periodPointerOrigin: CGPoint?
    @State private var schedulingID: UUID?
    @State private var scheduleTarget: HubTodoPeriod?
    private var period: HubTodoPeriod { store.period }
    private var tagFilter: UUID? { store.tagFilter }
    private enum Input: Hashable { case rename }
    @State private var composerOpen = false
    @State private var addHovered = false
    @State private var renamingID: UUID?
    @State private var newTitle = ""
    @State private var search = ""
    @State private var draft = HubTodoComposerDraft()
    @State private var draftStarted = false
    @State private var expanded: UUID?
    @State private var editorHeights: [UUID: CGFloat] = [:]
    @State private var retainedScrollSpace: CGFloat = 0
    @State private var selection = HubTodoSelection()
    @State private var selecting = false
    @State private var completionMoves: [UUID: HubTodoCompletionMove] = [:]
    @State private var fading = Set<UUID>()
    @State private var restoreFocus: HubTodoRestoreFocus?

    @State private var showCompleted = false
    @State private var archiveRowsMounted = false
    @State private var archiveRowsRevealed = false
    @State private var archiveTransition: Task<Void, Never>?
    @State private var now = Date()
    @State private var focusedAttachment: HubTodoAttachment?
    @FocusState private var focus: Input?

    private var calendar: Calendar { HubTodoDeadline.localCalendar }
    private var filterTag: HubTodoTag? { store.tags.first { $0.id == tagFilter } }
    private var visibleTasks: [HubTodo] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matchingTags = query.isEmpty ? [] : Set(store.tags.filter { $0.name.localizedStandardContains(query) }.map(\.id))
        return store.orderedTasks.filter { task in
            period.includes(task, now: now, calendar: calendar) &&
                (tagFilter.map { task.tags.contains($0) } ?? true) &&
                (query.isEmpty || task.title.localizedStandardContains(query) || task.note.localizedStandardContains(query) ||
                    !task.tags.isDisjoint(with: matchingTags) || task.attachments.contains { $0.name.localizedStandardContains(query) })
        }
    }

    var body: some View {
        let visible = visibleTasks
        let open = visible.filter { displayedCompletionDate($0) == nil }
        let completed = visible.filter { displayedCompletionDate($0) != nil }
        let sections = sectioned(open)
        let sortedRows = sections.flatMap(\.tasks) + (showCompleted ? completed : [])
        let selectable = sortedRows.filter { move(for: $0) == nil }.map(\.id)
        let selected = selection.ids.intersection(selectable)
        VStack(spacing: 0) {
            toolbar
            Divider().opacity(0.45)
            if store.loadFailed {
                VStack(spacing: 12) {
                    Label(store.message ?? L("无法读取待办，原数据已保留。"), systemImage: "exclamationmark.triangle")
                    Button(L("重试")) { store.reload() }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                workspace(sections: sections, completed: completed, selectable: selectable)
                    .overlay(alignment: .bottomTrailing) {
                        GeometryReader { geometry in
                            floatingCreation(maxHeight: geometry.size.height - 24)
                                .padding(.trailing, 18).padding(.bottom, 14)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        }
                    }
                    .overlay(alignment: .bottomLeading) {
                        if !composerOpen, let message = store.message { errorNotice(message) }
                    }
            }
            Divider().opacity(0.45)
            musicBar()
            HStack(spacing: 10) {
                if selecting {
                    batchControls(selected: selected, selectable: selectable)
                } else {
                    tagMenu
                    Button { beginSelection() } label: { Label(L("多选"), systemImage: "checklist") }
                        .buttonStyle(.borderless).controlSize(.small)
                        .disabled(selectable.isEmpty)
                }
                Spacer(minLength: 4)
                if store.undoTitle != nil {
                    undoFooter
                    Spacer(minLength: 0)
                }
                if store.attaching {
                    ProgressView().controlSize(.small).accessibilityLabel(L("正在添加附件…"))
                }
                if selecting {
                    Text(L("已选 \(selected.count) 项")).lineLimit(1).foregroundStyle(.secondary)
                } else {
                    Text(L("\(visible.filter { $0.completedAt == nil }.count) 项待办")).lineLimit(1).foregroundStyle(.secondary)
                }
                controls()
            }
            .frame(minHeight: 23)
            .padding(.horizontal, 13).padding(.vertical, 7)
        }
        .overlayPreferenceValue(HubTodoAttachmentSelectionKey.self) { region in
            GeometryReader { geometry in
                if let anchor = region.viewport, let taskID = region.taskID, expanded == taskID, isPresented, let update = region.update,
                   geometry[anchor].intersects(region.clip.map { geometry[$0] } ?? geometry[anchor]) {
                    let clip = region.clip.map { geometry[$0] } ?? geometry[anchor]
                    let row = geometry[anchor]
                    let area = CGRect(x: row.minX, y: row.minY, width: row.width,
                        height: region.extendsToBottom ? max(row.height, clip.maxY - row.minY) : row.height)
                    let viewport = area.intersection(clip)
                    HubMarqueeSelectionBridge(context: HubFileDragContext(workspaceID: taskID, directory: nil),
                        frames: region.items.mapValues {
                            geometry[$0].offsetBy(dx: -viewport.minX, dy: -viewport.minY)
                        }, selection: region.selected, setSelection: update, capturesBlankEvents: true,
                        excludedFrames: region.controls.map {
                            geometry[$0].offsetBy(dx: -viewport.minX, dy: -viewport.minY)
                        })
                        .frame(width: viewport.width, height: viewport.height)
                        .offset(x: viewport.minX, y: viewport.minY)
                }
            }
        }
        .overlayPreferenceValue(HubTodoReorderKey.self) { region in
            GeometryReader { geometry in
                if let anchor = region.viewport {
                    let viewport = geometry[anchor]
                    let groups = sections.map { $0.tasks.filter { move(for: $0) == nil }.map(\.id) } +
                        (showCompleted ? [completed.map(\.id)] : [])
                    HubShortcutReorderDropBridge(frames: region.rows.mapValues {
                        geometry[$0].offsetBy(dx: -viewport.minX, dy: -viewport.minY)
                    }, domain: .todo, vertical: true, groups: groups,
                    enabled: isPresented && !selecting && renamingID == nil && !composerOpen,
                    onHover: { HubWorkspaceDragBridge.autoscrollWorkspace(id: $0, domain: .todo) },
                    onReorder: { source, target, after in
                        guard let group = groups.first(where: { $0.contains(source) }), group.contains(target) else { return }
                        withAnimation(motion.selection) {
                            _ = store.reorder(source, relativeTo: target, after: after, visibleIDs: group)
                        }
                    })
                    .frame(width: viewport.width, height: viewport.height)
                    .offset(x: viewport.minX, y: viewport.minY)
                }
            }
        }
        .background(HubKeyMonitor { event in
            guard isPresented else { return false }
            if HubClipboardShortcut.resolve(keyCode: event.keyCode, modifiers: event.modifierFlags) == .paste {
                store.pasteClipboard(into: expanded)
                return true
            }
            if focusedAttachment != nil && !(event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command && event.charactersIgnoringModifiers == "n") { return false }
            let shortcut = event.modifierFlags.intersection([.command, .shift, .option, .control])
            if shortcut == .command && event.charactersIgnoringModifiers == "a" && !selectable.isEmpty {
                beginSelection()
                selection.selectAll(selectable)
                return true
            }
            if selecting && shortcut == .command && [36, 76].contains(event.keyCode) && !selected.isEmpty {
                if applyCompletion(selected, completed: true) { endSelection() }
                return true
            }
            if selecting && shortcut == .command && event.keyCode == 51 && !selected.isEmpty {
                deleteSelected(selected)
                return true
            }
            if event.charactersIgnoringModifiers == "n",
               event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
               !store.loadFailed {
                openComposer()
                return true
            }
            guard event.keyCode == 49, event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty,
                  let expanded, let id = focusedAttachment?.id,
                  let attachment = store.task(expanded)?.attachments.first(where: { $0.id == id }) else { return false }
            preview(attachment)
            return true
        })
        .onChange(of: expanded) { store.clipboardTargetID = $0; store.clipboardAttachmentIDs = []; focusedAttachment = nil }
        .onPreferenceChange(HubTodoEditorHeightKey.self) { editorHeights = $0 }
        .onReceive(NotificationCenter.default.publisher(for: NSScrollView.didEndLiveScrollNotification)) { note in
            if note.object as? NSScrollView === scrollPosition.probe?.enclosingScrollView { trimScrollReserve() }
        }
        .onChange(of: selectable) { selection.restrict(to: $0) }
        .onReceive(store.reopenedTasks) { showReopenedTasks($0) }
        .task(id: restoreFocus) {
            guard let focus = restoreFocus else { return }
            do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
            if restoreFocus == focus { restoreFocus = nil }
        }
        .task(id: nextCompletionPhase) {
            guard let deadline = nextCompletionPhase else { return }
            do {
                let remaining = max(0, deadline - ProcessInfo.processInfo.systemUptime)
                try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
            } catch { return }
            advanceCompletionMoves()
        }
        .onChange(of: dropTarget) { if $0 != .idle && composerOpen { closeComposer() } }
        .onReceive(NotificationCenter.default.publisher(for: hubWorkspaceDragDidBegin)) { _ in
            guard let drag = HubWorkspaceDragState.current, drag.domain == .todo, isPresented,
                  let task = store.task(drag.workspaceID), task.completedAt == nil else { return }
            periodHover.cancel()
            schedulingID = task.id
        }
        .onReceive(NotificationCenter.default.publisher(for: hubWorkspaceDragDidEnd)) { _ in
            guard schedulingID != nil else { return }
            scheduleTarget = nil
            schedulingID = nil
            periodPointerOrigin = NSEvent.mouseLocation
        }
        .task(id: dropTarget == .archive) {
            guard dropTarget == .archive, !showCompleted, isPresented else { return }
            do { try await Task.sleep(nanoseconds: 400_000_000) } catch { return }
            guard !Task.isCancelled else { return }
            setCompletedExpanded(true, animated: true)
        }
        .onChange(of: visible.map(\.id)) { ids in
            if let expanded, !ids.contains(expanded) { self.expanded = nil }
            if let renamingID, !ids.contains(renamingID) { cancelRename() }
        }
        .onChange(of: isPresented) {
            if !$0 {
                schedulingID = nil
                scheduleTarget = nil
                closeComposer(); cancelRename(); focusedAttachment = nil; endSelection()
                retainedScrollSpace = 0
                restoreFocus = nil
            }
            else { now = Date() }
        }
        .task(id: isPresented) {
            guard isPresented else { return }
            while !Task.isCancelled {
                let current = Date()
                now = current
                let seconds = 60 - current.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60)
                do { try await Task.sleep(nanoseconds: UInt64(max(1, seconds) * 1_000_000_000)) }
                catch { break }
            }
        }
        .onDisappear { store.clipboardTargetID = nil; archiveTransition?.cancel(); periodHover.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in now = Date() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in now = Date() }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Text(L("待办")).font(.headline)
                .modifier(HubFileContentLift(distance: 3))
            HStack(spacing: 2) {
                ForEach(HubTodoPeriod.allCases) { value in
                    let active = schedulingID == nil ? period == value : scheduleTarget == value
                    let targeted = scheduleTarget == value || dropTarget == .period(value)
                    Button {
                        periodHover.cancel()
                        if period != value { store.period = value }
                    } label: {
                        ZStack {
                            Text(value.title).opacity(schedulingID == nil ? 1 : 0).accessibilityHidden(schedulingID != nil)
                            Text(value.scheduleLabel).opacity(schedulingID == nil ? 0 : 1).accessibilityHidden(schedulingID == nil)
                        }
                            .font(.callout.weight(.medium)).lineLimit(1)
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .foregroundStyle(active ? Color.accentColor : Color.secondary)
                            .background(HubSelectionBackdrop(selected: active, namespace: periodSelection,
                                cornerRadius: 5, fill: .accentColor.opacity(0.13)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .overlay {
                        RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(Color.accentColor.opacity(targeted ? 0.75 : 0))
                            .animation(dropMotion.feedback, value: targeted)
                            .allowsHitTesting(false)
                        if let schedulingID, isPresented {
                            HubTodoDateDrop(taskID: schedulingID, period: value, targeted: { inside in
                                if inside { scheduleTarget = value }
                                else if scheduleTarget == value { scheduleTarget = nil }
                            }, perform: { id in
                                guard fileModel.isTodoWorkspace, isPresented, !selecting, !store.loadFailed else { return false }
                                return withAnimation(dropMotion.selection) { value.reschedule(id, in: store, now: Date()) }
                            })
                        }
                    }
                    .anchorPreference(key: HubFileDropRegionKey.self, value: .bounds) { anchor in
                        guard let id = HubTodoPeriod.hoverIDs[value] else { return [:] }
                        return [.todoPeriod(id): anchor]
                    }
                    .accessibilityAddTraits(period == value ? .isSelected : [])
                    .onContinuousHover(coordinateSpace: .local) { updatePeriodHover($0, target: value) }
                }
            }
            .animation(motion.selection, value: period)
            .animation(dropMotion.feedback, value: schedulingID)
            .animation(dropMotion.feedback, value: scheduleTarget)
            .padding(2)
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
            .onAppear { periodPointerOrigin = NSEvent.mouseLocation }
            .onChange(of: allowsPeriodHover) { _ in
                periodHover.cancel()
                periodPointerOrigin = NSEvent.mouseLocation
            }
            .onChange(of: hoverDelay) { _ in periodHover.cancel() }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(L("搜索待办"), text: $search).textFieldStyle(.plain)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel(L("清除搜索"))
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .frame(minWidth: 94, idealWidth: 145, maxWidth: 180)
            .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
    }

    private var allowsPeriodHover: Bool {
        hoverEnabled && isPresented && dropTarget == .idle && renamingID == nil && !composerOpen
    }

    private func updatePeriodHover(_ phase: HoverPhase, target: HubTodoPeriod) {
        guard let id = HubTodoPeriod.hoverIDs[target] else { return }
        switch phase {
        case .ended:
            periodHover.cancel(target: id)
        case .active:
            let pointer = NSEvent.mouseLocation
            guard HubWorkspaceHoverActivation.permits(target: id, current: HubTodoPeriod.hoverIDs[period],
                ready: allowsPeriodHover && periodPointerAvailable, pointer: pointer, origin: periodPointerOrigin)
            else { periodHover.cancel(target: id); return }
            if periodPointerOrigin != nil { periodPointerOrigin = nil }
            periodHover.update(target: id, pointer: pointer, delay: hoverDelay,
                canActivate: { allowsPeriodHover && periodPointerAvailable && store.period != target },
                activate: { store.period = target })
        }
    }

    private var periodPointerAvailable: Bool {
        !HubFileDragState.isDragging && !HubWorkspaceDragState.isDragging &&
            NSEvent.pressedMouseButtons == 0 && NSApp.modalWindow == nil && NSApp.keyWindow?.attachedSheet == nil
    }

    private func floatingCreation(maxHeight: CGFloat) -> some View {
        let dragging = dropTarget != .idle
        let overAdd: Bool = {
            switch dropTarget {
            case .create, .blank: return true
            default: return false
            }
        }()
        return ZStack(alignment: .bottomTrailing) {
            if composerOpen && !dragging {
                HubTodoComposer(store: store, draft: $draft, maxHeight: maxHeight,
                                cancel: { closeComposer(discard: true) },
                                didCreate: finishCreation)
                    .padding(.trailing, 52)
                    .transition(.offset(y: 4).combined(with: .opacity))
            }
            HStack(spacing: 9) {
                if let hint = scheduleTarget == .all ? L("松开移除日期和提醒") : dropTarget.hint {
                    Text(hint)
                        .truncationMode(.middle)
                        .font(.caption.weight(.medium)).lineLimit(1)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(.primary.opacity(overAdd ? 0.28 : 0.12)))
                        .allowsHitTesting(false).accessibilityHidden(true)
                        .transition(.opacity)
                }
                Button {
                    if composerOpen { closeComposer(discard: true) } else { openComposer() }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .semibold))
                        .rotationEffect(.degrees(composerOpen && !dragging ? 45 : 0))
                        .foregroundStyle(overAdd ? .primary : .secondary)
                        .frame(width: 42, height: 42)
                        .background {
                            Circle()
                                .fill(.regularMaterial)
                                .overlay {
                                    Circle().fill(.primary.opacity(overAdd ? 0.19 : addHovered || composerOpen ? 0.13 : 0.08))
                                }
                                .overlay {
                                    Circle().strokeBorder(.primary.opacity(overAdd ? 0.45 : 0.20), lineWidth: overAdd ? 1.5 : 1)
                                }
                                .background {
                                    if dragging {
                                        Circle().strokeBorder(.primary.opacity(overAdd ? 0.22 : 0.10), lineWidth: 1)
                                            .padding(-3)
                                    }
                                }
                        }
                        .scaleEffect(!dragging && addHovered ? 1.04 : 1)
                        .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .contentShape(Circle())
                .onHover { addHovered = $0 }
                .animation(motion.feedback, value: addHovered)
                .accessibilityLabel(composerOpen && !dragging ? L("取消") : L("添加待办"))
                .help(L("添加待办 · 也可以拖入文件"))
                .anchorPreference(key: HubFileDropRegionKey.self, value: .bounds) { [.todoCreate: $0] }
                .todoAttachmentControl()
            }
        }
        .animation(dropMotion.feedback, value: dropTarget)
        .animation(motion.feedback, value: composerOpen)
    }

    private func openComposer() {
        endSelection()
        cancelRename()
        if !draftStarted {
            draft = HubTodoComposerDraft(deadline: period.defaultDeadline(now: Date(), calendar: calendar), tag: tagFilter)
            draftStarted = true
        }
        composerOpen = true
    }

    private func closeComposer(discard: Bool = false) {
        composerOpen = false
        if discard { draftStarted = false; draft = HubTodoComposerDraft() }
    }

    private func finishCreation(_ id: UUID) {
        if let task = store.task(id) {
            if !period.includes(task, now: Date(), calendar: calendar) { store.period = .all }
            if let tagFilter, !task.tags.contains(tagFilter) { store.tagFilter = nil }
        }
        if !search.isEmpty { search = "" }
        closeComposer(discard: true)
    }

    private func workspace(sections: [(title: String?, tasks: [HubTodo])], completed: [HubTodo], selectable: [UUID]) -> some View {
        let items = listItems(sections: sections, completed: completed)
        return ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if items.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "checklist").font(.system(size: 27, weight: .light))
                            Text(store.tasks.isEmpty ? L("还没有待办") : L("没有符合条件的待办"))
                            if store.tasks.isEmpty {
                                Text(L("点击加号新建，也可以拖入文件。")).font(.caption)
                            }
                        }.foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 23)
                            .modifier(HubFileContentLift(distance: 4))
                    }
                    // One lazy-list identity per displayed row. The archived
                    // row cannot reuse the outgoing open row's zero-height layout.
                    ForEach(items) { item in
                        switch item {
                        case .section(let title):
                            Text(title).foregroundStyle(.secondary).font(.caption.weight(.semibold))
                                .padding(.horizontal, 10).padding(.top, 9).padding(.bottom, 3)
                                .accessibilityAddTraits(.isHeader)
                        case .completedHeader:
                            completedHeader(completed) {
                                reader.scrollTo(HubTodoListItem.ID.completedHeader, anchor: .center)
                            }
                        case .task(let task, let archived):
                            row(task, archived: archived, selectable: selectable, extendsToBottom: item.id == items.last?.id)
                        }
                    }
                }
                .transformAnchorPreference(key: HubFileDropRegionKey.self, value: .bounds) { regions, anchor in
                    if !items.isEmpty { regions[.todoList] = anchor }
                }
                .padding(.horizontal, 12).padding(.top, 5).padding(.bottom, 64 + retainedScrollSpace)
                .background(HubTodoScrollProbe(position: scrollPosition))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .transformAnchorPreference(key: HubFileDropRegionKey.self, value: .bounds) { $0[.todoViewport] = $1 }
            .transformAnchorPreference(key: HubTodoAttachmentSelectionKey.self, value: .bounds) { $0.clip = $1 }
            .transformAnchorPreference(key: HubTodoReorderKey.self, value: .bounds) { $0.viewport = $1 }
            .onAppear { if let request = store.revealRequest { reveal(request, reader: reader) } }
            .onChange(of: store.revealRequest) { if let id = $0 { reveal(id, reader: reader) } }
            .onChange(of: restoreFocus) { focus in
                guard let focus else { return }
                DispatchQueue.main.async {
                    guard restoreFocus == focus, store.task(focus.id)?.completedAt == nil else { return }
                    reader.scrollTo(HubTodoListItem.ID.task(focus.id, archived: false), anchor: .center)
                }
            }
        }
    }

    private func listItems(sections: [(title: String?, tasks: [HubTodo])], completed: [HubTodo]) -> [HubTodoListItem] {
        var items: [HubTodoListItem] = []
        for section in sections {
            if let title = section.title { items.append(.section(title)) }
            items.append(contentsOf: section.tasks.map { .task($0, archived: false) })
        }
        if !completed.isEmpty {
            items.append(.completedHeader)
            if archiveRowsMounted { items.append(contentsOf: completed.map { .task($0, archived: true) }) }
        }
        return items
    }

    private func completedHeader(_ completed: [HubTodo], revealHeader: @escaping () -> Void) -> some View {
        Button {
            let opening = !showCompleted
            let needsRoom = opening && scrollPosition.roomBelowArchiveHeader < min(74, CGFloat(completed.count) * Self.rowHeight)
            if showCompleted {
                let closesEditor = completed.contains { $0.id == expanded }
                let details = closesEditor ? expanded.flatMap { editorHeights[$0] } ?? 0 : 0
                keepScrollPosition(whenRemoving: CGFloat(completed.count) * Self.rowHeight + details)
                if closesEditor { expanded = nil }
            } else {
                retainedScrollSpace = 0
            }
            setCompletedExpanded(opening, animated: true)
            if needsRoom {
                DispatchQueue.main.async {
                    guard showCompleted else { return }
                    withAnimation(motion.selection) { revealHeader() }
                }
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold)).frame(width: 10)
                    .rotationEffect(.degrees(showCompleted ? 90 : 0))
                    .animation(motion.selection, value: showCompleted)
                Text(L("已完成 · \(completed.count)"))
                Spacer()
            }
            .font(.callout).foregroundStyle(.secondary)
            .padding(.horizontal, 12).frame(minHeight: 33).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(HubTodoScrollProbe(position: scrollPosition, archiveHeader: true))
        .anchorPreference(key: HubFileDropRegionKey.self, value: .bounds) { showCompleted ? [:] : [.todoArchive: $0] }
        .accessibilityIdentifier("filedock.todo.completed")
        .accessibilityValue(showCompleted ? L("已展开") : L("已收起"))
    }

    private func setCompletedExpanded(_ opened: Bool, animated: Bool) {
        archiveTransition?.cancel()
        archiveTransition = nil
        showCompleted = opened
        guard animated, motion.enabled else {
            archiveRowsMounted = opened
            archiveRowsRevealed = opened
            return
        }
        if opened {
            let alreadyMounted = archiveRowsMounted
            archiveRowsMounted = true
            if alreadyMounted {
                archiveRowsRevealed = true
            } else {
                // Mount the lazy rows at the start of the reveal. Their
                // stable height keeps the list lazy even for a large archive.
                archiveTransition = Task {
                    do { try await Task.sleep(nanoseconds: 24_000_000) } catch { return }
                    archiveRowsRevealed = true
                }
            }
        } else {
            archiveRowsRevealed = false
            let duration = motion.selectionDuration
            archiveTransition = Task {
                do { try await Task.sleep(nanoseconds: UInt64((duration + 0.02) * 1_000_000_000)) }
                catch { return }
                archiveRowsMounted = false
            }
        }
    }

    private func sectioned(_ tasks: [HubTodo]) -> [(title: String?, tasks: [HubTodo])] {
        let today = calendar.startOfDay(for: now)
        var overdue: [HubTodo] = [], todayTasks: [HubTodo] = [], later: [HubTodo] = [], undated: [HubTodo] = []
        let dates: [(Int, HubTodo, Date)] = tasks.enumerated().map { index, task in
            let date = task.deadline?.displayDate(in: calendar) ?? Date.distantFuture
            return (index, task, date)
        }
        let ordered = dates
        if period != .all { return [(nil, ordered.map { $0.1 })] }
        for (_, task, date) in ordered {
            if task.deadline == nil { undated.append(task) }
            else if date < today { overdue.append(task) }
            else if calendar.isDate(date, inSameDayAs: today) { todayTasks.append(task) }
            else { later.append(task) }
        }
        let sections: [(String?, [HubTodo])] = [(L("已逾期"), overdue), (L("今天"), todayTasks),
                                                 (L("接下来"), later), (L("无日期"), undated)]
        return sections.filter { !$0.1.isEmpty }
    }

    private func reveal(_ request: HubTodoStore.Reveal, reader: ScrollViewProxy) {
        let id = request.id
        guard let task = store.task(id) else { store.revealRequest = nil; return }
        let wasVisible = visibleTasks.contains { $0.id == id } && (task.completedAt == nil || showCompleted)
        if !visibleTasks.contains(where: { $0.id == id }) { search = ""; store.period = .all; store.tagFilter = nil }
        if task.completedAt != nil { setCompletedExpanded(true, animated: false) }
        closeComposer()
        store.revealRequest = nil
        endSelection()
        changeExpanded(id)
        if request.editTitle { beginRename(task) }
        if request.scrollToTask || !wasVisible {
            retainedScrollSpace = 0
            let target = HubTodoListItem.ID.task(id, archived: displayedCompletionDate(task) != nil)
            DispatchQueue.main.async { reader.scrollTo(target, anchor: .top) }
        }
    }

    private func beginRename(_ task: HubTodo) {
        closeComposer()
        newTitle = task.title
        renamingID = task.id
    }

    private func cancelRename() {
        if focus == .rename { focus = nil }
        renamingID = nil
    }

    private func saveTitle(_ task: HubTodo) {
        if store.edit(task.id, title: newTitle, note: store.task(task.id)?.note ?? task.note) { cancelRename() }
    }

    private func row(_ task: HubTodo, archived: Bool, selectable: [UUID], extendsToBottom: Bool) -> some View {
        let isExpanded = expanded == task.id
        let targeted = dropTarget == .task(task.id)
        let isMoving = !archived && move(for: task) != nil
        let isFading = isMoving && fading.contains(task.id)
        return Group {
            if archived {
                rowContents(task, isExpanded: isExpanded, isMoving: false, targeted: targeted, selectable: selectable)
                    .mask(alignment: .top) {
                        GeometryReader { geometry in
                            Rectangle().frame(height: archiveRowsRevealed ? geometry.size.height : 0)
                        }
                    }
                    .opacity(archiveRowsRevealed ? 1 : 0)
                    .animation(motion.selection, value: archiveRowsRevealed)
                    .allowsHitTesting(showCompleted && archiveRowsRevealed)
                    .accessibilityHidden(!showCompleted || !archiveRowsRevealed)
            } else {
                HubTodoDisclosureLayout(fraction: isFading ? 0 : 1) {
                    rowContents(task, isExpanded: isExpanded, isMoving: isMoving, targeted: targeted, selectable: selectable)
                }
                .clipped()
                .opacity(isFading ? 0 : 1)
                .allowsHitTesting(!isFading)
                .accessibilityHidden(isFading)
                .animation(motion.selection, value: isFading)
            }
        }
        .anchorPreference(key: HubFileDropRegionKey.self, value: .bounds) {
            !archived || (showCompleted && archiveRowsRevealed) ? [.todoTask(task.id): $0] : [:]
        }
        .transformAnchorPreference(key: HubTodoAttachmentSelectionKey.self, value: .bounds) { region, anchor in
            if isExpanded, region.taskID == task.id {
                region.viewport = anchor
                region.extendsToBottom = extendsToBottom
            }
        }
        .anchorPreference(key: HubTodoReorderKey.self, value: .bounds) {
            HubTodoReorderRegion(rows: !isFading && (!archived || (showCompleted && archiveRowsRevealed)) ? [task.id: $0] : [:])
        }
        .id(HubTodoListItem.ID.task(task.id, archived: archived))
    }

    private func rowContents(_ task: HubTodo, isExpanded: Bool, isMoving: Bool, targeted: Bool, selectable: [UUID]) -> some View {
        let marked = selecting ? selection.ids.contains(task.id) : task.completedAt != nil
        let symbol = selecting ? (marked ? "checkmark.square.fill" : "square") : (marked ? "checkmark.circle.fill" : "circle")
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 3) {
                Button {
                    let flags = NSApp.currentEvent?.modifierFlags ?? []
                    if selecting || !flags.intersection([.command, .shift]).isEmpty {
                        selectRow(task.id, in: selectable, extending: flags.contains(.shift))
                    } else { toggleCompletion(task.id) }
                } label: {
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(marked ? Color.accentColor : Color.secondary)
                        .frame(width: 32, height: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(selecting
                    ? (marked ? L("取消选择：\(task.title)") : L("选择：\(task.title)"))
                    : (marked ? L("恢复待办：\(task.title)") : L("标记完成：\(task.title)")))
                .accessibilityAddTraits(selecting && marked ? .isSelected : [])
                if renamingID == task.id {
                    HStack(spacing: 7) {
                        TextField(L("名称"), text: $newTitle).textFieldStyle(.roundedBorder)
                            .focused($focus, equals: .rename)
                            .onSubmit { saveTitle(task) }
                            .onExitCommand { cancelRename() }
                        Button(L("保存")) { saveTitle(task) }.controlSize(.small)
                            .disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button { cancelRename() } label: { Image(systemName: "xmark").frame(width: 22, height: 22) }
                            .buttonStyle(.plain).accessibilityLabel(L("取消"))
                    }
                    .padding(.trailing, 9)
                    .task {
                        await Task.yield()
                        if !Task.isCancelled { focus = .rename }
                    }
                } else {
                    Button { activateTask(task, isExpanded: isExpanded, selectable: selectable) } label: { taskSummary(task, expanded: isExpanded, targeted: targeted) }
                    .buttonStyle(.plain)
                    .disabled(isMoving)
                    .help(task.title)
                    .overlayPreferenceValue(HubTodoStackBounds.self) { stackBounds in
                        if !isMoving && !selecting && renamingID == nil && !composerOpen {
                            HubWorkspaceDragBridge(workspaceID: task.id, title: task.title, domain: .todo,
                                symbol: "checklist", acceptsReorderDrops: false,
                                onSelect: { activateTask(task, isExpanded: isExpanded, selectable: selectable) },
                                onReorder: { _, _, _ in }, onDragStateChanged: { _ in })
                                .overlay {
                                    if !isExpanded, let stackBounds {
                                        GeometryReader { geometry in
                                            let rect = geometry[stackBounds].insetBy(dx: -5, dy: -6)
                                            HubTodoAttachmentStack(taskID: task.id, urls: { stackURLs(for: task) },
                                                expand: { activateTask(task, isExpanded: false, selectable: selectable) })
                                                .frame(width: rect.width, height: rect.height)
                                                .position(x: rect.midX, y: rect.midY)
                                        }
                                    }
                                }
                        }
                    }
                    taskMenu(task).disabled(isMoving)
                }
            }
            .frame(minHeight: 36)
            .todoAttachmentControl(isExpanded)
            HubTodoDisclosure(expanded: isExpanded, motion: motion) {
                HubTodoEditor(store: store, fileModel: fileModel, isPresented: isPresented && isExpanded, task: task, tags: tags(for: task),
                              focusedAttachment: $focusedAttachment, preview: preview)
                    .padding(.leading, 35).padding(.trailing, 12).padding(.bottom, 10)
                    .background {
                        GeometryReader { geometry in
                            Color.clear.preference(key: HubTodoEditorHeightKey.self, value: [task.id: geometry.size.height])
                        }
                    }
            }
            Divider().opacity(0.28)
        }
        .background(alignment: .top) {
            RoundedRectangle(cornerRadius: 7)
                .fill(targeted || (selecting && marked) ? Color.accentColor.opacity(0.14) :
                    isExpanded ? Color.primary.opacity(0.04) : .clear)
                .overlay {
                    let restored = restoreFocus?.id == task.id
                    RoundedRectangle(cornerRadius: 7)
                        .fill(Color.accentColor.opacity(restored ? 0.09 : 0))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor.opacity(targeted ? 0.66 : 0)))
                        .animation(motion.feedback, value: restored)
                }
                .animation(dropMotion.feedback, value: targeted)
        }
    }

    // FileDragBridge invokes this once after the drag threshold. Recheck the
    // entire snapshot, as relinking can preserve an attachment's UUID.
    private func stackURLs(for task: HubTodo) -> [URL] {
        guard fileModel.isTodoWorkspace, !store.loadFailed, !selecting, expanded != task.id,
              store.task(task.id)?.attachments == task.attachments else { return [] }
        var files: [URL] = []
        for attachment in task.attachments {
            guard let url = attachment.resolve(), url.isFileURL else {
                store.message = L("附件找不到，可重新关联文件。")
                return []
            }
            files.append(url)
        }
        return files
    }

    private func activateTask(_ task: HubTodo, isExpanded: Bool, selectable: [UUID]) {
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        if selecting || !flags.intersection([.command, .shift]).isEmpty {
            selectRow(task.id, in: selectable, extending: flags.contains(.shift))
        } else {
            closeComposer()
            cancelRename()
            selection.remember(task.id)
            changeExpanded(isExpanded ? nil : task.id)
        }
    }

    private func taskSummary(_ task: HubTodo, expanded: Bool, targeted: Bool) -> some View {
        let tags = tags(for: task)
        let summary = task.note.prefix(150).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let timing = taskTiming(task)
        let timeLabelWidth = timing.map {
            let size = ($0.text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)])
            return ceil(size.width) + 19
        }
        let hasPreview = !tags.isEmpty || !summary.isEmpty || !task.attachments.isEmpty
        return GeometryReader { geometry in
            let width = max(0, geometry.size.width - 4)
            let timeWidth = timeLabelWidth.map { min($0, width * 0.26) } ?? 0
            let flexible = max(0, width - timeWidth - (timing == nil ? 0 : 10) - 21)
            let titleWidth = hasPreview ? min(flexible, min(170, max(95, flexible * 0.25))) : flexible
            let previewWidth = max(0, flexible - titleWidth - 10)
            HStack(spacing: 10) {
                Text(task.title).lineLimit(1).fontWeight(expanded ? .semibold : .regular)
                    .strikethrough(task.completedAt != nil)
                    .foregroundStyle(task.completedAt == nil ? .primary : .secondary)
                    .frame(width: titleWidth, alignment: .leading)
                if hasPreview && previewWidth >= 28 {
                    rowPreview(tags: tags, note: summary, files: task.attachments, width: previewWidth)
                        .frame(width: previewWidth, alignment: .leading)
                        .opacity(targeted ? 0 : 1)
                        .accessibilityHidden(targeted)
                }
                if let timing {
                    Label(timing.text, systemImage: timing.symbol)
                        .foregroundStyle(isOverdue(task) ? Color.orange : .secondary)
                        .lineLimit(1).font(.caption)
                        .frame(width: timeWidth, alignment: .trailing)
                        .opacity(targeted ? 0 : 1).accessibilityHidden(targeted)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .animation(motion.feedback, value: expanded)
                    .frame(width: 11)
                    .opacity(targeted ? 0 : 1)
            }
            .frame(width: width, height: geometry.size.height, alignment: .leading)
        }
        .frame(height: 36)
        .overlay(alignment: .trailing) {
            if targeted {
                Label(L("松开以附加文件"), systemImage: "paperclip")
                    .font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
                    .lineLimit(1)
                    .padding(.leading, 8).padding(.trailing, 5)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.trailing, 4)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(dropMotion.feedback, value: targeted)
        .contentShape(Rectangle())
        .accessibilityAddTraits(expanded ? .isSelected : [])
    }

    private func rowPreview(tags: [HubTodoTag], note: String, files: [HubTodoAttachment], width: CGFloat) -> some View {
        let tagWidth = tags.isEmpty ? 0 : min(width, !note.isEmpty || !files.isEmpty ? max(38, width * 0.34) : width)
        let contentWidth = max(0, width - tagWidth - (tagWidth > 0 ? 10 : 0))
        let both = !note.isEmpty && !files.isEmpty && contentWidth >= 90
        let showNote = !note.isEmpty && (files.isEmpty || both) && contentWidth >= 36
        let showFile = !files.isEmpty && contentWidth >= 28
        let noteWidth = both ? (contentWidth - 10) * 0.51 : contentWidth
        let fileWidth = both ? contentWidth - noteWidth - 10 : contentWidth

        return HStack(spacing: 10) {
            if !tags.isEmpty {
                tagPreview(tags).frame(width: tagWidth, alignment: .leading)
            }
            if showNote {
                Label(note, systemImage: "text.alignleft")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .frame(width: noteWidth, alignment: .leading)
                    .help(note)
            }
            if showFile, let file = files.first {
                HStack(spacing: 4) {
                    Image(systemName: "paperclip")
                    if fileWidth >= (files.count > 1 ? 77 : 58) {
                        Text(file.name).lineLimit(1).truncationMode(.middle)
                        if files.count > 1 { Text("+\(files.count - 1)").monospacedDigit().fixedSize() }
                    } else {
                        Text(String(files.count)).monospacedDigit().fixedSize()
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
                .anchorPreference(key: HubTodoStackBounds.self, value: .bounds) { $0 }
                .frame(width: fileWidth, alignment: .leading)
                .help(files.prefix(4).map(\.name).joined(separator: "\n"))
            }
        }
    }

    private func tagPreview(_ tags: [HubTodoTag]) -> some View {
        ViewThatFits(in: .horizontal) {
            if tags.count > 2 { visibleTags(tags, limit: 3) }
            if tags.count > 1 { visibleTags(tags, limit: 2) }
            visibleTags(tags, limit: 1)
            Label(String(tags.count), systemImage: "tag").font(.caption).foregroundStyle(.secondary).fixedSize()
        }
        .help(tags.prefix(8).map(\.name).joined(separator: ", "))
    }

    private func visibleTags(_ tags: [HubTodoTag], limit: Int) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(tags.prefix(limit))) { tag in
                HubTodoTagChip(tag: tag).frame(maxWidth: 75, alignment: .leading)
            }
            if tags.count > limit {
                Text("+\(tags.count - limit)").font(.caption2).monospacedDigit().foregroundStyle(.secondary)
            }
        }.fixedSize(horizontal: true, vertical: false)
    }

    private func taskTiming(_ task: HubTodo) -> (text: String, symbol: String)? {
        if let deadline = task.deadline {
            return (deadlineText(deadline), task.reminderLead == nil ? "calendar" : "bell")
        }
        if let date = task.completedAt, move(for: task) == nil {
            // Use the existing day/time formatting for archival timestamps too.
            return (deadlineText(HubTodoDeadline(date, timed: true, calendar: calendar)), "checkmark")
        }
        return nil
    }

    private func taskMenu(_ task: HubTodo) -> some View {
        Menu {
            Button(L("重新命名…")) { beginRename(task) }
            Button(task.completedAt == nil ? L("标记完成") : L("恢复待办")) { toggleCompletion(task.id) }
            Button(L("删除待办"), role: .destructive) {
                if store.delete([task.id]) {
                    keepScrollPosition(whenRemoving: Self.rowHeight + (editorHeights[task.id] ?? 0))
                    if expanded == task.id { expanded = nil }
                }
            }
        } label: {
            Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 16)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(.trailing, 6)
        .accessibilityLabel(L("待办操作"))
    }

    private func changeExpanded(_ id: UUID?) {
        guard id != expanded else { return }
        if let expanded { keepScrollPosition(whenRemoving: editorHeights[expanded] ?? 0) }
        expanded = id
    }

    private func keepScrollPosition(whenRemoving height: CGFloat) {
        let required = height - scrollPosition.remaining
        if required > 0 { retainedScrollSpace += ceil(required) + 1 }
    }

    private func trimScrollReserve() {
        let reclaim = min(retainedScrollSpace, max(0, scrollPosition.remaining.rounded(.down) - 1))
        if reclaim > 0 { retainedScrollSpace -= reclaim }
    }

    private func move(for task: HubTodo) -> HubTodoCompletionMove? {
        task.completedAt == nil ? nil : completionMoves[task.id]
    }

    private func displayedCompletionDate(_ task: HubTodo) -> Date? {
        move(for: task) == nil ? task.completedAt : nil
    }

    private var nextCompletionPhase: TimeInterval? {
        completionMoves.map { fading.contains($0.key) ? $0.value.removes : $0.value.startsFading }.min()
    }

    private func advanceCompletionMoves() {
        let now = ProcessInfo.processInfo.systemUptime
        let finished = Set(completionMoves.filter { $0.value.removes <= now }.keys)
        let beginning = Set(completionMoves.filter { $0.value.startsFading <= now && $0.value.removes > now }.keys)
            .subtracting(fading)
        let departing = beginning.union(finished.subtracting(fading))
        let stillVisible = departing.intersection(visibleTasks.filter { move(for: $0) != nil }.map(\.id))
        if !stillVisible.isEmpty {
            // Reserve the geometry before any of the departing rows contract.
            let extra = visibleTasks.count == stillVisible.count ? CGFloat(24) : 0
            let details = expanded.flatMap { stillVisible.contains($0) ? editorHeights[$0] : nil } ?? 0
            keepScrollPosition(whenRemoving: CGFloat(stillVisible.count) * Self.rowHeight + details + extra)
        }
        if let expanded, stillVisible.contains(expanded) { self.expanded = nil }
        fading.formUnion(beginning)
        fading.subtract(finished)
        for id in finished { completionMoves.removeValue(forKey: id) }
        if !finished.isEmpty && completionMoves.isEmpty && !showCompleted &&
            visibleTasks.allSatisfy({ $0.completedAt != nil }) {
            retainedScrollSpace = 0
        }
    }

    private static var rowHeight: CGFloat { 37 }

    private func toggleCompletion(_ id: UUID) {
        guard let task = store.task(id) else { return }
        applyCompletion([id], completed: task.completedAt == nil)
    }

    @discardableResult
    private func applyCompletion(_ ids: Set<UUID>, completed: Bool) -> Bool {
        if !completed { return store.setCompletion(ids, completed: false) }
        let changing = Set(store.tasks.filter { ids.contains($0.id) && $0.completedAt == nil }.map(\.id))
        guard !changing.isEmpty, store.setCompletion(changing, completed: true) else { return false }
        let fade = ProcessInfo.processInfo.systemUptime + 0.56
        let end = fade + (motion.enabled ? motion.selectionDuration : 0)
        for id in changing { completionMoves[id] = HubTodoCompletionMove(startsFading: fade, removes: end) }
        if let renamingID, changing.contains(renamingID) { cancelRename() }
        return true
    }

    private func showReopenedTasks(_ ids: Set<UUID>) {
        let archived = ids.subtracting(completionMoves.keys)
        for id in ids { completionMoves.removeValue(forKey: id) }
        fading.subtract(ids)

        // A second click on a checked row before it leaves simply clears that
        // check in place. Rows restored from Completed jump to their open section.
        guard isPresented, !archived.isEmpty else { return }
        if !visibleTasks.contains(where: { archived.contains($0.id) }) {
            search = ""
            store.period = .all
            store.tagFilter = nil
        }
        let open = visibleTasks.filter { $0.completedAt == nil }
        guard let first = sectioned(open).lazy.flatMap(\.tasks).first(where: { archived.contains($0.id) }) else { return }
        retainedScrollSpace = 0
        restoreFocus = HubTodoRestoreFocus(id: first.id)
    }

    private func beginSelection() {
        guard !selecting else { return }
        closeComposer()
        cancelRename()
        changeExpanded(nil)
        selecting = true
    }

    private func endSelection() {
        selecting = false
        selection.clear()
    }

    private func selectRow(_ id: UUID, in visible: [UUID], extending: Bool) {
        beginSelection()
        selection.toggle(id, extending: extending, in: visible)
    }

    private func batchControls(selected: Set<UUID>, selectable: [UUID]) -> some View {
        let tasks = store.tasks.filter { selected.contains($0.id) && move(for: $0) == nil }
        let ready = Set(tasks.map(\.id))
        return HStack(spacing: 7) {
            Button { selection.selectAll(selectable) } label: {
                Image(systemName: "checklist").frame(width: 21, height: 21)
            }
            .buttonStyle(.plain).accessibilityLabel(L("全选")).help(L("全选"))
            .disabled(selectable.isEmpty)
            Menu {
                Button(L("标记完成")) { if applyCompletion(ready, completed: true) { endSelection() } }
                    .disabled(!tasks.contains { $0.completedAt == nil })
                Button(L("恢复待办")) { if applyCompletion(ready, completed: false) { endSelection() } }
                    .disabled(!tasks.contains { $0.completedAt != nil })
                if !store.tags.isEmpty {
                    Divider()
                    Menu(L("添加标签")) {
                        ForEach(store.tags) { tag in
                            Button(tag.name) { if store.setTag(tag.id, on: ready, assigned: true) { endSelection() } }
                        }
                    }
                    Menu(L("移除标签")) {
                        ForEach(store.tags) { tag in
                            Button(tag.name) { if store.setTag(tag.id, on: ready, assigned: false) { endSelection() } }
                        }
                    }
                }
                Divider()
                Button(L("删除所选待办…"), role: .destructive) { deleteSelected(ready) }
            } label: {
                Label(L("批量操作"), systemImage: "ellipsis.circle")
            }.menuStyle(.borderlessButton).disabled(ready.isEmpty)
            Button { endSelection() } label: {
                Image(systemName: "xmark").frame(width: 21, height: 21)
            }
            .buttonStyle(.plain).accessibilityLabel(L("退出多选")).help(L("退出多选"))
        }.controlSize(.small)
    }

    private func deleteSelected(_ ids: Set<UUID>) {
        let ready = Set(store.tasks.filter { ids.contains($0.id) && move(for: $0) == nil }.map(\.id))
        guard !ready.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = L("删除 \(ready.count) 项待办？")
        alert.informativeText = L("随待办附加的原文件会保留。")
        alert.addButton(withTitle: L("取消"))
        let deleteButton = alert.addButton(withTitle: L("删除"))
        deleteButton.hasDestructiveAction = true
        guard HubWindowPresentation.runModal(alert) == .alertSecondButtonReturn else { return }
        if store.delete(ready) {
            if visibleTasks.isEmpty { retainedScrollSpace = 0 }
            else { keepScrollPosition(whenRemoving: CGFloat(ready.count) * Self.rowHeight) }
            endSelection()
        }
    }

    private func tags(for task: HubTodo) -> [HubTodoTag] { store.tags.filter { task.tags.contains($0.id) } }

    private func deadlineText(_ deadline: HubTodoDeadline) -> String {
        guard let date = deadline.displayDate(in: calendar) else { return "" }
        let style = Date.FormatStyle(date: .abbreviated, time: .omitted).locale(HubLocalization.language.locale)
        let day = calendar.isDateInToday(date) ? L("今天") : calendar.isDateInTomorrow(date) ? L("明天") : date.formatted(style)
        guard deadline.minuteOfDay != nil else { return day }
        return day + " " + date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(HubLocalization.language.locale))
    }

    private func isOverdue(_ task: HubTodo) -> Bool {
        guard task.completedAt == nil, let deadline = task.deadline, let date = deadline.displayDate(in: calendar) else { return false }
        return deadline.minuteOfDay == nil ? date < calendar.startOfDay(for: now) : date < now
    }

    private var tagMenu: some View {
        Menu {
            Button(L("全部标签")) { store.tagFilter = nil }
            if !store.tags.isEmpty { Divider() }
            ForEach(store.tags) { tag in
                Button { store.tagFilter = tag.id } label: {
                    Label(tag.name, systemImage: tagFilter == tag.id ? "checkmark" : "tag")
                }
            }
        } label: {
            if let filterTag { HubTodoTagChip(tag: filterTag) }
            else { Label(L("全部标签"), systemImage: "tag") }
        }.menuStyle(.borderlessButton).fixedSize().disabled(store.tags.isEmpty || store.loadFailed)
    }

    @ViewBuilder private var undoFooter: some View {
        if let title = store.undoTitle {
            HStack(spacing: 7) {
                Text(title).font(.caption).lineLimit(1)
                    .foregroundStyle(.secondary)
                    .layoutPriority(-1)
                Button { store.undoFromInterface() } label: {
                    Label(L("撤销"), systemImage: "arrow.uturn.backward")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain).fixedSize()
                .help(L("撤销（⌘Z）"))
                .accessibilityIdentifier("filedock.todo.undo")
            }
            .layoutPriority(-1)
        }
    }

    private func errorNotice(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            Text(message).lineLimit(2)
            Button { store.message = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).accessibilityLabel(L("关闭"))
        }
        .font(.caption).padding(.horizontal, 9).padding(.vertical, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.1)))
        .frame(maxWidth: 295, alignment: .leading)
        .padding(.leading, 14).padding(.bottom, 14)
    }

    private func preview(_ attachment: HubTodoAttachment) {
        guard let url = attachment.resolve() else { focusedAttachment = nil; store.message = L("附件找不到，可重新关联文件。"); return }
        NotificationCenter.default.post(name: Notification.Name("HubPreview"), object: nil, userInfo: ["urls": [url]])
    }
}

private struct HubTodoComposerDraft {
    var task = HubTodoDraft()
    var schedule: HubTodoScheduleDraft
    var hasDate: Bool

    init(deadline: HubTodoDeadline? = nil, tag: UUID? = nil) {
        schedule = HubTodoScheduleDraft(deadline: deadline)
        hasDate = deadline != nil
        if let tag { task.tagIDs.insert(tag) }
    }

    var submittedTask: HubTodoDraft {
        var result = task
        result.deadline = hasDate ? schedule.deadline : nil
        result.reminderLead = hasDate ? schedule.reminderLead : nil
        return result
    }
}

@MainActor
private struct HubTodoComposer: View {
    enum Field: String, CaseIterable, Identifiable {
        case note, date, tags, files
        var id: Self { self }
        var label: String {
            switch self {
            case .note: return L("备注")
            case .date: return L("日期")
            case .tags: return L("标签")
            case .files: return L("附件")
            }
        }
        var symbol: String {
            switch self {
            case .note: return "text.alignleft"
            case .date: return "calendar"
            case .tags: return "tag"
            case .files: return "paperclip"
            }
        }
    }

    @ObservedObject var store: HubTodoStore
    @Binding var draft: HubTodoComposerDraft
    let maxHeight: CGFloat
    let cancel: () -> Void
    let didCreate: (UUID) -> Void
    @State private var field: Field?
    @State private var submitting = false
    @State private var error: String?
    @State private var newTagName = ""
    @State private var newTagColor = HubTodoTagColor.blue
    @State private var addingTag = false
    @FocusState private var titleFocused: Bool

    private var selectedTags: [HubTodoTag] {
        store.tags.filter { draft.task.tagIDs.contains($0.id) } + draft.task.newTags
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(L("添加待办")).font(.callout.weight(.semibold))
            TextField(L("添加待办…"), text: $draft.task.title)
                .textFieldStyle(.roundedBorder)
                .focused($titleFocused)
                .onSubmit(submit)
            HStack(spacing: 3) {
                ForEach(Field.allCases) { value in fieldButton(value) }
                Spacer(minLength: 0)
            }
            if let field {
                ScrollView(.vertical) {
                    details(field).frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: detailHeight(field))
                .padding(7)
                .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 6))
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 7) {
                if submitting {
                    ProgressView().controlSize(.small).accessibilityLabel(L("正在创建待办…"))
                }
                Spacer()
                Button(L("取消"), action: cancel).disabled(submitting)
                Button(L("创建"), action: submit)
                    .buttonStyle(.borderedProminent)
                    .disabled(submitting || draft.task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .controlSize(.small)
        .padding(10).frame(width: 354)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.14)))
        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
        .disabled(submitting)
        .onExitCommand { if !submitting { cancel() } }
        .task {
            await Task.yield()
            if !Task.isCancelled { titleFocused = true }
        }
        .task(id: submitting) {
            guard submitting else { return }
            defer { submitting = false }
            let task = draft.submittedTask
            let error = await HubTodoReminders.validationMessage(for: task.deadline, lead: task.reminderLead)
            guard !Task.isCancelled else { return }
            if let error { self.error = error; field = .date; return }
            if let id = await store.create(task) { didCreate(id) }
            else if !Task.isCancelled { self.error = store.message ?? L("无法创建待办，请稍后重试。") }
        }
    }

    private func fieldButton(_ value: Field) -> some View {
        let active = field == value
        return Button {
            field = active ? nil : value
        } label: {
            HStack(spacing: 3) {
                Image(systemName: value.symbol)
                Text(value.label).lineLimit(1)
                if let count = indicator(value) {
                    Text(count).monospacedDigit().foregroundStyle(.secondary).accessibilityHidden(true)
                }
            }
            .font(.caption.weight(active ? .semibold : .medium))
            .padding(.horizontal, 6).padding(.vertical, 5)
            .background(.primary.opacity(active ? 0.13 : 0.045), in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func indicator(_ field: Field) -> String? {
        switch field {
        case .note: return draft.task.note.isEmpty ? nil : "•"
        case .date: return draft.hasDate ? "•" : nil
        case .tags: return selectedTags.isEmpty ? nil : String(selectedTags.count)
        case .files: return draft.task.files.isEmpty ? nil : String(draft.task.files.count)
        }
    }

    private func detailHeight(_ field: Field) -> CGFloat {
        let preferred: CGFloat
        switch field {
        case .note: preferred = 53
        case .date: preferred = draft.hasDate ? (draft.schedule.timed ? 114 : 89) : 23
        case .tags: preferred = 35 + (selectedTags.isEmpty ? 0 : 25) + (addingTag ? 31 : 0)
        case .files: preferred = 26 + min(4, CGFloat(draft.task.files.count)) * 25
        }
        // Keep the title and the creation button reachable at the panel's
        // minimum height. Only the active field has its own scroll area.
        return min(preferred, max(20, maxHeight - (error == nil ? 112 : 141)))
    }

    @ViewBuilder private func details(_ field: Field) -> some View {
        switch field {
        case .note:
            TextField(L("备注"), text: $draft.task.note, axis: .vertical)
                .lineLimit(2...4).textFieldStyle(.roundedBorder)
        case .date:
            VStack(alignment: .leading, spacing: 6) {
                Toggle(L("设置时间"), isOn: $draft.hasDate)
                if draft.hasDate { HubTodoScheduleFields(schedule: $draft.schedule) }
            }
        case .tags: tags
        case .files: files
        }
    }

    private var tags: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                if !store.tags.isEmpty {
                    Menu(L("选择标签")) {
                        ForEach(store.tags) { tag in
                            Toggle(tag.name, isOn: Binding(get: { draft.task.tagIDs.contains(tag.id) }, set: { enabled in
                                if enabled { draft.task.tagIDs.insert(tag.id) } else { draft.task.tagIDs.remove(tag.id) }
                            }))
                        }
                    }.fixedSize()
                }
                Button(L("新建标签…")) { addingTag.toggle() }
            }
            if addingTag {
                HStack(spacing: 6) {
                    TextField(L("标签名称"), text: $newTagName).textFieldStyle(.roundedBorder)
                        .onSubmit(addTag)
                    Picker(L("标签颜色"), selection: $newTagColor) {
                        ForEach(HubTodoTagColor.allCases) { Text($0.title).tag($0) }
                    }.labelsHidden().fixedSize()
                    Button(L("添加"), action: addTag)
                        .disabled(newTagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            if !selectedTags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(selectedTags) { tag in
                            Button {
                                draft.task.tagIDs.remove(tag.id)
                                draft.task.newTags.removeAll { $0.id == tag.id }
                            } label: {
                                HStack(spacing: 4) {
                                    HubTodoTagChip(tag: tag)
                                    Image(systemName: "xmark").font(.caption2).foregroundStyle(.secondary)
                                }.padding(.trailing, 3)
                            }.buttonStyle(.plain)
                            .help(L("移除标签：\(tag.name)"))
                            .accessibilityLabel(L("移除标签：\(tag.name)"))
                        }
                    }
                }
            }
        }
    }

    private var files: some View {
        VStack(alignment: .leading, spacing: 3) {
            Button {
                let chosen = hubTodoChooseAttachments()
                let combined = HubTodoStore.uniqueFileURLs(draft.task.files + chosen)
                if combined.count <= HubTodoStore.attachmentLimit { draft.task.files = combined; error = nil }
                else { error = L("每个待办最多附加 \(HubTodoStore.attachmentLimit) 个项目。") }
            } label: {
                Label(L("添加文件…"), systemImage: "paperclip")
            }
            ForEach(draft.task.files, id: \.self) { url in
                HStack(spacing: 7) {
                    Label(url.lastPathComponent, systemImage: "doc").lineLimit(1).truncationMode(.middle).help(url.path)
                    Spacer(minLength: 4)
                    Button {
                        draft.task.files.removeAll { $0 == url }
                        error = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }.buttonStyle(.plain).accessibilityLabel(L("移除附件"))
                }
                .font(.caption).frame(minHeight: 22)
            }
        }
    }

    private func addTag() {
        let name = String(newTagName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
        guard !name.isEmpty else { return }
        if let existing = HubTodoStore.findTag(named: name, in: store.tags) {
            draft.task.tagIDs.insert(existing.id)
        } else if HubTodoStore.findTag(named: name, in: draft.task.newTags) == nil {
            draft.task.newTags.append(HubTodoTag(name: name, color: newTagColor))
        }
        addingTag = false; newTagName = ""
    }

    private func submit() {
        guard !submitting, !draft.task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        error = nil
        submitting = true
    }
}

@MainActor
private func hubTodoChooseAttachments(multiple: Bool = true) -> [URL] {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = true
    panel.allowsMultipleSelection = multiple
    return HubWindowPresentation.runModal(panel) == .OK ? panel.urls : []
}

private extension HubTodoTagColor {
    var tint: Color {
        switch self {
        case .blue: return .blue
        case .purple: return .purple
        case .green: return .green
        case .orange: return .orange
        case .red: return .red
        case .gray: return .gray
        }
    }
}

private struct HubTodoTagChip: View {
    let tag: HubTodoTag
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(tag.color.tint).frame(width: 5, height: 5).accessibilityHidden(true)
            Text(tag.name).lineLimit(1)
        }
        .font(.caption).padding(.horizontal, 6).padding(.vertical, 3)
        .background(tag.color.tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 5))
    }
}

@MainActor
private struct HubTodoEditor: View {
    @ObservedObject var store: HubTodoStore
    @ObservedObject var fileModel: HubModel
    var isPresented: Bool
    let task: HubTodo
    let tags: [HubTodoTag]
    @Binding var focusedAttachment: HubTodoAttachment?
    let preview: (HubTodoAttachment) -> Void
    @State private var attachmentSelection = Set<UUID>()
    @State private var attachmentAnchor: UUID?
    @State private var renamingAttachment: UUID?
    @State private var pendingAttachmentTrash: [URL] = []
    @State private var note = ""
    @State private var showDate = false
    @State private var showNewTag = false
    @State private var tagName = ""
    @State private var tagColor = HubTodoTagColor.blue

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TextField(L("备注"), text: $note, axis: .vertical)
                    .lineLimit(1...4).textFieldStyle(.plain)
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 5))
                if note != task.note {
                    Button(L("保存")) { _ = store.edit(task.id, title: store.task(task.id)?.title ?? task.title, note: note) }
                        .controlSize(.small)
                }
            }
            .todoAttachmentControl()
            HStack(spacing: 7) {
                Button {
                    showDate.toggle()
                    showNewTag = false
                } label: {
                    Label(task.deadline == nil ? L("设置时间") : L("编辑时间"), systemImage: "calendar")
                }
                .todoAttachmentControl()
                tagEditorMenu.todoAttachmentControl()
                if task.reminderLead != nil { Image(systemName: "bell").help(L("已设提醒")).foregroundStyle(.secondary) }
                if !tags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) { ForEach(tags) { HubTodoTagChip(tag: $0) } }
                    }
                }
            }.controlSize(.small)
            if showDate { HubTodoDateEditor(store: store, task: task) { showDate = false }.todoAttachmentControl() }
            if showNewTag { newTagEditor.todoAttachmentControl() }
            Divider().opacity(0.28)
            attachments
        }
        .background(HubKeyMonitor { event in
            guard isPresented, focusedAttachment != nil, !attachmentSelection.isEmpty,
                  !HubFileDragState.isDragging, !HubWorkspaceDragState.isDragging else { return false }
            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let files = task.attachments.filter { attachmentSelection.contains($0.id) }.compactMap { $0.resolve() }
            if flags == .command && event.charactersIgnoringModifiers == "a" {
                attachmentSelection = Set(task.attachments.map(\.id)); return true
            }
            if let action = HubClipboardShortcut.resolve(keyCode: event.keyCode, modifiers: flags) {
                switch action {
                case .copy: fileModel.copyFiles(files)
                case .copyPaths: fileModel.copyPath(files)
                case .paste: return false
                }
                return true
            }
            if flags.isEmpty && [36, 76].contains(event.keyCode) {
                if attachmentSelection.count == 1 && files.count == 1 { renamingAttachment = attachmentSelection.first }
                return true
            }
            if flags.isEmpty && event.keyCode == 49 {
                NotificationCenter.default.post(name: Notification.Name("HubPreview"), object: nil, userInfo: ["urls": files]); return true
            }
            if let action = HubFinderAction.shortcut(keyCode: event.keyCode, modifiers: flags), !files.isEmpty {
                fileModel.performFinderAction(action, urls: files); return true
            }
            if flags == .command && event.keyCode == 51 { pendingAttachmentTrash = files; return true }
            if flags == .command && event.keyCode == 125 { files.forEach { NSWorkspace.shared.open($0) }; return true }
            return false
        })
        .alert(L("移到废纸篓？"), isPresented: Binding(get: { !pendingAttachmentTrash.isEmpty }, set: { if !$0 { pendingAttachmentTrash = [] } })) {
            Button(L("取消"), role: .cancel) { pendingAttachmentTrash = [] }
            Button(L("移到废纸篓"), role: .destructive) {
                let urls = pendingAttachmentTrash; pendingAttachmentTrash = []; fileModel.trashDraggedFiles(urls)
            }
        } message: { Text(L("将 \(pendingAttachmentTrash.count) 个项目移到系统废纸篓。可以在访达中恢复。")) }
        .onChange(of: attachmentSelection) { ids in
            if isPresented { store.clipboardAttachmentIDs = ids }
        }
        .onChange(of: isPresented) { active in
            if !active { renamingAttachment = nil; attachmentSelection = []; attachmentAnchor = nil }
        }
        .onAppear { note = task.note }
        .onChange(of: task.note) { note = $0 }
        .onChange(of: task.attachments.map(\.id)) { ids in
            attachmentSelection.formIntersection(ids)
            if let attachmentAnchor, !ids.contains(attachmentAnchor) { self.attachmentAnchor = nil }
            if let focusedAttachment, !ids.contains(focusedAttachment.id) { self.focusedAttachment = nil }
        }
    }

    private var tagEditorMenu: some View {
        Menu {
            if !store.tags.isEmpty {
                ForEach(store.tags) { tag in
                    Toggle(tag.name, isOn: Binding(get: { task.tags.contains(tag.id) }, set: { _ in
                        store.toggleTag(task.id, tag: tag.id)
                    }))
                }
                Divider()
            }
            Button(L("新建标签…")) { showNewTag = true; showDate = false }
        } label: {
            Label(L("标签"), systemImage: "tag")
        }.fixedSize()
    }

    private var newTagEditor: some View {
        HStack(spacing: 8) {
            TextField(L("标签名称"), text: $tagName).textFieldStyle(.roundedBorder).onSubmit(addTag)
            Picker(L("标签颜色"), selection: $tagColor) {
                ForEach(HubTodoTagColor.allCases) { color in
                    Text(color.title).tag(color)
                }
            }.labelsHidden().fixedSize()
            Circle().fill(tagColor.tint).frame(width: 9, height: 9).accessibilityHidden(true)
            Button(L("添加"), action: addTag)
                .disabled(tagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button(L("取消")) { showNewTag = false }
        }.controlSize(.small)
    }

    private func addTag() {
        guard store.addTag(task.id, name: tagName, color: tagColor) else { return }
        tagName = ""; showNewTag = false
    }

    private var attachments: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                Label(L("附件"), systemImage: "paperclip").foregroundStyle(.secondary)
                Spacer()
                Button(L("添加文件…")) { chooseAttachment(replacing: nil) }
                    .disabled(store.attaching)
                    .anchorPreference(key: HubTodoAttachmentSelectionKey.self, value: .bounds) {
                        HubTodoAttachmentSelectionRegion(controls: [$0])
                    }
            }.font(.callout)
            if !task.attachments.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 158), alignment: .leading)], alignment: .leading, spacing: 5) {
                    ForEach(task.attachments) { attachment in
                        HubTodoAttachmentTile(taskID: task.id, attachment: attachment, fileModel: fileModel,
                            attachmentSelectionCount: attachmentSelection.count,
                            renaming: Binding(get: { renamingAttachment == attachment.id }, set: { renamingAttachment = $0 ? attachment.id : nil }),
                            onTrash: { pendingAttachmentTrash = selectedFiles(for: attachment) },
                            selected: attachmentSelection.contains(attachment.id),
                            selectedURLs: { selectedFiles(for: attachment) },
                            onSelect: {
                                if !attachmentSelection.contains(attachment.id) { selectAttachment(attachment, modifiers: []) }
                            },
                            onClick: { selectAttachment(attachment, modifiers: $0) },
                            onPreview: { preview(attachment) },
                            onRelink: { chooseAttachment(replacing: attachment.id) },
                            onRemove: {
                                if focusedAttachment?.id == attachment.id { focusedAttachment = nil }
                                let ids = attachmentSelection.contains(attachment.id) ? attachmentSelection : [attachment.id]
                                store.removeAttachments(ids, from: task.id)
                            },
                            onUnavailable: { store.message = L("附件找不到，可重新关联文件。") })
                            .anchorPreference(key: HubTodoAttachmentSelectionKey.self, value: .bounds) {
                                HubTodoAttachmentSelectionRegion(items: [selectionKey(attachment.id): $0])
                            }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .transformAnchorPreference(key: HubTodoAttachmentSelectionKey.self, value: .bounds) { region, anchor in
            guard !task.attachments.isEmpty else { return }
            region.viewport = anchor
            region.taskID = task.id
            region.selected = Set(attachmentSelection.map(selectionKey))
            region.update = { keys in
                attachmentSelection = Set(task.attachments.filter { keys.contains(selectionKey($0.id)) }.map(\.id))
                focusedAttachment = task.attachments.first { attachmentSelection.contains($0.id) }
                attachmentAnchor = focusedAttachment?.id
            }
        }
    }

    private func selectionKey(_ id: UUID) -> URL {
        URL(fileURLWithPath: "/filedock-todo-selection/" + id.uuidString)
    }

    private func selectAttachment(_ attachment: HubTodoAttachment, modifiers: NSEvent.ModifierFlags) {
        let order = task.attachments.map(\.id)
        if modifiers.contains(.shift), let anchor = attachmentAnchor,
           let first = order.firstIndex(of: anchor), let last = order.firstIndex(of: attachment.id) {
            let range = Set(order[min(first, last)...max(first, last)])
            attachmentSelection = modifiers.contains(.command) ? attachmentSelection.union(range) : range
        } else if modifiers.contains(.command) {
            if attachmentSelection.remove(attachment.id) == nil { attachmentSelection.insert(attachment.id) }
            attachmentAnchor = attachment.id
        } else {
            attachmentSelection = [attachment.id]
            attachmentAnchor = attachment.id
        }
        focusedAttachment = attachmentSelection.contains(attachment.id) ? attachment :
            task.attachments.first { attachmentSelection.contains($0.id) }
    }

    private func selectedFiles(for attachment: HubTodoAttachment) -> [URL] {
        let items = attachmentSelection.contains(attachment.id)
            ? task.attachments.filter { attachmentSelection.contains($0.id) } : [attachment]
        return items.compactMap { $0.resolve() }
    }

    private func chooseAttachment(replacing: UUID?) {
        let urls = hubTodoChooseAttachments(multiple: replacing == nil)
        guard !urls.isEmpty else { return }
        if !store.attach(urls, to: task.id, replacing: replacing) {
            store.message = L("无法添加这些附件，请检查项目数或稍后重试。")
        }
    }
}

private struct HubTodoScheduleDraft: Equatable {
    var date: Date
    var timed: Bool
    var lead: Int
    var deadline: HubTodoDeadline { HubTodoDeadline(date, timed: timed) }
    var reminderLead: Int? { timed && lead >= 0 ? lead : nil }

    init(deadline: HubTodoDeadline?, lead: Int? = nil) {
        let calendar = HubTodoDeadline.localCalendar
        let now = Date()
        let nextHour = calendar.dateInterval(of: .hour, for: now)?.end ?? now
        let display = deadline?.displayDate(in: calendar) ?? nextHour
        date = deadline != nil && deadline?.minuteOfDay == nil
            ? calendar.date(bySettingHour: 9, minute: 0, second: 0, of: display) ?? display : display
        timed = deadline?.minuteOfDay != nil
        self.lead = lead ?? -1
    }
}

@MainActor
private struct HubTodoScheduleFields: View {
    @Binding var schedule: HubTodoScheduleDraft
    private var calendar: Calendar { HubTodoDeadline.localCalendar }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Button(L("今天")) { chooseDay(Date()) }
                Button(L("明天")) { chooseDay(calendar.date(byAdding: .day, value: 1, to: Date()) ?? Date()) }
                DatePicker(L("日期"), selection: $schedule.date, displayedComponents: .date).labelsHidden()
                Spacer(minLength: 0)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { time; reminder }
                VStack(alignment: .leading, spacing: 5) { time; reminder }
            }
        }
        .controlSize(.small)
        .environment(\.calendar, calendar)
    }

    private var time: some View {
        HStack(spacing: 7) {
            Toggle(L("指定时刻"), isOn: $schedule.timed)
                .onChange(of: schedule.timed) { if !$0 { schedule.lead = -1 } }
            if schedule.timed {
                DatePicker(L("时刻"), selection: $schedule.date, displayedComponents: .hourAndMinute).labelsHidden()
            }
        }.fixedSize(horizontal: true, vertical: false)
    }

    private var reminder: some View {
        Picker(L("提醒"), selection: $schedule.lead) {
            Text(L("不提醒")).tag(-1)
            Text(L("到时提醒")).tag(0)
            ForEach(HubTodoStore.reminderLeads.filter { $0 > 0 }, id: \.self) { value in
                Text(value == 1440 ? L("提前一天") : L("提前 \(value) 分钟")).tag(value)
            }
        }.fixedSize(horizontal: true, vertical: false).disabled(!schedule.timed)
    }

    private func chooseDay(_ newDate: Date) {
        let time = calendar.dateComponents([.hour, .minute], from: schedule.date)
        schedule.date = calendar.date(bySettingHour: time.hour ?? 9, minute: time.minute ?? 0, second: 0, of: newDate) ?? newDate
    }
}

@MainActor
private struct HubTodoDateEditor: View {
    @ObservedObject var store: HubTodoStore
    let task: HubTodo
    let close: () -> Void
    @State private var schedule: HubTodoScheduleDraft
    @State private var submitting = false

    init(store: HubTodoStore, task: HubTodo, close: @escaping () -> Void) {
        self.store = store; self.task = task; self.close = close
        _schedule = State(initialValue: HubTodoScheduleDraft(deadline: task.deadline, lead: task.reminderLead))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HubTodoScheduleFields(schedule: $schedule)
            HStack {
                if task.deadline != nil {
                    Button(L("清除时间")) { if store.setDeadline(task.id, nil, reminderLead: nil) { close() } }
                }
                Spacer()
                Button(L("取消"), action: close)
                Button(L("保存时间")) { submitting = true }.buttonStyle(.borderedProminent)
            }
        }
        .controlSize(.small)
        .padding(9)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
        .disabled(submitting)
        .task(id: submitting) {
            guard submitting else { return }
            defer { submitting = false }
            let deadline = schedule.deadline
            let lead = schedule.reminderLead
            let error = await HubTodoReminders.validationMessage(for: deadline, lead: lead)
            guard !Task.isCancelled else { return }
            if let error { store.message = error; return }
            if store.setDeadline(task.id, deadline, reminderLead: lead) { close() }
        }
    }
}

@MainActor
private struct HubTodoAttachmentTile: View {
    let taskID: UUID
    let attachment: HubTodoAttachment
    @ObservedObject var fileModel: HubModel
    let attachmentSelectionCount: Int
    @Binding var renaming: Bool
    let onTrash: () -> Void
    let selected: Bool
    let selectedURLs: () -> [URL]
    let onSelect: () -> Void
    let onClick: (NSEvent.ModifierFlags) -> Void
    let onPreview: () -> Void
    let onRelink: () -> Void
    let onRemove: () -> Void
    let onUnavailable: () -> Void
    @State private var url: URL?
    @State private var icon: NSImage?
    @State private var resolved = false
    @State private var renameEntry: FileEntry?
    @State private var extensionRename: String?
    @State private var folderStyleEntry: FileEntry?

    var body: some View {
        HStack(spacing: 7) {
            Group {
                if let icon { Image(nsImage: icon).resizable().aspectRatio(contentMode: .fit) }
                else { Image(systemName: resolved ? "questionmark.circle" : "doc").foregroundStyle(.secondary) }
            }.frame(width: 21, height: 21).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(url?.lastPathComponent ?? attachment.name).lineLimit(1).truncationMode(.middle)
                    .opacity(renaming ? 0 : 1)
                    .overlay {
                        if renaming, let entry = renameEntry {
                            HubInlineFileNameEditor(name: entry.url.lastPathComponent, isDirectory: entry.isDirectory,
                                isPackage: entry.isPackage, fontSize: 12,
                                onCommit: { finishRename($0, entry: entry) }, onCancel: { renaming = false })
                        }
                    }
                if resolved && url == nil { Text(L("文件不可用")).font(.caption2).foregroundStyle(.orange) }
            }
            Spacer(minLength: 0)
        }
        .font(.callout)
        .padding(.horizontal, 7).frame(minHeight: 30)
        .background(selected ? Color.accentColor.opacity(0.17) : .primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
        .overlay {
            if let url, !renaming {
                HubFileDragBridge(entryURL: url, context: HubFileDragContext(workspaceID: HubShortcutItem.todo.dragID, directory: nil),
                    sourceTodoID: taskID, selectedURLs: {
                        let files = selectedURLs()
                        return selected && files.count != attachmentSelectionCount ? [] : files
                    }, selectEntry: onSelect, onClick: onClick, onOpen: open)
            } else if !renaming {
                Color.clear.contentShape(Rectangle())
                    .onTapGesture { onClick(NSApp.currentEvent?.modifierFlags ?? []) }
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(url?.path ?? attachment.path)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: L("打开"), open)
        .accessibilityAction(named: L("快速查看"), onPreview)
        .contextMenu {
            HubTodoAttachmentMenu(model: fileModel, urls: selectedURLs(),
                allowsLinkedReveal: !selected || attachmentSelectionCount == 1,
                onRename: { onSelect(); renaming = true }, onTrash: onTrash,
                onFolderStyle: { folderStyleEntry = $0 })
            Divider()
            Button(L("重新关联文件…")) { HubWindowPresentation.performMenuAction(onRelink) }
            Divider()
            Button(L("移除附件"), role: .destructive, action: onRemove)
        }
        .onChange(of: renaming) { editing in
            if editing {
                guard let file = attachment.resolve() else { renaming = false; onUnavailable(); return }
                renameEntry = FileEntry(url: file)
            }
        }
        .sheet(item: $folderStyleEntry) { entry in
            HubFolderStyleEditor(entry: entry) { label, icon in fileModel.performFinderAction(.folderStyle(label, icon), urls: [entry.url]) }
        }
        .alert(L("更改文件扩展名？"), isPresented: Binding(get: { extensionRename != nil }, set: { if !$0 { extensionRename = nil } })) {
            Button(L("取消"), role: .cancel) { extensionRename = nil }
            Button(L("保留原扩展名")) {
                if let entry = renameEntry, let name = extensionRename {
                    fileModel.rename(entry, to: HubFileNameEditing.keepingExtension(from: entry.url.lastPathComponent, in: name))
                }
                extensionRename = nil
            }
            Button(L("使用新名称")) {
                if let entry = renameEntry, let name = extensionRename { fileModel.rename(entry, to: name) }
                extensionRename = nil
            }.keyboardShortcut(.defaultAction)
        } message: { Text(L("更改扩展名可能导致原来的应用无法识别文件，不会转换文件格式。")) }
        .onChange(of: fileModel.fileOperationsInProgress) { count in
            if count == 0 { Task { await resolve() } }
        }
        .task(id: attachment) { await resolve() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await resolve() }
        }
    }

    private func finishRename(_ name: String, entry: FileEntry) {
        renaming = false
        guard name != entry.url.lastPathComponent else { return }
        do { try HubFileOperations.validateName(name) }
        catch { fileModel.errorMessage = error.localizedDescription; return }
        if HubFileNameEditing.changesExtension(from: entry.url.lastPathComponent, to: name, isDirectory: entry.isDirectory, isPackage: entry.isPackage) {
            extensionRename = name
        } else { fileModel.rename(entry, to: name) }
    }

    private func open() {
        guard let file = attachment.resolve(), NSWorkspace.shared.open(file) else { onUnavailable(); return }
    }

    private func resolve() async {
        let file = await Task.detached(priority: .utility) { [attachment] in attachment.resolve() }.value
        guard !Task.isCancelled else { return }
        url = file
        icon = file.map { NSWorkspace.shared.icon(forFile: $0.path) }
        resolved = true
    }
}
