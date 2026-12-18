import Foundation

/// Root persisted application state and portable JSON backup format (supports v1, v2, and v3).
struct GlassPadState: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 3

    var schemaVersion: Int
    var entries: [LauncherEntry]
    var hiddenAppIDs: Set<String>
    var favoriteAppIDs: Set<String>
    var customCategories: [CustomCategory]
    var usageStats: [String: AppUsageRecord]
    var appCustomizations: [String: AppCustomization]
    var categoryOrder: [String]
    var themeProfiles: [ThemeProfile]
    var spaces: [LauncherSpace]
    var activeSpaceID: UUID?
    var tombstones: [AppTombstone]
    var knownAppsByID: [String: AppItem]
    var recentDroppedFiles: [String: [String]]
    var preferences: GlassPadPreferences

    init(
        schemaVersion: Int = GlassPadState.currentSchemaVersion,
        entries: [LauncherEntry] = [],
        hiddenAppIDs: Set<String> = [],
        favoriteAppIDs: Set<String> = [],
        customCategories: [CustomCategory] = [],
        usageStats: [String: AppUsageRecord] = [:],
        appCustomizations: [String: AppCustomization] = [:],
        categoryOrder: [String] = [],
        themeProfiles: [ThemeProfile] = [],
        spaces: [LauncherSpace] = [],
        activeSpaceID: UUID? = nil,
        tombstones: [AppTombstone] = [],
        knownAppsByID: [String: AppItem] = [:],
        recentDroppedFiles: [String: [String]] = [:],
        preferences: GlassPadPreferences = GlassPadPreferences()
    ) {
        self.schemaVersion = schemaVersion
        self.entries = entries
        self.hiddenAppIDs = hiddenAppIDs
        self.favoriteAppIDs = favoriteAppIDs
        self.customCategories = customCategories
        self.usageStats = usageStats
        self.appCustomizations = appCustomizations
        self.categoryOrder = categoryOrder
        self.themeProfiles = themeProfiles
        self.spaces = spaces
        self.activeSpaceID = activeSpaceID
        self.tombstones = tombstones
        self.knownAppsByID = knownAppsByID
        self.recentDroppedFiles = recentDroppedFiles
        self.preferences = preferences
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion, entries, hiddenAppIDs, favoriteAppIDs
        case customCategories, usageStats, appCustomizations
        case categoryOrder, themeProfiles, spaces, activeSpaceID
        case tombstones, knownAppsByID, recentDroppedFiles, preferences
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        entries = try c.decodeIfPresent([LauncherEntry].self, forKey: .entries) ?? []
        hiddenAppIDs = try c.decodeIfPresent(Set<String>.self, forKey: .hiddenAppIDs) ?? []
        favoriteAppIDs = try c.decodeIfPresent(Set<String>.self, forKey: .favoriteAppIDs) ?? []
        customCategories = try c.decodeIfPresent([CustomCategory].self, forKey: .customCategories) ?? []
        usageStats = try c.decodeIfPresent([String: AppUsageRecord].self, forKey: .usageStats) ?? [:]
        appCustomizations = try c.decodeIfPresent([String: AppCustomization].self, forKey: .appCustomizations) ?? [:]
        categoryOrder = try c.decodeIfPresent([String].self, forKey: .categoryOrder) ?? []
        themeProfiles = try c.decodeIfPresent([ThemeProfile].self, forKey: .themeProfiles) ?? []
        spaces = try c.decodeIfPresent([LauncherSpace].self, forKey: .spaces) ?? []
        activeSpaceID = try c.decodeIfPresent(UUID.self, forKey: .activeSpaceID)
        tombstones = try c.decodeIfPresent([AppTombstone].self, forKey: .tombstones) ?? []
        knownAppsByID = try c.decodeIfPresent([String: AppItem].self, forKey: .knownAppsByID) ?? [:]
        recentDroppedFiles = try c.decodeIfPresent([String: [String]].self, forKey: .recentDroppedFiles) ?? [:]
        preferences = try c.decodeIfPresent(GlassPadPreferences.self, forKey: .preferences) ?? GlassPadPreferences()
    }
}

/// Errors thrown when loading or importing a GlassPad JSON state/backup file.
enum BackupValidationError: LocalizedError, Equatable, Sendable {
    case payloadTooLarge(maxBytes: Int)
    case malformedJSON(String)
    case unsupportedSchemaVersion(Int)
    case invalidScanDirectory(String)
    case invalidCustomIconPath(String)
    case invalidName(String)
    case duplicateEntries
    case folderDepthExceeded(maxDepth: Int)

    var errorDescription: String? {
        switch self {
        case .payloadTooLarge(let maxBytes):
            return "Backup file exceeds the maximum allowed size of \(maxBytes / (1024 * 1024)) MB."
        case .malformedJSON(let detail):
            return "Invalid GlassPad JSON format: \(detail)"
        case .unsupportedSchemaVersion(let version):
            return "Unsupported backup schema version (\(version))."
        case .invalidScanDirectory(let path):
            return "Invalid or unsafe scan directory path: \(path)"
        case .invalidCustomIconPath(let filename):
            return "Unsafe custom icon filename: \(filename)"
        case .invalidName(let detail):
            return "Invalid folder, category, Space, or profile name: \(detail)"
        case .duplicateEntries:
            return "Backup contains conflicting or duplicate entries."
        case .folderDepthExceeded(let maxDepth):
            return "Nested folder depth exceeds the supported limit of \(maxDepth) levels."
        }
    }
}

/// Validates and normalizes `GlassPadState` payloads to protect against malformed or hostile backups.
enum StateValidator {
    static let maxPayloadBytes = 5 * 1024 * 1024
    static let maxTitleLength = 80
    static let maxAliasCount = 20
    static let maxCustomScanDirs = 32
    static let maxThemeProfiles = 64
    static let maxSpaces = 20
    static let maxFolderNestingDepth = 2

    static let allowedBackdropExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "webp", "tiff", "tif", "gif"]
    static let blockedPinnedFileExtensions: Set<String> = [
        "command", "sh", "zsh", "bash", "csh", "ksh", "tool", "scpt", "applescript",
        "pkg", "mpkg", "dmg", "workflow", "action", "terminal", "py", "rb", "pl",
    ]

    static func validateDirectoryPath(_ rawPath: String) throws -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("\0"),
              trimmed.hasPrefix("/") else {
            throw BackupValidationError.invalidScanDirectory(rawPath)
        }
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        if parts.contains("..") {
            throw BackupValidationError.invalidScanDirectory(rawPath)
        }
        let canonical = URL(fileURLWithPath: trimmed).resolvingSymlinksInPath().standardizedFileURL.path
        guard canonical.hasPrefix("/") else {
            throw BackupValidationError.invalidScanDirectory(rawPath)
        }
        return canonical
    }

    static func validateBackdropPath(_ rawPath: String?) -> String? {
        guard let rawPath,
              let canonical = try? validateDirectoryPath(rawPath),
              let backdropsDir = try? BackdropImageService.backdropsDirectoryURL() else {
            return nil
        }
        let basePrefix = backdropsDir.resolvingSymlinksInPath().standardizedFileURL.path
        let normalizedPrefix = basePrefix.hasSuffix("/") ? basePrefix : basePrefix + "/"
        guard canonical.hasPrefix(normalizedPrefix) else {
            return nil
        }
        let ext = URL(fileURLWithPath: canonical).pathExtension.lowercased()
        guard allowedBackdropExtensions.contains(ext) else {
            return nil
        }
        return canonical
    }

    static func validateSafeCustomIconFilename(_ filename: String) throws -> String {
        let trimmed = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("/"),
              !trimmed.contains("\\"),
              !trimmed.contains(".."),
              !trimmed.contains("\0") else {
            throw BackupValidationError.invalidCustomIconPath(filename)
        }
        let ext = URL(fileURLWithPath: trimmed).pathExtension.lowercased()
        guard ext == "png" || ext == "icns" else {
            throw BackupValidationError.invalidCustomIconPath(filename)
        }
        return trimmed
    }

    static func sanitizeAppearance(_ raw: AppearanceSettings) -> AppearanceSettings {
        var a = raw
        a.glassTintColor = a.glassTintColor.clamped()
        a.glassTintIntensity = min(max(a.glassTintIntensity, 0.0), 0.70)
        a.translucency = min(max(a.translucency, 0.35), 1.0)
        a.blurIntensity = min(max(a.blurIntensity, 0.0), 1.0)
        a.specularRimGlow = min(max(a.specularRimGlow, 0.0), 1.0)
        a.windowCornerRadius = min(max(a.windowCornerRadius, 10.0), 40.0)
        a.fullscreenBlurIntensity = min(max(a.fullscreenBlurIntensity, 0.0), 1.0)
        a.fullscreenDimOpacity = min(max(a.fullscreenDimOpacity, 0.0), 0.75)

        let cols = a.gridColumns
        a.gridColumns = cols == 0 ? 0 : min(max(cols, 4), 10)
        a.gridRows = min(max(a.gridRows, 3), 8)
        a.gridSpacing = min(max(a.gridSpacing, 8.0), 32.0)
        a.iconSize = min(max(a.iconSize, 44.0), 112.0)
        a.labelLineLimit = min(max(a.labelLineLimit, 1), 2)
        a.labelFontSize = min(max(a.labelFontSize, 10.0), 18.0)

        a.customBackdropPath = validateBackdropPath(a.customBackdropPath)
        if a.backdropSource == .customImage && a.customBackdropPath == nil {
            a.backdropSource = .liveWindowBlur
        }

        if case .custom(let color) = a.accentMode {
            a.accentMode = .custom(color.clamped())
        }
        return a
    }

    static func sanitizeEntries(_ rawEntries: [LauncherEntry]) throws -> [LauncherEntry] {
        var seenAppIDs: Set<String> = []
        var seenFolderIDs: Set<UUID> = []
        var seenSmartIDs: Set<UUID> = []
        var seenPinnedIDs: Set<UUID> = []
        var cleanEntries: [LauncherEntry] = []

        func sanitizeFolder(_ folder: AppFolder, depth: Int) throws -> AppFolder? {
            guard depth <= maxFolderNestingDepth else {
                throw BackupValidationError.folderDepthExceeded(maxDepth: maxFolderNestingDepth)
            }
            guard seenFolderIDs.insert(folder.id).inserted else {
                throw BackupValidationError.duplicateEntries
            }
            let cleanName = folder.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanName.isEmpty, cleanName.count <= maxTitleLength else {
                throw BackupValidationError.invalidName(folder.name)
            }

            var updated = folder
            updated.name = cleanName
            updated.tintColor = folder.tintColor?.clamped()

            var cleanMembers: [String] = []
            for appID in folder.appIDs where !appID.isEmpty && !appID.contains("\0") {
                if seenAppIDs.insert(appID).inserted {
                    cleanMembers.append(appID)
                }
            }
            updated.appIDs = cleanMembers

            var cleanSubs: [AppFolder] = []
            for sub in folder.subfolders {
                if let sanitizedSub = try sanitizeFolder(sub, depth: depth + 1) {
                    cleanSubs.append(sanitizedSub)
                }
            }
            updated.subfolders = cleanSubs

            return updated.isEffectivelyEmpty ? nil : updated
        }

        for entry in rawEntries {
            switch entry {
            case .app(let appID):
                guard !appID.isEmpty, !appID.contains("\0") else { continue }
                if seenAppIDs.insert(appID).inserted {
                    cleanEntries.append(.app(appID))
                }
            case .folder(let folder):
                if let sanitizedFolder = try sanitizeFolder(folder, depth: 1) {
                    cleanEntries.append(.folder(sanitizedFolder))
                }
            case .smartFolder(var smart):
                guard seenSmartIDs.insert(smart.id).inserted else {
                    throw BackupValidationError.duplicateEntries
                }
                let cleanName = smart.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleanName.isEmpty, cleanName.count <= maxTitleLength else {
                    throw BackupValidationError.invalidName(smart.name)
                }
                smart.name = cleanName
                smart.tintColor = smart.tintColor?.clamped()
                cleanEntries.append(.smartFolder(smart))
            case .pinned(var pinned):
                guard seenPinnedIDs.insert(pinned.id).inserted else {
                    throw BackupValidationError.duplicateEntries
                }
                let cleanTitle = pinned.title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleanTitle.isEmpty, cleanTitle.count <= maxTitleLength else {
                    throw BackupValidationError.invalidName(pinned.title)
                }
                pinned.title = cleanTitle
                if let path = pinned.targetPath {
                    let validPath = try validateDirectoryPath(path)
                    if pinned.kind == .file {
                        let ext = URL(fileURLWithPath: validPath).pathExtension.lowercased()
                        guard !blockedPinnedFileExtensions.contains(ext) else {
                            throw BackupValidationError.invalidScanDirectory(path)
                        }
                    }
                    pinned.targetPath = validPath
                }
                if let sc = pinned.shortcutName {
                    let cleanSC = sc.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleanSC.isEmpty, !cleanSC.contains("\0"), cleanSC.count <= maxTitleLength else {
                        throw BackupValidationError.invalidName(sc)
                    }
                    pinned.shortcutName = cleanSC
                }
                cleanEntries.append(.pinned(pinned))
            }
        }
        return cleanEntries
    }

    static func validateAndSanitize(_ state: GlassPadState) throws -> GlassPadState {
        guard state.schemaVersion >= 1 && state.schemaVersion <= GlassPadState.currentSchemaVersion else {
            throw BackupValidationError.unsupportedSchemaVersion(state.schemaVersion)
        }

        var sanitized = state
        sanitized.schemaVersion = GlassPadState.currentSchemaVersion

        guard sanitized.preferences.customScanDirectories.count <= maxCustomScanDirs else {
            throw BackupValidationError.invalidScanDirectory("Too many scan directories")
        }
        var cleanDirs: [String] = []
        var seenDirs: Set<String> = []
        for dir in sanitized.preferences.customScanDirectories {
            let valid = try validateDirectoryPath(dir)
            if seenDirs.insert(valid).inserted {
                cleanDirs.append(valid)
            }
        }
        sanitized.preferences.customScanDirectories = cleanDirs

        sanitized.preferences.appearance = sanitizeAppearance(sanitized.preferences.appearance)
        if let rawShortcutPath = sanitized.preferences.dockShortcutPath {
            if let validShortcut = try? validateDirectoryPath(rawShortcutPath),
               URL(fileURLWithPath: validShortcut).pathExtension.lowercased() == "app" {
                sanitized.preferences.dockShortcutPath = validShortcut
            } else {
                sanitized.preferences.dockShortcutPath = nil
            }
        }
        sanitized.preferences.gestures.sensitivity = min(max(sanitized.preferences.gestures.sensitivity, 0.1), 1.0)
        sanitized.preferences.gestures.hotCornerDwellSeconds = min(max(sanitized.preferences.gestures.hotCornerDwellSeconds, 0.1), 1.5)
        sanitized.preferences.tombstoneGraceHours = min(max(sanitized.preferences.tombstoneGraceHours, 1), 168)
        sanitized.preferences.idleMemoryTrimMinutes = min(max(sanitized.preferences.idleMemoryTrimMinutes, 1), 60)
        sanitized.preferences.recentSearchQueries = Array(
            sanitized.preferences.recentSearchQueries
                .map { String($0.prefix(100)) }
                .filter { !$0.isEmpty }
                .prefix(15)
        )

        sanitized.entries = try sanitizeEntries(sanitized.entries)

        // Validate Spaces and migrate v1/v2 flat layout if spaces are empty
        guard sanitized.spaces.count <= maxSpaces else {
            throw BackupValidationError.invalidName("Too many Spaces")
        }
        if sanitized.spaces.isEmpty {
            let defaultSpace = LauncherSpace(
                id: LauncherSpace.defaultPersonalID,
                name: "Personal",
                symbolName: "person.crop.circle",
                entries: sanitized.entries,
                favoriteAppIDs: sanitized.favoriteAppIDs,
                hiddenAppIDs: sanitized.hiddenAppIDs,
                themeProfileID: sanitized.preferences.activeThemeProfileID,
                displayRule: .manual
            )
            sanitized.spaces = [defaultSpace]
            sanitized.activeSpaceID = defaultSpace.id
        } else {
            var seenSpaceIDs: Set<UUID> = []
            var cleanSpaces: [LauncherSpace] = []
            for var space in sanitized.spaces {
                guard seenSpaceIDs.insert(space.id).inserted else {
                    throw BackupValidationError.duplicateEntries
                }
                let cleanName = space.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleanName.isEmpty, cleanName.count <= maxTitleLength else {
                    throw BackupValidationError.invalidName(space.name)
                }
                space.name = cleanName
                space.entries = try sanitizeEntries(space.entries)
                cleanSpaces.append(space)
            }
            sanitized.spaces = cleanSpaces
            if let activeID = sanitized.activeSpaceID,
               let activeSpace = cleanSpaces.first(where: { $0.id == activeID }) {
                sanitized.entries = activeSpace.entries
                sanitized.favoriteAppIDs = activeSpace.favoriteAppIDs
                sanitized.hiddenAppIDs = activeSpace.hiddenAppIDs
            } else if let first = cleanSpaces.first {
                sanitized.activeSpaceID = first.id
                sanitized.entries = first.entries
                sanitized.favoriteAppIDs = first.favoriteAppIDs
                sanitized.hiddenAppIDs = first.hiddenAppIDs
            }
        }

        // Validate custom categories
        var seenCatIDs: Set<UUID> = []
        var cleanCategories: [CustomCategory] = []
        for var category in sanitized.customCategories {
            guard seenCatIDs.insert(category.id).inserted else {
                throw BackupValidationError.duplicateEntries
            }
            let cleanName = category.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanName.isEmpty, cleanName.count <= maxTitleLength else {
                throw BackupValidationError.invalidName(category.name)
            }
            category.name = cleanName
            var seenCatApps: Set<String> = []
            category.appIDs = category.appIDs.filter { !$0.isEmpty && seenCatApps.insert($0).inserted }
            cleanCategories.append(category)
        }
        sanitized.customCategories = cleanCategories

        // Validate app customizations
        var cleanCustomizations: [String: AppCustomization] = [:]
        for (appID, var custom) in sanitized.appCustomizations {
            guard !appID.isEmpty, !appID.contains("\0") else { continue }
            if let displayName = custom.customDisplayName {
                let trimmed = String(displayName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxTitleLength))
                custom.customDisplayName = trimmed.isEmpty ? nil : trimmed
            }
            custom.aliases = Array(
                custom.aliases
                    .map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxTitleLength)) }
                    .filter { !$0.isEmpty }
                    .prefix(maxAliasCount)
            )
            if case .imageFile(let filename, let updatedAt) = custom.customIcon {
                let safeName = try validateSafeCustomIconFilename(filename)
                custom.customIcon = .imageFile(filename: safeName, updatedAt: updatedAt)
            } else if case .sfSymbol(let name, let symColor, let bgColor) = custom.customIcon {
                custom.customIcon = .sfSymbol(name: name, symbolColor: symColor.clamped(), backgroundColor: bgColor.clamped())
            }
            if !custom.isEmpty {
                cleanCustomizations[appID] = custom
            }
        }
        sanitized.appCustomizations = cleanCustomizations

        // Validate theme profiles
        guard sanitized.themeProfiles.count <= maxThemeProfiles else {
            throw BackupValidationError.invalidName("Too many theme profiles")
        }
        var seenProfileIDs: Set<UUID> = []
        var cleanProfiles: [ThemeProfile] = []
        for var profile in sanitized.themeProfiles where !profile.isBuiltIn {
            guard seenProfileIDs.insert(profile.id).inserted else {
                throw BackupValidationError.duplicateEntries
            }
            let cleanName = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanName.isEmpty, cleanName.count <= maxTitleLength else {
                throw BackupValidationError.invalidName(profile.name)
            }
            profile.name = cleanName
            profile.appearance = sanitizeAppearance(profile.appearance)
            cleanProfiles.append(profile)
        }
        sanitized.themeProfiles = cleanProfiles

        // Sanitize usage stats
        var cleanUsage: [String: AppUsageRecord] = [:]
        for (key, record) in sanitized.usageStats where !key.isEmpty && !key.contains("\0") {
            cleanUsage[key] = AppUsageRecord(launchCount: max(0, record.launchCount), lastLaunchedAt: record.lastLaunchedAt)
        }
        sanitized.usageStats = cleanUsage

        // Prune expired tombstones (> grace window)
        let maxAge = TimeInterval(sanitized.preferences.tombstoneGraceHours * 3600)
        let now = Date()
        sanitized.tombstones = sanitized.tombstones.filter {
            now.timeIntervalSince($0.removedAt) <= maxAge && !$0.appID.isEmpty
        }

        // Sanitize persisted known-app metadata map (capped for bounded backup size)
        var cleanKnownApps: [String: AppItem] = [:]
        for (appID, app) in sanitized.knownAppsByID.prefix(2000) {
            guard !appID.isEmpty, !appID.contains("\0"),
                  (try? validateDirectoryPath(app.bundleURL.path)) != nil else {
                continue
            }
            cleanKnownApps[appID] = app
        }
        sanitized.knownAppsByID = cleanKnownApps

        // Sanitize recent dropped files map
        var cleanDropped: [String: [String]] = [:]
        for (appID, paths) in sanitized.recentDroppedFiles where !appID.isEmpty {
            let validPaths = paths.compactMap { try? validateDirectoryPath($0) }
            if !validPaths.isEmpty {
                cleanDropped[appID] = Array(validPaths.prefix(8))
            }
        }
        sanitized.recentDroppedFiles = cleanDropped

        var seenOrderKeys: Set<String> = []
        sanitized.categoryOrder = sanitized.categoryOrder.filter {
            !$0.isEmpty && !$0.contains("\0") && seenOrderKeys.insert($0).inserted
        }

        return sanitized
    }
}
