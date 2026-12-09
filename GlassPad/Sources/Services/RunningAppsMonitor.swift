import AppKit
import Foundation
import Observation

/// Observes running macOS applications via `NSWorkspace` to power indicator dots and Quit/Force Quit actions.
@MainActor
@Observable
final class RunningAppsMonitor {
    private final class ObserverBag: @unchecked Sendable {
        var tokens: [NSObjectProtocol] = []

        deinit {
            let center = NSWorkspace.shared.notificationCenter
            for token in tokens {
                center.removeObserver(token)
            }
        }
    }

    private(set) var runningBundleIDs: Set<String> = []
    private let observerBag = ObserverBag()

    init() {
        refreshRunningApps()
        startObserving()
    }

    func isRunning(bundleID: String) -> Bool {
        runningBundleIDs.contains(bundleID)
    }

    func refreshRunningApps() {
        let ids = NSWorkspace.shared.runningApplications.compactMap { app -> String? in
            guard !app.isTerminated else { return nil }
            return app.bundleIdentifier
        }
        runningBundleIDs = Set(ids)
    }

    @discardableResult
    func quitApp(bundleID: String) -> Bool {
        let matching = NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == bundleID }
        var succeeded = false
        for app in matching {
            if app.terminate() {
                succeeded = true
            }
        }
        return succeeded
    }

    @discardableResult
    func forceQuitApp(bundleID: String) -> Bool {
        let matching = NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == bundleID }
        var succeeded = false
        for app in matching {
            if app.forceTerminate() {
                succeeded = true
            }
        }
        return succeeded
    }

    private func startObserving() {
        let center = NSWorkspace.shared.notificationCenter

        let launchToken = center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshRunningApps()
            }
        }

        let terminateToken = center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshRunningApps()
            }
        }

        observerBag.tokens = [launchToken, terminateToken]
    }
}
