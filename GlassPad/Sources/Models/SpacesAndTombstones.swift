import Foundation

/// Optional display-trigger rule for automatic Space switching.
enum SpaceDisplayRule: Codable, Equatable, Hashable, Sendable {
    case manual
    case builtInOnly
    case externalMonitorConnected
    case specificDisplay(displayKey: String)

    var displayName: String {
        switch self {
        case .manual: return "Manual Only"
        case .builtInOnly: return "Built-in Display Only"
        case .externalMonitorConnected: return "External Monitor Connected"
        case .specificDisplay(let key): return "Display: \(key)"
        }
    }
}

/// An isolated launcher workspace with its own grid entries, folders, favorites, hidden overrides, and optional theme.
struct LauncherSpace: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: UUID
    var name: String
    var symbolName: String
    var entries: [LauncherEntry]
    var favoriteAppIDs: Set<String>
    var hiddenAppIDs: Set<String>
    var themeProfileID: UUID?
    var displayRule: SpaceDisplayRule

    init(
        id: UUID = UUID(),
        name: String,
        symbolName: String = "square.grid.3x3",
        entries: [LauncherEntry] = [],
        favoriteAppIDs: Set<String> = [],
        hiddenAppIDs: Set<String> = [],
        themeProfileID: UUID? = nil,
        displayRule: SpaceDisplayRule = .manual
    ) {
        self.id = id
        self.name = name
        self.symbolName = symbolName
        self.entries = entries
        self.favoriteAppIDs = favoriteAppIDs
        self.hiddenAppIDs = hiddenAppIDs
        self.themeProfileID = themeProfileID
        self.displayRule = displayRule
    }

    static let defaultPersonalID = UUID(uuidString: "22222222-2222-4222-8222-222222222201") ?? UUID()
}

/// Update-proof slot reservation created when an app temporarily vanishes (e.g. Homebrew, Sparkle, or App Store update).
struct AppTombstone: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String { "\(spaceID.uuidString):\(appID)" }
    let appID: String
    let removedAt: Date
    let spaceID: UUID
    let rootIndex: Int
    let parentFolderID: UUID?
    let subfolderID: UUID?
    let folderMemberIndex: Int?
    let wasFavorite: Bool
    let customCategoryIDs: [UUID]
    let lastKnownApp: AppItem
}

/// Per-display floating frame, presentation mode override, and grid column count memory.
struct DisplayLayoutProfile: Codable, Equatable, Hashable, Sendable {
    var floatingRect: CodableRect?
    var gridColumns: Int?
    var presentationModeOverride: PresentationMode? = nil
}

/// Visual layout mode for the launcher items (`⌘L` toggles between Icon Grid and Compact List).
enum ViewDisplayStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case grid
    case list

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .grid: return "Icon Grid"
        case .list: return "Compact List"
        }
    }

    var symbolName: String {
        switch self {
        case .grid: return "square.grid.3x3"
        case .list: return "list.bullet"
        }
    }
}
