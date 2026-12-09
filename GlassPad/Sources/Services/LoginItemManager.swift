import AppKit
import Foundation
import Observation
import ServiceManagement

/// Manages native macOS Login Item registration using `SMAppService.mainApp` and checks install location.
@MainActor
@Observable
final class LoginItemManager {
    private(set) var status: SMAppService.Status = .notRegistered
    private(set) var lastError: String?

    var bundlePath: String {
        Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// Detects whether GlassPad is running from `/Applications` or `~/Applications`.
    var isInstalledInApplications: Bool {
        let userApps = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications", isDirectory: true)
            .standardizedFileURL.path
        return bundlePath.hasPrefix("/Applications/") || bundlePath.hasPrefix("\(userApps)/")
    }

    var isEnabled: Bool {
        status == .enabled || status == .requiresApproval
    }

    var requiresApproval: Bool {
        status == .requiresApproval
    }

    var statusDescription: String {
        switch status {
        case .enabled:
            return "GlassPad starts automatically at login."
        case .requiresApproval:
            return "Enabled — approval required in System Settings > Login Items."
        case .notRegistered:
            return "GlassPad does not start automatically at login."
        case .notFound:
            return "Login item service unavailable from this disk location."
        @unknown default:
            return "Unknown login item state."
        }
    }

    init() {
        refreshStatus()
    }

    func refreshStatus() {
        status = SMAppService.mainApp.status
    }

    func setEnabled(_ enabled: Bool) {
        lastError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            lastError = error.localizedDescription
        }
        refreshStatus()
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func openApplicationsFolder() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications", isDirectory: true))
    }

    func revealSelfInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }
}
