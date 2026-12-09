import AppKit
import Foundation

/// Output of an app discovery pass including scan duration diagnostics.
struct DiscoveryResult: Sendable {
    let apps: [AppItem]
    let durationMs: Double
}

/// Identifies likely helper/uninstaller/updater apps for optional clutter cleanup.
enum ClutterSuggestionEngine {
    private static let clutterKeywords: [String] = [
        "uninstaller",
        "uninstall",
        "updater",
        "software update",
        "crash reporter",
        "crashreporter",
        "feedback assistant",
        "helper",
        "diagnostic",
        "migrator",
        "installer",
        "removal tool",
    ]

    static func suggestClutterApps(from apps: [AppItem], alreadyHidden: Set<String>) -> [AppItem] {
        apps.filter { app in
            guard !alreadyHidden.contains(app.id), !app.isSystemApp else { return false }
            let hay = "\(app.displayTitle) \(app.name) \(app.bundleIdentifier)".lowercased()
            return clutterKeywords.contains { hay.contains($0) }
        }
        .sorted { $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle) == .orderedAscending }
    }
}

/// Scans macOS apps, Cryptexes, Web Apps (Safari/Chrome/Edge/Brave), Wine/CrossOver/Steam wrappers, and custom folders.
actor AppDiscoveryService {
    /// Internal Apple helper bundles that duplicate a user-facing app (e.g. `Siri AI.app` vs `Siri.app`).
    private static let excludedSystemBundleIDs: Set<String> = [
        "com.apple.campo",
    ]

    /// Default root directories in deterministic deduplication priority order.
    static func defaultDirectories(fileManager: FileManager = .default) -> [URL] {
        let userApps = fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        let rawDirs: [URL] = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            userApps,
            userApps.appendingPathComponent("Chrome Apps.localized", isDirectory: true),
            userApps.appendingPathComponent("Brave Browser Apps.localized", isDirectory: true),
            userApps.appendingPathComponent("Edge Apps.localized", isDirectory: true),
            userApps.appendingPathComponent("CrossOver", isDirectory: true),
            userApps.appendingPathComponent("Steam", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true),
            URL(fileURLWithPath: "/System/Cryptexes/App/System/Applications", isDirectory: true),
        ]

        var seen: Set<String> = []
        return rawDirs.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    /// Combines default directories with validated custom directories.
    static func effectiveScanDirectories(customPaths: [String], fileManager: FileManager = .default) -> [URL] {
        var result = defaultDirectories(fileManager: fileManager)
        var seen: Set<String> = Set(result.map { $0.standardizedFileURL.path })

        for rawPath in customPaths {
            guard let validPath = try? StateValidator.validateDirectoryPath(rawPath) else {
                continue
            }
            let url = URL(fileURLWithPath: validPath, isDirectory: true)
            if seen.insert(url.standardizedFileURL.path).inserted {
                result.append(url)
            }
        }
        return result
    }

    /// Detects whether an app path resides on an external `/Volumes/<Name>/...` volume that is currently unmounted.
    static func isExternalVolumeUnmounted(path: String, fileManager: FileManager = .default) -> Bool {
        guard path.hasPrefix("/Volumes/") else { return false }
        let components = path.split(separator: "/", omittingEmptySubsequences: true)
        guard components.count >= 2 else { return false }
        let mountRoot = "/Volumes/\(components[1])"
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: mountRoot, isDirectory: &isDir), isDir.boolValue else {
            return true
        }
        return !fileManager.fileExists(atPath: path)
    }

    func discoverAppsWithMetrics(customDirectories: [String]) async -> DiscoveryResult {
        let start = DispatchTime.now().uptimeNanoseconds
        let roots = Self.effectiveScanDirectories(customPaths: customDirectories)
        let apps = discoverApps(in: roots)
        let elapsedNs = DispatchTime.now().uptimeNanoseconds - start
        return DiscoveryResult(apps: apps, durationMs: Double(elapsedNs) / 1_000_000.0)
    }

    func discoverApps(customDirectories: [String]) async -> [AppItem] {
        let roots = Self.effectiveScanDirectories(customPaths: customDirectories)
        return discoverApps(in: roots)
    }

    func discoverApps(in rootDirectories: [URL], maxDepth: Int = 3) -> [AppItem] {
        let fileManager = FileManager.default
        var discoveredByID: [String: AppItem] = [:]
        var visitedCanonicalBundles: Set<String> = []
        var visitedCanonicalDirs: Set<String> = []

        for root in rootDirectories {
            scanDirectory(
                url: root,
                depth: 0,
                maxDepth: maxDepth,
                fileManager: fileManager,
                visitedCanonicalDirs: &visitedCanonicalDirs,
                visitedCanonicalBundles: &visitedCanonicalBundles,
                discoveredByID: &discoveredByID
            )
        }

        return discoveredByID.values.sorted {
            $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle) == .orderedAscending
        }
    }

    static func computeDiskSizeBytes(for bundleURL: URL) -> UInt64 {
        let fm = FileManager.default
        let resolved = bundleURL.resolvingSymlinksInPath().standardizedFileURL
        guard let enumerator = fm.enumerator(
            at: resolved,
            includingPropertiesForKeys: [.isRegularFileKey, .fileAllocatedSizeKey, .fileSizeKey],
            options: []
        ) else {
            return 0
        }

        var total: UInt64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileAllocatedSizeKey, .fileSizeKey]),
                  values.isRegularFile == true else {
                continue
            }
            let size = values.fileAllocatedSize ?? values.fileSize ?? 0
            total += UInt64(max(0, size))
        }
        return total
    }

    private func scanDirectory(
        url: URL,
        depth: Int,
        maxDepth: Int,
        fileManager: FileManager,
        visitedCanonicalDirs: inout Set<String>,
        visitedCanonicalBundles: inout Set<String>,
        discoveredByID: inout [String: AppItem]
    ) {
        guard depth <= maxDepth else { return }

        let canonicalDir = url.resolvingSymlinksInPath().standardizedFileURL
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: canonicalDir.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            return
        }

        guard visitedCanonicalDirs.insert(canonicalDir.path).inserted else {
            return
        }

        let resourceKeys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isPackageKey,
            .isSymbolicLinkKey,
            .localizedNameKey,
            .creationDateKey,
            .contentModificationDateKey,
        ]

        guard let contents = try? fileManager.contentsOfDirectory(
            at: canonicalDir,
            includingPropertiesForKeys: Array(resourceKeys),
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        let sortedContents = contents.sorted { $0.lastPathComponent < $1.lastPathComponent }

        for itemURL in sortedContents {
            let resolvedURL = itemURL.resolvingSymlinksInPath().standardizedFileURL
            var entryIsDir: ObjCBool = false
            guard fileManager.fileExists(atPath: resolvedURL.path, isDirectory: &entryIsDir),
                  entryIsDir.boolValue else {
                continue
            }

            if resolvedURL.pathExtension.lowercased() == "app" {
                guard visitedCanonicalBundles.insert(resolvedURL.path).inserted else {
                    continue
                }
                if let appItem = parseAppBundle(at: resolvedURL, originalURL: itemURL, fileManager: fileManager) {
                    if discoveredByID[appItem.id] == nil {
                        discoveredByID[appItem.id] = appItem
                    }
                }
            } else if depth < maxDepth {
                scanDirectory(
                    url: resolvedURL,
                    depth: depth + 1,
                    maxDepth: maxDepth,
                    fileManager: fileManager,
                    visitedCanonicalDirs: &visitedCanonicalDirs,
                    visitedCanonicalBundles: &visitedCanonicalBundles,
                    discoveredByID: &discoveredByID
                )
            }
        }
    }

    private func parseAppBundle(at canonicalURL: URL, originalURL: URL, fileManager: FileManager) -> AppItem? {
        let infoPlistURL = canonicalURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Info.plist", isDirectory: false)

        guard fileManager.isReadableFile(atPath: infoPlistURL.path),
              let plistData = try? Data(contentsOf: infoPlistURL, options: [.mappedIfSafe]),
              !plistData.isEmpty,
              let rawObject = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil),
              let info = rawObject as? [String: Any] else {
            return nil
        }

        if let backgroundOnly = info["LSBackgroundOnly"] as? Bool, backgroundOnly {
            return nil
        }

        if let packageType = info["CFBundlePackageType"] as? String,
           !packageType.isEmpty,
           packageType != "APPL" {
            return nil
        }

        let bundleID = (info["CFBundleIdentifier"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !bundleID.isEmpty else {
            return nil
        }

        if bundleID == "com.151kmh.GlassPad"
            || bundleID == "com.151kmh.GlassPad.Launcher"
            || Self.excludedSystemBundleIDs.contains(bundleID) {
            return nil
        }

        let bundle = Bundle(url: canonicalURL)
        let localizedDict = bundle?.localizedInfoDictionary

        let stem = canonicalURL.deletingPathExtension().lastPathComponent
        let bundleName = (info["CFBundleName"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let localizedBundleName = (localizedDict?["CFBundleName"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = (localizedDict?["CFBundleDisplayName"] as? String ?? info["CFBundleDisplayName"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let resourceValues = try? originalURL.resourceValues(forKeys: [
            .localizedNameKey,
            .creationDateKey,
            .contentModificationDateKey,
        ])

        let fsDisplayName = fileManager.displayName(atPath: canonicalURL.path)
            .replacingOccurrences(of: ".app", with: "")
        let localizedFromFS = resourceValues?.localizedName?.replacingOccurrences(of: ".app", with: "")

        let resolvedName = (bundleName?.isEmpty == false ? bundleName : nil) ?? stem
        let resolvedLocalized = (displayName?.isEmpty == false ? displayName : nil)
            ?? (localizedBundleName?.isEmpty == false ? localizedBundleName : nil)
            ?? (localizedFromFS?.isEmpty == false ? localizedFromFS : nil)
            ?? (fsDisplayName.isEmpty == false ? fsDisplayName : nil)
            ?? resolvedName

        let kind = resolveBundleKind(info: info, url: canonicalURL, bundleID: bundleID)
        let categoryRaw = info["LSApplicationCategoryType"] as? String
        let category: BuiltInCategory = {
            let mapped = BuiltInCategory.from(lsApplicationCategoryType: categoryRaw)
            if mapped == .other && kind == .wrapperApp {
                return .games
            }
            return mapped
        }()

        let shortVersion = info["CFBundleShortVersionString"] as? String
        let buildVersion = info["CFBundleVersion"] as? String
        let architecture = resolveArchitecture(for: bundle)

        let addedDate = resourceValues?.creationDate ?? Date()
        let modifiedDate = resourceValues?.contentModificationDate ?? addedDate
        let isSystem = canonicalURL.path.hasPrefix("/System/")

        return AppItem(
            id: bundleID,
            bundleIdentifier: bundleID,
            name: resolvedName,
            localizedName: resolvedLocalized,
            bundleURL: canonicalURL,
            category: category,
            addedDate: addedDate,
            version: shortVersion,
            buildVersion: buildVersion,
            architecture: architecture,
            kind: kind,
            isSystemApp: isSystem,
            isUnmountedVolume: false,
            lastModified: modifiedDate
        )
    }

    private func resolveBundleKind(info: [String: Any], url: URL, bundleID: String) -> AppBundleKind {
        if info["CrAppModeShortcutID"] != nil || info["LSTemplateApplication"] != nil || bundleID.hasPrefix("com.apple.Safari.WebApp") {
            return .webApp
        }
        let lowerPath = url.path.lowercased()
        if lowerPath.contains("chrome apps") || lowerPath.contains("edge apps") || lowerPath.contains("brave browser apps") {
            return .webApp
        }
        if lowerPath.contains("/crossover/") || lowerPath.contains("/steam/") || bundleID.hasPrefix("com.codeweavers.") || info["WineskinWrapperVersion"] != nil {
            return .wrapperApp
        }
        return .application
    }

    private func resolveArchitecture(for bundle: Bundle?) -> AppArchitecture {
        guard let archs = bundle?.executableArchitectures?.map(\.intValue), !archs.isEmpty else {
            return .unknown
        }
        let hasARM64 = archs.contains(NSBundleExecutableArchitectureARM64)
        let hasX86 = archs.contains(NSBundleExecutableArchitectureX86_64)
        if hasARM64 && hasX86 {
            return .universal
        } else if hasARM64 {
            return .appleSilicon
        } else if hasX86 {
            return .intel
        }
        return .unknown
    }
}
