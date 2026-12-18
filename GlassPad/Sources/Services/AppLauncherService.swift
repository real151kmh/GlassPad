import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation
import IOKit

/// Launches applications, opens dropped files via `NSWorkspace`, runs Shortcuts via URL scheme, and handles System commands.
@MainActor
enum AppLauncherService {
    static func launch(app: AppItem, newInstance: Bool = false, completion: @escaping @MainActor (Bool) -> Void) {
        let url = app.bundleURL.standardizedFileURL
        guard url.isFileURL,
              url.pathExtension.lowercased() == "app",
              FileManager.default.fileExists(atPath: url.path) else {
            completion(false)
            return
        }

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.createsNewApplicationInstance = newInstance

        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
            Task { @MainActor in
                completion(error == nil)
            }
        }
    }

    static func openFiles(_ fileURLs: [URL], withApp app: AppItem, completion: @escaping @MainActor (Bool) -> Void) {
        let appURL = app.bundleURL.standardizedFileURL
        let validFiles = fileURLs.filter { $0.isFileURL && FileManager.default.fileExists(atPath: $0.path) }
        guard !validFiles.isEmpty,
              appURL.isFileURL,
              FileManager.default.fileExists(atPath: appURL.path) else {
            completion(false)
            return
        }

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open(validFiles, withApplicationAt: appURL, configuration: config) { _, error in
            Task { @MainActor in
                completion(error == nil)
            }
        }
    }

    static func openPinnedItem(_ item: PinnedItem) {
        switch item.kind {
        case .folder, .file:
            guard let path = item.targetPath,
                  FileManager.default.fileExists(atPath: path) else { return }
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        case .shortcut:
            guard let rawName = item.shortcutName?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawName.isEmpty,
                  var components = URLComponents(string: "shortcuts://run-shortcut") else { return }
            components.queryItems = [URLQueryItem(name: "name", value: rawName)]
            if let url = components.url {
                NSWorkspace.shared.open(url)
            }
        }
    }

    static func launchAll(apps: [AppItem]) {
        for app in apps {
            launch(app: app, newInstance: false) { _ in }
        }
    }

    static func bringAppToFront(bundleID: String) {
        let matching = NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == bundleID }
        matching.first?.activate()
    }

    static func revealInFinder(app: AppItem) {
        let url = app.bundleURL.standardizedFileURL
        guard url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func revealInFinder(url: URL) {
        let clean = url.standardizedFileURL
        guard clean.isFileURL, FileManager.default.fileExists(atPath: clean.path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([clean])
    }

    static func moveToTrash(app: AppItem, completion: @escaping @MainActor (Bool, String?) -> Void) {
        let url = app.bundleURL.resolvingSymlinksInPath().standardizedFileURL
        guard url.isFileURL,
              url.pathExtension.lowercased() == "app",
              !app.isSystemApp,
              !url.path.hasPrefix("/System/"),
              FileManager.default.fileExists(atPath: url.path) else {
            completion(false, "System applications cannot be moved to Trash.")
            return
        }

        NSWorkspace.shared.recycle([url]) { _, error in
            Task { @MainActor in
                completion(error == nil, error?.localizedDescription)
            }
        }
    }

    static func openSystemSettingsPane(_ pane: SystemSettingsPane) {
        guard let url = URL(string: pane.urlString) else { return }
        NSWorkspace.shared.open(url)
    }

    static func executeQuickCommand(_ command: QuickSystemCommand) {
        switch command {
        case .lockScreen:
            if AXIsProcessTrusted(),
               let source = CGEventSource(stateID: .hidSystemState),
               let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_Q), keyDown: true),
               let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_Q), keyDown: false) {
                keyDown.flags = [.maskControl, .maskCommand]
                keyUp.flags = [.maskControl, .maskCommand]
                keyDown.post(tap: .cgSessionEventTap)
                keyUp.post(tap: .cgSessionEventTap)
                return
            }
            let screenSaverURL = URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app")
            guard FileManager.default.fileExists(atPath: screenSaverURL.path) else { return }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: screenSaverURL, configuration: config) { _, _ in }

        case .sleepDisplay:
            let wrangler = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IODisplayWrangler"))
            if wrangler != 0 {
                IORegistryEntrySetCFProperty(wrangler, "IORequestIdle" as CFString, kCFBooleanTrue)
                IOObjectRelease(wrangler)
            }

        case .emptyTrash:
            Task.detached(priority: .utility) {
                let fm = FileManager.default
                var trashDirs: [URL] = [
                    fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true),
                ]
                if let mountedVolumes = fm.mountedVolumeURLs(
                    includingResourceValuesForKeys: nil,
                    options: [.skipHiddenVolumes]
                ) {
                    for volume in mountedVolumes {
                        if let volTrash = try? fm.url(
                            for: .trashDirectory,
                            in: .userDomainMask,
                            appropriateFor: volume,
                            create: false
                        ) {
                            trashDirs.append(volTrash)
                        }
                    }
                }
                var seenDirs: Set<String> = []
                for trashURL in trashDirs {
                    let canonical = trashURL.resolvingSymlinksInPath().standardizedFileURL
                    guard seenDirs.insert(canonical.path).inserted,
                          let items = try? fm.contentsOfDirectory(at: canonical, includingPropertiesForKeys: nil) else {
                        continue
                    }
                    for item in items where item.lastPathComponent != ".DS_Store" {
                        try? fm.removeItem(at: item)
                    }
                }
            }
        }
    }
}
