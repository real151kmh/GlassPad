import Foundation

/// Built-in application categories mapped from Apple's `LSApplicationCategoryType` UTI strings.
enum BuiltInCategory: String, Codable, CaseIterable, Identifiable, Sendable, Hashable {
    case productivity
    case developerTools
    case graphicsAndDesign
    case utilities
    case games
    case social
    case mediaAndMusic
    case education
    case finance
    case other

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .productivity: return "Productivity"
        case .developerTools: return "Developer Tools"
        case .graphicsAndDesign: return "Graphics & Design"
        case .utilities: return "Utilities"
        case .games: return "Games"
        case .social: return "Social"
        case .mediaAndMusic: return "Music & Video"
        case .education: return "Education"
        case .finance: return "Finance"
        case .other: return "Other"
        }
    }

    var symbolName: String {
        switch self {
        case .productivity: return "checkmark.circle"
        case .developerTools: return "hammer"
        case .graphicsAndDesign: return "paintbrush"
        case .utilities: return "wrench.and.screwdriver"
        case .games: return "gamecontroller"
        case .social: return "bubble.left.and.bubble.right"
        case .mediaAndMusic: return "music.note.tv"
        case .education: return "book"
        case .finance: return "chart.line.uptrend.xyaxis"
        case .other: return "square.grid.2x2"
        }
    }

    /// Maps an `LSApplicationCategoryType` Info.plist value to a `BuiltInCategory`.
    static func from(lsApplicationCategoryType rawValue: String?) -> BuiltInCategory {
        guard let normalized = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !normalized.isEmpty else {
            return .other
        }

        switch normalized {
        case "public.app-category.productivity",
             "public.app-category.business",
             "public.app-category.reference",
             "public.app-category.news",
             "public.app-category.weather",
             "public.app-category.travel":
            return .productivity

        case "public.app-category.developer-tools":
            return .developerTools

        case "public.app-category.graphics-design",
             "public.app-category.photography":
            return .graphicsAndDesign

        case "public.app-category.utilities",
             "public.app-category.medical",
             "public.app-category.healthcare-fitness",
             "public.app-category.lifestyle",
             "public.app-category.sports":
            return .utilities

        case "public.app-category.social-networking":
            return .social

        case "public.app-category.music",
             "public.app-category.video",
             "public.app-category.entertainment":
            return .mediaAndMusic

        case "public.app-category.education":
            return .education

        case "public.app-category.finance":
            return .finance

        default:
            if normalized.hasPrefix("public.app-category.games") || normalized.contains("-games") {
                return .games
            }
            return .other
        }
    }
}

/// Built-in smart filters displayed in the launcher category bar.
enum SmartView: String, Codable, CaseIterable, Identifiable, Sendable, Hashable {
    case all
    case favorites
    case running
    case recent
    case recentlyInstalled

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .all: return "All Apps"
        case .favorites: return "Favorites"
        case .running: return "Running"
        case .recent: return "Recently Used"
        case .recentlyInstalled: return "Recently Installed"
        }
    }

    var symbolName: String {
        switch self {
        case .all: return "square.grid.3x3"
        case .favorites: return "star.fill"
        case .running: return "bolt.circle"
        case .recent: return "clock"
        case .recentlyInstalled: return "app.badge"
        }
    }
}

/// A user-defined category containing an ordered list of application IDs.
struct CustomCategory: Codable, Identifiable, Equatable, Hashable, Sendable {
    let id: UUID
    var name: String
    var symbolName: String
    var appIDs: [String]

    init(
        id: UUID = UUID(),
        name: String,
        symbolName: String = "tag",
        appIDs: [String] = []
    ) {
        self.id = id
        self.name = name
        self.symbolName = symbolName
        self.appIDs = appIDs
    }
}

/// Active filter selection in the launcher.
enum FilterSelection: Equatable, Hashable, Sendable {
    case smart(SmartView)
    case builtIn(BuiltInCategory)
    case custom(UUID)

    var storageKey: String {
        switch self {
        case .smart(let view):
            return "smart:\(view.rawValue)"
        case .builtIn(let cat):
            return "builtin:\(cat.rawValue)"
        case .custom(let uuid):
            return "custom:\(uuid.uuidString)"
        }
    }

    init?(storageKey: String) {
        if storageKey.hasPrefix("smart:"),
           let view = SmartView(rawValue: String(storageKey.dropFirst("smart:".count))) {
            self = .smart(view)
        } else if storageKey.hasPrefix("builtin:"),
                  let cat = BuiltInCategory(rawValue: String(storageKey.dropFirst("builtin:".count))) {
            self = .builtIn(cat)
        } else if storageKey.hasPrefix("custom:"),
                  let uuid = UUID(uuidString: String(storageKey.dropFirst("custom:".count))) {
            self = .custom(uuid)
        } else {
            return nil
        }
    }
}
