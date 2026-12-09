import AppKit
import Foundation

struct GlassPadShortcutLauncher {
    private static let mainBundleID = "com.151kmh.GlassPad"
    private static let toggleNotificationName = Notification.Name("com.151kmh.GlassPad.toggleLauncher")

    static func main() {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: mainBundleID)
        if !running.isEmpty {
            DistributedNotificationCenter.default().postNotificationName(
                toggleNotificationName,
                object: mainBundleID,
                userInfo: nil,
                deliverImmediately: true
            )
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.06))
            exit(0)
        }

        let targetURL: URL? = {
            let candidates = [
                URL(fileURLWithPath: "/Applications/GlassPad Settings.app", isDirectory: true),
                URL(fileURLWithPath: "/Applications/GlassPad.app", isDirectory: true),
            ]
            for url in candidates where FileManager.default.fileExists(atPath: url.path) {
                return url
            }
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: mainBundleID)
        }()

        guard let appURL = targetURL else {
            exit(1)
        }

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.addsToRecentItems = false
        config.arguments = ["--open-launcher"]
        config.environment = ["GLASSPAD_OPEN_LAUNCHER": "1"]

        let semaphore = DispatchSemaphore(value: 0)
        NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, _ in
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + .seconds(2))
        exit(0)
    }
}

GlassPadShortcutLauncher.main()
