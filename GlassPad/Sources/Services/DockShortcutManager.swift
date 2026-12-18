import AppKit
import Foundation

enum DockShortcutError: LocalizedError, Sendable {
    case missingTemplateBundle
    case invalidDestinationExtension
    case protectedBundleDestination

    var errorDescription: String? {
        switch self {
        case .missingTemplateBundle:
            return "Embedded GlassPad Launcher shortcut bundle was not found inside GlassPad.app."
        case .invalidDestinationExtension:
            return "Shortcut destination must end with .app."
        case .protectedBundleDestination:
            return "Cannot overwrite the main GlassPad application bundle."
        }
    }
}

enum MainAppRenameResult: Equatable, Sendable {
    case renamed(URL)
    case alreadyNamed(URL)
    case skippedNotInApplications
    case skippedDestinationExists(URL)
}

/// Installs, validates, reveals, and removes the dot-less (`LSUIElement = true`) GlassPad Dock Launcher shortcut bundle.
@MainActor
enum DockShortcutManager {
    static let shortcutBundleID = "com.151kmh.GlassPad.Launcher"
    static let defaultShortcutFilename = "GlassPad Launcher.app"
    static let standardAppFilename = "GlassPad.app"
    static let settingsAppFilename = "GlassPad Settings.app"

    static var defaultInstallURL: URL {
        let userApps = FileManager.default.urls(for: .applicationDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        return userApps.appendingPathComponent(defaultShortcutFilename, isDirectory: true)
    }

    static func embeddedTemplateURL(in mainBundle: Bundle = .main) -> URL? {
        let candidate = mainBundle.bundleURL
            .appendingPathComponent("Contents/Library", isDirectory: true)
            .appendingPathComponent(defaultShortcutFilename, isDirectory: true)
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }

    static func resolvedInstalledURL(customPath: String?) -> URL? {
        if let customPath, !customPath.isEmpty {
            let customURL = URL(fileURLWithPath: customPath, isDirectory: true)
            if isValidShortcutBundle(at: customURL) {
                return customURL
            }
        }
        let standard = defaultInstallURL
        return isValidShortcutBundle(at: standard) ? standard : nil
    }

    static func isValidShortcutBundle(at url: URL) -> Bool {
        let fm = FileManager.default
        guard url.pathExtension.lowercased() == "app",
              fm.fileExists(atPath: url.path) else {
            return false
        }
        let plistURL = url.appendingPathComponent("Contents/Info.plist", isDirectory: false)
        guard let dict = NSDictionary(contentsOf: plistURL),
              let bundleID = dict["CFBundleIdentifier"] as? String else {
            return false
        }
        return bundleID == shortcutBundleID
    }

    @discardableResult
    static func installShortcut(
        to destinationURL: URL? = nil,
        templateURL: URL? = embeddedTemplateURL()
    ) throws -> URL {
        guard let templateURL, isValidShortcutBundle(at: templateURL) else {
            throw DockShortcutError.missingTemplateBundle
        }

        let targetURL = (destinationURL ?? defaultInstallURL).standardizedFileURL
        guard targetURL.pathExtension.lowercased() == "app" else {
            throw DockShortcutError.invalidDestinationExtension
        }

        let mainStandardPath = URL(fileURLWithPath: "/Applications/\(standardAppFilename)").standardizedFileURL.path
        let mainSettingsPath = URL(fileURLWithPath: "/Applications/\(settingsAppFilename)").standardizedFileURL.path
        let currentAppPath = Bundle.main.bundleURL.standardizedFileURL.path
        if targetURL.path == mainStandardPath || targetURL.path == mainSettingsPath || targetURL.path == currentAppPath {
            throw DockShortcutError.protectedBundleDestination
        }

        let fm = FileManager.default
        let parentDir = targetURL.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let stagingURL = parentDir.appendingPathComponent(".\(targetURL.lastPathComponent).staging-\(UUID().uuidString)", isDirectory: true)
        defer {
            if fm.fileExists(atPath: stagingURL.path) {
                try? fm.removeItem(at: stagingURL)
            }
        }
        try fm.copyItem(at: templateURL, to: stagingURL)

        if fm.fileExists(atPath: targetURL.path) {
            let backupURL = parentDir.appendingPathComponent(".\(targetURL.lastPathComponent).backup-\(UUID().uuidString)", isDirectory: true)
            try fm.moveItem(at: targetURL, to: backupURL)
            do {
                try fm.moveItem(at: stagingURL, to: targetURL)
                try? fm.removeItem(at: backupURL)
            } catch {
                if !fm.fileExists(atPath: targetURL.path), fm.fileExists(atPath: backupURL.path) {
                    try? fm.moveItem(at: backupURL, to: targetURL)
                }
                throw error
            }
        } else {
            try fm.moveItem(at: stagingURL, to: targetURL)
        }
        try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: targetURL.path)
        return targetURL
    }

    static func currentMainAppBundleURL(mainBundle: Bundle = .main) -> URL {
        let fm = FileManager.default
        let directURL = mainBundle.bundleURL.standardizedFileURL
        if fm.fileExists(atPath: directURL.path) {
            return directURL
        }
        let targetBundleID = mainBundle.bundleIdentifier ?? "com.151kmh.GlassPad"
        let userApps = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        let candidates = [
            URL(fileURLWithPath: "/Applications/\(settingsAppFilename)", isDirectory: true),
            URL(fileURLWithPath: "/Applications/\(standardAppFilename)", isDirectory: true),
            userApps.appendingPathComponent(settingsAppFilename, isDirectory: true),
            userApps.appendingPathComponent(standardAppFilename, isDirectory: true),
        ]
        for url in candidates where fm.fileExists(atPath: url.path) {
            let plistURL = url.appendingPathComponent("Contents/Info.plist", isDirectory: false)
            if let dict = NSDictionary(contentsOf: plistURL),
               (dict["CFBundleIdentifier"] as? String) == targetBundleID {
                return url
            }
        }
        return directURL
    }

    static func removeShortcut(at url: URL) throws {
        guard isValidShortcutBundle(at: url) else { return }
        try FileManager.default.removeItem(at: url)
    }

    static func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func syncMainAppBundleName(
        asSettingsApp: Bool,
        currentBundleURL: URL = Bundle.main.bundleURL
    ) throws -> MainAppRenameResult {
        let resolvedURL = currentBundleURL.resolvingSymlinksInPath().standardizedFileURL
        let parentURL = resolvedURL.deletingLastPathComponent().standardizedFileURL
        let systemApps = URL(fileURLWithPath: "/Applications", isDirectory: true).standardizedFileURL.path
        let userApps = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications", isDirectory: true)
            .standardizedFileURL.path
        guard parentURL.path == systemApps || parentURL.path == userApps else {
            return .skippedNotInApplications
        }

        let currentName = resolvedURL.lastPathComponent
        guard currentName == standardAppFilename || currentName == settingsAppFilename else {
            return .skippedNotInApplications
        }

        let desiredName = asSettingsApp ? settingsAppFilename : standardAppFilename
        if currentName == desiredName {
            return .alreadyNamed(resolvedURL)
        }

        let targetURL = parentURL.appendingPathComponent(desiredName, isDirectory: true)
        let fm = FileManager.default
        if fm.fileExists(atPath: targetURL.path) {
            return .skippedDestinationExists(targetURL)
        }

        try fm.moveItem(at: resolvedURL, to: targetURL)
        return .renamed(targetURL)
    }
}
