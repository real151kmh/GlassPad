import AppKit
import SwiftUI

/// Presents the First-Time Setup wizard inside a standard `.normal`-level window so System Settings prompts appear cleanly beside it.
@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private let store: GlassPadStore
    private let loginItemManager: LoginItemManager
    private let gestureEngine: GestureEngine
    private let powerState: PowerStateMonitor
    private let onComplete: @MainActor (_ markCompleted: Bool, _ openLauncher: Bool) -> Void
    private let onWindowVisibilityChanged: @MainActor () -> Void

    private var window: NSWindow?
    private var markCompletedOnClose = true

    var isVisible: Bool {
        window?.isVisible == true
    }

    init(
        store: GlassPadStore,
        loginItemManager: LoginItemManager,
        gestureEngine: GestureEngine,
        powerState: PowerStateMonitor,
        onComplete: @escaping @MainActor (_ markCompleted: Bool, _ openLauncher: Bool) -> Void,
        onWindowVisibilityChanged: @escaping @MainActor () -> Void
    ) {
        self.store = store
        self.loginItemManager = loginItemManager
        self.gestureEngine = gestureEngine
        self.powerState = powerState
        self.onComplete = onComplete
        self.onWindowVisibilityChanged = onWindowVisibilityChanged
        super.init()
    }

    func show(preferredScreen: NSScreen? = nil, markCompletedWhenFinished: Bool = true) {
        self.markCompletedOnClose = markCompletedWhenFinished
        loginItemManager.refreshStatus()
        gestureEngine.refreshPermissions(restartTapIfNeeded: true)
        powerState.refreshSystemPowerState()

        if let window {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            onWindowVisibilityChanged()
            return
        }

        let wizard = OnboardingWizardView(
            store: store,
            loginItemManager: loginItemManager,
            gestureEngine: gestureEngine,
            powerState: powerState
        ) { [weak self] shouldOpenLauncher in
            self?.finish(openLauncher: shouldOpenLauncher)
        }

        let hosting = NSHostingController(rootView: wizard)
        let created = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 644),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        created.title = "GlassPad Setup"
        created.titlebarAppearsTransparent = true
        created.titleVisibility = .hidden
        created.minSize = NSSize(width: 640, height: 600)
        created.maxSize = NSSize(width: 740, height: 700)
        created.isReleasedWhenClosed = false
        created.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        created.contentViewController = hosting
        created.setContentSize(NSSize(width: 680, height: 644))
        created.delegate = self

        if let targetScreen = preferredScreen ?? NSScreen.main {
            let visible = targetScreen.visibleFrame
            let origin = NSPoint(
                x: round(visible.midX - created.frame.width / 2),
                y: round(visible.midY - created.frame.height / 2)
            )
            created.setFrameOrigin(origin)
        } else {
            created.center()
        }

        self.window = created
        NSApp.activate()
        created.makeKeyAndOrderFront(nil)
        onWindowVisibilityChanged()
    }

    func close() {
        window?.close()
    }

    private func finish(openLauncher: Bool) {
        let shouldMark = markCompletedOnClose
        window?.delegate = nil
        window?.orderOut(nil)
        window = nil
        onWindowVisibilityChanged()
        onComplete(shouldMark, openLauncher)
    }

    func windowWillClose(_ notification: Notification) {
        let shouldMark = markCompletedOnClose
        window = nil
        onWindowVisibilityChanged()
        onComplete(shouldMark, false)
    }
}
