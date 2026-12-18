import AppKit
import SwiftUI

/// Presents the native macOS Settings window with harmonized layering relative to GlassPad and system panels.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let store: GlassPadStore
    private let loginItemManager: LoginItemManager
    private let gestureEngine: GestureEngine
    private let onOpenLauncher: @MainActor () -> Void
    private let onCenterFloatingWindow: @MainActor () -> Void
    private let onOpenSetupWizard: @MainActor () -> Void
    private let launcherStateProvider: @MainActor () -> (level: NSWindow.Level?, isVisible: Bool, isFullscreen: Bool, isSettingsPreview: Bool, screen: NSScreen?)
    private let onWindowStateChanged: @MainActor () -> Void
    private let onDidClose: @MainActor () -> Void

    private var window: NSWindow?

    var activeWindow: NSWindow? { window }

    init(
        store: GlassPadStore,
        loginItemManager: LoginItemManager,
        gestureEngine: GestureEngine,
        onOpenLauncher: @escaping @MainActor () -> Void,
        onCenterFloatingWindow: @escaping @MainActor () -> Void = {},
        onOpenSetupWizard: @escaping @MainActor () -> Void = {},
        launcherStateProvider: @escaping @MainActor () -> (level: NSWindow.Level?, isVisible: Bool, isFullscreen: Bool, isSettingsPreview: Bool, screen: NSScreen?) = { (nil, false, false, false, nil) },
        onWindowStateChanged: @escaping @MainActor () -> Void = {},
        onDidClose: @escaping @MainActor () -> Void = {}
    ) {
        self.store = store
        self.loginItemManager = loginItemManager
        self.gestureEngine = gestureEngine
        self.onOpenLauncher = onOpenLauncher
        self.onCenterFloatingWindow = onCenterFloatingWindow
        self.onOpenSetupWizard = onOpenSetupWizard
        self.launcherStateProvider = launcherStateProvider
        self.onWindowStateChanged = onWindowStateChanged
        self.onDidClose = onDidClose
        super.init()
    }

    /// Computes the Settings window level: `.normal` unless GlassPad is currently previewed alongside Settings.
    static func resolvedWindowLevel(
        launcherLevel: NSWindow.Level?,
        launcherVisible: Bool,
        launcherIsFullscreen: Bool = false,
        isSettingsPreview: Bool = true
    ) -> NSWindow.Level {
        WindowLevelPolicy.resolvedSettingsLevel(
            launcherLevel: launcherLevel,
            launcherVisible: launcherVisible,
            launcherIsFullscreen: launcherIsFullscreen,
            isSettingsPreview: isSettingsPreview
        )
    }

    func show(preferredScreen: NSScreen? = nil) {
        loginItemManager.refreshStatus()
        gestureEngine.refreshPermissions()
        store.isSettingsWindowOpen = true

        if let window {
            syncWindowLevel(orderFrontIfVisible: false)
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            if window.level.rawValue > NSWindow.Level.normal.rawValue {
                window.orderFrontRegardless()
            }
            onWindowStateChanged()
            return
        }

        let settingsView = SettingsView(
            store: store,
            loginItemManager: loginItemManager,
            gestureEngine: gestureEngine,
            powerState: PowerStateMonitor.shared,
            onOpenLauncher: onOpenLauncher,
            onCenterFloatingWindow: onCenterFloatingWindow,
            onOpenSetupWizard: onOpenSetupWizard
        )
        let hostingController = NSHostingController(rootView: settingsView)

        let state = launcherStateProvider()
        let created = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 660),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        created.title = "GlassPad Settings"
        created.titlebarAppearsTransparent = false
        created.titleVisibility = .hidden
        created.toolbarStyle = .unified
        created.minSize = NSSize(width: 840, height: 580)
        created.isReleasedWhenClosed = false
        created.contentViewController = hostingController
        created.setContentSize(NSSize(width: 880, height: 660))
        created.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        created.delegate = self

        if let targetScreen = preferredScreen ?? state.screen ?? NSScreen.main {
            let visible = targetScreen.visibleFrame
            let origin = NSPoint(
                x: visible.midX - created.frame.width / 2,
                y: visible.midY - created.frame.height / 2
            )
            created.setFrameOrigin(origin)
        } else {
            created.center()
        }

        self.window = created
        syncWindowLevel(orderFrontIfVisible: false)
        NSApp.activate()
        created.makeKeyAndOrderFront(nil)
        if created.level.rawValue > NSWindow.Level.normal.rawValue {
            created.orderFrontRegardless()
        }
        onWindowStateChanged()
    }

    func syncWindowLevel(orderFrontIfVisible: Bool = false) {
        guard let window else { return }
        let state = launcherStateProvider()
        let targetLevel = Self.resolvedWindowLevel(
            launcherLevel: state.level,
            launcherVisible: state.isVisible,
            launcherIsFullscreen: state.isFullscreen,
            isSettingsPreview: state.isSettingsPreview
        )
        if window.level != targetLevel {
            window.level = targetLevel
        }
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        if orderFrontIfVisible && window.isVisible && state.isVisible && state.isSettingsPreview {
            window.orderFrontRegardless()
        }
        onWindowStateChanged()
    }

    func windowWillClose(_ notification: Notification) {
        store.isSettingsWindowOpen = false
        window?.level = .normal
        onDidClose()
        onWindowStateChanged()
    }
}
