import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

enum WorkspaceMode: String, Codable, CaseIterable, Identifiable {
    case folder, references, recents
    var id: String { rawValue }
    var title: String { self == .folder ? L("子文件夹") : self == .recents ? L("最近使用") : L("文件夹与文件") }
    var description: String { self == .folder ? L("浏览文件夹中的全部项目，新文件自动出现。") : self == .recents ? L("自动显示最近打开过的文件。") : L("收藏所选文件与文件夹，只保存引用。") }
}

enum SortKey: String, Codable, CaseIterable, Identifiable {
    case name, size, kind, created, modified, added
    var id: String { rawValue }
    var title: String {
        switch self {
        case .name: return L("名称")
        case .size: return L("大小")
        case .kind: return L("种类")
        case .created: return L("创建日期")
        case .modified: return L("修改日期")
        case .added: return L("添加日期")
        }
    }
}

enum HubViewMode: String, Codable, CaseIterable, Identifiable {
    case grid, list, columns
    var id: String { rawValue }
    var title: String { self == .grid ? L("图标") : self == .list ? L("列表") : L("分栏") }
    var symbol: String { self == .grid ? "square.grid.2x2" : self == .list ? "list.bullet" : "rectangle.split.3x1" }
}

enum HubAppearance: String, Codable, CaseIterable, Identifiable {
    case system, dark, light
    var id: String { rawValue }
    var title: String { self == .system ? L("跟随系统") : self == .dark ? L("深色") : L("浅色") }
}

enum TriggerMode: String, Codable, CaseIterable, Identifiable {
    case both, hover, keyboard
    var id: String { rawValue }
    var title: String { self == .both ? L("鼠标与快捷键") : self == .hover ? L("仅鼠标") : L("仅快捷键") }
}

enum HotCorner: String, Codable, CaseIterable, Identifiable {
    case notch, topLeft, topRight, bottomLeft, bottomRight
    var id: String { rawValue }
    var title: String {
        switch self {
        case .notch: return L("顶部居中 / 刘海")
        case .topLeft: return L("左上角")
        case .topRight: return L("右上角")
        case .bottomLeft: return L("左下角")
        case .bottomRight: return L("右下角")
        }
    }
}

struct HubSettings: Codable, Equatable {
    // Missing in older configurations: preserve the existing Chinese interface.
    var language: String? = "system"
    var resolvedLanguage: HubLanguage { language.flatMap(HubLanguage.init(rawValue:)) ?? .simplifiedChinese }
    var appearance: String = "system"
    var backgroundTheme: String? = "liquidGlass"
    // Existing configurations used fixed dark glass, independently of the
    // solid theme. Missing/invalid values keep that appearance on upgrade.
    var glassAppearance: String? = "dark"
    var fontSize: Double = 13
    var iconSize: Double = 46
    var horizontalScroll = false
    var showScrollbar = true
    var notchClickToWake: Bool? = false
    var blockMissionControlAtNotch: Bool? = true
    var resolvedBlockMissionControlAtNotch: Bool { blockMissionControlAtNotch ?? true }
    var notchEntryThreshold: Double? = 0.75
    var resolvedNotchEntryThreshold: Double {
        let value = notchEntryThreshold ?? 0.75
        return value.isFinite ? min(2, max(0.01, value)) : 0.75
    }
    var usesNotchClickToWake: Bool { hotCorner == "notch" && notchClickToWake == true }
    var hoverDelay: Double = 0
    var autoHideDelay: Double? = 0
    var hideOnFileDragExit: Bool? = true
    var globalShortcuts: HubGlobalShortcuts? = nil
    var animationSpeed: Double? = 1.3
    var notchIntegrationStyle: String? = "embedded"
    var qqMusicEnabled: Bool? = true
    // Keep the existing enablement key and the previous QQ selection on upgrade.
    var musicPlayer: String? = "automatic"
    var favoriteWorkspaceID: UUID? = nil
    var favoriteShortcutEnabled: Bool? = true
    var recentShortcutEnabled: Bool? = false
    var shortcutOrder: [String]? = nil
    var blockedApplicationBundleIDs: [String]? = nil
    var allowedApplicationBundleIDs: [String]? = nil
    var suppressHoverInFullScreen: Bool? = nil
    var clickWakeWhenSuppressed: Bool? = false
    var stagingWorkspaceID: UUID? = nil
    var stagingEnabled: Bool? = true
    var removeEmptyStagingGroups: Bool? = nil
    var stagingViewMode: HubViewMode? = nil
    var todoShortcutEnabled: Bool? = nil
    var resolvedTodoShortcutEnabled: Bool { todoShortcutEnabled ?? false }
    var airDropEnabled: Bool? = true
    var foldersFirst: Bool? = false
    // Grouping changes presentation only; it never overwrites manual order.
    var groupsEnabled: Bool? = false
    var resolvedGroupsEnabled: Bool { groupsEnabled ?? false }
    var colorLabelFilterEnabled: Bool? = true
    var resolvedColorLabelFilterEnabled: Bool { colorLabelFilterEnabled ?? true }
    var fileTypeShortcuts: [String]? = nil
    var resolvedFileTypeShortcuts: [String] { HubFileType.normalizedShortcuts(fileTypeShortcuts ?? HubFileType.defaultShortcuts) }
    var switchDelay: Double = 0.1
    // Before this field existed, zero delay disabled ordinary hover selection.
    // normalize() captures that old intent once, independently of later edits.
    var hoverSwitchingEnabled: Bool? = true
    var resolvedHoverSwitchingEnabled: Bool { hoverSwitchingEnabled ?? (switchDelay.isFinite && switchDelay > 0) }
    var triggerMode: String = "both"
    var hotCorner: String = "notch"
    var secondaryScreens = true
    var showMenuBarIcon = true
    var width: Double = 683
    var height: Double = 400
    var launchAtLogin = true
    var lightBackgroundHex = "F4F5F7"
    var darkBackgroundHex = "#1C1C1C"

    var resolvedGlobalShortcuts: HubGlobalShortcuts { globalShortcuts ?? .defaults }
    var resolvedBackgroundTheme: String { backgroundTheme == "liquidGlass" ? "liquidGlass" : "solid" }
    var resolvedGlassAppearance: String {
        guard let glassAppearance, ["system", "dark", "light"].contains(glassAppearance) else { return "dark" }
        return glassAppearance
    }
    var resolvedAppearance: String { resolvedBackgroundTheme == "liquidGlass" ? resolvedGlassAppearance : appearance }
    var resolvedAnimationSpeed: Double {
        let value = animationSpeed ?? 1
        return value.isFinite ? min(2, max(0.5, value)) : 1
    }
    var resolvedQQMusicEnabled: Bool { qqMusicEnabled ?? true }
    var resolvedAirDropEnabled: Bool { airDropEnabled ?? true }
    var resolvedMusicPlayer: String {
        guard let musicPlayer else { return "qqMusic" }
        return ["automatic", "qqMusic", "appleMusic", "neteaseMusic"].contains(musicPlayer) ? musicPlayer : "automatic"
    }
    var resolvedFavoriteShortcutEnabled: Bool { favoriteShortcutEnabled ?? true }
    var resolvedRecentShortcutEnabled: Bool { recentShortcutEnabled ?? false }
    var resolvedShortcutOrder: [HubShortcutItem] { HubShortcutItem.normalized(shortcutOrder) }
    var resolvedBlockedApplicationBundleIDs: [String] { Self.normalizedApplicationBundleIDs(blockedApplicationBundleIDs) }
    var resolvedAllowedApplicationBundleIDs: [String] { Self.normalizedApplicationBundleIDs(allowedApplicationBundleIDs) }
    private static func normalizedApplicationBundleIDs(_ values: [String]?) -> [String] {
        Array(Set((values ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.utf8.count <= 255 && !$0.contains("\u{0}") })).sorted()
    }
    var resolvedSuppressHoverInFullScreen: Bool { suppressHoverInFullScreen ?? true }
    var resolvedClickWakeWhenSuppressed: Bool { clickWakeWhenSuppressed ?? false }
    var resolvedRemoveEmptyStagingGroups: Bool { removeEmptyStagingGroups ?? true }
    var resolvedStagingEnabled: Bool { stagingEnabled ?? true }
    var resolvedFoldersFirst: Bool { foldersFirst ?? true }
    var resolvedNotchIntegrationStyle: String {
        switch notchIntegrationStyle {
        case "embedded": return "embedded"
        case "extension": return "extension"
        default: return "connected"
        }
    }
    var resolvedAutoHideDelay: Double {
        let value = autoHideDelay ?? 0.55
        return value.isFinite ? min(3, max(0, value)) : 0.55
    }
    var resolvedHideOnFileDragExit: Bool { hideOnFileDragExit ?? true }

    mutating func normalize() {
        if let language, HubLanguage(rawValue: language) == nil { self.language = "system" }
        if shortcutOrder != nil { shortcutOrder = resolvedShortcutOrder.map(\.rawValue) }
        if !["system", "dark", "light"].contains(appearance) { appearance = "dark" }
        if backgroundTheme != nil { backgroundTheme = resolvedBackgroundTheme }
        if glassAppearance != nil { glassAppearance = resolvedGlassAppearance }
        if !["both", "hover", "keyboard"].contains(triggerMode) { triggerMode = "both" }
        if !["notch", "topLeft", "topRight", "bottomLeft", "bottomRight"].contains(hotCorner) { hotCorner = "notch" }
        fontSize = min(22, max(10, fontSize.isFinite ? fontSize : 13))
        iconSize = min(100, max(24, iconSize.isFinite ? iconSize : 46))
        hoverDelay = min(3, max(0, hoverDelay.isFinite ? hoverDelay : 0.12))
        switchDelay = min(2, max(0, switchDelay.isFinite ? switchDelay : 0.2))
        if hoverSwitchingEnabled == nil { hoverSwitchingEnabled = switchDelay > 0 }
        width = min(2000, max(540, width.isFinite ? width : 900))
        height = min(1400, max(300, height.isFinite ? height : 480))
        if animationSpeed != nil { animationSpeed = resolvedAnimationSpeed }
        if notchIntegrationStyle != nil { notchIntegrationStyle = resolvedNotchIntegrationStyle }
        if autoHideDelay != nil { autoHideDelay = resolvedAutoHideDelay }
        if notchEntryThreshold != nil { notchEntryThreshold = resolvedNotchEntryThreshold }
        if musicPlayer != nil { musicPlayer = resolvedMusicPlayer }
        if blockedApplicationBundleIDs != nil { blockedApplicationBundleIDs = resolvedBlockedApplicationBundleIDs }
        if allowedApplicationBundleIDs != nil { allowedApplicationBundleIDs = resolvedAllowedApplicationBundleIDs }
        if fileTypeShortcuts != nil { fileTypeShortcuts = resolvedFileTypeShortcuts }
    }
}

struct HubStagingColumns: Codable, Equatable {
    var count: Int? = nil
    // A responsive board can temporarily have fewer columns than the saved
    // split. Keep the weights intact until that many columns fit again.
    var widths: [Double] = []
    // An edge split fixes the new count. Folding those columns back should
    // restore automatic sizing if that was how the board started.
    var automaticBaseCount: Int? = nil

    var cardHeights: [String: Double]? = nil

    func height(for id: UUID?) -> CGFloat? {
        cardHeights?[id?.uuidString ?? "ungrouped"].map { CGFloat($0) }
    }

    mutating func setHeight(_ height: CGFloat?, for id: UUID?) {
        var heights = cardHeights ?? [:]
        heights[id?.uuidString ?? "ungrouped"] = height.map { Double(min(8192, max(94, $0))) }
        cardHeights = heights.isEmpty ? nil : heights
    }

    func removingColumn(at index: Int, visibleCount: Int) -> Self {
        var result = self
        let remaining = visibleCount - 1
        result.count = remaining
        if automaticBaseCount == remaining {
            result.count = nil
            result.automaticBaseCount = nil
        }
        if remaining > 1, widths.count == visibleCount {
            result.widths.remove(at: index)
        } else {
            result.widths = []
        }
        return result
    }

    fileprivate var isValid: Bool {
        (count.map { (1...6).contains($0) } ?? true) &&
        (automaticBaseCount.map { $0 >= 1 && $0 < (count ?? 0) } ?? true) &&
        (widths.isEmpty || (2...6).contains(widths.count)) &&
        widths.allSatisfy { $0.isFinite && $0 > 0 } &&
        (cardHeights?.allSatisfy { (94...8192).contains($0.value) } ?? true)
    }
}

struct HubStagingSlot: Codable, Equatable {
    var id: UUID?
    var column: Int? = nil

    fileprivate static func automatic(_ groups: [HubStagingGroup]) -> [Self] {
        [Self(id: nil)] + groups.map { Self(id: $0.id) }
    }

    fileprivate static func valid(_ slots: [Self], for groups: [HubStagingGroup]) -> Bool {
        slots.count == groups.count + 1 && Set(slots.map(\.id)) == Set(groups.map { Optional($0.id) } + [nil]) &&
            slots.allSatisfy { ($0.column ?? 0) >= 0 }
    }
}

struct HubStagingGroup: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var paths: [String] = []
    var color: Int? = nil
    var paletteIndex: Int? = nil

    fileprivate static func validName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 80 && name.rangeOfCharacter(from: .controlCharacters) == nil &&
            name == name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    fileprivate static func reservedName(_ name: String) -> Bool {
        name == "未分组" || name.caseInsensitiveCompare("Ungrouped") == .orderedSame
    }

    fileprivate var nameKey: String { name.folding(options: .caseInsensitive, locale: nil) }

    fileprivate var historyBytes: Int {
        paths.reduce(name.utf8.count + 64) { $0 + $1.utf8.count + 32 }
    }
}

struct Workspace: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var symbol: String = "folder"
    var customIconPath: String? = nil
    var iconOnly: Bool? = nil
    var mode: WorkspaceMode = .folder
    var rootPath: String? = nil
    var referencePaths: [String] = []
    // An explicit marker distinguishes empty boards from ordinary collections.
    // The original fixed shelf keeps its existing settings UUID.
    var stagingTab: Bool? = nil
    var isStagingTab: Bool { stagingTab == true }
    // Absent on legacy tabs, which keep their original transfer semantics.
    var projectArchived: Bool? = nil
    var retainAfterTransfer: Bool? = nil
    var isArchived: Bool { isStagingTab && projectArchived == true }
    var retainsStagedFiles: Bool { isStagingTab && retainAfterTransfer == true }
    // Membership never grants access
    // to a file: referencePaths remains the sole source of staged files.
    var stagingGroups: [HubStagingGroup]? = nil
    var stagingSlots: [HubStagingSlot]? = nil
    var stagingColumns: HubStagingColumns? = nil
    // Canonical directory path -> child names; aliases such as /var and
    // /private/var share an order, while symlink entries keep distinct names.
    var directoryOrders: [String: [String]]? = nil
    var rootURL: URL? { rootPath.map { URL(fileURLWithPath: $0, isDirectory: true) } }

    // Keep the named groups in display order for menus as well as the board.
    // The default arrangement needs no extra data in legacy configurations.
    fileprivate mutating func arrangeCards(_ slots: [HubStagingSlot]) {
        let groups = Dictionary(uniqueKeysWithValues: (stagingGroups ?? []).map { ($0.id, $0) })
        let ordered = slots.compactMap { $0.id.flatMap { groups[$0] } }
        stagingGroups = ordered.isEmpty ? nil : ordered
        stagingSlots = slots == HubStagingSlot.automatic(ordered) ? nil : slots
    }

    // Work from the complete saved board, never from filtered or clipped rows.
    // A single remaining card should also be free to split again on the next add.
    fileprivate mutating func compactStagingColumns(afterRemoving removed: HubStagingSlot? = nil) {
        var columns = stagingColumns ?? .init()
        if let removed { columns.setHeight(nil, for: removed.id) }
        stagingColumns = columns == .init() ? nil : columns
        guard stagingGroups?.isEmpty == false else {
            stagingSlots = nil
            stagingColumns = columns.height(for: nil) == nil ? nil : .init(cardHeights: columns.cardHeights)
            return
        }
        let total = (stagingGroups?.count ?? 0) + 1
        let pins = stagingSlots?.compactMap(\.column) ?? []
        let largest = max(pins.max() ?? 0, removed?.column ?? 0)
        guard largest < 6 else { return }
        let count = columns.count ?? max(columns.widths.count, largest + 1)
        guard count > 1, largest < count else { return }
        let occupied = Set(pins)
        let automatic = total - pins.count
        // Floating cards fill unpinned tracks. Preserve their room and the
        // relative order of all pinned tracks, even with an empty middle track.
        var vacancies = (0..<count).filter { !occupied.contains($0) }
        if let source = removed?.column, let i = vacancies.firstIndex(of: source) {
            vacancies.append(vacancies.remove(at: i))
        }
        let unused = vacancies.dropFirst(automatic).sorted(by: >)
        guard !unused.isEmpty else { return }
        var slots = stagingSlots ?? []
        var remaining = count
        for empty in unused {
            for i in slots.indices {
                if let col = slots[i].column, col > empty { slots[i].column = col - 1 }
            }
            columns = columns.removingColumn(at: empty, visibleCount: remaining)
            remaining -= 1
        }
        if !slots.isEmpty { stagingSlots = slots }
        stagingColumns = columns == .init() ? nil : columns
    }

    // Compare saved membership, never visible rows. A freshly created card
    // remains available until the user actually empties it.
    fileprivate mutating func removeEmptiedGroups(since previous: Workspace, enabled: Bool) {
        guard enabled, let groups = stagingGroups, let before = previous.stagingGroups else { return }
        let occupied = Set(before.lazy.filter { !$0.paths.isEmpty }.map(\.id))
        for group in groups where group.paths.isEmpty && occupied.contains(group.id) {
            removeCard(group.id)
        }
    }

    fileprivate mutating func removeCard(_ id: UUID) {
        let slots = stagingSlots ?? HubStagingSlot.automatic(stagingGroups ?? [])
        guard let removed = slots.first(where: { $0.id == id }) else { return }
        arrangeCards(slots.filter { $0.id != id })
        compactStagingColumns(afterRemoving: removed)
    }

    fileprivate mutating func reconcileStagingGroups(remap: (String) -> String = { $0 }) {
        guard var groups = stagingGroups else { return }
        var available = Set(referencePaths)
        for index in groups.indices {
            groups[index].paths = groups[index].paths.compactMap { available.remove(remap($0)) }
        }
        stagingGroups = groups.isEmpty ? nil : groups
    }
}

struct HubPathComponent: Identifiable, Equatable {
    let id: String
    let title: String
    // A reference collection is a virtual location, never a fabricated file URL.
    let url: URL?
}

struct FileEntry: Identifiable, Hashable, Sendable {
    var id: URL { url }
    let url: URL
    let name: String
    let isDirectory: Bool
    let isPackage: Bool
    let size: Int64
    let kind: String
    let created: Date?
    let modified: Date?
    let added: Date?
    let attributesModified: Date?
    let labelNumber: Int
    let tagNames: [String]
    let folderAppearance: HubFolderAppearance
    let exists: Bool
    @MainActor var icon: NSImage { HubFileIconCache.image(for: self) }
    /// Includes every displayed property, including Finder labels and custom-icon changes.
    var snapshotSignature: String {
        func timestamp(_ date: Date?) -> String { date.map { String($0.timeIntervalSinceReferenceDate) } ?? "nil" }
        let fields = [url.path, name, String(isDirectory), String(isPackage), String(size), kind,
                      timestamp(created), timestamp(modified), timestamp(added), timestamp(attributesModified), String(labelNumber), String(exists), String(folderAppearance.customIcon), folderAppearance.customization.base64EncodedString()] + tagNames
        return fields.map { "\($0.utf8.count):\($0)" }.joined()
    }
    var canNavigate: Bool { isDirectory && !isPackage }
    var sizeText: String { isDirectory ? "—" : ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }

    static let resourceKeys: Set<URLResourceKey> = [.nameKey, .localizedNameKey, .isDirectoryKey, .isPackageKey, .fileSizeKey, .localizedTypeDescriptionKey, .creationDateKey, .contentModificationDateKey, .addedToDirectoryDateKey, .attributeModificationDateKey, .labelNumberKey, .tagNamesKey]

    static func resourceValues(for url: URL,
        read: (URL, Set<URLResourceKey>) throws -> URLResourceValues = { try $0.resourceValues(forKeys: $1) }) -> URLResourceValues? {
        if let values = try? read(url, resourceKeys) { return values }
        // LaunchServices may have no localized kind string for an otherwise
        // readable item. Optional display metadata must not turn a directory
        // into a file or make navigation try to launch an application.
        if let values = try? read(url, resourceKeys.subtracting([.localizedTypeDescriptionKey])) { return values }
        if let values = try? read(url, [.nameKey, .isDirectoryKey, .isPackageKey, .fileSizeKey, .creationDateKey, .contentModificationDateKey]) { return values }
        if let values = try? read(url, [.isDirectoryKey, .isPackageKey]) { return values }
        // Some providers also omit size, timestamps, or package metadata. The
        // directory bit alone still prevents an ordinary folder being opened as
        // a file when only optional attributes are unavailable.
        return try? read(url, [.isDirectoryKey])
    }

    init(url: URL, preservingResourceCache: Bool = false) {
        // Ordinary callers need a fresh revision; new directory enumerators
        // already provide fresh, prefetched metadata for their current scan.
        var freshURL = URL(fileURLWithPath: url.path).standardizedFileURL
        freshURL.removeAllCachedResourceValues()
        self.url = freshURL
        let values = Self.resourceValues(for: preservingResourceCache ? url : freshURL)
        exists = values?.isDirectory != nil || FileManager.default.fileExists(atPath: freshURL.path)
        name = values?.localizedName ?? values?.name ?? url.lastPathComponent
        isDirectory = values?.isDirectory ?? false
        isPackage = values?.isPackage ?? false
        size = Int64(values?.fileSize ?? 0)
        kind = exists ? (values?.localizedTypeDescription ?? (isDirectory ? L("文件夹") : url.pathExtension.uppercased() + L(" 文件"))) : L("项目不可用")
        created = values?.creationDate
        modified = values?.contentModificationDate
        added = values?.addedToDirectoryDate
        attributesModified = values?.attributeModificationDate
        labelNumber = values?.labelNumber ?? 0
        tagNames = (values?.tagNames ?? []).sorted()
        folderAppearance = isDirectory && !isPackage ? HubFolderAppearance.read(freshURL) : HubFolderAppearance()
    }
}

/// A group owns its visible entries in their existing relative order. Group
/// headers never become filesystem items or participate in selection.
struct HubEntryGroup: Identifiable {
    let id: String
    let title: String
    var entries: [FileEntry]
}

enum HubEntryGrouping {
    static func groups(_ entries: [FileEntry], by key: SortKey, ascending: Bool = true, foldersFirst: Bool = false,
                       locale: Locale, calendar: Calendar = .current) -> [HubEntryGroup] {
        var result: [HubEntryGroup] = []
        var indices: [String: Int] = [:]
        var nameBuckets: [String: String] = [:]
        let other = L("其他"), folder = L("文件夹"), zero = L("空文件"), small = L("小于 1 MB")
        let medium = L("1 MB 至 100 MB"), large = L("100 MB 或更大"), unknown = L("日期未知")
        for entry in entries {
            let identifier: String
            let title: String
            var dateTitle: Date?
            switch key {
            case .name:
                let first = entry.name.first.map(String.init) ?? ""
                let bucket: String
                if let known = nameBuckets[first] { bucket = known }
                else {
                    let latin = (first.applyingTransform(.toLatin, reverse: false) ?? first)
                        .folding(options: .diacriticInsensitive, locale: locale).uppercased()
                    if let scalar = latin.unicodeScalars.first, (65...90).contains(scalar.value) { bucket = String(Character(scalar)) }
                    else if let scalar = latin.unicodeScalars.first, (48...57).contains(scalar.value) { bucket = "0–9" }
                    else { bucket = other }
                    nameBuckets[first] = bucket
                }
                identifier = "name:" + bucket; title = bucket
            case .kind:
                identifier = "kind:" + entry.kind; title = entry.kind
            case .size:
                if entry.isDirectory && !entry.isPackage { identifier = "size:folder"; title = folder }
                else if entry.size <= 0 { identifier = "size:zero"; title = zero }
                else if entry.size < 1_000_000 { identifier = "size:small"; title = small }
                else if entry.size < 100_000_000 { identifier = "size:medium"; title = medium }
                else { identifier = "size:large"; title = large }
            case .created, .modified, .added:
                let date = key == .created ? entry.created : key == .modified ? entry.modified : entry.added
                if let date {
                    let parts = calendar.dateComponents([.era, .year, .month], from: date)
                    identifier = "date:\(parts.era ?? 0):\(parts.year ?? 0):\(parts.month ?? 0)"
                    dateTitle = date; title = ""
                } else { identifier = "date:unknown"; title = unknown }
            }
            if let index = indices[identifier] { result[index].entries.append(entry) }
            else {
                indices[identifier] = result.count
                let displayed = dateTitle?.formatted(.dateTime.locale(locale).year().month(.wide)) ?? title
                result.append(HubEntryGroup(id: identifier, title: displayed, entries: [entry]))
            }
        }
        let sizeOrder = ["size:folder": 0, "size:zero": 1, "size:small": 2, "size:medium": 3, "size:large": 4]
        return result.sorted { lhs, rhs in
            if foldersFirst, key == .size, (lhs.id == "size:folder") != (rhs.id == "size:folder") {
                return lhs.id == "size:folder"
            }
            if foldersFirst, key == .kind, lhs.entries[0].canNavigate != rhs.entries[0].canNavigate {
                return lhs.entries[0].canNavigate
            }
            if key == .created || key == .modified || key == .added {
                if lhs.id == "date:unknown" { return false }
                if rhs.id == "date:unknown" { return true }
            }
            let comparison: ComparisonResult
            if key == .size {
                let a = sizeOrder[lhs.id] ?? 0, b = sizeOrder[rhs.id] ?? 0
                comparison = a == b ? .orderedSame : a < b ? .orderedAscending : .orderedDescending
            } else if key == .created || key == .modified || key == .added {
                func date(_ entry: FileEntry) -> Date? { key == .created ? entry.created : key == .modified ? entry.modified : entry.added }
                let a = date(lhs.entries[0]) ?? .distantPast, b = date(rhs.entries[0]) ?? .distantPast
                comparison = a == b ? .orderedSame : a < b ? .orderedAscending : .orderedDescending
            } else { comparison = lhs.title.localizedStandardCompare(rhs.title) }
            if comparison == .orderedSame { return lhs.id < rhs.id }
            return ascending ? comparison == .orderedAscending : comparison == .orderedDescending
        }
    }
}

enum HubFileError: LocalizedError {
    case missing(URL), invalidDestination, descendant, invalidName, noWorkspace, corruptConfig, configurationTooLarge, partial([String])
    var errorDescription: String? {
        switch self {
        case .missing(let url): return L("找不到项目：\(url.lastPathComponent)")
        case .invalidDestination: return L("请选择可写入的目标文件夹。")
        case .descendant: return L("不能把文件夹放入它自己或它的子文件夹。")
        case .invalidName: return L("名称不能为空，也不能包含 /、:，或使用 . 与 ..。")
        case .noWorkspace: return L("请先选择或添加一个工作区。")
        case .corruptConfig: return L("配置文件格式无效。")
        case .configurationTooLarge: return L("配置超过 16 MiB，未覆盖原有设置。请减少工作区或文件引用后重试。")
        case .partial(let messages): return messages.joined(separator: "\n")
        }
    }
}

/// Safe native file operations, separate from UI state so they can be exercised with fixture folders.
enum HubFileOperations {
    static func canonical(_ url: URL) -> URL { url.standardizedFileURL.resolvingSymlinksInPath() }

    static func validateName(_ name: String) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name != ".", name != "..", !name.contains("/"), !name.contains(":"), !name.contains("\0") else {
            throw HubFileError.invalidName
        }
    }

    /// Resolve parent/child selections only on a file worker, preserving the
    /// caller's order and never traversing symlinked directories as parents.
    static func topLevelURLs(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        let unique = urls.filter(\.isFileURL).map(\.standardizedFileURL).filter { seen.insert($0.path).inserted }
        var roots = Set<String>(), accepted = Set<String>()
        for source in unique.sorted(by: { $0.path.count < $1.path.count }) {
            var parent = source.deletingLastPathComponent(), nested = false
            while parent.path != source.path {
                if roots.contains(parent.path) { nested = true; break }
                if parent.path == "/" { break }
                parent.deleteLastPathComponent()
            }
            if nested { continue }
            let values = try? source.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isDirectory == true && values?.isSymbolicLink != true { roots.insert(source.path) }
            accepted.insert(source.path)
        }
        return unique.filter { accepted.contains($0.path) }
    }

    static func uniqueDestination(for source: URL, in directory: URL) -> URL {
        let fm = FileManager.default
        let base = directory.appendingPathComponent(source.lastPathComponent)
        if !fm.fileExists(atPath: base.path) { return base }
        var isDirectory: ObjCBool = false
        fm.fileExists(atPath: source.path, isDirectory: &isDirectory)
        let ext = isDirectory.boolValue ? "" : source.pathExtension
        let stem = ext.isEmpty ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent
        var index = 1
        while true {
            let suffix = index == 1 ? " copy" : " copy \(index)"
            let filename = stem + suffix + (ext.isEmpty ? "" : "." + ext)
            let result = directory.appendingPathComponent(filename)
            if !fm.fileExists(atPath: result.path) { return result }
            index += 1
        }
    }

    @discardableResult
    static func transfer(_ source: URL, to directory: URL, copy: Bool) throws -> URL {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard source.isFileURL, fm.fileExists(atPath: source.path, isDirectory: &isDir) else { throw HubFileError.missing(source) }
        var targetIsDir: ObjCBool = false
        guard directory.isFileURL, fm.fileExists(atPath: directory.path, isDirectory: &targetIsDir), targetIsDir.boolValue else {
            throw HubFileError.invalidDestination
        }
        let sourcePath = canonical(source).path
        let destinationPath = canonical(directory).path
        if isDir.boolValue && (sourcePath == "/" || sourcePath == destinationPath || destinationPath.hasPrefix(sourcePath + "/")) {
            throw HubFileError.descendant
        }
        if !copy && canonical(source.deletingLastPathComponent()) == canonical(directory) { return source }
        let target = uniqueDestination(for: source, in: directory)
        // FileManager refuses existing paths. Never remove an existing item to make a transfer succeed.
        if copy { try fm.copyItem(at: source, to: target) }
        else { try fm.moveItem(at: source, to: target) }
        return target
    }
}

/// Capture prior tag state before any metadata update; process in bounded
/// batches so a large drop never skips labeling just because Finder actions
/// have a per-request limit.
private enum HubDropLabelWork {
    struct Prior: Sendable { let label: Int; let tags: [String]; let tagSnapshot: HubDropUndo.TagSnapshot }
    struct Outcome: Sendable {
        var previous: [String: Prior] = [:]
        var changed: Set<String> = []
        var failures: [String] = []
    }
    static func validated(_ urls: [URL]) throws -> [URL] {
        guard !urls.isEmpty, urls.count <= HubModel.maximumReferences else { throw HubFinderActionError.invalidSelection }
        var files: [URL] = [], seen = Set<String>()
        for start in stride(from: 0, to: urls.count, by: 1000) {
            let batch = try HubFinderFileActions.files(Array(urls[start..<min(start + 1000, urls.count)]))
            files += batch.filter { seen.insert($0.path).inserted }
        }
        return files
    }
    static func apply(_ label: HubFinderLabel, to urls: [URL]) -> Outcome {
        var outcome = Outcome()
        var retainedBytes = 0
        for var url in urls {
            do {
                // Capture the raw tag xattr before modifying the file. Read it
                // and the color again to avoid journaling an unstable state.
                let before = try HubDropUndo.captureTags(url)
                url.removeAllCachedResourceValues()
                let values = try url.resourceValues(forKeys: [.labelNumberKey, .tagNamesKey])
                url.removeAllCachedResourceValues()
                let color = try url.resourceValues(forKeys: [.labelNumberKey]).labelNumber ?? 0
                let after = try HubDropUndo.captureTags(url)
                guard before == after, color == (values.labelNumber ?? 0) else { continue }
                let cost = before.estimatedBytes + (values.tagNames ?? []).reduce(0) { $0 + $1.utf8.count + 32 } + 256
                guard retainedBytes + cost <= 24 * 1024 * 1024 else {
                    outcome.failures.append(L("设置颜色标签失败：\(HubFileOperationUndo.Failure.tooLarge.localizedDescription)"))
                    continue
                }
                retainedBytes += cost
                outcome.previous[url.standardizedFileURL.path] = Prior(label: color, tags: values.tagNames ?? [], tagSnapshot: before)
            } catch { outcome.failures.append(L("设置颜色标签失败：\(error.localizedDescription)")) }
        }
        let captured = urls.filter { outcome.previous[$0.standardizedFileURL.path] != nil }
        for start in stride(from: 0, to: captured.count, by: 1000) {
            let batch = Array(captured[start..<min(start + 1000, captured.count)])
            do {
                let result = try HubFinderFileActions.setLabel(label.rawValue, urls: batch)
                outcome.changed.formUnion(result.changed.map { $0.standardizedFileURL.path })
                outcome.failures += result.failures.map { L("设置颜色标签失败：\($0)") }
            } catch { outcome.failures.append(L("设置颜色标签失败：\(error.localizedDescription)")) }
        }
        return outcome
    }
}

private struct HubDropReferenceUndo {
    let workspaceID: UUID
    let prior: [String]
    let expected: [String]
    var priorGroups: [HubStagingGroup]? = nil
    var expectedGroups: [HubStagingGroup]? = nil
    var priorSlots: [HubStagingSlot]? = nil
    var expectedSlots: [HubStagingSlot]? = nil

    var inverse: Self {
        Self(workspaceID: workspaceID, prior: expected, expected: prior, priorGroups: expectedGroups, expectedGroups: priorGroups,
             priorSlots: expectedSlots, expectedSlots: priorSlots)
    }
    var historyBytes: Int {
        let layout = ((priorSlots?.count ?? 0) + (expectedSlots?.count ?? 0)) * MemoryLayout<HubStagingSlot>.stride
        let paths = (prior + expected).reduce(layout) { $0 + $1.utf8.count + 32 }
        return ((priorGroups ?? []) + (expectedGroups ?? [])).reduce(paths) { $0 + $1.historyBytes }
    }
    func matches(_ workspace: Workspace) -> Bool {
        workspace.referencePaths == expected && workspace.stagingGroups == expectedGroups && workspace.stagingSlots == expectedSlots
    }
    func restore(in workspace: inout Workspace) {
        workspace.referencePaths = prior
        workspace.stagingGroups = priorGroups
        workspace.stagingSlots = priorSlots
    }
}
private struct HubDropDirectoryOrderUndo {
    let workspaceID: UUID
    let directoryPath: String
    let prior: [String]?
    let expected: [String]?
}
private struct HubWorkspaceHistoryState: Equatable {
    var workspaces: [Workspace]
    var favoriteID: UUID?
    var stagingID: UUID?
    var favorite: Bool?
    var recent: Bool?
    var staging: Bool?
    var todo: Bool?
    var shortcutOrder: [String]?
}
private struct HubWorkspaceHistory {
    var prior: HubWorkspaceHistoryState
    var expected: HubWorkspaceHistoryState
    var selected: UUID?
}
private struct HubDropUndoGroup {
    var timestamp = ProcessInfo.processInfo.systemUptime
    var workspace: HubWorkspaceHistory? = nil
    var records: [HubDropUndo.Record]
    var references: HubDropReferenceUndo?
    var directoryOrder: HubDropDirectoryOrderUndo?
    var fileRecords: [HubFileOperationUndo.Record] = []
    var modelChanges: [HubFileModelUndoChange] = []
    var completedInverse: [HubFileOperationUndo.Record] = []
    var originalRedoChanges: [HubFileModelUndoChange]? = nil
}
private struct HubFileModelUndoSnapshot {
    let workspaces: [Workspace]
    let referenceManualOrder: Bool
}
private enum HubFileModelUndoChange {
    case references(HubDropReferenceUndo)
    case order(HubDropDirectoryOrderUndo)
    case stagingColumns(workspaceID: UUID, prior: HubStagingColumns?, expected: HubStagingColumns?)
    case manualOrder(prior: Bool, expected: Bool)
}

@MainActor final class HubModel: ObservableObject {
    @Published var shortcutRegistrationErrors: [String: String] = [:]
    @Published var workspaces: [Workspace] = [] { didSet {
        invalidateEntryOrder()
        cachedStagedURLs = [:]
        cachedStagingMembership = nil
        persistIfReady()
    } }
    @Published var selectedWorkspaceID: UUID? { didSet {
        guard selectedWorkspaceID != oldValue else { return }
        navigationGeneration &+= 1; contentNeedsCommit = true
        cachedStagingMembership = nil
        setColorLabelFilter(nil); setFileTypeFilter(nil)
        if deferringWorkspaceSelectionSave { scheduleWorkspaceSelectionSave() }
        else { persistIfReady() }
    } }
    @Published private(set) var contentRevision: UInt64 = 0
    @Published private(set) var filterRevision: UInt64 = 0
    @Published var entries: [FileEntry] = [] { didSet { invalidateEntryOrder(); cachedSelectedURLs = nil; cachedFolderDropKinds = nil; cachedAvailableFileTypes = nil; cachedSourceHints = nil } }
    @Published var selectedIDs = Set<URL>() { didSet { if selectedIDs != oldValue { cachedSelectedURLs = nil; cachedCardSelections = [:]; selectionGeneration &+= 1 } } }
    @Published var search = "" { didSet { if search != oldValue { selectedIDs = [] } } }
    // A browsing filter, never a modification to Finder labels or saved order.
    @Published private(set) var colorLabelFilter: HubFinderLabel?
    @Published private(set) var fileTypeFilter: String?
    @Published var sortKey: SortKey = .modified { didSet {
        invalidateEntryOrder()
        beginPersistenceTransaction(); defer { endPersistenceTransaction() }
        if !groupingActive { referenceManualOrder = false; if readyToSave { clearDirectoryOrder() } }; persistIfReady()
    } }
    @Published var ascending = false { didSet {
        invalidateEntryOrder()
        beginPersistenceTransaction(); defer { endPersistenceTransaction() }
        if !groupingActive { referenceManualOrder = false; if readyToSave { clearDirectoryOrder() } }; persistIfReady()
    } }
    @Published var referenceManualOrder = true { didSet { invalidateEntryOrder(); persistIfReady() } }
    @Published var viewMode: HubViewMode = .grid { didSet { persistIfReady() } }
    @Published var settings = HubSettings() { didSet {
        if settings.resolvedLanguage != oldValue.resolvedLanguage { HubLocalization.select(settings.resolvedLanguage) }
        if settings.resolvedFoldersFirst != oldValue.resolvedFoldersFirst { invalidateEntryOrder() }
        if settings.resolvedGroupsEnabled != oldValue.resolvedGroupsEnabled || settings.resolvedLanguage != oldValue.resolvedLanguage {
            cachedVisibleEntries = nil; cachedVisibleGroups = nil
        }
        if !settings.resolvedColorLabelFilterEnabled { setColorLabelFilter(nil) }
        if settings.stagingWorkspaceID != oldValue.stagingWorkspaceID || settings.favoriteWorkspaceID != oldValue.favoriteWorkspaceID {
            cachedStagedURLs = [:]
            cachedStagingMembership = nil
            invalidateEntryOrder()
        }
        persistIfReady()
    } }
    @Published var pinned = false
    @Published var errorMessage: String?
    @Published private(set) var currentURL: URL? { didSet {
        invalidateEntryOrder()
        if currentURL?.standardizedFileURL.path != oldValue?.standardizedFileURL.path { contentNeedsCommit = true }
        if currentURL != oldValue { navigationGeneration &+= 1; setColorLabelFilter(nil); setFileTypeFilter(nil) }
    } }
    @Published private(set) var history: [URL] = []
    @Published private(set) var historyIndex = -1
    @Published var showHiddenFiles = false { didSet { refresh() } }
    @Published private(set) var recentFilesLoading = false
    @Published private(set) var recentFilesMessage: String?
    @Published private(set) var stagingTransferInProgress = false
    @Published private(set) var fileOperationsInProgress = 0
    @Published var dropUndoNotice: String?
    @Published var sharingInProgress = false

    private let fm = FileManager.default
    private let configurationURL: URL
    private var bookmarkData: [String: Data] = [:]
    // Session-only undo keeps authorization in RAM. Only live workspace and
    // navigation/operation scopes belong in the persisted configuration.
    private var serializedBookmarkKeys = Set<String>()
    private var activeScopes: [URL] = []
    private(set) var isInitialConfiguration = false
    private var readyToSave = false
    private var persistenceDepth = 0
    private var persistencePending = false
    private var deferringWorkspaceSelectionSave = false
    private var pendingWorkspaceSelectionSave: DispatchWorkItem?
    private var workspaceSelectionSaveGeneration: UInt = 0
    private var deferringInteractiveResize = false
    private var transferScopeURLs: [URL] = []
    private var dropScopeURLs: [UUID: [URL]] = [:]
    private var fileDropUndoStack: [HubDropUndoGroup] = []
    private var fileOperationRedoStack: [HubDropUndoGroup] = []
    private var dropUndoInProgress = false
    private var workspaceHistoryDepth = 0
    var historyDidChange: (() -> Void)?
    var undoTimestamp: TimeInterval? { fileDropUndoStack.last?.timestamp }
    var redoTimestamp: TimeInterval? { fileOperationRedoStack.last?.timestamp }
    func discardRedoHistory() { fileOperationRedoStack.removeAll() }
    var historyBusy: Bool {
        fileOperationsInProgress > 0 || stagingTransferInProgress || sharingInProgress || dropUndoInProgress || externalFileWorkInProgress()
    }

    private func workspaceHistoryState() -> HubWorkspaceHistoryState {
        .init(workspaces: workspaces, favoriteID: settings.favoriteWorkspaceID, stagingID: settings.stagingWorkspaceID,
              favorite: settings.favoriteShortcutEnabled, recent: settings.recentShortcutEnabled,
              staging: settings.stagingEnabled, todo: settings.todoShortcutEnabled, shortcutOrder: settings.shortcutOrder)
    }

    private func beginWorkspaceHistory() -> (HubWorkspaceHistoryState, UUID?)? {
        beginPersistenceTransaction()
        workspaceHistoryDepth += 1
        return workspaceHistoryDepth == 1 ? (workspaceHistoryState(), selectedWorkspaceID) : nil
    }

    private func endWorkspaceHistory(_ before: (HubWorkspaceHistoryState, UUID?)?) {
        defer { workspaceHistoryDepth -= 1; endPersistenceTransaction() }
        guard let before, before.0 != workspaceHistoryState() else { return }
        appendFileUndo(.init(workspace: .init(prior: before.0, expected: workspaceHistoryState(), selected: before.1),
                             records: [], references: nil, directoryOrder: nil))
    }

    private func restoreWorkspaceHistory(_ value: HubWorkspaceHistory) -> HubWorkspaceHistory? {
        guard workspaceHistoryState() == value.expected else {
            errorMessage = L("工作区已变化，无法安全撤销或重做。")
            return nil
        }
        let inverse = HubWorkspaceHistory(prior: value.expected, expected: value.prior, selected: selectedWorkspaceID)
        beginPersistenceTransaction()
        defer { endPersistenceTransaction() }
        workspaces = value.prior.workspaces
        settings.favoriteWorkspaceID = value.prior.favoriteID
        settings.stagingWorkspaceID = value.prior.stagingID
        settings.favoriteShortcutEnabled = value.prior.favorite
        settings.recentShortcutEnabled = value.prior.recent
        settings.stagingEnabled = value.prior.staging
        settings.todoShortcutEnabled = value.prior.todo
        settings.shortcutOrder = value.prior.shortcutOrder
        if let id = value.selected, availableWorkspaces.contains(where: { $0.id == id }) ||
            (id == HubShortcutItem.todo.dragID && settings.resolvedTodoShortcutEnabled) { selectWorkspace(id) }
        else { selectFallbackWorkspace() }
        return inverse
    }

    var canUndoFileDrop: Bool {
        !fileDropUndoStack.isEmpty && fileOperationsInProgress == 0 && !stagingTransferInProgress &&
            !sharingInProgress && !dropUndoInProgress && !externalFileWorkInProgress()
    }
    var canRedoFileOperation: Bool {
        !fileOperationRedoStack.isEmpty && fileOperationsInProgress == 0 && !stagingTransferInProgress &&
            !sharingInProgress && !dropUndoInProgress && !externalFileWorkInProgress()
    }
    private(set) var configurationWriteCount = 0
    private static let maximumConfigurationBytes = 16 * 1024 * 1024
    static let maximumWorkspaces = 2000
    nonisolated static let maximumReferences = 20000
    /// Provider imports are owned by the UI; the model also guards their lifetime
    /// before replacing configuration or releasing its security scopes.
    var externalFileWorkInProgress: () -> Bool = { false }
    private var refreshTimer: Timer?
    private var refreshGeneration = 0
    private var navigationGeneration: UInt = 0
    private var selectionGeneration: UInt = 0
    private var contentNeedsCommit = true
    private let directoryLoader: HubDirectoryLoading
    private let folderWorkspacePreparer: HubFolderWorkspacePreparing
    private var pendingFolderWorkspaceDrops = Set<UUID>()
    private var cachedFolderDropKinds: [URL: Bool]?
    private var activeDirectoryLoad: UUID?
    private var displayedDirectoryContext: RefreshContext?
    private let directorySnapshots = HubDirectorySnapshotCache<DirectorySnapshotKey>(keyByteCost: { key in
        // Virtual workspace keys retain their reference membership as well as
        // the snapshot. Include those paths in the same finite memory budget.
        key.references.reduce(MemoryLayout<DirectorySnapshotKey>.stride + (key.directory?.absoluteString.utf8.count ?? 0)) {
            $0 + MemoryLayout<String>.stride + $1.utf8.count
        }
    })
    private struct DirectorySnapshotKey: Hashable {
        var workspaceID: UUID?
        var directory: URL?
        var references: [String]
        var hidden: Bool
    }
    private func snapshotKey(_ context: RefreshContext) -> DirectorySnapshotKey? {
        guard context.directory != nil || workspaces.first(where: { $0.id == context.workspaceID })?.mode == .references else { return nil }
        return DirectorySnapshotKey(workspaceID: context.workspaceID, directory: context.directory, references: context.references, hidden: context.showHiddenFiles)
    }
    private var canonicalDirectoryPath: String? { didSet { if oldValue != canonicalDirectoryPath { invalidateEntryOrder() } } }
    private var cachedSourceHints: [URL: String]?
    private var cachedStagedURLs: [UUID: [URL]] = [:]
    private var cachedStagingMembership: [String: UUID]?
    private var cachedSelectedURLs: [URL]?
    private var cachedFileOrderURLs: [URL]?
    private var cachedOrderedEntries: [FileEntry]? { didSet { cachedFileOrderURLs = nil } }
    private var cachedVisibleEntries: (search: String, label: HubFinderLabel?, type: String?, entries: [FileEntry],
                                       stagingBuckets: [UUID?: [FileEntry]]?)? {
        didSet { cachedCardSelections = [:] }
    }
    private var cachedCardSelections: [UUID?: CardSelection] = [:]
    private var cachedAvailableFileTypes: [HubFileTypeOption]?
    private(set) var fileTypeCalculationCount = 0
    private var cachedVisibleGroups: [HubEntryGroup]?
    private var cachedVisibleGroupIndices: [URL: Int] = [:]
    private(set) var entryGroupingCalculationCount = 0
    private(set) var entryOrderCalculationCount = 0
    private var nextPeriodicRefresh: TimeInterval = 0
    private var retryDirectoryNavigation: (url: URL, selecting: URL?)?
    @Published private(set) var directoryLoading = false
    @Published private(set) var directoryLoadMessage: String?
    private var backgroundRefreshRequested = false
    private(set) var backgroundRefreshCount = 0
    var isRefreshingInBackground: Bool { activeDirectoryLoad != nil }
    private let recentFiles: HubRecentFilesProviding
    private var recentRecords: [HubRecentFile] = []
    // Retain the provider's deduplication index for row rendering.
    private var recentByURL: [URL: HubRecentFile] = [:]
    private var observingRecents = false
    private var recentGeneration = 0

    private struct SavedState: Codable {
        var version = 1
        var workspaces: [Workspace]
        var selectedWorkspaceID: UUID?
        var settings: HubSettings
        var sortKey: SortKey
        var ascending: Bool
        var viewMode: HubViewMode
        var bookmarks: [String: Data]
        var referenceManualOrder: Bool? = nil
    }

    init(storageURL: URL? = nil, demo: Bool = false, monitor: Bool = false,
         recentFiles: HubRecentFilesProviding? = nil, directoryLoader: HubDirectoryLoading? = nil,
         folderWorkspacePreparer: HubFolderWorkspacePreparing? = nil) {
        self.directoryLoader = directoryLoader ?? HubDirectoryLoader()
        self.folderWorkspacePreparer = folderWorkspacePreparer ?? HubFolderWorkspacePreparer.shared
        self.recentFiles = recentFiles ?? HubRecentFilesSource()
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("FileDock", isDirectory: true)
        self.configurationURL = storageURL ?? support.appendingPathComponent(demo ? "demo-config.json" : "config.json")
        if storageURL == nil {
            let legacy = support.deletingLastPathComponent().appendingPathComponent("FolderHubReplica", isDirectory: true)
            if !fm.fileExists(atPath: support.path), fm.fileExists(atPath: legacy.path) {
                do { try fm.moveItem(at: legacy, to: support) }
                catch { errorMessage = L("旧配置迁移失败：\(error.localizedDescription)"); return }
            }
        }

        isInitialConfiguration = !fm.fileExists(atPath: self.configurationURL.path)
        var loadedConfiguration = false
        if fm.fileExists(atPath: self.configurationURL.path) {
            do {
                try apply(data: Data(contentsOf: self.configurationURL))
                loadedConfiguration = true
            }
            catch {
                errorMessage = L("配置未能读取：\(error.localizedDescription)。原文件已保留。")
                let backup = self.configurationURL.deletingPathExtension().appendingPathExtension("unreadable-\(UUID().uuidString).json")
                do { try fm.copyItem(at: self.configurationURL, to: backup) }
                catch { errorMessage = L("配置未能读取，且无法保存备份。请检查文件权限。"); return }
            }
        }
        if workspaces.isEmpty && !loadedConfiguration {
            if demo { seedDemo(in: support.appendingPathComponent("Demo Files", isDirectory: true)) }
            else {
                workspaces = [
                    Workspace(name: "应用程序", symbol: "app.dashed", rootPath: "/Applications"),
                    Workspace(name: "收藏", symbol: "star", mode: .references)
                ]
            }
        }
        bindFavoriteWorkspaceIfNeeded()
        HubLocalization.select(settings.resolvedLanguage)
        let initial = availableWorkspaces.first(where: { $0.id == selectedWorkspaceID }) ?? availableWorkspaces.first
        if !isTodoWorkspace {
            selectedWorkspaceID = initial?.id
            currentURL = initial?.mode == .folder ? initial?.rootURL : nil
        }
        if let root = currentURL { history = [root]; historyIndex = 0 }
        readyToSave = true
        refresh()
        persistIfReady()
        if monitor {
            refreshTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in self?.refreshInBackground(ifDue: true) }
            }
        }
    }

    deinit {
        refreshTimer?.invalidate()
        pendingWorkspaceSelectionSave?.cancel()

        for url in activeScopes { url.stopAccessingSecurityScopedResource() }
    }

    var selectedWorkspace: Workspace? { workspaces.first { $0.id == selectedWorkspaceID } }
    /// Translate only built-in labels. Persisted names and user-created
    /// collections are never rewritten when the interface language changes.
    func displayName(for workspace: Workspace) -> String {
        if workspace.mode == .recents && workspace.name == "最近使用" { return L("最近使用") }
        if workspace.id == settings.stagingWorkspaceID && workspace.name == "暂存区" { return L("暂存区") }
        if workspace.name == "收藏" && workspace.id == favoriteWorkspace?.id { return L("收藏") }
        if workspace.rootPath == "/Applications" && workspace.name == "应用程序" { return L("应用程序") }
        return workspace.name
    }
    var favoriteWorkspace: Workspace? {
        if let id = settings.favoriteWorkspaceID,
           let workspace = workspaces.first(where: { $0.id == id && $0.mode == .references }) { return workspace }
        return workspaces.first { !$0.isStagingTab && $0.mode == .references && $0.name.trimmingCharacters(in: .whitespacesAndNewlines) == "收藏" }
    }
    var fixedFavoriteWorkspace: Workspace? { settings.resolvedFavoriteShortcutEnabled ? favoriteWorkspace : nil }
    var recentWorkspace: Workspace? { workspaces.first { $0.mode == .recents } }
    var fixedRecentWorkspace: Workspace? { settings.resolvedRecentShortcutEnabled ? recentWorkspace : nil }
    var stagingWorkspace: Workspace? {
        guard let id = settings.stagingWorkspaceID, id != settings.favoriteWorkspaceID else { return nil }
        return workspaces.first { $0.id == id && $0.mode == .references }
    }
    var isFixedStagingSelected: Bool {
        guard let id = selectedWorkspaceID else { return false }
        return id == stagingWorkspace?.id
    }
    var isStagingWorkspace: Bool { selectedWorkspace?.isStagingTab == true || isFixedStagingSelected }
    var currentShelf: Workspace? {
        if let selected = selectedWorkspace, selected.isStagingTab { return selected }
        return stagingWorkspace
    }
    var stagingAvailable: Bool { settings.resolvedStagingEnabled || selectedWorkspace?.isStagingTab == true }

    // Never fall back to another board for a captured asynchronous destination.
    private func shelf(withID id: UUID) -> Workspace? {
        workspaces.first { $0.id == id && $0.mode == .references &&
            ($0.isStagingTab || $0.id == settings.stagingWorkspaceID) }
    }

    private func stagedFiles(in shelf: Workspace?) -> [URL] {
        guard let shelf else { return [] }
        if let cached = cachedStagedURLs[shelf.id] { return cached }
        let paths = shelf.referencePaths.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        let result = uniquePaths(paths).map { URL(fileURLWithPath: $0) }
        cachedStagedURLs[shelf.id] = result
        return result
    }
    var stagedURLs: [URL] { stagedFiles(in: currentShelf) }
    var fixedStagedURLs: [URL] { stagedFiles(in: stagingWorkspace) }
    var isStagingRoot: Bool { isStagingWorkspace && currentURL == nil }
    var stagingCardsActive: Bool { isStagingRoot }
    var activeFileView: HubViewMode {
        get { stagingCardsActive ? (settings.stagingViewMode ?? .list) : viewMode }
        set {
            guard newValue != activeFileView else { return }
            if stagingCardsActive { settings.stagingViewMode = newValue }
            else { viewMode = newValue }
        }
    }
    var stagingGroups: [HubStagingGroup] { currentShelf?.stagingGroups ?? [] }
    var stagingSlots: [HubStagingSlot] { currentShelf?.stagingSlots ?? HubStagingSlot.automatic(stagingGroups) }
    var stagingColumns: HubStagingColumns { currentShelf?.stagingColumns ?? .init() }

    func stagingGroupID(for url: URL) -> UUID? {
        guard url.isFileURL else { return nil }
        if cachedStagingMembership == nil {
            var index: [String: UUID] = [:]
            for group in stagingGroups {
                for path in group.paths { index[path] = group.id }
            }
            cachedStagingMembership = index
        }
        return cachedStagingMembership?[url.standardizedFileURL.path]
    }
    var isTodoWorkspace: Bool { selectedWorkspaceID == HubShortcutItem.todo.dragID }
    var todoStorageURL: URL {
        configurationURL.deletingPathExtension().appendingPathExtension("todos.json")
    }
    var availableWorkspaces: [Workspace] {
        let stagingID = stagingWorkspace?.id
        let recentID = fixedRecentWorkspace?.id
        let favoriteID = favoriteWorkspace?.id
        return workspaces.filter {
            !$0.isArchived &&
            (settings.resolvedStagingEnabled || $0.id != stagingID) &&
            (settings.resolvedFavoriteShortcutEnabled || $0.id != favoriteID) &&
            ($0.mode != .recents || $0.id == recentID)
        }
    }
    var tabWorkspaces: [Workspace] {
        let favoriteID = favoriteWorkspace?.id
        let stagingID = stagingWorkspace?.id
        return workspaces.filter { !$0.isArchived && $0.id != favoriteID && $0.mode != .recents && $0.id != stagingID }
    }
    var archivedProjects: [Workspace] { workspaces.filter(\.isArchived) }
    var visibleShortcutItems: [HubShortcutItem] {
        settings.resolvedShortcutOrder.filter { item in
            switch item {
            case .favorite: return fixedFavoriteWorkspace != nil
            case .airDrop: return settings.resolvedAirDropEnabled
            case .recents: return fixedRecentWorkspace != nil
            case .staging: return settings.resolvedStagingEnabled
            case .todo: return settings.resolvedTodoShortcutEnabled
            }
        }
    }

    func reorderShortcut(sourceID: UUID, targetID: UUID, after: Bool) {
        let historyBefore = beginWorkspaceHistory()
        defer { endWorkspaceHistory(historyBefore) }
        var visible = visibleShortcutItems
        guard sourceID != targetID,
              let source = visible.firstIndex(where: { $0.dragID == sourceID }),
              visible.contains(where: { $0.dragID == targetID }) else { return }
        let moved = visible.remove(at: source)
        guard let target = visible.firstIndex(where: { $0.dragID == targetID }) else { return }
        visible.insert(moved, at: target + (after ? 1 : 0))
        let members = Set(visible), previous = settings.resolvedShortcutOrder
        var position = 0
        let reordered = previous.map { item -> HubShortcutItem in
            guard members.contains(item) else { return item }
            defer { position += 1 }
            return visible[position]
        }
        // Hidden features keep their slots, and dragging only changes the
        // toolbar order: no workspace selection, query, or file data changes.
        if reordered != previous { settings.shortcutOrder = reordered.map(\.rawValue) }
    }
    var selectedURLs: [URL] {
        guard !selectedIDs.isEmpty else { return [] }
        if let cachedSelectedURLs { return cachedSelectedURLs }
        let selection = selectedIDs
        let urls = entries.compactMap { selection.contains($0.url) ? $0.url : nil }
        cachedSelectedURLs = urls
        return urls
    }
    var selectedEntries: [FileEntry] { entries.filter { selectedIDs.contains($0.url) } }
    var canGoBack: Bool { historyIndex > 0 || (isVirtualWorkspace && currentURL != nil) }
    var canGoForward: Bool { historyIndex >= -1 && historyIndex + 1 < history.count }
    var canGoUp: Bool { currentURL != nil && currentURL?.path != "/" }
    var isReferenceRoot: Bool { selectedWorkspace?.mode == .references && currentURL == nil }
    var isVirtualWorkspace: Bool { selectedWorkspace?.mode == .references || selectedWorkspace?.mode == .recents }
    var isRecentsRoot: Bool { selectedWorkspace?.mode == .recents && currentURL == nil }
    var canReorderEntries: Bool { isReferenceRoot || currentURL != nil }
    var currentLocationDescription: String {
        currentURL?.path.replacingOccurrences(of: fm.homeDirectoryForCurrentUser.path, with: "~")
            ?? (isStagingRoot ? L("暂存文件引用 · 拖出或选择复制／移动到文件夹") : isRecentsRoot ? L("最近使用 · 按最近打开时间排列") : L("文件引用 · 原文件保持在原位置"))
    }
    func lastUsedDate(for url: URL) -> Date? {
        guard isRecentsRoot else { return nil }
        return (recentByURL[url] ?? recentByURL[url.standardizedFileURL])?.lastUsed
    }
    func isCloudPlaceholder(_ entry: FileEntry) -> Bool {
        isRecentsRoot && recentByURL[entry.url]?.metadataOnly == true
    }
    func canOpen(_ entry: FileEntry) -> Bool { entry.exists || isCloudPlaceholder(entry) }
    var breadcrumbs: [URL] {
        guard let currentURL else { return [] }
        var result = [currentURL]
        var cursor = currentURL
        while cursor.path != "/" {
            cursor.deleteLastPathComponent()
            result.insert(cursor, at: 0)
        }
        return result
    }
    var pathComponents: [HubPathComponent] {
        guard let workspace = selectedWorkspace else { return [] }
        let prefix = workspace.id.uuidString
        var components: [HubPathComponent] = []
        if isVirtualWorkspace {
            components.append(HubPathComponent(id: prefix + ":" + workspace.mode.rawValue,
                                               title: workspace.name.isEmpty ? workspace.mode == .recents ? L("最近使用") : L("文件合集") : displayName(for: workspace), url: nil))
        }
        components.append(contentsOf: breadcrumbs.map { url in
            HubPathComponent(id: prefix + ":file:" + url.path,
                             title: url.path == "/" ? "/" : url.lastPathComponent, url: url)
        })
        return components
    }
    var stagingFiltered: Bool { !search.isEmpty || colorLabelFilter != nil || fileTypeFilter != nil }

    // Resolve only when an action fires. Never expand an empty match or a
    // stale selection to the entire board, even during a directory refresh.
    var stagingActionURLs: [URL] {
        guard isStagingRoot else { return [] }
        if !selectedIDs.isEmpty {
            return stagingFiltered ? visibleEntries.compactMap { selectedIDs.contains($0.url) ? $0.url : nil } : selectedURLs
        }
        return stagingFiltered ? visibleEntries.map(\.url) : stagedURLs
    }

    var shortcutShareURLs: [URL] { isStagingRoot ? stagingActionURLs : selectedURLs }

    func sourceHint(for entry: FileEntry) -> String? {
        guard isReferenceRoot else { return nil }
        // Normal snapshots already carry the worker's result. Only injected
        // snapshots and direct entry replacements need a one-off fallback.
        if cachedSourceHints == nil { cachedSourceHints = HubSourceHints.resolve(entries.lazy.map { ($0.name, $0.url) }) }
        return cachedSourceHints?[entry.url]
    }

    var visibleEntries: [FileEntry] {
        if let cached = cachedVisibleEntries, cached.search == search, cached.label == colorLabelFilter, cached.type == fileTypeFilter { return cached.entries }
        let ordered = orderedEntries
        let matchingGroups: Set<UUID> = stagingCardsActive && !search.isEmpty
            ? Set(stagingGroups.compactMap { $0.name.localizedStandardContains(search) ? $0.id : nil }) : []
        let filtered = !stagingFiltered ? ordered : ordered.filter {
            (colorLabelFilter == nil || $0.labelNumber == colorLabelFilter?.rawValue) &&
                (fileTypeFilter == nil || HubFileType.key(for: $0) == fileTypeFilter) &&
                (search.isEmpty || $0.name.localizedStandardContains(search) ||
                    (!matchingGroups.isEmpty && stagingGroupID(for: $0.url).map(matchingGroups.contains) == true))
        }
        let result: [FileEntry]
        var stagingBuckets: [UUID?: [FileEntry]]?
        if stagingCardsActive {
            cachedVisibleGroups = nil
            cachedVisibleGroupIndices = [:]
            let groups = stagingGroups
            if groups.isEmpty {
                stagingBuckets = [nil: filtered]
                result = filtered
            } else {
                var buckets = Dictionary(grouping: filtered) { stagingGroupID(for: $0.url) }
                if buckets[nil] == nil { buckets[nil] = [] }
                stagingBuckets = buckets
                result = stagingSlots.flatMap { buckets[$0.id] ?? [] }
            }
        } else if groupingActive {
            entryGroupingCalculationCount += 1
            let groups = HubEntryGrouping.groups(filtered, by: sortKey, ascending: ascending,
                                                  foldersFirst: settings.resolvedFoldersFirst, locale: settings.resolvedLanguage.locale)
            cachedVisibleGroups = groups
            cachedVisibleGroupIndices = [:]
            for (index, group) in groups.enumerated() {
                for entry in group.entries { cachedVisibleGroupIndices[entry.url.standardizedFileURL] = index }
            }
            result = groups.flatMap(\.entries)
        } else { cachedVisibleGroups = nil; cachedVisibleGroupIndices = [:]; result = filtered }
        cachedVisibleEntries = (search, colorLabelFilter, fileTypeFilter, result, stagingBuckets)
        return result
    }

    var visibleStagingBuckets: [UUID?: [FileEntry]] {
        _ = visibleEntries
        return cachedVisibleEntries?.stagingBuckets ?? [:]
    }

    struct CardSelection {
        var first: FileEntry?
        var urls: [URL] = []
    }

    // Header, preview and scroll anchor must agree on the visible order.
    // A new filtered snapshot or a selection change invalidates all cards.
    func cardSelection(_ id: UUID?) -> CardSelection {
        let selection = selectedIDs
        guard !selection.isEmpty else { return CardSelection() }
        let buckets = visibleStagingBuckets
        if let cached = cachedCardSelections[id] { return cached }
        var result = CardSelection()
        for entry in buckets[id] ?? [] where selection.contains(entry.url) {
            if result.first == nil { result.first = entry }
            result.urls.append(entry.url)
        }
        cachedCardSelections[id] = result
        return result
    }

    /// Based only on the already loaded panel snapshot. Other filters never
    /// remove menu options, and repeated view updates reuse these small counts.
    var availableFileTypes: [HubFileTypeOption] {
        if let cachedAvailableFileTypes { return cachedAvailableFileTypes }
        fileTypeCalculationCount += 1
        var counts: [String: Int] = [:]
        for entry in entries { counts[HubFileType.key(for: entry), default: 0] += 1 }
        let keys = counts.keys.sorted {
            if $0 == $1 { return false }
            if $0 == HubFileType.folder { return true }
            if $1 == HubFileType.folder { return false }
            if $0 == HubFileType.noExtension { return false }
            if $1 == HubFileType.noExtension { return true }
            return $0 < $1
        }
        let result = keys.map { HubFileTypeOption(id: $0, count: counts[$0]!) }
        cachedAvailableFileTypes = result
        return result
    }

    var groupingActive: Bool { settings.resolvedGroupsEnabled && !isRecentsRoot && !stagingCardsActive }
    var visibleGroups: [HubEntryGroup] {
        _ = visibleEntries
        return cachedVisibleGroups ?? []
    }

    /// Resolve against the same cached display snapshot used by selection.
    func visibleGroup(containing url: URL) -> HubEntryGroup? {
        _ = visibleEntries
        guard let index = cachedVisibleGroupIndices[url.standardizedFileURL],
              let groups = cachedVisibleGroups, groups.indices.contains(index) else { return nil }
        return groups[index]
    }

    func setColorLabelFilter(_ label: HubFinderLabel?) {
        let next = settings.resolvedColorLabelFilterEnabled ? label : nil
        guard colorLabelFilter != next else { return }
        colorLabelFilter = next
        cachedVisibleEntries = nil; cachedVisibleGroups = nil
        selectedIDs = []
        announceFilterChange()
    }

    func setFileTypeFilter(_ identifier: String?) {
        let next = identifier.flatMap(HubFileType.normalizedIdentifier)
        guard fileTypeFilter != next else { return }
        fileTypeFilter = next
        cachedVisibleEntries = nil; cachedVisibleGroups = nil
        selectedIDs = []
        announceFilterChange()
    }

    private func announceFilterChange() {
        // Browsing resets filters before the new location is ready. Only a
        // committed current location can animate a subsequent filtering change.
        guard !contentNeedsCommit, selectedWorkspace != nil else { return }
        filterRevision &+= 1
    }

    func sortByColumn(_ key: SortKey) {
        guard !isRecentsRoot else { return }
        beginPersistenceTransaction()
        defer { endPersistenceTransaction() }
        if sortKey == key && (!isManualEntryOrder || groupingActive) { ascending.toggle() }
        else { sortKey = key; ascending = true }
    }

    var fileOrderURLs: [URL] {
        if let cachedFileOrderURLs { return cachedFileOrderURLs }
        let urls = orderedEntries.map(\.url)
        cachedFileOrderURLs = urls
        return urls
    }

    private var directoryOrderPath: String { canonicalDirectoryPath ?? currentURL?.standardizedFileURL.path ?? "" }

    var isManualEntryOrder: Bool {
        if isReferenceRoot { return referenceManualOrder }
        guard currentURL != nil else { return false }
        let path = directoryOrderPath
        return selectedWorkspace?.directoryOrders?[path] != nil
    }

    private func invalidateEntryOrder() { cachedOrderedEntries = nil; cachedVisibleEntries = nil; cachedVisibleGroups = nil }

    private var orderedEntries: [FileEntry] {
        if let cachedOrderedEntries { return cachedOrderedEntries }
        entryOrderCalculationCount += 1
        let result = calculateEntryOrder()
        cachedOrderedEntries = result
        return result
    }

    private func entryOrder(directory: URL?) -> HubDirectoryOrder {
        HubDirectoryOrder(key: sortKey, ascending: ascending, foldersFirst: settings.resolvedFoldersFirst,
                          preservesInputOrder: directory == nil && (isRecentsRoot || referenceManualOrder),
                          directoryOrders: directory == nil ? [:] : selectedWorkspace?.directoryOrders ?? [:])
    }

    private func calculateEntryOrder() -> [FileEntry] {
        // Explicit user sort changes can use this cached fallback. Directory
        // loading prepares the same order on the worker, before publishing.
        (try? entryOrder(directory: currentURL).sorted(entries, canonicalPath: directoryOrderPath)) ?? entries
    }

    func selectWorkspace(_ id: UUID) {
        beginPersistenceTransaction()
        let wasDeferringSelection = deferringWorkspaceSelectionSave
        deferringWorkspaceSelectionSave = true
        defer { deferringWorkspaceSelectionSave = wasDeferringSelection; endPersistenceTransaction() }
        if id == HubShortcutItem.todo.dragID {
            guard settings.resolvedTodoShortcutEnabled, !isTodoWorkspace else { return }
            clearWorkspaceSelection(selecting: id)
            return
        }
        guard let workspace = availableWorkspaces.first(where: { $0.id == id }) else { return }
        stopRecentFiles()
        selectedWorkspaceID = id
        currentURL = workspace.mode == .folder ? workspace.rootURL : nil
        history = currentURL.map { [$0] } ?? []
        historyIndex = history.isEmpty ? -1 : 0
        selectedIDs = []
        search = ""
        refresh()
    }

    func nextWorkspace(_ delta: Int = 1) {
        var ids = availableWorkspaces.map(\.id)
        if settings.resolvedTodoShortcutEnabled { ids.append(HubShortcutItem.todo.dragID) }
        guard !ids.isEmpty else { return }
        let index = selectedWorkspaceID.flatMap { ids.firstIndex(of: $0) } ?? 0
        selectWorkspace(ids[(index + delta % ids.count + ids.count) % ids.count])
    }

    /// A disabled virtual workspace keeps its saved data, but cannot keep a
    /// query, pending directory navigation, or stale selection alive offscreen.
    private func selectFallbackWorkspace(at index: Int = 0) {
        let choices = availableWorkspaces
        if !choices.isEmpty { selectWorkspace(choices[min(max(0, index), choices.count - 1)].id) }
        else if settings.resolvedTodoShortcutEnabled { selectWorkspace(HubShortcutItem.todo.dragID) }
        else { clearWorkspaceSelection() }
    }

    func setTodoShortcutVisible(_ visible: Bool) {
        let historyBefore = beginWorkspaceHistory()
        defer { endWorkspaceHistory(historyBefore) }
        guard visible != settings.resolvedTodoShortcutEnabled else { return }
        beginPersistenceTransaction()
        defer { endPersistenceTransaction() }
        settings.todoShortcutEnabled = visible
        if visible { selectWorkspace(HubShortcutItem.todo.dragID) }
        else if isTodoWorkspace { selectFallbackWorkspace() }
    }

    private func clearWorkspaceSelection(selecting id: UUID? = nil) {
        invalidateBackgroundRefresh()
        stopRecentFiles()
        retryDirectoryNavigation = nil
        displayedDirectoryContext = nil
        canonicalDirectoryPath = nil
        directoryLoadMessage = nil
        recentRecords = []
        recentByURL = [:]
        selectedWorkspaceID = id; currentURL = nil
        entries = []; selectedIDs = []; search = ""
        history = []; historyIndex = -1
    }

    @discardableResult
    func addWorkspace(name: String, symbol: String = "folder", mode: WorkspaceMode, urls: [URL]) -> Workspace? {
        let historyBefore = beginWorkspaceHistory()
        defer { endWorkspaceHistory(historyBefore) }
        if mode == .recents, recentWorkspace != nil { return addRecentWorkspace() }
        guard canAddWorkspace() else { return nil }
        let selected = mode == .recents ? [] : urls.filter(\.isFileURL).map(\.standardizedFileURL)
        let paths = mode == .references ? uniquePaths(selected.map(\.path)) : []
        guard canStoreReferences(paths) else { return nil }
        beginPersistenceTransaction()
        defer { endPersistenceTransaction() }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        (mode == .folder ? Array(selected.prefix(1)) : selected).forEach(remember)
        let workspace = Workspace(name: clean.isEmpty ? "新工作区" : clean, symbol: symbol, mode: mode,
                                  rootPath: mode == .folder ? selected.first?.path : nil,
                                  referencePaths: paths)
        workspaces.append(workspace)
        // Make the newly admitted feature selectable before opening it. A
        // rejected creation must never persist an enabled, missing shortcut.
        if mode == .recents { settings.recentShortcutEnabled = true }
        bindFavoriteWorkspaceIfNeeded()
        selectWorkspace(workspace.id)
        return workspace
    }

    /// Optimistic for external URLs whose kind is not in the current snapshot;
    /// actual folder validation and bookmarks are always prepared off-main.
    func canOfferFolderWorkspaceDrop(_ urls: [URL], knownFolderURLs: Set<URL>? = nil) -> Bool {
        guard pendingFolderWorkspaceDrops.isEmpty, fileOperationsInProgress < 3,
              let files = try? HubFolderWorkspaceDropPolicy.urls(urls, maximum: Self.maximumWorkspaces - workspaces.count) else { return false }
        return !isKnownNonFolderDrop(files, knownFolderURLs: knownFolderURLs)
    }

    private var folderDropKinds: [URL: Bool] {
        if cachedFolderDropKinds == nil {
            // FileEntry already standardizes its URL at construction.
            var kinds: [URL: Bool] = [:]
            kinds.reserveCapacity(entries.count)
            for entry in entries where kinds[entry.url] == nil {
                kinds[entry.url] = entry.exists && entry.canNavigate
            }
            cachedFolderDropKinds = kinds
        }
        return cachedFolderDropKinds ?? [:]
    }

    func isFolderDropTarget(_ url: URL) -> Bool {
        folderDropKinds[url] == true
    }

    func isKnownNonFolderDrop(_ urls: [URL], knownFolderURLs: Set<URL>? = nil) -> Bool {
        if let knownFolderURLs { return urls.contains { !knownFolderURLs.contains($0.standardizedFileURL) } }
        let kinds = folderDropKinds
        return urls.contains { kinds[$0.standardizedFileURL] == false }
    }

    func folderURLsForDrag(_ urls: [URL], including entry: FileEntry) -> Set<URL>? {
        var folders = Set<URL>()
        for source in urls {
            let url = source.standardizedFileURL
            // A single drag already has its entry, even from a parent column.
            // Only build the directory index if another URL needs resolving.
            guard let isFolder = url == entry.url ? entry.exists && entry.canNavigate : folderDropKinds[url] else { return nil }
            if isFolder { folders.insert(url) }
        }
        return folders
    }

    /// Folder tabs reference the original directories. They never copy, move,
    /// reorder or remove source files, including a drag originating in FileDock.
    @discardableResult
    func addFolderWorkspaces(_ urls: [URL], before target: UUID?) -> Bool {
        guard pendingFolderWorkspaceDrops.isEmpty, fileOperationsInProgress < 3 else { errorMessage = HubFolderWorkspaceDropError.busy.localizedDescription; return false }
        let files: [URL]
        do { files = try HubFolderWorkspaceDropPolicy.urls(urls, maximum: Self.maximumWorkspaces - workspaces.count) }
        catch { errorMessage = error.localizedDescription; return false }
        guard target == nil || tabWorkspaces.contains(where: { $0.id == target }) else {
            errorMessage = HubFolderWorkspaceDropError.targetChanged.localizedDescription; return false
        }
        let selected = selectedWorkspaceID, directory = currentURL, selection = selectedIDs, query = search
        let id = UUID()
        pendingFolderWorkspaceDrops.insert(id); fileOperationsInProgress += 1
        let admitted = folderWorkspacePreparer.prepare(files) { [weak self] result in
            guard let self, self.pendingFolderWorkspaceDrops.remove(id) != nil else { return }
            defer { self.fileOperationsInProgress -= 1 }
            do {
                let prepared = try result.get()
                guard prepared.folders.map({ $0.url.standardizedFileURL.path }) == files.map({ $0.standardizedFileURL.path }) else {
                    throw HubFolderWorkspaceDropError.invalidFiles
                }
                guard target == nil || self.tabWorkspaces.contains(where: { $0.id == target }) else {
                    throw HubFolderWorkspaceDropError.targetChanged
                }
                guard self.workspaces.count + prepared.folders.count <= Self.maximumWorkspaces else {
                    self.errorMessage = L("最多可添加 \(Self.maximumWorkspaces) 个工作区。"); return
                }
                let created = prepared.folders.map { Workspace(name: $0.name, symbol: "folder", mode: .folder, rootPath: $0.url.path) }
                guard let first = created.first else { throw HubFolderWorkspaceDropError.invalidFiles }
                var candidate = self.workspaces
                let index = target.flatMap { id in candidate.firstIndex(where: { $0.id == id }) } ?? candidate.count
                candidate.insert(contentsOf: created, at: index)
                self.pruneUnusedBookmarks()
                var bookmarks = self.bookmarkData
                var persistentBookmarks = bookmarks.filter { self.serializedBookmarkKeys.contains($0.key) }
                for item in prepared.folders {
                    if let bookmark = item.bookmark {
                        bookmarks[item.url.path] = bookmark
                        persistentBookmarks[item.url.path] = bookmark
                    }
                }
                let activate = self.selectedWorkspaceID == selected && self.currentURL == directory && self.selectedIDs == selection && self.search == query
                // Validate exactly the intended configuration before mutating
                // workspaces or adopting scopes. A batch is admitted atomically.
                let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let data = try encoder.encode(SavedState(workspaces: candidate,
                    selectedWorkspaceID: activate ? first.id : self.selectedWorkspaceID, settings: self.settings,
                    sortKey: self.sortKey, ascending: self.ascending, viewMode: self.viewMode, bookmarks: persistentBookmarks,
                    referenceManualOrder: self.referenceManualOrder))
                guard data.count <= Self.maximumConfigurationBytes else { throw HubFileError.configurationTooLarge }
                let historyBefore = self.beginWorkspaceHistory()
                defer { self.endWorkspaceHistory(historyBefore) }
                self.beginPersistenceTransaction()
                defer { self.endPersistenceTransaction() }
                self.bookmarkData = bookmarks
                for url in prepared.scopes.take() {
                    if self.activeScopes.contains(url) { url.stopAccessingSecurityScopedResource() }
                    else { self.activeScopes.append(url) }
                }
                self.workspaces = candidate
                if activate { self.selectWorkspace(first.id) }
            } catch { self.errorMessage = error.localizedDescription }
        }
        if !admitted, pendingFolderWorkspaceDrops.remove(id) != nil {
            fileOperationsInProgress -= 1
            errorMessage = HubFolderWorkspaceDropError.busy.localizedDescription
        }
        return admitted
    }

    @discardableResult
    func addRecentWorkspace() -> Workspace? {
        let historyBefore = beginWorkspaceHistory()
        defer { endWorkspaceHistory(historyBefore) }
        if let existing = recentWorkspace {
            beginPersistenceTransaction()
            defer { endPersistenceTransaction() }
            settings.recentShortcutEnabled = true
            selectWorkspace(existing.id)
            return existing
        }
        return addWorkspace(name: "最近使用", symbol: "clock", mode: .recents, urls: [])
    }

    /// The recent collection is a toggleable feature, never a regular tab.
    /// Turning it off preserves its identity and settings for the next enable.
    func setRecentShortcutVisible(_ visible: Bool) {
        let historyBefore = beginWorkspaceHistory()
        defer { endWorkspaceHistory(historyBefore) }
        guard settings.resolvedRecentShortcutEnabled != visible || (visible && recentWorkspace == nil) else { return }
        beginPersistenceTransaction()
        defer { endPersistenceTransaction() }
        if visible && recentWorkspace == nil {
            guard addRecentWorkspace() != nil else { return }
        }
        settings.recentShortcutEnabled = visible
        if !visible && selectedWorkspace?.mode == .recents { selectFallbackWorkspace() }
        else if visible && selectedWorkspaceID == nil, let recent = fixedRecentWorkspace { selectWorkspace(recent.id) }
    }

    func setFavoriteShortcutVisible(_ visible: Bool) {
        let historyBefore = beginWorkspaceHistory()
        defer { endWorkspaceHistory(historyBefore) }
        guard settings.resolvedFavoriteShortcutEnabled != visible || (visible && favoriteWorkspace == nil) else { return }
        beginPersistenceTransaction()
        defer { endPersistenceTransaction() }
        if visible {
            let creating = favoriteWorkspace == nil
            guard let favorite = favoriteWorkspace ?? addWorkspace(name: "收藏", symbol: "star", mode: .references, urls: []) else { return }
            settings.favoriteWorkspaceID = favorite.id
            settings.favoriteShortcutEnabled = true
            if creating || selectedWorkspaceID == nil { selectWorkspace(favorite.id) }
        } else {
            let wasSelected = selectedWorkspaceID == favoriteWorkspace?.id
            settings.favoriteShortcutEnabled = false
            if wasSelected { selectFallbackWorkspace() }
        }
    }

    func setWorkspaceIconOnly(id: UUID, enabled: Bool) {
        let historyBefore = beginWorkspaceHistory()
        defer { endWorkspaceHistory(historyBefore) }
        guard let index = workspaces.firstIndex(where: { $0.id == id && !$0.isArchived }) else { return }
        workspaces[index].iconOnly = enabled
    }

    @discardableResult
    func addStagingTab(named name: String, symbol: String = "tray.full", icon: String? = nil) -> Workspace? {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, canAddWorkspace(), !dropUndoInProgress else { return nil }
        let history = beginWorkspaceHistory()
        defer { endWorkspaceHistory(history) }
        let tab = Workspace(name: title, symbol: symbol, customIconPath: icon, mode: .references,
                            stagingTab: true, retainAfterTransfer: true)
        if let icon { remember(URL(fileURLWithPath: icon)) }
        workspaces.append(tab)
        selectWorkspace(tab.id)
        return tab
    }

    func canConvertCollectionToProject(_ workspace: Workspace) -> Bool {
        workspace.mode == .references && workspace.rootPath == nil && !workspace.isStagingTab &&
            workspace.id != favoriteWorkspace?.id && workspace.id != stagingWorkspace?.id
    }

    @discardableResult
    func convertCollectionToProject(_ id: UUID) -> Bool {
        guard !historyBusy, let index = workspaces.firstIndex(where: { $0.id == id }),
              canConvertCollectionToProject(workspaces[index]) else { return false }
        let history = beginWorkspaceHistory()
        defer { endWorkspaceHistory(history) }
        var project = workspaces[index]
        project.stagingTab = true
        project.retainAfterTransfer = true
        workspaces[index] = project
        selectWorkspace(id)
        return true
    }

    @discardableResult
    func setProjectRetainsFiles(_ id: UUID, enabled: Bool) -> Bool {
        guard !historyBusy, let index = workspaces.firstIndex(where: { $0.id == id && $0.isStagingTab }),
              !workspaces[index].isArchived, workspaces[index].retainsStagedFiles != enabled else { return false }
        let history = beginWorkspaceHistory()
        defer { endWorkspaceHistory(history) }
        workspaces[index].retainAfterTransfer = enabled
        return true
    }

    @discardableResult
    func setProjectArchived(_ id: UUID, archived: Bool) -> Bool {
        guard !historyBusy, let index = workspaces.firstIndex(where: { $0.id == id && $0.isStagingTab }),
              workspaces[index].isArchived != archived else { return false }
        let history = beginWorkspaceHistory()
        defer { endWorkspaceHistory(history) }
        // Keep the original position, groups and references in the same record.
        let tabIndex = tabWorkspaces.firstIndex(where: { $0.id == id })
        workspaces[index].projectArchived = archived ? true : nil
        if !archived {
            selectWorkspace(id)
        } else if selectedWorkspaceID == id {
            let tabs = tabWorkspaces
            if let tabIndex, !tabs.isEmpty { selectWorkspace(tabs[min(tabIndex, tabs.count - 1)].id) }
            else { selectFallbackWorkspace() }
        }
        return true
    }

    /// The shelf is created lazily, without changing the user's current location.
    private func ensureStagingWorkspace() -> Workspace? {
        beginPersistenceTransaction()
        defer { endPersistenceTransaction() }
        if let existing = stagingWorkspace { return existing }
        guard canAddWorkspace() else { return nil }
        let workspace = Workspace(name: "暂存区", symbol: "tray", mode: .references)
        workspaces.append(workspace)
        settings.stagingWorkspaceID = workspace.id
        return workspace
    }

    func openStagingWorkspace() {
        beginPersistenceTransaction()
        defer { endPersistenceTransaction() }
        guard settings.resolvedStagingEnabled else { return }
        guard let workspace = ensureStagingWorkspace() else { return }
        selectWorkspace(workspace.id)
    }

    func setStagingEnabled(_ enabled: Bool) {
        let historyBefore = beginWorkspaceHistory()
        defer { endWorkspaceHistory(historyBefore) }
        beginPersistenceTransaction()
        defer { endPersistenceTransaction() }
        let wasSelected = isFixedStagingSelected
        settings.stagingEnabled = enabled
        if !enabled && wasSelected { selectFallbackWorkspace() }
    }

    private static let stagingGroupLimit = 200

    var nextStagingGroupName: String? { nextGroupName(in: stagingGroups) }

    private func nextGroupName(in groups: [HubStagingGroup]) -> String? {
        guard groups.count < Self.stagingGroupLimit else { return nil }
        let names = Set(groups.map(\.nameKey))
        let base = L("新分组")
        for number in 1...(groups.count + 1) {
            let name = number == 1 ? base : "\(base) \(number)"
            if !names.contains(name.folding(options: .caseInsensitive, locale: nil)) { return name }
        }
        return nil
    }

    @discardableResult
    func arrangeStagingCards(_ slots: [HubStagingSlot], columns: HubStagingColumns? = nil) -> Bool {
        guard stagingAvailable, !stagingTransferInProgress, !dropUndoInProgress,
              let workspace = currentShelf, let index = workspaces.firstIndex(where: { $0.id == workspace.id }),
              columns?.isValid != false, HubStagingSlot.valid(slots, for: workspace.stagingGroups ?? []) else { return false }
        // An edge drop can add a column and move a card in the same gesture.
        // Publish the complete board once, with a single history entry.
        var updated = workspace
        if let columns { updated.stagingColumns = columns == HubStagingColumns() ? nil : columns }
        if slots != stagingSlots { updated.arrangeCards(slots) }
        guard updated != workspace else { return true }
        let undo = fileModelUndoSnapshot()
        workspaces[index] = updated
        rememberFileOperationUndo(from: undo)
        return true
    }

    func resetStagingArrangement() {
        arrangeStagingCards(HubStagingSlot.automatic(stagingGroups))
    }

    @discardableResult
    func setStagingColumns(_ columns: HubStagingColumns, redistribute: Bool = false) -> Bool {
        guard columns.isValid, stagingAvailable, !stagingTransferInProgress, !dropUndoInProgress else { return false }
        guard columns != stagingColumns else { return true }
        beginPersistenceTransaction()
        defer { endPersistenceTransaction() }
        guard let workspace = currentShelf ?? ensureStagingWorkspace(),
              let index = workspaces.firstIndex(where: { $0.id == workspace.id }) else { return false }
        let undo = fileModelUndoSnapshot()
        var updated = workspace
        updated.stagingColumns = columns == HubStagingColumns() ? nil : columns
        // When the column count changes, release only the column preferences.
        // In particular, the ungrouped card keeps its place in the order.
        if redistribute, columns.count != workspace.stagingColumns?.count, let slots = workspace.stagingSlots {
            updated.arrangeCards(slots.map { HubStagingSlot(id: $0.id) })
        }
        workspaces[index] = updated
        rememberFileOperationUndo(from: undo)
        return true
    }

    func stagingGroupNameIssue(_ input: String, excluding id: UUID? = nil) -> String? {
        if id == nil && stagingGroups.count >= Self.stagingGroupLimit {
            return L("暂存区最多可创建 200 个分组。")
        }
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard HubStagingGroup.validName(name) else {
            return L("请输入 1 至 80 个字符的分组名称。")
        }
        let key = name.folding(options: .caseInsensitive, locale: nil)
        guard !HubStagingGroup.reservedName(name),
              !stagingGroups.contains(where: { $0.id != id && $0.nameKey == key }) else {
            return L("已有同名分组，请换个名称。")
        }
        return nil
    }

    @discardableResult
    func createStagingGroup(named name: String, urls: [URL] = [], at index: Int? = nil,
                            column: Int? = nil, arrangedSlots: [HubStagingSlot]? = nil) -> UUID? {
        if let issue = stagingGroupNameIssue(name) { errorMessage = issue; return nil }
        var slots = arrangedSlots ?? stagingSlots
        if arrangedSlots != nil {
            guard slots.map(\.id) == stagingSlots.map(\.id), HubStagingSlot.valid(slots, for: stagingGroups) else { return nil }
        }
        let insertion = index ?? slots.count
        guard (0...slots.count).contains(insertion), (column ?? 0) >= 0 else { return nil }
        let group = HubStagingGroup(name: name.trimmingCharacters(in: .whitespacesAndNewlines), paletteIndex: stagingGroups.count)
        slots.insert(HubStagingSlot(id: group.id, column: column), at: insertion)
        return stageFiles(urls, shelfID: currentShelf?.id, refreshing: true, placement: .create(group, slots)) ? group.id : nil
    }

    @discardableResult
    func renameStagingGroup(_ id: UUID, to name: String) -> Bool {
        if let issue = stagingGroupNameIssue(name, excluding: id) { errorMessage = issue; return false }
        return editStagingGroup(id) { groups, index in groups[index].name = name.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    func removeStagingGroup(_ id: UUID) {
        editStagingGroup(id) { groups, index in groups.remove(at: index) }
    }

    func setStagingGroupColor(_ id: UUID, color: Int?) {
        guard color.map({ (1...7).contains($0) }) ?? true else { return }
        editStagingGroup(id) { groups, index in groups[index].color = color }
    }

    func moveStagingGroup(_ id: UUID, by offset: Int) {
        var slots = stagingSlots
        let named = slots.indices.filter { slots[$0].id != nil }
        guard let source = named.firstIndex(where: { slots[$0].id == id }),
              offset >= -source, offset < named.count - source, offset != 0 else { return }
        var ids = slots.compactMap(\.id)
        ids.remove(at: source)
        ids.insert(id, at: source + offset)
        for (index, groupID) in zip(named, ids) { slots[index].id = groupID }
        arrangeStagingCards(slots)
    }

    @discardableResult
    private func editStagingGroup(_ id: UUID, change: (inout [HubStagingGroup], Int) -> Void) -> Bool {
        guard stagingAvailable, !stagingTransferInProgress, !dropUndoInProgress,
              let workspace = currentShelf, let index = workspaces.firstIndex(where: { $0.id == workspace.id }),
              var groups = workspace.stagingGroups, let position = groups.firstIndex(where: { $0.id == id }) else { return false }
        change(&groups, position)
        guard groups != workspace.stagingGroups else { return true }
        let undo = fileModelUndoSnapshot()
        var updated = workspace
        if groups.contains(where: { $0.id == id }) {
            updated.stagingGroups = groups
        } else {
            updated.removeCard(id)
        }
        workspaces[index] = updated
        rememberFileOperationUndo(from: undo)
        return true
    }

    // A promised file may finish after switching tabs. Append to the
    // original board using its latest layout, never the new tab's geometry.
    func createDroppedCard(_ urls: [URL], on id: UUID) -> Bool {
        guard !urls.isEmpty, let board = shelf(withID: id), !board.isArchived else { return false }
        let groups = board.stagingGroups ?? []
        guard let name = nextGroupName(in: groups) else { return false }
        let group = HubStagingGroup(name: name, paletteIndex: groups.count)
        var slots = board.stagingSlots ?? HubStagingSlot.automatic(groups)
        slots.append(HubStagingSlot(id: group.id))
        return stageFiles(urls, shelfID: id, refreshing: true, placement: .create(group, slots))
    }

    /// A generic drop preserves membership. Only an explicit card target can
    /// take an existing item out of its group, including the ungrouped card.
    private enum StagingPlacement {
        case preserve, assign(UUID?), create(HubStagingGroup, [HubStagingSlot])
    }

    @discardableResult
    func stageFiles(_ urls: [URL], in groupID: UUID?, on board: UUID? = nil) -> Bool {
        stageFiles(urls, shelfID: board ?? currentShelf?.id, refreshing: true, placement: .assign(groupID))
    }

    /// Staging only records paths/bookmarks. It never relocates or copies source data.
    @discardableResult
    func stageFiles(_ urls: [URL]) -> Bool {
        stageFiles(urls, shelfID: currentShelf?.id, refreshing: true)
    }

    @discardableResult
    func stageOnFixedShelf(_ urls: [URL]) -> Bool {
        stageFiles(urls, shelfID: stagingWorkspace?.id, refreshing: true)
    }

    private func stageFiles(_ urls: [URL], shelfID: UUID?, refreshing: Bool, recordUndo: Bool = true,
                            placement: StagingPlacement = .preserve) -> Bool {
        beginPersistenceTransaction()
        defer { endPersistenceTransaction() }
        let destination = shelfID.flatMap { shelf(withID: $0) }
        guard shelfID == nil || destination != nil,
              destination?.isArchived != true,
              destination?.isStagingTab == true || settings.resolvedStagingEnabled,
              !stagingTransferInProgress, !dropUndoInProgress else { return false }
        let files = urls.filter(\.isFileURL).map(\.standardizedFileURL)
        var groups = destination?.stagingGroups ?? []
        let targetID: UUID?
        switch placement {
        case .create(let group, _):
            guard urls.isEmpty || !files.isEmpty else { return false }
            groups.append(group)
            targetID = group.id
        case .assign(let id):
            guard !files.isEmpty, id == nil || groups.contains(where: { $0.id == id }) else { return false }
            targetID = id
        case .preserve:
            guard !files.isEmpty else { return false }
            targetID = nil
        }
        let paths = uniquePaths(stagedFiles(in: destination).map(\.path) + files.map(\.path))
        guard canStoreReferences(paths), let workspace = destination ?? ensureStagingWorkspace(),
              let index = workspaces.firstIndex(where: { $0.id == workspace.id }) else { return false }
        // Keep the lazily created empty shelf in the snapshot. Undoing its
        // first addition clears those references, not the hidden workspace.
        let undo = recordUndo ? fileModelUndoSnapshot() : nil
        let selection = dropSelection(workspaceID: workspace.id, directory: nil, urls: files)
        var updated = workspace
        updated.referencePaths = paths
        if case .preserve = placement {
            files.forEach(remember)
        } else {
            let incoming = Set(files.map(\.path))
            for i in groups.indices {
                if groups[i].id == targetID {
                    let existing = Set(groups[i].paths)
                    groups[i].paths += paths.filter { incoming.contains($0) && !existing.contains($0) }
                } else {
                    groups[i].paths.removeAll(where: incoming.contains)
                }
            }
            updated.stagingGroups = groups.isEmpty ? nil : groups
            if case .create(_, let slots) = placement { updated.arrangeCards(slots) }
            updated.removeEmptiedGroups(since: workspace, enabled: settings.resolvedRemoveEmptyStagingGroups)
            let known = Set(workspace.referencePaths)
            for file in files where !known.contains(file.path) { remember(file) }
        }
        if updated != workspace { workspaces[index] = updated }
        if let undo { rememberFileOperationUndo(from: undo) }
        if selectedWorkspaceID == workspace.id && isStagingRoot && refreshing && !files.isEmpty {
            if paths != workspace.referencePaths { refresh(selectingDrop: selection) }
            else if case .preserve = placement { refresh(selectingDrop: selection) }
        }
        return true
    }

    func removeStagedFiles(_ urls: [URL], from boardID: UUID? = nil) {
        guard !urls.isEmpty, !stagingTransferInProgress, !dropUndoInProgress,
              let id = boardID ?? currentShelf?.id, let board = shelf(withID: id), !board.isArchived else { return }
        removeStagedPaths(Set(urls.filter(\.isFileURL).map { $0.standardizedFileURL.path }), shelfID: id)
    }

    func clearStagedFiles() {
        removeStagedFiles(isStagingRoot && stagingFiltered ? stagingActionURLs : stagedURLs)
    }

    func clearFixedShelf() {
        guard !stagingTransferInProgress, !dropUndoInProgress else { return }
        removeStagedPaths(Set(fixedStagedURLs.map(\.path)), shelfID: stagingWorkspace?.id)
    }

    private func removeStagedPaths(_ paths: Set<String>, shelfID: UUID?, recordUndo: Bool = true) {
        guard let id = shelfID, let index = workspaces.firstIndex(where: { $0.id == id }) else { return }
        beginPersistenceTransaction(); defer { endPersistenceTransaction() }
        let undo = recordUndo ? fileModelUndoSnapshot() : nil
        var updated = workspaces[index]
        updated.referencePaths.removeAll { paths.contains(URL(fileURLWithPath: $0).standardizedFileURL.path) }
        updated.reconcileStagingGroups()
        updated.removeEmptiedGroups(since: workspaces[index], enabled: settings.resolvedRemoveEmptyStagingGroups)
        workspaces[index] = updated
        if let undo { rememberFileOperationUndo(from: undo) }
        if selectedWorkspaceID == id && isStagingRoot { refresh() }
    }

    /// Completed items leave transient trays only. Failed items remain available for retry.
    /// FileManager refuses collisions; unique destinations preserve pre-existing content.
    @discardableResult
    func transferStagedFiles(_ urls: [URL], to directory: URL, copy: Bool, from boardID: UUID? = nil) async throws -> [URL] {
        guard let shelfID = boardID ?? currentShelf?.id, let sourceShelf = shelf(withID: shelfID),
              !sourceShelf.isArchived, !stagingTransferInProgress, !dropUndoInProgress else { return [] }
        let stagedPaths = Set(stagedFiles(in: sourceShelf).map(\.path))
        let requested = urls.filter(\.isFileURL).map(\.standardizedFileURL).filter { stagedPaths.contains($0.path) }
        guard !requested.isEmpty else { return [] }
        stagingTransferInProgress = true
        transferScopeURLs = requested + [directory.standardizedFileURL]
        remember(directory)
        defer { stagingTransferInProgress = false }
        let result = await Task.detached(priority: .userInitiated) {
            var completed: [(source: URL, destination: URL, directory: Bool)] = []
            var failures: [String] = []
            var undoRecords: [HubFileOperationUndo.Record] = []
            var unavailable = 0
            for source in HubFileOperations.topLevelURLs(requested) {
                let values = try? source.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                let isDirectory = values?.isDirectory == true && values?.isSymbolicLink != true
                do {
                    let target = try HubFileOperations.transfer(source, to: directory, copy: copy).standardizedFileURL
                    completed.append((source, target, isDirectory))
                    if copy || source.path != target.path {
                        do {
                            let record = copy ? try HubFileOperationUndo.created(target) : try HubFileOperationUndo.moved(from: source, to: target)
                            undoRecords.append(record)
                        } catch { unavailable += 1 }
                    }
                } catch { failures.append("\(source.lastPathComponent)：\(error.localizedDescription)") }
            }
            return (completed, failures, undoRecords, unavailable)
        }.value
        // Do not keep a persistence transaction open across await: other user actions
        // remain independently saveable while a large transfer runs.
        beginPersistenceTransaction()
        defer {
            transferScopeURLs = []
            persistIfReady()
            endPersistenceTransaction()
        }
        // Capture only once the filesystem work returns: unrelated reference
        // edits made while a large transfer ran belong to their own history.
        let undo = fileModelUndoSnapshot()
        var completedPaths = Set<String>()
        for item in result.0 {
            if !copy && item.source != item.destination {
                relocateReferences(from: item.source, to: item.destination, includingChildren: item.directory)
            }
            // Projects keep their original references on copy and follow moves.
            // Transient trays also clear descendants covered by a folder transfer.
            guard !sourceShelf.retainsStagedFiles else { continue }
            completedPaths.insert(item.source.path)
            if !copy { completedPaths.insert(item.destination.path) }
            if item.directory {
                let prefix = item.source.path + "/"
                for path in stagedPaths where path.hasPrefix(prefix) {
                    completedPaths.insert(path)
                    if !copy {
                        completedPaths.insert(item.destination.path + String(path.dropFirst(item.source.path.count)))
                    }
                }
            }
        }
        if !completedPaths.isEmpty, shelf(withID: shelfID) != nil {
            removeStagedPaths(completedPaths, shelfID: shelfID, recordUndo: false)
        }
        rememberFileOperationUndo(from: undo, records: result.2)
        if result.3 > 0 { dropUndoNotice = L("操作已完成，\(result.3) 项无法安全撤销。") }
        refresh()
        if !result.1.isEmpty { throw HubFileError.partial(result.1) }
        return result.0.map(\.destination)
    }

    private func relocateReferences(from source: URL, to destination: URL, includingChildren: Bool) {
        beginPersistenceTransaction()
        defer { endPersistenceTransaction() }
        func relocated(_ path: String) -> String {
            let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
            if normalized == source.path { return destination.path }
            if includingChildren && normalized.hasPrefix(source.path + "/") { return destination.path + String(normalized.dropFirst(source.path.count)) }
            return path
        }
        var updated = workspaces
        let oldPath = HubFileOperations.canonical(source).path
        let newPath = HubFileOperations.canonical(destination).path
        for index in updated.indices {
            updated[index].referencePaths = uniquePaths(updated[index].referencePaths.map(relocated))
            updated[index].reconcileStagingGroups(remap: relocated)
            updated[index].removeEmptiedGroups(since: workspaces[index], enabled: settings.resolvedRemoveEmptyStagingGroups)
            if let root = updated[index].rootPath { updated[index].rootPath = relocated(root) }
            if let orders = updated[index].directoryOrders {
                let moves: (String) -> Bool = { $0 == oldPath || (includingChildren && $0.hasPrefix(oldPath + "/")) }
                var migrated = orders.filter { !moves($0.key) }
                // Source order wins over stale metadata at the new path,
                // independent of Dictionary iteration order.
                for (path, names) in orders where moves(path) {
                    migrated[newPath + String(path.dropFirst(oldPath.count))] = names
                }
                updated[index].directoryOrders = migrated
            }
        }
        if workspaces != updated { workspaces = updated }
        if let location = currentURL, relocated(location.path) != location.path {
            currentURL = URL(fileURLWithPath: relocated(location.path), isDirectory: true)
        }
        let movedHistory = history.map { url in
            relocated(url.path) == url.path ? url : URL(fileURLWithPath: relocated(url.path), isDirectory: true)
        }
        if movedHistory != history { history = movedHistory }
        for oldPath in Array(bookmarkData.keys) where relocated(oldPath) != oldPath {
            bookmarkData.removeValue(forKey: oldPath)
            remember(URL(fileURLWithPath: relocated(oldPath)))
        }
        remember(destination)
    }

    func chooseStagingTransfer(copy: Bool, urls: [URL]? = nil, fixed: Bool = false) {
        guard let board = fixed ? stagingWorkspace : currentShelf, !board.isArchived, !stagingTransferInProgress else { return }
        let files = urls ?? (fixed ? fixedStagedURLs : stagingActionURLs)
        guard !files.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.title = copy ? L("复制暂存文件到…") : L("移动暂存文件到…")
        panel.prompt = copy ? L("复制到这里") : L("移动到这里")
        panel.message = board.retainsStagedFiles
            ? L("成功转移后，项目会保留文件引用。移动时引用会指向新位置。同名文件会自动改名，保留目标文件。")
            : L("成功转移的项目会从暂存区移除。同名文件会自动改名，保留目标文件。")
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.allowsMultipleSelection = false
        guard HubWindowPresentation.runModal(panel) == .OK, let directory = panel.url else { return }
        transferStagingFilesToFolder(files, directory: directory, copy: copy, from: board.id)
    }

    func transferStagingToCurrentFolder(copy: Bool) {
        guard let directory = currentURL, let id = stagingWorkspace?.id else { return }
        transferStagingFilesToFolder(fixedStagedURLs, directory: directory, copy: copy, from: id)
    }

    private func transferStagingFilesToFolder(_ files: [URL], directory: URL, copy: Bool, from id: UUID) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            do { _ = try await transferStagedFiles(files, to: directory, copy: copy, from: id) }
            catch { errorMessage = error.localizedDescription }
        }
    }

    private func bindFavoriteWorkspaceIfNeeded() {
        guard let favorite = favoriteWorkspace, settings.favoriteWorkspaceID != favorite.id else { return }
        settings.favoriteWorkspaceID = favorite.id
    }

    func updateWorkspace(_ workspace: Workspace) {
        let historyBefore = beginWorkspaceHistory()
        defer { endWorkspaceHistory(historyBefore) }
        beginPersistenceTransaction()
        defer { endPersistenceTransaction() }
        // Reject a stale editor after archiving or undoing a conversion.
        guard let index = workspaces.firstIndex(where: { $0.id == workspace.id && !$0.isArchived }),
              workspaces[index].isStagingTab == workspace.isStagingTab else { return }
        var updated = workspace
        if workspaces[index].isStagingTab {
            // A sheet may have stayed open while a drop finished.
            updated = workspaces[index]
            updated.name = workspace.name
            updated.symbol = workspace.symbol
            updated.customIconPath = workspace.customIconPath
            updated.iconOnly = workspace.iconOnly
        } else if workspace.id == stagingWorkspace?.id { updated.mode = .references; updated.rootPath = nil }
        if updated.mode == .recents {
            updated.rootPath = nil; updated.referencePaths = []; updated.directoryOrders = nil
        }
        updated.name = workspace.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if updated.name.isEmpty && updated.symbol.isEmpty && updated.customIconPath == nil { errorMessage = L("请至少保留工作区名称或图标。"); return }
        updated.referencePaths = uniquePaths(updated.referencePaths)
        updated.reconcileStagingGroups()
        updated.removeEmptiedGroups(since: workspaces[index], enabled: settings.resolvedRemoveEmptyStagingGroups)
        guard canStoreReferences(updated.referencePaths) else { return }
        // Capture a legacy name-based favorite only after admission succeeds.
        bindFavoriteWorkspaceIfNeeded()
        if let iconPath = updated.customIconPath { remember(URL(fileURLWithPath: iconPath)) }
        let rootChanged = workspaces[index].rootPath != updated.rootPath || workspaces[index].mode != updated.mode
        if fixedRecentWorkspace?.id == workspace.id && updated.mode != .recents {
            settings.recentShortcutEnabled = false
        }
        workspaces[index] = updated
        if let selectedWorkspaceID, !availableWorkspaces.contains(where: { $0.id == selectedWorkspaceID }) {
            selectFallbackWorkspace(at: index)
        } else if selectedWorkspaceID == workspace.id {
            if rootChanged { selectWorkspace(workspace.id) }
            else { refresh() }
        }
    }

    func removeWorkspace(_ id: UUID) {
        let historyBefore = beginWorkspaceHistory()
        defer { endWorkspaceHistory(historyBefore) }
        beginPersistenceTransaction()
        defer { endPersistenceTransaction() }
        if id == stagingWorkspace?.id { setStagingEnabled(false); return }
        guard let index = workspaces.firstIndex(where: { $0.id == id && !$0.isArchived }) else { return }
        let wasSelected = selectedWorkspaceID == id
        if fixedRecentWorkspace?.id == id { settings.recentShortcutEnabled = false }
        workspaces.remove(at: index)
        if wasSelected { selectFallbackWorkspace(at: index) }
    }

    func moveWorkspace(from source: IndexSet, to destination: Int) {
        let historyBefore = beginWorkspaceHistory()
        defer { endWorkspaceHistory(historyBefore) }
        beginPersistenceTransaction()
        defer { endPersistenceTransaction() }
        let selected = source.sorted().compactMap { workspaces.indices.contains($0) ? workspaces[$0] : nil }
        let adjusted = max(0, min(workspaces.count - selected.count, destination - source.filter { $0 < destination }.count))
        for index in source.sorted(by: >) where workspaces.indices.contains(index) { workspaces.remove(at: index) }
        workspaces.insert(contentsOf: selected, at: adjusted)
    }

    func reorderWorkspace(_ id: UUID, before target: UUID) {
        reorderWorkspace(id, relativeTo: target, after: false)
    }

    func reorderWorkspace(_ sourceID: UUID, relativeTo targetID: UUID, after: Bool) {
        let historyBefore = beginWorkspaceHistory()
        defer { endWorkspaceHistory(historyBefore) }
        guard sourceID != targetID,
              let source = workspaces.firstIndex(where: { $0.id == sourceID && !$0.isArchived }),
              workspaces.contains(where: { $0.id == targetID && !$0.isArchived }) else { return }
        var reordered = workspaces
        let workspace = reordered.remove(at: source)
        guard let target = reordered.firstIndex(where: { $0.id == targetID }) else { return }
        reordered.insert(workspace, at: target + (after ? 1 : 0))
        // Persist once, and leave the selected workspace and its navigation intact.
        if reordered != workspaces { workspaces = reordered }
    }

    func chooseWorkspace(mode: WorkspaceMode = .folder) {
        if mode == .recents { addRecentWorkspace(); return }
        let panel = NSOpenPanel()
        panel.title = mode == .folder ? L("选择工作区文件夹") : L("选择文件或文件夹")
        panel.canChooseDirectories = true
        panel.canChooseFiles = mode == .references
        panel.allowsMultipleSelection = mode == .references
        guard HubWindowPresentation.runModal(panel) == .OK else { return }
        let first = panel.urls.first
        addWorkspace(name: mode == .folder ? first?.lastPathComponent ?? "工作区" : "收藏", symbol: mode == .folder ? "folder" : "star", mode: mode, urls: panel.urls)
    }

    func chooseRoot() {
        guard !isStagingWorkspace else { return }
        guard var workspace = selectedWorkspace else { errorMessage = HubFileError.noWorkspace.localizedDescription; return }
        guard workspace.mode != .recents else { return }
        let panel = NSOpenPanel()
        panel.title = L("选择文件夹并授权访问")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = workspace.rootURL
        guard HubWindowPresentation.runModal(panel) == .OK, let url = panel.url else { return }
        beginPersistenceTransaction()
        defer { endPersistenceTransaction() }
        remember(url)
        workspace.mode = .folder
        workspace.rootPath = url.standardizedFileURL.path
        updateWorkspace(workspace)
    }

    func addReferences() {
        guard selectedWorkspace?.mode == .references else { chooseWorkspace(mode: .references); return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        guard HubWindowPresentation.runModal(panel) == .OK else { return }
        appendReferences(panel.urls)
    }

    func appendReferences(_ urls: [URL]) {
        beginPersistenceTransaction()
        defer { endPersistenceTransaction() }
        guard !dropUndoInProgress else { return }
        if isStagingRoot { _ = stageFiles(urls); return }
        guard let index = workspaces.firstIndex(where: { $0.id == selectedWorkspaceID }), workspaces[index].mode == .references else { return }
        let files = urls.filter(\.isFileURL).map(\.standardizedFileURL)
        let paths = uniquePaths(workspaces[index].referencePaths + files.map(\.path))
        guard canStoreReferences(paths) else { return }
        let undo = fileModelUndoSnapshot()
        let selection = dropSelection(workspaceID: selectedWorkspaceID, directory: nil, urls: files)
        files.forEach(remember)
        workspaces[index].referencePaths = paths
        rememberFileOperationUndo(from: undo)
        refresh(selectingDrop: selection)
    }

    func removeReferences(_ urls: [URL]) {
        guard !dropUndoInProgress else { return }
        if isStagingWorkspace { removeStagedFiles(urls); return }
        guard let index = workspaces.firstIndex(where: { $0.id == selectedWorkspaceID }), workspaces[index].mode == .references else { return }
        beginPersistenceTransaction(); defer { endPersistenceTransaction() }
        let paths = Set(urls.map { $0.standardizedFileURL.path })
        let undo = fileModelUndoSnapshot()
        workspaces[index].referencePaths.removeAll { paths.contains(URL(fileURLWithPath: $0).standardizedFileURL.path) }
        rememberFileOperationUndo(from: undo)
        selectedIDs.subtract(urls)
        refresh()
    }

    /// Change only the slots occupied by visible members of this card.
    /// Hidden rows, other groups and references still loading retain their places.
    @discardableResult
    func reorderStagingRows(_ urls: [URL], in group: UUID?, before target: URL?) -> Bool {
        guard stagingCardsActive, !stagingTransferInProgress, !dropUndoInProgress,
              let index = workspaces.firstIndex(where: { $0.id == selectedWorkspaceID }),
              let rows = visibleStagingBuckets[group], !urls.isEmpty else { return false }
        let paths = rows.map { $0.url.standardizedFileURL.path }
        let visible = Set(paths)
        let moving = Set(urls.map { $0.standardizedFileURL.path })
        guard moving.count == urls.count, moving.isSubset(of: visible) else { return false }
        var reordered = paths.filter { !moving.contains($0) }
        let insertion: Int
        if let target {
            guard let i = reordered.firstIndex(of: target.standardizedFileURL.path) else { return false }
            insertion = i
        } else { insertion = reordered.count }
        reordered.insert(contentsOf: paths.filter(moving.contains), at: insertion)
        guard reordered != paths else { return true }
        var all = workspaces[index].referencePaths
        if !referenceManualOrder {
            let loaded = orderedEntries.map { $0.url.standardizedFileURL.path }
            let known = Set(loaded)
            guard known.isSubset(of: Set(all)), known.count == loaded.count else { return false }
            all = loaded + all.filter { !known.contains($0) }
        }
        let indices = all.indices.filter { visible.contains(all[$0]) }
        guard indices.count == reordered.count else { return false }
        for (i, path) in zip(indices, reordered) { all[i] = path }
        let undo = fileModelUndoSnapshot()
        let selection = dropSelection(workspaceID: selectedWorkspaceID, directory: nil, urls: urls)
        beginPersistenceTransaction()
        defer { endPersistenceTransaction() }
        workspaces[index].referencePaths = all
        referenceManualOrder = true
        rememberFileOperationUndo(from: undo)
        refresh(selectingDrop: selection)
        return true
    }

    func reorderReference(_ url: URL, before target: URL) {
        guard isReferenceRoot, !groupingActive else { return }
        // The menu's Move Backward command moves the next item before the
        // selected one. Retain the user's selection, not that implementation detail.
        performEntryReorder([url], before: target, selecting: Array(selectedIDs))
    }

    /// Changes presentation order only. No file-system move, rename or copy is performed.
    func reorderEntries(_ urls: [URL], before target: URL?) {
        guard !groupingActive else { return }
        performEntryReorder(urls, before: target)
    }

    /// Reordering within one group is a presentation change only. A nil
    /// target means the end of that group, never the end of another group.
    @discardableResult
    func reorderGroupedEntries(_ urls: [URL], before target: URL?, groupID: String) -> Bool {
        guard groupingActive, !dropUndoInProgress, canReorderEntries, !urls.isEmpty,
              urls.allSatisfy({ $0.isFileURL && visibleGroup(containing: $0)?.id == groupID }),
              target.map({ visibleGroup(containing: $0)?.id == groupID }) ?? true,
              let group = visibleGroups.first(where: { $0.id == groupID }) else { return false }
        let moving = Set(urls.map { $0.standardizedFileURL.path })
        guard !moving.isEmpty, target.map({ !moving.contains($0.standardizedFileURL.path) }) ?? true else { return false }
        let anchor: URL?
        if let target { anchor = target }
        else {
            let groupPaths = Set(group.entries.map { $0.url.standardizedFileURL.path })
            let original = orderedEntries.map(\.url)
            guard let last = original.lastIndex(where: { groupPaths.contains($0.path) && !moving.contains($0.path) }) else { return false }
            anchor = original.dropFirst(last + 1).first { !moving.contains($0.path) }
        }
        performEntryReorder(urls, before: anchor)
        return true
    }

    private func performEntryReorder(_ urls: [URL], before target: URL?, selecting: [URL]? = nil) {
        beginPersistenceTransaction()
        defer { endPersistenceTransaction() }
        guard !dropUndoInProgress else { return }
        guard let index = workspaces.firstIndex(where: { $0.id == selectedWorkspaceID }),
              canReorderEntries else { return }
        let requested = Set(urls.filter(\.isFileURL).map { $0.standardizedFileURL.path })
        var original = orderedEntries.map { $0.url.path }
        if isReferenceRoot {
            // During a progressive read, entries is only a displayed prefix.
            // Keep the complete collection as the source of membership so a
            // reorder cannot discard unread references or revive removed ones.
            let references = uniquePaths(workspaces[index].referencePaths.map {
                URL(fileURLWithPath: $0).standardizedFileURL.path
            })
            let members = Set(references)
            original.removeAll { !members.contains($0) }
            let displayed = Set(original)
            original.append(contentsOf: references.filter { !displayed.contains($0) })
        }
        let moving = original.filter { requested.contains($0) }
        guard !moving.isEmpty else { return }
        let selection = dropSelection(workspaceID: selectedWorkspaceID, directory: currentURL,
            urls: selecting ?? moving.map { URL(fileURLWithPath: $0) })
        let targetPath = target?.standardizedFileURL.path
        if let targetPath, !original.contains(targetPath) || requested.contains(targetPath) { return }
        var result = original.filter { !requested.contains($0) }
        let destination = targetPath.flatMap { result.firstIndex(of: $0) } ?? result.endIndex
        result.insert(contentsOf: moving, at: destination)
        guard result != original else { refresh(selectingDrop: selection); return }
        let undo = fileModelUndoSnapshot()
        if isReferenceRoot {
            workspaces[index].referencePaths = result
            referenceManualOrder = true
        } else if currentURL != nil {
            var orders = workspaces[index].directoryOrders ?? [:]
            orders[directoryOrderPath] = result.map { URL(fileURLWithPath: $0).lastPathComponent }
            workspaces[index].directoryOrders = orders
        }
        rememberFileOperationUndo(from: undo)
        refresh(selectingDrop: selection)
    }

    func setManualEntryOrder(_ enabled: Bool) {
        guard !dropUndoInProgress, !groupingActive else { return }
        let undo = fileModelUndoSnapshot()
        defer { rememberFileOperationUndo(from: undo) }
        if isReferenceRoot { referenceManualOrder = enabled; return }
        guard let index = workspaces.firstIndex(where: { $0.id == selectedWorkspaceID }), currentURL != nil else { return }
        let path = directoryOrderPath
        if enabled {
            var orders = workspaces[index].directoryOrders ?? [:]
            orders[path] = orderedEntries.map { $0.url.lastPathComponent }
            workspaces[index].directoryOrders = orders
        } else { clearDirectoryOrder() }
    }

    private func clearDirectoryOrder() {
        guard let index = workspaces.firstIndex(where: { $0.id == selectedWorkspaceID }), currentURL != nil else { return }
        let path = directoryOrderPath
        guard workspaces[index].directoryOrders?[path] != nil else { return }
        workspaces[index].directoryOrders?.removeValue(forKey: path)
    }

    func navigate(to url: URL) {
        if let entry = entries.first(where: { $0.url == url.standardizedFileURL }), !entry.canNavigate {
            open(entry); return
        }
        navigateDirectory(to: url)
    }

    private func navigateDirectory(to url: URL, selecting: URL? = nil) {
        let target = url.standardizedFileURL
        guard target != currentURL else { return }
        // Navigation is already the user's intent while its asynchronous read
        // is pending; a prior drop must not cancel that read to select its result.
        navigationGeneration &+= 1
        invalidateBackgroundRefresh()
        let context = refreshContext
        retryDirectoryNavigation = (target, selecting)
        let request = HubDirectoryRequest(directory: target, showHiddenFiles: showHiddenFiles)
        beginDirectoryLoad(request, context: context, reportErrors: true) { [weak self] in
            guard let self else { return }
            self.stopRecentFiles()
            self.retryDirectoryNavigation = nil
            self.currentURL = target
            if self.historyIndex + 1 < self.history.count { self.history.removeSubrange((self.historyIndex + 1)..<self.history.count) }
            self.history.append(target); self.historyIndex = self.history.count - 1
            self.search = ""; self.selectedIDs = selecting.map { [$0] } ?? []
        }
    }

    func navigatePathComponent(_ component: HubPathComponent) {
        // A drop-down/menu can outlive its location or workspace. Reject stale actions.
        guard pathComponents.contains(component) else { return }
        if let url = component.url {
            navigate(to: url)
        } else if currentURL != nil && isVirtualWorkspace {
            currentURL = nil
            historyIndex = -1
            selectedIDs = []
            search = ""
            refresh()
        }
    }

    func goBack() {
        if historyIndex > 0 { historyIndex -= 1; currentURL = history[historyIndex]; selectedIDs = []; refresh() }
        else if isVirtualWorkspace && currentURL != nil { currentURL = nil; historyIndex = -1; selectedIDs = []; search = ""; refresh() }
    }
    func goForward() { guard canGoForward else { return }; historyIndex += 1; currentURL = history[historyIndex]; selectedIDs = []; refresh() }
    func goUp() {
        guard let departedDirectory = currentURL, departedDirectory.path != "/" else { return }
        let parent = departedDirectory.deletingLastPathComponent()
        navigateDirectory(to: parent, selecting: departedDirectory)
    }
    func goHome() { if let id = selectedWorkspaceID { selectWorkspace(id) } }

    private struct RefreshContext: Equatable {
        let workspaceID: UUID?
        let directory: URL?
        let references: [String]
        let showHiddenFiles: Bool
        let recentRecords: [HubRecentFile]
    }

    /// Drops, search results and deferred menu actions can finish after navigation.
    /// A captured context expires when navigation, selection or filters change.
    struct SelectionContext: Equatable {
        let workspaceID: UUID?
        let directory: URL?
        let navigation: UInt
        let selectionGeneration: UInt
        let search: String
        let color: HubFinderLabel?
        let type: String?
    }
    private struct DropSelectionRequest {
        var context: SelectionContext
        let urls: [URL]
        let destinationFolder: URL?
        let appliedLabel: HubFinderLabel?
    }
    var selectionContext: SelectionContext {
        SelectionContext(workspaceID: selectedWorkspaceID, directory: currentURL,
            navigation: navigationGeneration, selectionGeneration: selectionGeneration, search: search,
            color: colorLabelFilter, type: fileTypeFilter)
    }
    private func dropSelection(workspaceID: UUID?, directory: URL?, urls: [URL],
                               appliedLabel: HubFinderLabel? = nil) -> DropSelectionRequest? {
        guard selectedWorkspaceID == workspaceID else { return nil }
        let targetPath = directory?.standardizedFileURL.path
        let sameDirectory = currentURL?.standardizedFileURL.path == targetPath
        let folder = sameDirectory ? nil : entries.first {
            $0.canNavigate && $0.url.standardizedFileURL.path == targetPath
        }?.url
        guard sameDirectory || folder != nil else { return nil }
        return DropSelectionRequest(context: selectionContext, urls: urls,
            destinationFolder: folder, appliedLabel: appliedLabel)
    }
    private func selectDroppedResults(_ request: DropSelectionRequest, in snapshot: [FileEntry]) {
        let paths = Set((request.destinationFolder.map { [$0] } ?? request.urls).map { $0.standardizedFileURL.path })
        let results = snapshot.filter { $0.exists && paths.contains($0.url.standardizedFileURL.path) }
        guard !results.isEmpty else { return }
        // Only remove filters that would hide the completed drop. A color
        // target takes precedence over the previously active color filter.
        if let colorLabelFilter, results.contains(where: { $0.labelNumber != colorLabelFilter.rawValue }) {
            let label = request.appliedLabel.flatMap { label in
                results.allSatisfy { $0.labelNumber == label.rawValue } ? label : nil
            }
            setColorLabelFilter(label)
        }
        if let fileTypeFilter, results.contains(where: { HubFileType.key(for: $0) != fileTypeFilter }) { setFileTypeFilter(nil) }
        if !search.isEmpty && results.contains(where: { !$0.name.localizedStandardContains(search) }) { search = "" }
        selectedIDs = Set(results.map(\.url))
    }

    private var refreshContext: RefreshContext {
        RefreshContext(workspaceID: selectedWorkspaceID, directory: currentURL,
                       references: isReferenceRoot ? selectedWorkspace?.referencePaths ?? [] : [],
                       showHiddenFiles: showHiddenFiles, recentRecords: isRecentsRoot ? recentRecords : [])
    }

    private func invalidateBackgroundRefresh() {
        refreshGeneration += 1
        backgroundRefreshRequested = false
        nextPeriodicRefresh = 0
        if let activeDirectoryLoad { directoryLoader.cancel(id: activeDirectoryLoad) }
        activeDirectoryLoad = nil
        directoryLoading = false
    }

    func refreshInBackground(ifDue: Bool = false) {
        guard selectedWorkspace != nil else { return }
        if isRecentsRoot {
            if ifDue { recentFiles.refreshIfNeeded() } else { recentFiles.refresh() }
            return
        }
        guard directoryLoadMessage == nil else { return }
        if activeDirectoryLoad != nil {
            if !ifDue { backgroundRefreshRequested = true }
            return
        }
        if ifDue && ProcessInfo.processInfo.systemUptime < nextPeriodicRefresh { return }
        backgroundRefreshCount += 1
        beginDirectoryLoad(currentDirectoryRequest, context: refreshContext, reportErrors: false)
    }

    private var currentDirectoryRequest: HubDirectoryRequest {
        HubDirectoryRequest(directory: currentURL,
            references: isRecentsRoot ? recentRecords.map { $0.url.path } : refreshContext.references,
            showHiddenFiles: showHiddenFiles,
            metadataOnlyPaths: isRecentsRoot ? Set(recentRecords.filter(\.metadataOnly).map { $0.url.path }) : nil)
    }

    private func beginDirectoryLoad(_ request: HubDirectoryRequest, context: RefreshContext,
                                    reportErrors: Bool, selectingDrop: DropSelectionRequest? = nil,
                                    commitNavigation: (() -> Void)? = nil) {
        let id = UUID(), generation = refreshGeneration
        let started = ProcessInfo.processInfo.systemUptime
        var orderedRequest = request
        orderedRequest.order = entryOrder(directory: request.directory)
        var expectedContext = context
        var navigationCommitted = false
        // Background/warm refreshes keep the complete old snapshot until done.
        let showPartial = entries.isEmpty || commitNavigation != nil
        activeDirectoryLoad = id
        let loading = reportErrors || entries.isEmpty
        if directoryLoading != loading { directoryLoading = loading }
        if directoryLoadMessage != nil { directoryLoadMessage = nil }
        func acceptsResult(_ model: HubModel) -> Bool {
            model.activeDirectoryLoad == id && model.refreshGeneration == generation && model.refreshContext == expectedContext
        }
        func apply(_ model: HubModel, snapshot: HubDirectorySnapshot, complete: Bool) {
            if !navigationCommitted {
                commitNavigation?()
                navigationCommitted = true
                expectedContext = model.refreshContext
            }
            model.canonicalDirectoryPath = snapshot.canonicalDirectoryPath
            model.displayedDirectoryContext = model.refreshContext
            model.publishEntries(snapshot.entries, complete: complete)
            model.reusePreparedMetadata(snapshot)
            model.announceFirstContent(snapshot.entries, complete: complete)
        }
        directoryLoader.load(id: id, request: orderedRequest, progress: { [weak self] snapshot in
            guard let self, acceptsResult(self), showPartial else { return }
            apply(self, snapshot: snapshot, complete: false)
        }) { [weak self] result in
            guard let self, acceptsResult(self) else { return }
            self.activeDirectoryLoad = nil
            if self.directoryLoading { self.directoryLoading = false }
            let elapsed = ProcessInfo.processInfo.systemUptime - started
            self.nextPeriodicRefresh = ProcessInfo.processInfo.systemUptime + min(30, max(2, elapsed * 3))
            switch result {
            case .success(let snapshot):
                let selectDrop = selectingDrop.map { $0.context == self.selectionContext } ?? false
                apply(self, snapshot: snapshot, complete: true)
                if selectDrop, let selectingDrop { self.selectDroppedResults(selectingDrop, in: snapshot.entries) }
                if let key = self.snapshotKey(self.refreshContext) { self.directorySnapshots.insert(snapshot, for: key) }
            case .failure(let error):
                self.directoryLoadMessage = error.localizedDescription
            }
            let repeatRefresh = self.backgroundRefreshRequested
            self.backgroundRefreshRequested = false
            if repeatRefresh && self.directoryLoadMessage == nil { self.refreshInBackground() }
        }
    }

    private func announceFirstContent(_ next: [FileEntry], complete: Bool) {
        if selectedWorkspaceID != nil, contentNeedsCommit,
           !next.isEmpty || (complete && (!isRecentsRoot || !recentFilesLoading)) {
            contentNeedsCommit = false
            // A synchronous UI subscriber must see the complete new snapshot,
            // including its prepared ordering. No run-loop yield separates
            // this signal from the data commit, so it still seeds the next render.
            contentRevision &+= 1
        }
    }

    private func publishEntries(_ next: [FileEntry], complete: Bool = true) {
        // FileEntry equality compares metadata directly; avoid allocating a long
        // string signature for every file on every refresh/batch.
        if entries != next { entries = next }
        if complete && !selectedIDs.isEmpty {
            let remaining = selectedIDs.intersection(Set(next.lazy.filter {
                (self.colorLabelFilter == nil || $0.labelNumber == self.colorLabelFilter?.rawValue) &&
                    (self.fileTypeFilter == nil || HubFileType.key(for: $0) == self.fileTypeFilter)
            }.map(\.url)))
            if remaining != selectedIDs {
                // A worker snapshot may observe moved sources before the drop
                // completion arrives. Pruning those stale IDs is not a new
                // user choice and must not cancel the pending destination feedback.
                let generation = selectionGeneration
                selectedIDs = remaining
                selectionGeneration = generation
            }
        }
    }

    func retryDirectoryLoad() {
        if let retry = retryDirectoryNavigation { navigateDirectory(to: retry.url, selecting: retry.selecting) }
        else { refresh() }
    }

    func refresh(reportErrors: Bool = true) {
        refresh(reportErrors: reportErrors, selectingDrop: nil)
    }

    private func refresh(reportErrors: Bool = false, selectingDrop: DropSelectionRequest?) {
        guard !isTodoWorkspace else { return }
        guard selectedWorkspace != nil else { clearWorkspaceSelection(); return }
        var selection = selectingDrop.flatMap { $0.context == selectionContext ? $0 : nil }
        invalidateBackgroundRefresh()
        retryDirectoryNavigation = nil
        if isRecentsRoot {
            directoryLoadMessage = nil
            if observingRecents { recentFiles.refresh() }
            else { startRecentFiles() }
            return
        }
        stopRecentFiles()
        let context = refreshContext
        if displayedDirectoryContext != context {
            selectedIDs = []
            if let key = snapshotKey(context), let cached = directorySnapshots.snapshot(for: key) {
                canonicalDirectoryPath = cached.canonicalDirectoryPath
                displayedDirectoryContext = context
                publishEntries(cached.entries)
                reusePreparedMetadata(cached)
                announceFirstContent(cached.entries, complete: true)
            } else {
                entries = []; canonicalDirectoryPath = nil; displayedDirectoryContext = nil
            }
        }
        // Replacing a virtual collection can clear its old selection above.
        // Capture that internal reset without mistaking it for new user input.
        if selection != nil { selection?.context = selectionContext }
        beginDirectoryLoad(currentDirectoryRequest, context: context, reportErrors: reportErrors, selectingDrop: selection)
    }

    private func refreshAfterDrop(_ request: DropSelectionRequest?) {
        if let request, request.context == selectionContext { refresh(selectingDrop: request) }
        else { refreshInBackground() }
    }

    private func reusePreparedMetadata(_ snapshot: HubDirectorySnapshot) {
        if let hints = snapshot.sourceHints { cachedSourceHints = hints }
        guard let order = snapshot.order, order == entryOrder(directory: currentURL),
              let ordered = snapshot.orderedEntries else { return }
        cachedOrderedEntries = ordered
        cachedVisibleEntries = nil
    }

    private func startRecentFiles() {
        guard isRecentsRoot, let workspaceID = selectedWorkspaceID else { return }
        observingRecents = true
        recentGeneration += 1
        let generation = recentGeneration
        recentFilesLoading = true
        recentFilesMessage = nil
        recentRecords = []
        recentByURL = [:]
        entries = []; selectedIDs = []
        recentFiles.start { [weak self] snapshot in
            guard let self, self.observingRecents, self.recentGeneration == generation,
                  self.selectedWorkspaceID == workspaceID, self.isRecentsRoot,
                  self.retryDirectoryNavigation == nil else { return }
            if self.recentFilesLoading != snapshot.gathering { self.recentFilesLoading = snapshot.gathering }
            if self.recentFilesMessage != snapshot.message { self.recentFilesMessage = snapshot.message }
            var byURL: [URL: HubRecentFile] = [:]
            for file in snapshot.files where file.url.isFileURL {
                let url = file.url.standardizedFileURL
                if let previous = byURL[url], previous.lastUsed > file.lastUsed { continue }
                if let previous = byURL[url], previous.lastUsed == file.lastUsed, !previous.metadataOnly { continue }
                byURL[url] = HubRecentFile(url: url, lastUsed: file.lastUsed, metadataOnly: file.metadataOnly)
            }
            var records: [HubRecentFile] = Array(byURL.values)
            records.sort { left, right in
                if left.lastUsed == right.lastUsed { return left.url.path < right.url.path }
                return left.lastUsed > right.lastUsed
            }
            // A timer or Spotlight notification can repeat the same records
            // while metadata is still loading. Do not cancel healthy progress.
            if records == self.recentRecords {
                guard self.activeDirectoryLoad == nil, self.directoryLoadMessage == nil else { return }
            } else {
                self.invalidateBackgroundRefresh()
                self.recentByURL = byURL
                self.recentRecords = records
            }
            self.beginDirectoryLoad(self.currentDirectoryRequest, context: self.refreshContext, reportErrors: false)
        }
    }

    private func stopRecentFiles() {
        guard observingRecents else { return }
        recentGeneration += 1
        observingRecents = false
        recentFiles.stop()
        recentFilesLoading = false
        recentFilesMessage = nil
    }

    func open(_ entry: FileEntry) {
        guard canOpen(entry) else { errorMessage = HubFileError.missing(entry.url).localizedDescription; return }
        if entry.canNavigate { navigate(to: entry.url) }
        else if !NSWorkspace.shared.open(entry.url) { errorMessage = L("无法打开 \(entry.name)。") }
    }
    func openExternally(_ url: URL) { if !NSWorkspace.shared.open(url) { errorMessage = L("无法打开 \(url.lastPathComponent)。") } }
    func openWith(_ urls: [URL], application: URL) {
        NSWorkspace.shared.open(urls, withApplicationAt: application, configuration: .init()) { [weak self] _, error in
            if let error { Task { @MainActor in self?.errorMessage = error.localizedDescription } }
        }
    }
    func applications(for url: URL) -> [URL] { NSWorkspace.shared.urlsForApplications(toOpen: url) }
    func reveal(_ entry: FileEntry) { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) }
    func reveal(_ urls: [URL]) { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    func copyPath(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
    }
    func copyFiles(_ urls: [URL]) { guard !urls.isEmpty else { return }; NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects(urls as [NSURL]) }
    func openSelected() { for entry in selectedEntries { open(entry) } }
    func revealSelected() { reveal(selectedURLs) }
    func copySelectedPaths() { copyPath(selectedURLs) }
    func copySelectedFiles() { copyFiles(selectedURLs) }
    func trashSelected() { trash(selectedURLs) }

    /// UI file commands share admission/lifetime accounting with drag/drop.
    /// No persistence transaction spans await, and pending writes retain scopes.
    private func performFileWork<Value: Sendable>(scopes: [URL], rememberScopes: Bool = true,
        work: @escaping @Sendable () throws -> Value,
        complete: @escaping @MainActor (Result<Value, Error>) -> Void) {
        guard fileOperationsInProgress < 3, !dropUndoInProgress else { errorMessage = L("已有文件操作正在进行，请稍后重试。"); return }
        let id = UUID()
        dropScopeURLs[id] = scopes
        beginPersistenceTransaction()
        if rememberScopes { scopes.forEach(remember) }
        endPersistenceTransaction()
        fileOperationsInProgress += 1
        Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) { Result { try work() } }.value
            beginPersistenceTransaction()
            defer {
                fileOperationsInProgress -= 1; dropScopeURLs.removeValue(forKey: id)
                if rememberScopes { persistIfReady() }
                endPersistenceTransaction()
            }
            complete(result)
        }
    }

    private func rememberDropUndo(_ records: [HubDropUndo.Record], references: HubDropReferenceUndo? = nil,
                                  directoryOrder: HubDropDirectoryOrderUndo? = nil) {
        guard !records.isEmpty || references != nil || directoryOrder != nil else { return }
        appendFileUndo(HubDropUndoGroup(records: records, references: references, directoryOrder: directoryOrder))
    }

    private func fileModelUndoSnapshot() -> HubFileModelUndoSnapshot {
        HubFileModelUndoSnapshot(workspaces: workspaces, referenceManualOrder: referenceManualOrder)
    }

    private func fileModelChanges(from before: HubFileModelUndoSnapshot) -> [HubFileModelUndoChange] {
        var changes: [HubFileModelUndoChange] = []
        let current = Dictionary(workspaces.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        for old in before.workspaces {
            guard let fresh = current[old.id] else { continue }
            if old.stagingColumns != fresh.stagingColumns {
                changes.append(.stagingColumns(workspaceID: old.id, prior: old.stagingColumns, expected: fresh.stagingColumns))
            }
            if old.referencePaths != fresh.referencePaths || old.stagingGroups != fresh.stagingGroups || old.stagingSlots != fresh.stagingSlots {
                changes.append(.references(.init(workspaceID: old.id, prior: old.referencePaths, expected: fresh.referencePaths,
                                                priorGroups: old.stagingGroups, expectedGroups: fresh.stagingGroups,
                                                priorSlots: old.stagingSlots, expectedSlots: fresh.stagingSlots)))
            }
            for path in Set((old.directoryOrders ?? [:]).keys).union((fresh.directoryOrders ?? [:]).keys) {
                let prior = old.directoryOrders?[path], expected = fresh.directoryOrders?[path]
                if prior != expected { changes.append(.order(.init(workspaceID: old.id, directoryPath: path, prior: prior, expected: expected))) }
            }
        }
        if before.referenceManualOrder != referenceManualOrder {
            changes.append(.manualOrder(prior: before.referenceManualOrder, expected: referenceManualOrder))
        }
        return changes
    }

    private func rememberFileOperationUndo(from before: HubFileModelUndoSnapshot, records: [HubFileOperationUndo.Record] = []) {
        let changes = fileModelChanges(from: before)
        guard !records.isEmpty || !changes.isEmpty else { return }
        appendFileUndo(.init(records: [], references: nil, directoryOrder: nil, fileRecords: records, modelChanges: changes))
    }

    private func appendFileUndo(_ group: HubDropUndoGroup) {
        fileOperationRedoStack.removeAll()
        historyDidChange?()
        fileDropUndoStack.append(group)
        trimFileHistory(&fileDropUndoStack)
    }

    private func trimFileHistory(_ history: inout [HubDropUndoGroup]) {
        func bytes(_ group: HubDropUndoGroup) -> Int {
            var total = (group.fileRecords + group.completedInverse).reduce(0) { $0 + $1.estimatedBytes }
            if let workspace = group.workspace {
                total += (workspace.prior.workspaces + workspace.expected.workspaces).reduce(0) { total, item in
                    let layout = (item.stagingSlots?.count ?? 0) * MemoryLayout<HubStagingSlot>.stride
                    let widths = (item.stagingColumns?.widths.count ?? 0) * MemoryLayout<Double>.stride
                    let metadata = (item.stagingGroups ?? []).reduce(layout + widths) { $0 + $1.historyBytes }
                    return total + item.name.utf8.count + (item.rootPath?.utf8.count ?? 0) + item.referencePaths.reduce(metadata) { $0 + $1.utf8.count + 32 } + 256
                }
            }
            total += group.records.reduce(0) { $0 + $1.estimatedBytes }
            if let references = group.references { total += references.historyBytes }
            if let order = group.directoryOrder { total += ((order.prior ?? []) + (order.expected ?? [])).reduce(0) { $0 + $1.utf8.count + 32 } }
            for change in group.modelChanges + (group.originalRedoChanges ?? []) {
                switch change {
                case .references(let value): total += value.historyBytes
                case .order(let value): total += ((value.prior ?? []) + (value.expected ?? [])).reduce(0) { $0 + $1.utf8.count + 32 }
                case .stagingColumns(_, let prior, let expected):
                    total += 128 * ((prior?.cardHeights?.count ?? 0) + (expected?.cardHeights?.count ?? 0))
                    total += 80 + ((prior?.widths.count ?? 0) + (expected?.widths.count ?? 0)) * MemoryLayout<Double>.stride
                case .manualOrder: total += 32
                }
            }
            return total
        }
        var cost = history.reduce(0) { $0 + bytes($1) }
        while history.count > 20 || cost > 64 * 1024 * 1024 {
            cost -= bytes(history.removeFirst())
        }
    }

    private func canRestoreFileModelChanges(_ changes: [HubFileModelUndoChange]) -> Bool {
        changes.allSatisfy { change in
            switch change {
            case .references(let value): return workspaces.first { $0.id == value.workspaceID }.map(value.matches) == true
            case .order(let value):
                guard let workspace = workspaces.first(where: { $0.id == value.workspaceID }) else { return false }
                return workspace.directoryOrders?[value.directoryPath] == value.expected
            case .stagingColumns(let id, _, let expected):
                guard let shelf = shelf(withID: id) else { return false }
                return shelf.stagingColumns == expected
            case .manualOrder(_, let expected): return referenceManualOrder == expected
            }
        }
    }

    private func restoreFileModelChanges(_ changes: [HubFileModelUndoChange]) -> [HubFileModelUndoChange] {
        changes.map { change in
            switch change {
            case .references(let value):
                if let index = workspaces.firstIndex(where: { $0.id == value.workspaceID }) { value.restore(in: &workspaces[index]) }
                return .references(value.inverse)
            case .order(let value):
                if let index = workspaces.firstIndex(where: { $0.id == value.workspaceID }) {
                    if let prior = value.prior {
                        var orders = workspaces[index].directoryOrders ?? [:]; orders[value.directoryPath] = prior
                        workspaces[index].directoryOrders = orders
                    } else { workspaces[index].directoryOrders?.removeValue(forKey: value.directoryPath) }
                }
                return .order(.init(workspaceID: value.workspaceID, directoryPath: value.directoryPath, prior: value.expected, expected: value.prior))
            case .stagingColumns(let id, let prior, let expected):
                if let index = workspaces.firstIndex(where: { $0.id == id }) { workspaces[index].stagingColumns = prior }
                return .stagingColumns(workspaceID: id, prior: expected, expected: prior)
            case .manualOrder(let prior, let expected):
                referenceManualOrder = prior
                return .manualOrder(prior: expected, expected: prior)
            }
        }
    }

    private func rebaseFileModelChanges(_ changes: [HubFileModelUndoChange]) -> [HubFileModelUndoChange] {
        changes.compactMap { change in
            switch change {
            case .references(let value):
                guard let workspace = workspaces.first(where: { $0.id == value.workspaceID }) else { return nil }
                return .references(.init(workspaceID: value.workspaceID, prior: value.prior, expected: workspace.referencePaths,
                                         priorGroups: value.priorGroups, expectedGroups: workspace.stagingGroups,
                                         priorSlots: value.priorSlots, expectedSlots: workspace.stagingSlots))
            case .order(let value):
                guard let workspace = workspaces.first(where: { $0.id == value.workspaceID }) else { return nil }
                return .order(.init(workspaceID: value.workspaceID, directoryPath: value.directoryPath,
                    prior: value.prior, expected: workspace.directoryOrders?[value.directoryPath]))
            case .stagingColumns(let id, let prior, _):
                guard let shelf = shelf(withID: id) else { return nil }
                return .stagingColumns(workspaceID: id, prior: prior, expected: shelf.stagingColumns)
            case .manualOrder(let prior, _): return .manualOrder(prior: prior, expected: referenceManualOrder)
            }
        }
    }

    private func inverseFileModelChanges(_ changes: [HubFileModelUndoChange]) -> [HubFileModelUndoChange] {
        changes.map { change in
            switch change {
            case .references(let value): return .references(value.inverse)
            case .order(let value): return .order(.init(workspaceID: value.workspaceID, directoryPath: value.directoryPath, prior: value.expected, expected: value.prior))
            case .stagingColumns(let id, let prior, let expected): return .stagingColumns(workspaceID: id, prior: expected, expected: prior)
            case .manualOrder(let prior, let expected): return .manualOrder(prior: expected, expected: prior)
            }
        }
    }

    @discardableResult func redoLastFileOperation() -> Bool { applyFileHistory(redo: true) }

    private func applyFileHistory(redo: Bool) -> Bool {
        if fileOperationsInProgress > 0 || stagingTransferInProgress || sharingInProgress || dropUndoInProgress || externalFileWorkInProgress() {
            errorMessage = L("已有文件操作正在进行，请稍后重试。"); return true
        }
        guard let group = redo ? fileOperationRedoStack.last : fileDropUndoStack.last else { return false }
        if let workspace = group.workspace {
            guard let inverse = restoreWorkspaceHistory(workspace) else { return true }
            if redo {
                fileOperationRedoStack.removeLast()
                fileDropUndoStack.append(.init(workspace: inverse, records: [], references: nil, directoryOrder: nil))
                trimFileHistory(&fileDropUndoStack)
            } else {
                fileDropUndoStack.removeLast()
                fileOperationRedoStack.append(.init(workspace: inverse, records: [], references: nil, directoryOrder: nil))
                trimFileHistory(&fileOperationRedoStack)
            }
            return true
        }
        guard canRestoreFileModelChanges(group.modelChanges) else {
            errorMessage = L("排序已变化，未恢复本次拖放前的顺序。"); return true
        }
        if redo { fileOperationRedoStack.removeLast() } else { fileDropUndoStack.removeLast() }
        let operationID = UUID()
        dropScopeURLs[operationID] = group.fileRecords.flatMap(\.scopeURLs)
        let workspaceID = selectedWorkspaceID, location = currentURL, navigation = navigationGeneration, intent = selectionGeneration
        dropUndoInProgress = true; fileOperationsInProgress += 1
        Task { @MainActor in
            let outcome = await Task.detached(priority: .userInitiated) { HubFileOperationUndo.apply(group.fileRecords) }.value
            let selectsResult = selectedWorkspaceID == workspaceID && currentURL == location && navigationGeneration == navigation && selectionGeneration == intent
            beginPersistenceTransaction()
            defer {
                dropUndoInProgress = false; fileOperationsInProgress -= 1; dropScopeURLs.removeValue(forKey: operationID)
                persistIfReady(); endPersistenceTransaction()
            }
            for (from, to) in outcome.relocations { relocateReferences(from: from, to: to, includingChildren: true) }
            if !outcome.trashed.isEmpty { finishTrashing(outcome.trashed.map { ($0, true) }) }
            if outcome.failures.isEmpty {
                let modelInverse = restoreFileModelChanges(group.modelChanges)
                let inverse = HubDropUndoGroup(records: [], references: nil, directoryOrder: nil,
                    fileRecords: group.completedInverse + outcome.inverse, modelChanges: group.originalRedoChanges ?? modelInverse)
                if !inverse.fileRecords.isEmpty || !inverse.modelChanges.isEmpty {
                    if redo { fileDropUndoStack.append(inverse); trimFileHistory(&fileDropUndoStack) }
                    else { fileOperationRedoStack.append(inverse); trimFileHistory(&fileOperationRedoStack) }
                }
            } else {
                // Retry only untouched failed items. Successful filesystem
                // reversals are never replayed after a partial failure.
                if !outcome.remaining.isEmpty {
                    let remaining = HubDropUndoGroup(records: [], references: nil, directoryOrder: nil,
                        fileRecords: outcome.remaining, modelChanges: rebaseFileModelChanges(group.modelChanges),
                        completedInverse: group.completedInverse + outcome.inverse,
                        originalRedoChanges: group.originalRedoChanges ?? inverseFileModelChanges(group.modelChanges))
                    if redo { fileOperationRedoStack.append(remaining); trimFileHistory(&fileOperationRedoStack) }
                    else { fileDropUndoStack.append(remaining); trimFileHistory(&fileDropUndoStack) }
                }
                errorMessage = outcome.failures.joined(separator: "\n")
            }
            directorySnapshots.removeAll(); HubFileIconCache.invalidate(outcome.restored)
            refresh()
            let visible = Set(visibleEntries.map(\.url))
            if selectsResult && selectedWorkspaceID == workspaceID && currentURL == location {
                selectedIDs = Set(outcome.restored.filter { visible.contains($0) })
            }
        }
        return true
    }

    /// Consume Cmd-Z while a transfer is busy; never race a pending drop or
    /// let the event fall through to an unrelated window action.
    @discardableResult func undoLastFileDrop() -> Bool {
        if let group = fileDropUndoStack.last, group.workspace != nil || !group.fileRecords.isEmpty || !group.modelChanges.isEmpty {
            return applyFileHistory(redo: false)
        }
        if fileOperationsInProgress > 0 || stagingTransferInProgress || sharingInProgress || dropUndoInProgress || externalFileWorkInProgress() {
            errorMessage = L("已有文件操作正在进行，请稍后重试。")
            return true
        }
        guard let group = fileDropUndoStack.popLast() else { return false }
        let records = group.records
        let scopes = records.flatMap { [$0.destination, $0.source].compactMap { $0 } }
        let operationID = UUID()
        dropScopeURLs[operationID] = scopes
        dropUndoInProgress = true
        fileOperationsInProgress += 1
        Task { @MainActor in
            let outcome = await Task.detached(priority: .userInitiated) { HubDropUndo.undo(records) }.value
            beginPersistenceTransaction()
            defer {
                dropUndoInProgress = false; fileOperationsInProgress -= 1; dropScopeURLs.removeValue(forKey: operationID)
                persistIfReady(); endPersistenceTransaction()
            }
                for (from, to) in outcome.relocations { self.relocateReferences(from: from, to: to, includingChildren: true) }
                let restored = Set(outcome.restored.map { $0.standardizedFileURL.path })
                let removedCopies = records.compactMap { record -> URL? in
                    guard case .copy = record.transfer, restored.contains(record.destination.standardizedFileURL.path) else { return nil }
                    return record.destination
                }
                if !removedCopies.isEmpty { self.finishTrashing(removedCopies.map { ($0, true) }) }
                if !outcome.remaining.isEmpty { self.rememberDropUndo(outcome.remaining, references: group.references, directoryOrder: group.directoryOrder) }
                self.directorySnapshots.removeAll()
                HubFileIconCache.invalidate(outcome.restored)
                self.refreshInBackground()
                var failures = outcome.failures
                if failures.isEmpty, let reference = group.references {
                    if let index = workspaces.firstIndex(where: { $0.id == reference.workspaceID }), reference.matches(workspaces[index]) {
                        reference.restore(in: &workspaces[index])
                        refreshInBackground()
                    } else { failures.append(L("引用列表已变化，未移除本次添加的引用。")) }
                }
                if failures.isEmpty, let order = group.directoryOrder {
                    if let index = workspaces.firstIndex(where: { $0.id == order.workspaceID }), workspaces[index].directoryOrders?[order.directoryPath] == order.expected {
                        if let prior = order.prior { workspaces[index].directoryOrders?[order.directoryPath] = prior }
                        else { workspaces[index].directoryOrders?.removeValue(forKey: order.directoryPath) }
                        refreshInBackground()
                    } else { failures.append(L("排序已变化，未恢复本次拖放前的顺序。")) }
                }
                if failures.isEmpty && outcome.inverseUnavailable == 0 {
                    var changes: [HubFileModelUndoChange] = []
                    if let reference = group.references {
                        changes.append(.references(reference.inverse))
                    }
                    if let order = group.directoryOrder {
                        changes.append(.order(.init(workspaceID: order.workspaceID, directoryPath: order.directoryPath, prior: order.expected, expected: order.prior)))
                    }
                    if !outcome.inverse.isEmpty || !changes.isEmpty {
                        fileOperationRedoStack.append(.init(records: [], references: nil, directoryOrder: nil,
                            fileRecords: outcome.inverse, modelChanges: changes))
                        trimFileHistory(&fileOperationRedoStack)
                    }
                } else if outcome.inverseUnavailable > 0 { dropUndoNotice = L("本次操作已撤销，但无法安全重做。") }
                if !failures.isEmpty { self.errorMessage = failures.joined(separator: "\n") }
            }
        return true
    }

    /// Native footer drops only assign metadata. Revalidate at release so a
    /// disabled setting, busy operation or invalid batch cannot mutate files.
    @discardableResult func applyDroppedColorLabel(_ value: Int, urls: [URL]) -> Bool {
        guard settings.resolvedColorLabelFilterEnabled, let label = HubFinderLabel(rawValue: value),
              !stagingTransferInProgress, !sharingInProgress, !dropUndoInProgress, fileOperationsInProgress == 0 else { return false }
        return assignDroppedColorLabel(label, urls: urls, references: nil,
            selectingDrop: dropSelection(workspaceID: selectedWorkspaceID, directory: currentURL, urls: urls, appliedLabel: label))
    }

    private func assignDroppedColorLabel(_ label: HubFinderLabel, urls: [URL], references: HubDropReferenceUndo?,
                                         selectingDrop: DropSelectionRequest? = nil) -> Bool {
        guard !dropUndoInProgress, !stagingTransferInProgress, !sharingInProgress, fileOperationsInProgress == 0 else { return false }
        let files: [URL]
        do { files = try HubDropLabelWork.validated(urls) }
        catch { errorMessage = error.localizedDescription; return false }
        dropUndoNotice = nil
        performFileWork(scopes: files, rememberScopes: false, work: {
            let result = HubDropLabelWork.apply(label, to: files)
            var records: [HubDropUndo.Record] = [], unavailable = 0
            for url in files where result.changed.contains(url.path) {
                guard let old = result.previous[url.path] else {
                    unavailable += 1; continue
                }
                do { records.append(try HubDropUndo.capture(source: nil, destination: url, transfer: .metadataOnly,
                    originalLabel: old.label, appliedLabel: label.rawValue, originalTags: old.tags,
                    originalTagSnapshot: old.tagSnapshot)) }
                catch { unavailable += 1 }
            }
            return (result.changed, records, result.failures, unavailable)
        }) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let (changed, records, failures, unavailable)):
                self.rememberDropUndo(records, references: unavailable == 0 ? references : nil)
                if !changed.isEmpty {
                    self.directorySnapshots.removeAll()
                    HubFileIconCache.invalidate(files.filter { changed.contains($0.path) })
                }
                let selection = selectingDrop.map { request in
                    DropSelectionRequest(context: request.context,
                        urls: request.urls.filter { changed.contains($0.standardizedFileURL.path) },
                        destinationFolder: request.destinationFolder, appliedLabel: request.appliedLabel)
                }
                self.refreshAfterDrop(selection)
                if !failures.isEmpty { self.errorMessage = failures.joined(separator: "\n") }
                if unavailable > 0 { self.dropUndoNotice = L("操作已完成，\(unavailable) 项无法安全撤销。") }
            case .failure(let error): self.errorMessage = error.localizedDescription
            }
        }
        return true
    }

    func performFinderAction(_ action: HubFinderAction, urls: [URL]) {
        let files: [URL]
        do { files = try HubFinderFileActions.files(urls) }
        catch { errorMessage = error.localizedDescription; return }
        guard !stagingTransferInProgress, !sharingInProgress, fileOperationsInProgress < 3 else { errorMessage = L("已有文件操作正在进行，请稍后重试。"); return }
        let workspaceID = selectedWorkspaceID, directory = currentURL, selection = selectedIDs
        let aliasSuffix = L("替身"), archiveName = L("归档")
        if case .information = action { NotificationCenter.default.post(name: Notification.Name("HubDismissForExternalFileAction"), object: nil) }
        performFileWork(scopes: files + files.map { $0.deletingLastPathComponent() }, rememberScopes: false, work: {
            var metadata: [URL: HubFileOperationUndo.MetadataSnapshot] = [:]
            var metadataBytes = 0
            switch action {
            case .label, .folderStyle:
                for url in files {
                    let snapshot = try HubFileOperationUndo.captureMetadata(url)
                    metadataBytes += snapshot.estimatedBytes
                    guard metadataBytes <= 24 * 1024 * 1024 else { throw HubFileOperationUndo.Failure.tooLarge }
                    metadata[url] = snapshot
                }
            default: break
            }
            let completed: HubFinderActionResult
            switch action {
            case .label(let value): completed = try HubFinderFileActions.setLabel(value, urls: files)
            case .folderStyle(let label, let icon):
                guard files.count == 1 else { throw HubFinderActionError.invalidSelection }
                completed = try HubFinderFileActions.folderStyle(files[0], label: label, icon: icon)
            case .duplicate: completed = try HubFinderFileActions.duplicate(files)
            case .alias: completed = try HubFinderFileActions.aliases(files, suffix: aliasSuffix)
            case .compress: completed = try HubFinderFileActions.archive(files, destination: nil, defaultName: archiveName)
            case .information: completed = try HubFinderFileActions.showInformation(files)
            }
            var records: [HubFileOperationUndo.Record] = [], unavailable = 0
            for url in completed.created {
                do { records.append(try HubFileOperationUndo.created(url)) } catch { unavailable += 1 }
            }
            for url in completed.changed {
                guard let before = metadata[url] else { unavailable += 1; continue }
                do { if let record = try HubFileOperationUndo.changedMetadata(url, before: before) { records.append(record) } }
                catch { unavailable += 1 }
            }
            return (completed, records, unavailable)
        }) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let (completed, records, unavailable)):
                self.rememberFileOperationUndo(from: self.fileModelUndoSnapshot(), records: records)
                if !completed.changed.isEmpty || !completed.created.isEmpty {
                    self.directorySnapshots.removeAll()
                    HubFileIconCache.invalidate(completed.changed)
                    self.refresh()
                    if self.selectedWorkspaceID == workspaceID && self.currentURL == directory && self.selectedIDs == selection {
                        let visible = completed.created.filter { $0.deletingLastPathComponent() == directory }
                        if !visible.isEmpty { self.selectedIDs = Set(visible) }
                    }
                }
                if !completed.failures.isEmpty { self.errorMessage = HubFileError.partial(completed.failures).localizedDescription }
                if unavailable > 0 { self.dropUndoNotice = L("操作已完成，\(unavailable) 项无法安全撤销。") }
            case .failure(let error): self.errorMessage = error.localizedDescription
            }
        }
    }

    func openTerminal(at directory: URL) {
        guard directory.isFileURL, let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            errorMessage = L("无法找到系统终端应用。"); return
        }
        NotificationCenter.default.post(name: Notification.Name("HubDismissForExternalFileAction"), object: nil)
        openWith([directory], application: terminal)
    }

    func createFolder(named name: String = L("未命名文件夹")) {
        guard let directory = currentURL else { errorMessage = HubFileError.invalidDestination.localizedDescription; return }
        do { try HubFileOperations.validateName(name) } catch { errorMessage = error.localizedDescription; return }
        let workspaceID = selectedWorkspaceID, selection = selectedIDs
        performFileWork(scopes: [directory], work: {
            let proposed = directory.appendingPathComponent(name, isDirectory: true)
            let target = HubFileOperations.uniqueDestination(for: proposed, in: directory)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
            return (target, try? HubFileOperationUndo.created(target))
        }) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let (target, record)):
                self.rememberFileOperationUndo(from: self.fileModelUndoSnapshot(), records: record.map { [$0] } ?? [])
                if record == nil { self.dropUndoNotice = L("操作已完成，\(1) 项无法安全撤销。") }
                self.refresh()
                if self.selectedWorkspaceID == workspaceID && self.currentURL == directory && self.selectedIDs == selection { self.selectedIDs = [target] }
            case .failure(let error): self.errorMessage = error.localizedDescription
            }
        }
    }

    func rename(_ entry: FileEntry, to name: String) {
        do { try HubFileOperations.validateName(name) } catch { errorMessage = error.localizedDescription; return }
        let target = entry.url.deletingLastPathComponent().appendingPathComponent(name)
        guard entry.url != target else { return }
        let workspaceID = selectedWorkspaceID, location = currentURL, selection = selectedIDs
        let wasDisplayed = entries.contains { $0.url == entry.url }
        performFileWork(scopes: [entry.url, entry.url.deletingLastPathComponent()], work: {
            let parent = HubFileOperations.canonical(entry.url.deletingLastPathComponent()).path
            let link = (try? entry.url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
            try FileManager.default.moveItem(at: entry.url, to: target)
            return (parent, entry.canNavigate && !link, try? HubFileOperationUndo.moved(from: entry.url, to: target))
        }) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let (parent, children, record)):
                let before = self.fileModelUndoSnapshot()
                let selectResult = wasDisplayed && self.selectedWorkspaceID == workspaceID && self.currentURL == location && self.selectedIDs == selection
                self.relocateReferences(from: entry.url, to: target, includingChildren: children)
                for index in self.workspaces.indices {
                    if var orders = self.workspaces[index].directoryOrders, let names = orders[parent] {
                        orders[parent] = names.filter { $0 != name }.map { $0 == entry.url.lastPathComponent ? name : $0 }
                        self.workspaces[index].directoryOrders = orders
                    }
                }
                self.rememberFileOperationUndo(from: before, records: record.map { [$0] } ?? [])
                if record == nil { self.dropUndoNotice = L("操作已完成，\(1) 项无法安全撤销。") }
                self.refresh()
                if selectResult && self.currentURL == location { self.selectedIDs = [target] }
            case .failure(let error): self.errorMessage = error.localizedDescription
            }
        }
    }

    func trash(_ urls: [URL]) {
        if isStagingRoot { removeStagedFiles(urls); return }
        trashDraggedFiles(urls)
    }

    /// The system Trash destination refers to the real files even if the
    /// source was a staging/favorite reference or navigation changed mid-drag.
    func trashDraggedFiles(_ urls: [URL]) {
        guard !stagingTransferInProgress else { errorMessage = L("请等待暂存文件传输完成后再移到废纸篓。"); return }
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }
        performFileWork(scopes: files, work: {
            var completed: [(URL, Bool)] = []
            var failures: [String] = []
            var records: [HubFileOperationUndo.Record] = [], unavailable = 0
            for url in HubFileOperations.topLevelURLs(files) {
                do {
                    let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    let directory = values?.isDirectory == true && values?.isSymbolicLink != true
                    var trashed: NSURL?
                    try FileManager.default.trashItem(at: url, resultingItemURL: &trashed)
                    completed.append((url, directory))
                    if let location = trashed as URL?, let record = try? HubFileOperationUndo.moved(from: url, to: location) { records.append(record) }
                    else { unavailable += 1 }
                }
                catch { failures.append("\(url.lastPathComponent)：\(error.localizedDescription)") }
            }
            return (completed, failures, records, unavailable)
        }) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let (completed, failures, records, unavailable)):
                let before = self.fileModelUndoSnapshot()
                self.finishTrashing(completed)
                self.rememberFileOperationUndo(from: before, records: records)
                if unavailable > 0 { self.dropUndoNotice = L("操作已完成，\(unavailable) 项无法安全撤销。") }
                if !failures.isEmpty { self.errorMessage = HubFileError.partial(failures).localizedDescription }
            case .failure(let error): self.errorMessage = error.localizedDescription
            }
        }
    }

    private func finishTrashing(_ completed: [(URL, Bool)]) {
        let paths = Set(completed.map { $0.0.standardizedFileURL.path })
        let directories = Set(completed.filter { $0.1 }.map { $0.0.standardizedFileURL.path })
        func removed(_ raw: String) -> Bool {
            var path = URL(fileURLWithPath: raw).standardizedFileURL.path
            if paths.contains(path) { return true }
            while path != "/" {
                path = (path as NSString).deletingLastPathComponent
                if directories.contains(path) { return true }
            }
            return false
        }
        let selection = selectedIDs.filter { !removed($0.path) }
        if !paths.isEmpty {
            var updated = workspaces
            for index in updated.indices {
                updated[index].referencePaths.removeAll(where: removed)
                updated[index].reconcileStagingGroups()
                updated[index].removeEmptiedGroups(since: workspaces[index], enabled: settings.resolvedRemoveEmptyStagingGroups)
            }
            if workspaces != updated { workspaces = updated }
            // Do not let saved bookmarks silently follow deleted references
            // into Trash at the next launch.
            bookmarkData = bookmarkData.filter { !removed($0.key) }
            recentRecords.removeAll { record in
                guard removed(record.url.path) else { return false }
                recentByURL.removeValue(forKey: record.url)
                return true
            }
            publishEntries(entries.filter { !removed($0.url.path) })
        }
        refresh()
        // Refresh may replace a reference context. Preserve the user's current
        // unrelated selection rather than a selection captured at drag start.
        if selectedIDs != selection { selectedIDs = selection }
    }

    /// A drop captures its destination at release. Subsequent spring navigation
    /// never redirects files or rejects a legitimate asynchronous transfer.
    @discardableResult
    func acceptFileDrop(_ urls: [URL], workspaceID: UUID?, directory: URL?, copy: Bool,
                        insertionOrder: [URL]? = nil, before: URL? = nil,
                        labelOnDrop: HubFinderLabel? = nil, preserveLocalInPlace: Bool = false) -> Bool {
        guard let index = workspaces.firstIndex(where: { $0.id == workspaceID && !$0.isArchived }), workspaces[index].mode != .recents,
              !urls.isEmpty, urls.count <= Self.maximumReferences, fileOperationsInProgress < 3, !dropUndoInProgress else { return false }
        let files: [URL]
        do { files = try HubDropLabelWork.validated(urls) }
        catch { errorMessage = error.localizedDescription; return false }
        if labelOnDrop != nil && (fileOperationsInProgress > 0 || sharingInProgress || stagingTransferInProgress) { return false }
        let selection = dropSelection(workspaceID: workspaceID, directory: directory, urls: files, appliedLabel: labelOnDrop)
        // Remembering every source must not write the entire configuration once
        // per item when a real folder receives a batch.
        beginPersistenceTransaction(); defer { endPersistenceTransaction() }
        if directory == nil && (workspaceID == settings.stagingWorkspaceID || workspaces[index].isStagingTab) {
            let beforeModel = fileModelUndoSnapshot()
            let previous = workspaces[index].referencePaths
            let accepted = stageFiles(files, shelfID: workspaceID, refreshing: false, recordUndo: false)
            if accepted, let insertionOrder {
                recordDropInsertion(files, workspaceID: workspaceID, directoryPath: nil, priorOrder: insertionOrder, before: before)
            }
            if accepted, let labelOnDrop, let id = workspaceID, let fresh = workspaces.first(where: { $0.id == id }) {
                let references = previous == fresh.referencePaths ? nil : HubDropReferenceUndo(
                    workspaceID: id, prior: previous, expected: fresh.referencePaths,
                    priorGroups: fresh.stagingGroups, expectedGroups: fresh.stagingGroups,
                    priorSlots: fresh.stagingSlots, expectedSlots: fresh.stagingSlots)
                if !assignDroppedColorLabel(labelOnDrop, urls: files, references: references, selectingDrop: selection) {
                    errorMessage = L("设置颜色标签失败：请稍后重试。")
                    refreshAfterDrop(selection)
                }
            } else if accepted {
                rememberFileOperationUndo(from: beforeModel)
                refreshAfterDrop(selection)
            }
            return accepted
        }
        if directory == nil && workspaces[index].mode == .references {
            beginPersistenceTransaction(); defer { endPersistenceTransaction() }
            let beforeModel = fileModelUndoSnapshot()
            let previous = workspaces[index].referencePaths
            let paths = uniquePaths(workspaces[index].referencePaths + files.map(\.path))
            guard canStoreReferences(paths) else { return false }
            files.forEach(remember)
            workspaces[index].referencePaths = paths
            if let insertionOrder { recordDropInsertion(files, workspaceID: workspaceID, directoryPath: nil, priorOrder: insertionOrder, before: before) }
            if let labelOnDrop, let id = workspaceID {
                let expected = workspaces[index].referencePaths
                let references = previous == expected ? nil : HubDropReferenceUndo(workspaceID: id, prior: previous, expected: expected)
                if !assignDroppedColorLabel(labelOnDrop, urls: files, references: references, selectingDrop: selection) {
                    errorMessage = L("设置颜色标签失败：请稍后重试。")
                    refreshAfterDrop(selection)
                }
            } else {
                rememberFileOperationUndo(from: beforeModel)
                refreshAfterDrop(selection)
            }
            return true
        }
        guard let directory else { return false }
        dropUndoNotice = nil
        let orderPath = selectedWorkspaceID == workspaceID && currentURL?.standardizedFileURL == directory.standardizedFileURL
            ? directoryOrderPath : directory.standardizedFileURL.path
        let operationID = UUID()
        dropScopeURLs[operationID] = files + [directory]
        files.forEach(remember); remember(directory)
        fileOperationsInProgress += 1
        Task { @MainActor in
            defer { fileOperationsInProgress -= 1; dropScopeURLs.removeValue(forKey: operationID); persistIfReady() }
            let result = await Task.detached(priority: .userInitiated) {
                var completed: [(URL, URL, Bool, Bool, HubDropUndo.CopySnapshot?)] = [], failures: [String] = []
                var fileRecords: [HubFileOperationUndo.Record] = []
                var ordinaryUnavailable = 0
                var lightweightUndo = false
                for source in HubFileOperations.topLevelURLs(files) {
                    let values = try? source.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    let directorySource = values?.isDirectory == true && values?.isSymbolicLink != true
                    let local = preserveLocalInPlace && HubFileOperations.canonical(source.deletingLastPathComponent()) == HubFileOperations.canonical(directory)
                    let itemCopy = copy && !local
                    var copySource: HubDropUndo.CopySnapshot?
                    if itemCopy && labelOnDrop != nil {
                        do { copySource = try HubDropUndo.captureCopySource(source) }
                        catch HubDropUndo.Failure.tooLarge { lightweightUndo = true }
                        catch HubDropUndo.Failure.unsafe { lightweightUndo = true }
                        catch { }
                    }
                    do {
                        let destination = try HubFileOperations.transfer(source, to: directory, copy: itemCopy)
                        completed.append((source, destination, directorySource, itemCopy, copySource))
                        if itemCopy || source.standardizedFileURL.path != destination.standardizedFileURL.path {
                            do { fileRecords.append(try itemCopy ? HubFileOperationUndo.created(destination) : HubFileOperationUndo.moved(from: source, to: destination)) }
                            catch { ordinaryUnavailable += 1 }
                        }
                    }
                    catch { failures.append("\(source.lastPathComponent)：\(error.localizedDescription)") }
                }
                let positions = Dictionary(files.enumerated().map { ($0.element.path, $0.offset) }, uniquingKeysWith: min)
                completed.sort { positions[$0.0.path, default: .max] < positions[$1.0.path, default: .max] }
                // Bounded native metadata is enough to reverse labels when a
                // large transfer cannot use the legacy full-content digest.
                // Ordinary inverses always preserve content in-place or Trash.
                var metadataBefore: [URL: HubFileOperationUndo.MetadataSnapshot] = [:], metadataBytes = 0
                if labelOnDrop != nil {
                    for (_, target, _, _, _) in completed {
                        if let snapshot = try? HubFileOperationUndo.captureMetadata(target), metadataBytes + snapshot.estimatedBytes <= 24 * 1024 * 1024 {
                            metadataBefore[target] = snapshot; metadataBytes += snapshot.estimatedBytes
                        }
                    }
                }
                let labeling = labelOnDrop.map { HubDropLabelWork.apply($0, to: completed.map { $0.1 }) }
                if let labeling { failures += labeling.failures }
                var undo: [HubDropUndo.Record] = [], unavailable = 0
                for (source, target, _, itemCopy, copySource) in completed where labelOnDrop != nil {
                    let isMetadataOnly = !itemCopy && source.standardizedFileURL == target.standardizedFileURL
                    let changed = labeling?.changed.contains(target.standardizedFileURL.path) == true
                    if isMetadataOnly && !changed { continue }
                    let previous = labeling?.previous[target.standardizedFileURL.path]
                    if changed && previous == nil {
                        if isMetadataOnly { unavailable += 1; continue }
                        if !itemCopy { unavailable += 1 }
                    }
                    do {
                        undo.append(try HubDropUndo.capture(source: itemCopy || isMetadataOnly ? nil : source, destination: target,
                            transfer: isMetadataOnly ? .metadataOnly : itemCopy ? .copy : .move,
                            originalLabel: changed ? previous?.label : nil, appliedLabel: changed && previous != nil ? labelOnDrop?.rawValue : nil,
                            originalTags: changed ? previous?.tags : nil, copySource: copySource,
                            originalTagSnapshot: changed ? previous?.tagSnapshot : nil))
                    } catch HubDropUndo.Failure.tooLarge { lightweightUndo = true }
                    catch HubDropUndo.Failure.unsafe { lightweightUndo = true }
                    catch { unavailable += 1 }
                }
                if labelOnDrop != nil && lightweightUndo {
                    unavailable = ordinaryUnavailable
                    for (_, target, _, _, _) in completed where labeling?.changed.contains(target.path) == true {
                        guard let before = metadataBefore[target] else { unavailable += 1; continue }
                        do { if let record = try HubFileOperationUndo.changedMetadata(target, before: before) { fileRecords.append(record) } }
                        catch { unavailable += 1 }
                    }
                }
                let highlighted = completed.filter { source, target, _, itemCopy, _ in
                    // A local in-place drop only succeeds if its metadata did.
                    // A real transfer still arrived even if assigning a tag failed.
                    labelOnDrop == nil || itemCopy || source.standardizedFileURL != target.standardizedFileURL ||
                        labeling?.changed.contains(target.standardizedFileURL.path) == true
                }.map { $0.1 }
                return (completed, failures, undo, lightweightUndo ? unavailable : unavailable + ordinaryUnavailable, highlighted, fileRecords, lightweightUndo)
            }.value
            beginPersistenceTransaction(); defer { endPersistenceTransaction() }
            let beforeModel = fileModelUndoSnapshot()
            for (source, target, children, itemCopy, _) in result.0 where !itemCopy && source != target {
                    relocateReferences(from: source, to: target, includingChildren: children)
            }
            if labelOnDrop != nil { directorySnapshots.removeAll(); HubFileIconCache.invalidate(result.0.map { $0.1 }) }
            var undoOrder: HubDropDirectoryOrderUndo?
            if let insertionOrder, !result.0.isEmpty {
                let oldOrder = workspaces.first(where: { $0.id == workspaceID })?.directoryOrders?[orderPath]
                recordDropInsertion(result.0.map { $0.1 }, workspaceID: workspaceID, directoryPath: orderPath, priorOrder: insertionOrder, before: before)
                let newOrder = workspaces.first(where: { $0.id == workspaceID })?.directoryOrders?[orderPath]
                if labelOnDrop != nil, oldOrder != newOrder, let id = workspaceID {
                    undoOrder = HubDropDirectoryOrderUndo(workspaceID: id, directoryPath: orderPath, prior: oldOrder, expected: newOrder)
                }
            }
            if labelOnDrop == nil || result.6 { rememberFileOperationUndo(from: beforeModel, records: result.5) }
            else { rememberDropUndo(result.2, directoryOrder: result.3 == 0 ? undoOrder : nil) }
            let completedSelection = selection.map {
                DropSelectionRequest(context: $0.context, urls: result.4,
                    destinationFolder: result.4.isEmpty ? nil : $0.destinationFolder, appliedLabel: $0.appliedLabel)
            }
            refreshAfterDrop(completedSelection)
            if !result.1.isEmpty { errorMessage = result.1.joined(separator: "\n") }
            if result.3 > 0 { dropUndoNotice = L("操作已完成，\(result.3) 项无法安全撤销。") }
        }
        return true
    }

    private func recordDropInsertion(_ urls: [URL], workspaceID: UUID?, directoryPath: String?, priorOrder: [URL], before: URL?) {
        guard let index = workspaces.firstIndex(where: { $0.id == workspaceID }) else { return }
        func key(_ url: URL) -> String { directoryPath == nil ? url.standardizedFileURL.path : url.lastPathComponent }
        var seen = Set<String>()
        let inserted = urls.map(key).filter { seen.insert($0).inserted }
        let moving = Set(inserted)
        let current = directoryPath.flatMap { workspaces[index].directoryOrders?[$0] } ?? (directoryPath == nil ? workspaces[index].referencePaths : priorOrder.map(key))
        seen = []
        var result = (current + priorOrder.map(key)).filter { !moving.contains($0) && seen.insert($0).inserted }
        let position = before.map(key).flatMap { result.firstIndex(of: $0) } ?? result.endIndex
        result.insert(contentsOf: inserted, at: position)
        if let directoryPath {
            var orders = workspaces[index].directoryOrders ?? [:]
            orders[directoryPath] = result; workspaces[index].directoryOrders = orders
        } else {
            workspaces[index].referencePaths = result; referenceManualOrder = true
        }
    }

    private func uniquePaths(_ paths: [String]) -> [String] {
        var seen = Set<String>()
        return paths.filter { $0.hasPrefix("/") && seen.insert($0).inserted }
    }

    private func canAddWorkspace() -> Bool {
        guard workspaces.count < Self.maximumWorkspaces else {
            errorMessage = L("最多可添加 \(Self.maximumWorkspaces) 个工作区。"); return false
        }
        return true
    }

    private func canStoreReferences(_ paths: [String]) -> Bool {
        guard paths.count <= Self.maximumReferences else {
            errorMessage = L("合集或暂存区最多可容纳 \(Self.maximumReferences) 个项目。"); return false
        }
        return true
    }

    /// Preserve the original scoped URL objects while a sharing service owns
    /// descendants. Enumerating lexical ancestors avoids a stat per item on UI.
    func securityScopesForSharing(_ urls: [URL]) -> [URL] {
        Self.matchingSecurityScopes(activeScopes, for: urls)
    }

    static func matchingSecurityScopes(_ scopes: [URL], for urls: [URL]) -> [URL] {
        var ancestors = Set<String>()
        for url in urls where url.isFileURL {
            var path = url.standardizedFileURL.path
            while ancestors.insert(path).inserted && path != "/" {
                path = (path as NSString).deletingLastPathComponent
            }
        }
        return scopes.filter { ancestors.contains($0.standardizedFileURL.path) }
    }

    func remember(_ url: URL) {
        guard url.isFileURL else { return }
        do {
            bookmarkData[url.standardizedFileURL.path] = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
            if !activeScopes.contains(url), url.startAccessingSecurityScopedResource() { activeScopes.append(url) }
        } catch {
            // An unsandboxed build can use ordinary paths when scoped bookmarks are unavailable.
            // Preserve an ordinary bookmark so moved files can still be resolved on restart.
            if let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
                bookmarkData[url.standardizedFileURL.path] = data
            }
        }
        persistIfReady()
    }

    private func apply(data: Data) throws {
        guard data.count <= Self.maximumConfigurationBytes else { throw HubFileError.corruptConfig }
        var state = try JSONDecoder().decode(SavedState.self, from: data)
        // Retire stored paths inside the migrated support directory as well.
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let oldRoot = support.appendingPathComponent("FolderHubReplica").path
        let newRoot = support.appendingPathComponent("FileDock").path
        func migrated(_ path: String) -> String {
            guard path == oldRoot || path.hasPrefix(oldRoot + "/") else { return path }
            return newRoot + path.dropFirst(oldRoot.count)
        }
        for index in state.workspaces.indices {
            state.workspaces[index].rootPath = state.workspaces[index].rootPath.map(migrated)
            state.workspaces[index].customIconPath = state.workspaces[index].customIconPath.map(migrated)
            state.workspaces[index].referencePaths = state.workspaces[index].referencePaths.map(migrated)
            let tab = state.workspaces[index]
            if tab.isStagingTab {
                guard tab.mode == .references, tab.rootPath == nil, tab.id != state.settings.stagingWorkspaceID,
                      tab.id != state.settings.favoriteWorkspaceID else { throw HubFileError.corruptConfig }
            } else if tab.projectArchived != nil || tab.retainAfterTransfer != nil {
                throw HubFileError.corruptConfig
            }
            let isShelf = tab.isStagingTab || tab.id == state.settings.stagingWorkspaceID
            if let groups = state.workspaces[index].stagingGroups {
                guard isShelf,
                      state.workspaces[index].mode == .references,
                      groups.count <= Self.stagingGroupLimit, Set(groups.map(\.id)).count == groups.count,
                      Set(groups.map(\.nameKey)).count == groups.count,
                      groups.reduce(0, { $0 + $1.paths.count }) <= Self.maximumReferences,
                      groups.allSatisfy({ group in
                          HubStagingGroup.validName(group.name) && !HubStagingGroup.reservedName(group.name) &&
                          (group.color.map { (1...7).contains($0) } ?? true) &&
                          group.paths.allSatisfy { $0.hasPrefix("/") }
                      }) else { throw HubFileError.corruptConfig }
                var colored = groups
                for i in colored.indices where colored[i].paletteIndex == nil { colored[i].paletteIndex = i }
                state.workspaces[index].stagingGroups = colored
                state.workspaces[index].reconcileStagingGroups(remap: migrated)
            }
            if let slots = state.workspaces[index].stagingSlots {
                guard isShelf,
                      state.workspaces[index].mode == .references,
                      HubStagingSlot.valid(slots, for: state.workspaces[index].stagingGroups ?? []) else {
                    throw HubFileError.corruptConfig
                }
                state.workspaces[index].arrangeCards(slots)
            }
            if let columns = state.workspaces[index].stagingColumns {
                guard isShelf,
                      state.workspaces[index].mode == .references, columns.isValid else { throw HubFileError.corruptConfig }
                if columns == HubStagingColumns() { state.workspaces[index].stagingColumns = nil }
            }
            if isShelf {
                state.workspaces[index].compactStagingColumns()
            }
            if let orders = state.workspaces[index].directoryOrders {
                state.workspaces[index].directoryOrders = Dictionary(orders.map { (migrated($0.key), $0.value.map(migrated)) }, uniquingKeysWith: { first, _ in first })
            }
        }
        for index in state.workspaces.indices where state.workspaces[index].mode == .recents {
            state.workspaces[index].rootPath = nil
            state.workspaces[index].referencePaths = []
            state.workspaces[index].directoryOrders = nil
        }
        guard state.version == 1, state.workspaces.count <= Self.maximumWorkspaces, Set(state.workspaces.map(\.id)).count == state.workspaces.count,
              !state.workspaces.contains(where: { $0.id == HubShortcutItem.todo.dragID }),
              state.workspaces.allSatisfy({ ($0.rootPath == nil || $0.rootPath!.hasPrefix("/")) && $0.referencePaths.count <= Self.maximumReferences && $0.referencePaths.allSatisfy { $0.hasPrefix("/") } }) else { throw HubFileError.corruptConfig }
        fileDropUndoStack.removeAll(); fileOperationRedoStack.removeAll()
        workspaces = state.workspaces
        let savedTodo = state.settings.resolvedTodoShortcutEnabled && state.selectedWorkspaceID == HubShortcutItem.todo.dragID
        selectedWorkspaceID = savedTodo || state.workspaces.contains(where: { $0.id == state.selectedWorkspaceID })
            ? state.selectedWorkspaceID : state.workspaces.first?.id
        settings = state.settings
        settings.normalize()
        if settings.resolvedRecentShortcutEnabled && recentWorkspace == nil { settings.recentShortcutEnabled = false }
        bindFavoriteWorkspaceIfNeeded()
        sortKey = state.sortKey; ascending = state.ascending; viewMode = state.viewMode
        referenceManualOrder = state.referenceManualOrder ?? true
        for url in activeScopes { url.stopAccessingSecurityScopedResource() }
        activeScopes = []
        bookmarkData = state.bookmarks
        var relocatedGroupPaths: [String: String] = [:]
        for (oldPath, data) in state.bookmarks {
            var stale = false
            var resolved = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)
            if resolved == nil { resolved = try? URL(resolvingBookmarkData: data, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale) }
            guard let url = resolved else { continue }
            if url.startAccessingSecurityScopedResource() { activeScopes.append(url) }
            if url.path != oldPath {
                relocatedGroupPaths[oldPath] = url.standardizedFileURL.path
                for index in workspaces.indices {
                    if workspaces[index].rootPath == oldPath { workspaces[index].rootPath = url.path }
                    workspaces[index].referencePaths = workspaces[index].referencePaths.map { $0 == oldPath ? url.path : $0 }
                }
                bookmarkData.removeValue(forKey: oldPath)
                bookmarkData[url.path] = data
            }
            if stale, let renewed = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
                bookmarkData[url.path] = renewed
            }
        }
        for index in workspaces.indices where workspaces[index].stagingGroups != nil {
            var shelf = workspaces[index]
            shelf.referencePaths = uniquePaths(shelf.referencePaths.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
            shelf.reconcileStagingGroups { relocatedGroupPaths[$0] ?? URL(fileURLWithPath: $0).standardizedFileURL.path }
            workspaces[index] = shelf
        }
        if !isTodoWorkspace && !availableWorkspaces.contains(where: { $0.id == selectedWorkspaceID }) {
            selectedWorkspaceID = availableWorkspaces.first?.id
        }
    }

    private func encodedConfiguration() throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let bookmarks = bookmarkData.filter { serializedBookmarkKeys.contains($0.key) }
        let data = try encoder.encode(SavedState(workspaces: workspaces, selectedWorkspaceID: selectedWorkspaceID, settings: settings, sortKey: sortKey, ascending: ascending, viewMode: viewMode, bookmarks: bookmarks, referenceManualOrder: referenceManualOrder))
        guard data.count <= Self.maximumConfigurationBytes else { throw HubFileError.configurationTooLarge }
        return data
    }

    private func beginPersistenceTransaction() { persistenceDepth += 1 }
    private func endPersistenceTransaction() {
        precondition(persistenceDepth > 0)
        persistenceDepth -= 1
        if persistenceDepth == 0 && persistencePending {
            persistencePending = false
            persistIfReady()
        }
    }

    private func pruneUnusedBookmarks() {
        guard !bookmarkData.isEmpty || !activeScopes.isEmpty else {
            serializedBookmarkKeys = []
            return
        }
        // A folder bookmark may be the only authorization for a retained child.
        // Build ancestor membership once, rather than scanning every reference
        // for every bookmark. Undo extends RAM retention but never config size.
        func include(_ path: String, in ancestors: inout Set<String>) {
            // History snapshots often repeat the same thousands of paths.
            // Every existing member already has its complete ancestor chain.
            guard !ancestors.contains(path) else { return }
            var location = URL(fileURLWithPath: path, isDirectory: false).standardizedFileURL
            while ancestors.insert(location.path).inserted && location.path != "/" { location.deleteLastPathComponent() }
        }
        var persistentAncestors = Set<String>()
        for workspace in workspaces {
            for path in workspace.referencePaths { include(path, in: &persistentAncestors) }
            for path in [workspace.rootPath, workspace.customIconPath].compactMap({ $0 }) { include(path, in: &persistentAncestors) }
        }
        for url in history + transferScopeURLs + dropScopeURLs.values.flatMap({ $0 }) + [currentURL].compactMap({ $0 }) {
            include(url.path, in: &persistentAncestors)
        }
        func retained(_ path: String, by ancestors: Set<String>) -> Bool {
            ancestors.contains(path) || ancestors.contains(URL(fileURLWithPath: path, isDirectory: false).standardizedFileURL.path)
        }
        serializedBookmarkKeys = Set(bookmarkData.keys.filter { retained($0, by: persistentAncestors) })
        // If all authorizations are live there is nothing left to prune.
        if serializedBookmarkKeys.count == bookmarkData.count &&
            activeScopes.allSatisfy({ persistentAncestors.contains($0.standardizedFileURL.path) }) { return }
        var neededAncestors = persistentAncestors
        let undoGroups = fileDropUndoStack + fileOperationRedoStack
        for group in undoGroups {
            if let snapshot = group.workspace {
                for workspace in snapshot.prior.workspaces + snapshot.expected.workspaces {
                    for path in workspace.referencePaths + [workspace.rootPath, workspace.customIconPath].compactMap({ $0 }) {
                        include(path, in: &neededAncestors)
                    }
                }
            }
            for record in group.fileRecords + group.completedInverse {
                for url in record.scopeURLs { include(url.path, in: &neededAncestors) }
            }
            for record in group.records {
                include(record.destination.path, in: &neededAncestors)
                if let source = record.source { include(source.path, in: &neededAncestors) }
            }
            if let references = group.references {
                for path in references.prior + references.expected { include(path, in: &neededAncestors) }
            }
            for change in group.modelChanges + (group.originalRedoChanges ?? []) {
                if case .references(let references) = change {
                    for path in references.prior + references.expected { include(path, in: &neededAncestors) }
                }
            }
        }
        bookmarkData = bookmarkData.filter { retained($0.key, by: neededAncestors) }
        activeScopes.removeAll { url in
            guard !neededAncestors.contains(url.standardizedFileURL.path) else { return false }
            url.stopAccessingSecurityScopedResource()
            return true
        }
    }

    /// Resize notifications can be duplicated or interrupted. One matching end
    /// releases only the resize's deferral, preserving any surrounding transaction.
    func beginInteractiveResize() {
        guard !deferringInteractiveResize else { return }
        deferringInteractiveResize = true
        beginPersistenceTransaction()
    }

    func endInteractiveResize() {
        guard deferringInteractiveResize else { return }
        deferringInteractiveResize = false
        endPersistenceTransaction()
    }

    // Explicit save (including application termination) flushes a live resize.
    func save() { persistIfReady(force: true) }

    private func scheduleWorkspaceSelectionSave() {
        guard readyToSave else { return }
        cancelWorkspaceSelectionSave()
        let generation = workspaceSelectionSaveGeneration
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.workspaceSelectionSaveGeneration == generation else { return }
            self.pendingWorkspaceSelectionSave = nil
            self.persistIfReady()
        }
        pendingWorkspaceSelectionSave = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: task)
    }

    private func cancelWorkspaceSelectionSave() {
        pendingWorkspaceSelectionSave?.cancel()
        pendingWorkspaceSelectionSave = nil
        workspaceSelectionSaveGeneration &+= 1
    }

    private func persistIfReady(force: Bool = false) {
        guard readyToSave else { return }
        guard force || persistenceDepth == 0 else { persistencePending = true; return }
        cancelWorkspaceSelectionSave()
        persistencePending = false
        pruneUnusedBookmarks()
        do {
            // Validate the complete bytes before creating/replacing anything on disk.
            let data = try encodedConfiguration()
            try fm.createDirectory(at: configurationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: configurationURL, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configurationURL.path)
            configurationWriteCount += 1
        } catch { errorMessage = L("无法保存设置：\(error.localizedDescription)") }
    }

    func exportConfiguration() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = L("FileDock 配置.json"); panel.allowedContentTypes = [.json]
        guard HubWindowPresentation.runModal(panel) == .OK, let url = panel.url else { return }
        pruneUnusedBookmarks()
        do { try encodedConfiguration().write(to: url, options: .atomic) }
        catch { errorMessage = error.localizedDescription }
    }
    func importConfiguration() {
        guard !configurationImportIsBlocked else { errorMessage = L("请等文件操作或分享完成后再导入配置。"); return }
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.json]; panel.canChooseDirectories = false
        guard HubWindowPresentation.runModal(panel) == .OK, let url = panel.url else { return }
        do {
            try importConfiguration(data: Data(contentsOf: url))
        } catch { errorMessage = error.localizedDescription }
    }

    /// Shared by file import and configuration round-trip tests.
    func importConfiguration(data: Data) throws {
        guard !configurationImportIsBlocked else { throw HubFileError.partial([L("请等文件操作或分享完成后再导入配置。")]) }
        let wasReady = readyToSave
        readyToSave = false
        defer { readyToSave = wasReady }
        try apply(data: data)
        invalidateBackgroundRefresh()
        if isTodoWorkspace { clearWorkspaceSelection(selecting: HubShortcutItem.todo.dragID) }
        else if let id = selectedWorkspaceID { selectWorkspace(id) }
        else { clearWorkspaceSelection() }
        readyToSave = wasReady
        persistIfReady()
    }

    private var configurationImportIsBlocked: Bool {
        stagingTransferInProgress || fileOperationsInProgress > 0 || sharingInProgress || externalFileWorkInProgress()
    }

    private func seedDemo(in root: URL) {
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            for directory in ["Design", "Documents", "Screenshots", "Archive"] {
                try fm.createDirectory(at: root.appendingPathComponent(directory), withIntermediateDirectories: true)
            }
            let files = ["Project Notes.md": "# Project Notes\n\nAn independent native macOS file workspace.\n", "Quick Start.txt": "Double-click to open. Drag files to organize them.\n", "Workspace Ideas.md": "Design\nResearch\nDaily essentials\n"]
            for (name, text) in files where !fm.fileExists(atPath: root.appendingPathComponent(name).path) {
                try Data(text.utf8).write(to: root.appendingPathComponent(name), options: .withoutOverwriting)
            }
            workspaces = [Workspace(name: "下载", symbol: "arrow.down.circle", rootPath: root.path),
                          Workspace(name: "设计", symbol: "paintpalette", rootPath: root.appendingPathComponent("Design").path),
                          Workspace(name: "文稿", symbol: "doc.text", rootPath: root.appendingPathComponent("Documents").path),
                          Workspace(name: "应用程序", symbol: "app.dashed", rootPath: "/Applications"),
                          Workspace(name: "收藏", symbol: "star", mode: .references, referencePaths: [root.appendingPathComponent("Project Notes.md").path])]
        } catch { errorMessage = L("无法创建演示目录：\(error.localizedDescription)") }
    }
}
