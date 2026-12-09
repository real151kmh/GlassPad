import Foundation

/// Executable architecture detected on a macOS `.app` bundle.
enum AppArchitecture: String, Codable, Equatable, Hashable, Sendable {
    case appleSilicon
    case universal
    case intel
    case unknown

    var displayName: String {
        switch self {
        case .appleSilicon: return "Apple Silicon"
        case .universal: return "Universal"
        case .intel: return "Intel / Rosetta"
        case .unknown: return "Unknown"
        }
    }

    var badgeSymbol: String {
        switch self {
        case .appleSilicon: return "cpu"
        case .universal: return "cpu.fill"
        case .intel: return "rectangle.2.swap"
        case .unknown: return "questionmark.square"
        }
    }
}

/// Discovered bundle type beyond standard macOS apps (Web Apps & Wine/Steam wrappers).
enum AppBundleKind: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case application
    case webApp
    case wrapperApp

    var displayName: String {
        switch self {
        case .application: return "Application"
        case .webApp: return "Web App"
        case .wrapperApp: return "Game / Compatibility Wrapper"
        }
    }

    var badgeSymbol: String? {
        switch self {
        case .application: return nil
        case .webApp: return "globe"
        case .wrapperApp: return "gamecontroller.fill"
        }
    }
}

/// Immutable metadata representing a discovered macOS `.app` bundle, Web App, or wrapper bundle.
struct AppItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: String
    let bundleIdentifier: String
    let name: String
    let localizedName: String
    let bundleURL: URL
    let category: BuiltInCategory
    let addedDate: Date
    let version: String?
    let buildVersion: String?
    let architecture: AppArchitecture
    let kind: AppBundleKind
    let isSystemApp: Bool
    let isUnmountedVolume: Bool
    let lastModified: Date

    init(
        id: String,
        bundleIdentifier: String,
        name: String,
        localizedName: String,
        bundleURL: URL,
        category: BuiltInCategory,
        addedDate: Date,
        version: String?,
        buildVersion: String? = nil,
        architecture: AppArchitecture = .unknown,
        kind: AppBundleKind = .application,
        isSystemApp: Bool,
        isUnmountedVolume: Bool = false,
        lastModified: Date
    ) {
        self.id = id
        self.bundleIdentifier = bundleIdentifier
        self.name = name
        self.localizedName = localizedName
        self.bundleURL = bundleURL
        self.category = category
        self.addedDate = addedDate
        self.version = version
        self.buildVersion = buildVersion
        self.architecture = architecture
        self.kind = kind
        self.isSystemApp = isSystemApp
        self.isUnmountedVolume = isUnmountedVolume
        self.lastModified = lastModified
    }

    enum CodingKeys: String, CodingKey {
        case id, bundleIdentifier, name, localizedName, bundleURL, category
        case addedDate, version, buildVersion, architecture, kind
        case isSystemApp, isUnmountedVolume, lastModified
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        bundleIdentifier = try c.decode(String.self, forKey: .bundleIdentifier)
        name = try c.decode(String.self, forKey: .name)
        localizedName = try c.decode(String.self, forKey: .localizedName)
        bundleURL = try c.decode(URL.self, forKey: .bundleURL)
        category = try c.decode(BuiltInCategory.self, forKey: .category)
        addedDate = try c.decode(Date.self, forKey: .addedDate)
        version = try c.decodeIfPresent(String.self, forKey: .version)
        buildVersion = try c.decodeIfPresent(String.self, forKey: .buildVersion)
        architecture = try c.decodeIfPresent(AppArchitecture.self, forKey: .architecture) ?? .unknown
        kind = try c.decodeIfPresent(AppBundleKind.self, forKey: .kind) ?? .application
        isSystemApp = try c.decodeIfPresent(Bool.self, forKey: .isSystemApp) ?? false
        isUnmountedVolume = try c.decodeIfPresent(Bool.self, forKey: .isUnmountedVolume) ?? false
        lastModified = try c.decodeIfPresent(Date.self, forKey: .lastModified) ?? addedDate
    }

    var displayTitle: String {
        localizedName.isEmpty ? name : localizedName
    }
}

/// Strictly local launch usage metrics for sorting and search ranking.
struct AppUsageRecord: Codable, Equatable, Hashable, Sendable {
    var launchCount: Int
    var lastLaunchedAt: Date?

    init(launchCount: Int = 0, lastLaunchedAt: Date? = nil) {
        self.launchCount = max(0, launchCount)
        self.lastLaunchedAt = lastLaunchedAt
    }
}

/// Non-destructive custom icon override stored in GlassPad's Application Support folder.
enum CustomIconOverride: Codable, Equatable, Hashable, Sendable {
    case imageFile(filename: String, updatedAt: Date)
    case sfSymbol(name: String, symbolColor: CodableColor, backgroundColor: CodableColor)

    var cacheSignature: String {
        switch self {
        case .imageFile(let filename, let updatedAt):
            return "file:\(filename):\(Int64(updatedAt.timeIntervalSince1970))"
        case .sfSymbol(let name, let sym, let bg):
            return "sym:\(name):\(sym.cacheKey):\(bg.cacheKey)"
        }
    }
}

/// Non-destructive per-app overrides (custom name, search aliases, custom icon) stored strictly in GlassPad JSON.
struct AppCustomization: Codable, Equatable, Hashable, Sendable {
    var customDisplayName: String?
    var aliases: [String]
    var customIcon: CustomIconOverride?

    init(
        customDisplayName: String? = nil,
        aliases: [String] = [],
        customIcon: CustomIconOverride? = nil
    ) {
        self.customDisplayName = customDisplayName
        self.aliases = aliases
        self.customIcon = customIcon
    }

    var isEmpty: Bool {
        let nameEmpty = customDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
        return nameEmpty && aliases.isEmpty && customIcon == nil
    }
}
