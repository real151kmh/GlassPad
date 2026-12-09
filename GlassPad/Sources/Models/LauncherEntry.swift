import Foundation

/// Mini-icon preview grid layout shown on a folder tile.
enum FolderPreviewStyle: String, Codable, CaseIterable, Identifiable, Sendable, Hashable {
    case grid2x2
    case grid3x3

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .grid2x2: return "2×2 Icons"
        case .grid3x3: return "3×3 Icons"
        }
    }

    var columns: Int {
        self == .grid2x2 ? 2 : 3
    }

    var maxPreviewCount: Int {
        self == .grid2x2 ? 4 : 9
    }
}

/// A user-created folder inside the launcher grid (supports up to 2 levels of nesting).
struct AppFolder: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: UUID
    var name: String
    var appIDs: [String]
    var subfolders: [AppFolder]
    let createdAt: Date
    var tintColor: CodableColor?
    var previewStyle: FolderPreviewStyle
    var badgeSymbol: String?

    init(
        id: UUID = UUID(),
        name: String = "New Folder",
        appIDs: [String],
        subfolders: [AppFolder] = [],
        createdAt: Date = Date(),
        tintColor: CodableColor? = nil,
        previewStyle: FolderPreviewStyle = .grid3x3,
        badgeSymbol: String? = nil
    ) {
        self.id = id
        self.name = name
        self.appIDs = appIDs
        self.subfolders = subfolders
        self.createdAt = createdAt
        self.tintColor = tintColor
        self.previewStyle = previewStyle
        self.badgeSymbol = badgeSymbol
    }

    enum CodingKeys: String, CodingKey {
        case id, name, appIDs, subfolders, createdAt, tintColor, previewStyle, badgeSymbol
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        appIDs = try container.decode([String].self, forKey: .appIDs)
        subfolders = try container.decodeIfPresent([AppFolder].self, forKey: .subfolders) ?? []
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        tintColor = try container.decodeIfPresent(CodableColor.self, forKey: .tintColor)
        previewStyle = try container.decodeIfPresent(FolderPreviewStyle.self, forKey: .previewStyle) ?? .grid3x3
        badgeSymbol = try container.decodeIfPresent(String.self, forKey: .badgeSymbol)
    }

    var allNestedAppIDs: [String] {
        appIDs + subfolders.flatMap(\.allNestedAppIDs)
    }

    var isEffectivelyEmpty: Bool {
        appIDs.isEmpty && subfolders.allSatisfy(\.isEffectivelyEmpty)
    }
}

/// Live rule powering a dynamic Smart Folder.
enum SmartFolderRule: Codable, Equatable, Hashable, Sendable {
    case currentlyRunning
    case installedWithinDays(Int)
    case architecture(AppArchitecture)
    case category(BuiltInCategory)
    case nameOrBundleContains(String)
    case mostUsedTop(Int)
    case webApps

    var displaySummary: String {
        switch self {
        case .currentlyRunning: return "Currently Running Apps"
        case .installedWithinDays(let days): return "Installed Last \(days) Days"
        case .architecture(let arch): return "\(arch.displayName) Apps"
        case .category(let cat): return "Category: \(cat.displayName)"
        case .nameOrBundleContains(let pattern): return "Matches \"\(pattern)\""
        case .mostUsedTop(let count): return "Most Used Top \(count)"
        case .webApps: return "Web & PWA Apps"
        }
    }

    var defaultSymbolName: String {
        switch self {
        case .currentlyRunning: return "bolt.circle.fill"
        case .installedWithinDays: return "calendar.badge.plus"
        case .architecture: return "cpu"
        case .category(let cat): return cat.symbolName
        case .nameOrBundleContains: return "text.magnifyingglass"
        case .mostUsedTop: return "flame.fill"
        case .webApps: return "globe"
        }
    }
}

/// Auto-populating dynamic folder evaluated live from installed apps, running state, and local stats.
struct SmartFolder: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: UUID
    var name: String
    var rule: SmartFolderRule
    var tintColor: CodableColor?
    var symbolName: String
    var previewStyle: FolderPreviewStyle

    init(
        id: UUID = UUID(),
        name: String,
        rule: SmartFolderRule,
        tintColor: CodableColor? = .auroraMint,
        symbolName: String? = nil,
        previewStyle: FolderPreviewStyle = .grid2x2
    ) {
        self.id = id
        self.name = name
        self.rule = rule
        self.tintColor = tintColor
        self.symbolName = symbolName ?? rule.defaultSymbolName
        self.previewStyle = previewStyle
    }
}

/// Kind of non-app shortcut pinned directly onto the GlassPad grid.
enum PinnedItemKind: String, Codable, CaseIterable, Identifiable, Sendable, Hashable {
    case folder
    case file
    case shortcut

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .folder: return "Folder"
        case .file: return "File"
        case .shortcut: return "Apple Shortcut"
        }
    }
}

/// User-pinned Finder folder, file, or Apple Shortcut living directly on the launcher grid.
struct PinnedItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: UUID
    var kind: PinnedItemKind
    var title: String
    var targetPath: String?
    var shortcutName: String?
    var symbolName: String
    let addedAt: Date

    init(
        id: UUID = UUID(),
        kind: PinnedItemKind,
        title: String,
        targetPath: String? = nil,
        shortcutName: String? = nil,
        symbolName: String? = nil,
        addedAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.targetPath = targetPath
        self.shortcutName = shortcutName
        self.symbolName = symbolName ?? {
            switch kind {
            case .folder: return "folder.fill"
            case .file: return "doc.fill"
            case .shortcut: return "square.stack.3d.up.fill"
            }
        }()
        self.addedAt = addedAt
    }
}

/// An entry in the root launcher grid: app, manual folder (with optional nested subfolders), smart folder, or pinned item.
enum LauncherEntry: Identifiable, Codable, Equatable, Hashable, Sendable {
    case app(String)
    case folder(AppFolder)
    case smartFolder(SmartFolder)
    case pinned(PinnedItem)

    var id: String {
        switch self {
        case .app(let appID):
            return "app:\(appID)"
        case .folder(let folder):
            return "folder:\(folder.id.uuidString)"
        case .smartFolder(let smart):
            return "smart:\(smart.id.uuidString)"
        case .pinned(let pinned):
            return "pinned:\(pinned.id.uuidString)"
        }
    }

    var isFolder: Bool {
        if case .folder = self { return true }
        return false
    }

    var isSmartFolder: Bool {
        if case .smartFolder = self { return true }
        return false
    }

    var appID: String? {
        if case .app(let id) = self { return id }
        return nil
    }

    var folder: AppFolder? {
        if case .folder(let folder) = self { return folder }
        return nil
    }

    var smartFolder: SmartFolder? {
        if case .smartFolder(let smart) = self { return smart }
        return nil
    }

    var pinnedItem: PinnedItem? {
        if case .pinned(let pinned) = self { return pinned }
        return nil
    }
}
