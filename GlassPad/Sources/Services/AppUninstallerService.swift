import AppKit
import Foundation

/// A single leftover file or directory in `~/Library` associated with an uninstallable application.
struct UninstallRelatedItem: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let url: URL
    let category: String
    let sizeBytes: UInt64
    var isSelected: Bool
}

/// Summary of an application bundle and its reclaimable `~/Library` support files prior to trashing.
struct AppUninstallPlan: Equatable, Sendable {
    let app: AppItem
    let appSizeBytes: UInt64
    let relatedItems: [UninstallRelatedItem]
    let isRunning: Bool
}

/// Safely discovers `~/Library` leftovers and moves selected app artifacts to macOS Trash via `NSWorkspace.recycle`.
enum AppUninstallerService {
    private static let genericAppNames: Set<String> = [
        "app", "apps", "mail", "notes", "books", "home", "news", "maps",
        "clock", "music", "photos", "videos", "games", "tools", "utilities",
        "files", "cloud", "drive", "store", "player", "reader", "editor", "viewer",
        "helper", "launcher", "manager", "monitor", "preview", "search",
        "settings", "system", "update", "updater", "backup", "calendar",
        "contacts", "messages", "weather", "stocks", "camera", "studio",
        "server", "client", "browser", "terminal", "console",
    ]

    private static let librarySearchRoots: [(folder: String, category: String, allowNameMatch: Bool)] = [
        ("Application Support", "Application Support", true),
        ("Caches", "Cache", true),
        ("Preferences", "Preferences", false),
        ("Saved Application State", "Saved State", false),
        ("Containers", "Container", false),
        ("Logs", "Logs", false),
        ("HTTPStorages", "HTTP Storage", false),
        ("WebKit", "WebKit Data", false),
    ]

    static func canUninstall(app: AppItem) -> Bool {
        guard !app.isSystemApp else { return false }
        let path = app.bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
        if path.hasPrefix("/System/") || path.hasPrefix("/Library/Apple/") {
            return false
        }
        if let mainBundleID = Bundle.main.bundleIdentifier, app.bundleIdentifier == mainBundleID {
            return false
        }
        return app.bundleURL.pathExtension.lowercased() == "app"
    }

    static func buildPlan(for app: AppItem, isRunning: Bool) async -> AppUninstallPlan {
        await Task.detached(priority: .userInitiated) {
            let appSize = directorySize(at: app.bundleURL)
            let related = discoverRelatedFiles(for: app)
            return AppUninstallPlan(
                app: app,
                appSizeBytes: appSize,
                relatedItems: related,
                isRunning: isRunning
            )
        }.value
    }

    static func discoverRelatedFiles(
        for app: AppItem,
        homeLibraryURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library", isDirectory: true)
    ) -> [UninstallRelatedItem] {
        guard canUninstall(app: app) else { return [] }

        let fm = FileManager.default
        let canonicalLibURL = homeLibraryURL.resolvingSymlinksInPath().standardizedFileURL
        let libPrefix = canonicalLibURL.path.hasSuffix("/") ? canonicalLibURL.path : canonicalLibURL.path + "/"

        let bundleLower = app.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rawName = app.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let nameLower = rawName.lowercased()
        let allowExactName = nameLower.count >= 5 && !genericAppNames.contains(nameLower)

        var discovered: [UninstallRelatedItem] = []
        var seenPaths: Set<String> = []

        for rootSpec in librarySearchRoots {
            let rootURL = canonicalLibURL.appendingPathComponent(rootSpec.folder, isDirectory: true)
            guard let children = try? fm.contentsOfDirectory(
                at: rootURL,
                includingPropertiesForKeys: [.isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            for entry in children {
                if (try? entry.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                    continue
                }

                let resolved = entry.resolvingSymlinksInPath().standardizedFileURL
                guard resolved.path.hasPrefix(libPrefix),
                      seenPaths.insert(resolved.path).inserted else {
                    continue
                }

                let entryLower = entry.lastPathComponent.lowercased()
                let matchesBundleID = !bundleLower.isEmpty && (
                    entryLower == bundleLower
                        || entryLower == "\(bundleLower).plist"
                        || entryLower == "\(bundleLower).savedstate"
                )
                let matchesAppName = allowExactName && rootSpec.allowNameMatch && entryLower == nameLower

                guard matchesBundleID || matchesAppName else { continue }

                let bytes = directorySize(at: resolved)
                discovered.append(
                    UninstallRelatedItem(
                        id: resolved.path,
                        url: resolved,
                        category: rootSpec.category,
                        sizeBytes: bytes,
                        isSelected: matchesBundleID
                    )
                )
            }
        }

        return discovered.sorted { lhs, rhs in
            if lhs.sizeBytes != rhs.sizeBytes {
                return lhs.sizeBytes > rhs.sizeBytes
            }
            return lhs.url.lastPathComponent.localizedCaseInsensitiveCompare(rhs.url.lastPathComponent) == .orderedAscending
        }
    }

    static func directorySize(at url: URL) -> UInt64 {
        let fm = FileManager.default
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        guard let attrs = try? fm.attributesOfItem(atPath: resolved.path) else { return 0 }
        let fileType = attrs[.type] as? FileAttributeType
        if fileType == .typeRegular {
            return (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        }
        guard fileType == .typeDirectory,
              let enumerator = fm.enumerator(
                at: resolved,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileSizeKey],
                options: []
              ) else {
            return 0
        }

        var total: UInt64 = 0
        for case let itemURL as URL in enumerator {
            guard let values = try? itemURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileSizeKey]),
                  values.isSymbolicLink != true,
                  values.isRegularFile == true else {
                continue
            }
            let size = values.totalFileAllocatedSize ?? values.fileSize ?? 0
            if size > 0 {
                total &+= UInt64(size)
            }
        }
        return total
    }

    @MainActor
    static func uninstall(
        urls: [URL],
        bundleID: String,
        terminateIfRunning: Bool,
        completion: @escaping @MainActor (Bool, String?) -> Void
    ) {
        let fm = FileManager.default
        let mainBundlePath = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL.path

        var uniqueURLs: [URL] = []
        var seen: Set<String> = []
        for rawURL in urls {
            let clean = rawURL.resolvingSymlinksInPath().standardizedFileURL
            guard clean.isFileURL,
                  !clean.path.hasPrefix("/System/"),
                  !clean.path.hasPrefix("/Library/Apple/"),
                  clean.path != mainBundlePath,
                  fm.fileExists(atPath: clean.path),
                  seen.insert(clean.path).inserted else {
                continue
            }
            uniqueURLs.append(clean)
        }

        guard !uniqueURLs.isEmpty else {
            completion(false, "No removable items selected.")
            return
        }

        Task { @MainActor in
            if terminateIfRunning && !bundleID.isEmpty {
                let running = NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == bundleID }
                for proc in running {
                    _ = proc.terminate()
                }
                if !running.isEmpty {
                    try? await Task.sleep(for: .milliseconds(280))
                }
            }

            NSWorkspace.shared.recycle(uniqueURLs) { _, error in
                Task { @MainActor in
                    completion(error == nil, error?.localizedDescription)
                }
            }
        }
    }
}
