import AppKit
import Foundation

/// Application delegate owning GlassPad's store, window controllers, hotkey, gestures, URL routing, and AppIntents bridge.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = GlassPadStore()
    let runningMonitor = RunningAppsMonitor()
    let loginItemManager = LoginItemManager()
    let hotKeyManager = HotKeyManager()
    let gestureEngine = GestureEngine()

    private var fileSystemMonitor: FileSystemMonitor?
    private var launcherController: LauncherWindowController?
    private var statusBarController: StatusBarController?
    private var settingsController: SettingsWindowController?
    private var windowLevelCoordinator: AuxiliaryPanelLevelCoordinator?
    private var lastAppliedPreferences: GlassPadPreferences?
    private var shortcutToggleObserver: NSObjectProtocol?

    private static let shortcutToggleNotification = Notification.Name("com.151kmh.GlassPad.toggleLauncher")

    private var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !isRunningUnitTests else { return }

        let settingsCtrl = SettingsWindowController(
            store: store,
            loginItemManager: loginItemManager,
            gestureEngine: gestureEngine,
            onOpenLauncher: { [weak self] in
                guard let launcher = self?.launcherController else { return }
                if launcher.isPanelVisible {
                    launcher.hide(restorePreviousApp: false)
                } else {
                    launcher.show(forSettingsPreview: true)
                }
            },
            onCenterFloatingWindow: { [weak self] in
                self?.launcherController?.centerFloatingWindow(
                    animated: true,
                    preferredScreen: self?.settingsController?.activeWindow?.screen
                )
            },
            launcherStateProvider: { [weak self] in
                let launcher = self?.launcherController
                return (
                    level: launcher?.currentPanelLevel,
                    isVisible: launcher?.isPanelVisible ?? false,
                    isFullscreen: launcher?.currentPresentationMode == .fullscreen,
                    screen: launcher?.currentPanelScreen
                )
            },
            onWindowStateChanged: { [weak self] in
                self?.windowLevelCoordinator?.syncAuxiliaryPanelLevels()
            },
            onDidClose: { [weak self] in
                let hasLauncherColorSheet = self?.store.customizingApp != nil || self?.store.customizingFolderID != nil
                self?.windowLevelCoordinator?.dismissColorPanelIfOrphaned(hasActiveColorConsumer: hasLauncherColorSheet)
                self?.syncActivationPolicy()
                self?.launcherController?.handleSettingsDidClose()
                self?.windowLevelCoordinator?.syncAuxiliaryPanelLevels()
            }
        )
        self.settingsController = settingsCtrl

        let launcherCtrl = LauncherWindowController(
            store: store,
            runningMonitor: runningMonitor,
            loginItemManager: loginItemManager,
            gestureEngine: gestureEngine,
            onOpenSettings: { [weak self] in
                self?.openSettings()
            },
            settingsWindowProvider: { [weak settingsCtrl] in
                settingsCtrl?.activeWindow
            },
            onPresentationStateChanged: { [weak self, weak settingsCtrl] in
                settingsCtrl?.syncWindowLevel(orderFrontIfVisible: true)
                let launcherVisible = self?.launcherController?.isPanelVisible ?? false
                let settingsOpen = self?.store.isSettingsWindowOpen ?? false
                if !launcherVisible && !settingsOpen {
                    self?.windowLevelCoordinator?.dismissColorPanelIfOrphaned(hasActiveColorConsumer: false)
                }
                self?.windowLevelCoordinator?.syncAuxiliaryPanelLevels()
            }
        )
        self.launcherController = launcherCtrl

        self.windowLevelCoordinator = AuxiliaryPanelLevelCoordinator(
            launcherLevelProvider: { [weak launcherCtrl] in
                guard let launcherCtrl, launcherCtrl.isPanelVisible else { return nil }
                return launcherCtrl.currentPanelLevel
            },
            settingsLevelProvider: { [weak settingsCtrl] in
                guard let win = settingsCtrl?.activeWindow, win.isVisible else { return nil }
                return win.level
            }
        )

        let statusCtrl = StatusBarController(
            onToggleLauncher: { [weak launcherCtrl] in launcherCtrl?.toggle() },
            onOpenSettings: { [weak self] in
                self?.openSettings()
            },
            onRefreshApps: { [weak self] in
                Task { await self?.store.refreshApps() }
            },
            onToggleMode: { [weak self] in
                self?.store.updatePreferences { prefs in
                    prefs.presentationMode = prefs.presentationMode == .floating ? .fullscreen : .floating
                }
            },
            modeTitleProvider: { [weak self] in
                guard let self else { return "Switch Presentation Mode" }
                return self.store.preferences.presentationMode == .floating
                    ? "Switch to Fullscreen Overlay"
                    : "Switch to Floating Window"
            },
            spacesProvider: { [weak self] in
                guard let self else { return [] }
                return self.store.spaces.map { ($0.id, $0.name, $0.id == self.store.activeSpaceID) }
            },
            onSelectSpace: { [weak self] id in
                self?.store.switchToSpace(id: id)
                self?.launcherController?.show()
            }
        )
        self.statusBarController = statusCtrl

        let fsMonitor = FileSystemMonitor(debounceInterval: 0.45) { [weak self] in
            Task { @MainActor [weak self] in
                await self?.store.refreshApps()
            }
        }
        self.fileSystemMonitor = fsMonitor

        wireGestureCallbacks()
        wireAppIntentsBridge()
        wireExternalShortcutObserver()

        store.onPreferencesChanged = { [weak self] prefs in
            self?.applyPreferences(prefs)
        }
        store.onScanDirectoriesChanged = { [weak self] customDirs in
            self?.restartFileSystemWatcher(customDirectories: customDirs)
        }
        store.onSpaceSwitched = { [weak self] _ in
            self?.launcherController?.reapplyAppearanceAndMode()
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.store.loadInitialState()
            self.applyPreferences(self.store.preferences)
            self.restartFileSystemWatcher(customDirectories: self.store.preferences.customScanDirectories)
            self.launcherController?.prewarm()

            let forceOpenLauncher = CommandLine.arguments.contains("--open-launcher")
                || ProcessInfo.processInfo.environment["GLASSPAD_OPEN_LAUNCHER"] == "1"
            if forceOpenLauncher {
                self.launcherController?.show()
            } else if self.store.preferences.directLaunchOpensSettings {
                self.openSettings()
            } else {
                self.launcherController?.show()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !isRunningUnitTests else { return false }
        if store.preferences.directLaunchOpensSettings {
            openSettings()
        } else {
            launcherController?.show()
        }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !isRunningUnitTests else { return }
        for url in urls where url.scheme?.lowercased() == "glasspad" {
            handleDeepLinkURL(url)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard !isRunningUnitTests else { return }
        if let observer = shortcutToggleObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
            shortcutToggleObserver = nil
        }
        launcherController?.flushFloatingFrameBeforeTerminate()
        hotKeyManager.unregister()
        gestureEngine.stop()
        fileSystemMonitor?.stop()
        // Synchronous atomic flush eliminates v1.1 main-thread semaphore deadlock!
        store.saveSynchronouslyOnTerminate()
    }

    // MARK: - Actions

    @objc func openSettingsFromMenu(_ sender: Any?) {
        openSettings()
    }

    private func openSettings() {
        let targetScreen = launcherController?.currentPanelScreen
        if launcherController?.isPanelVisible == true {
            launcherController?.hide(restorePreviousApp: false)
        }
        store.isSettingsWindowOpen = true
        syncActivationPolicy()
        settingsController?.show(preferredScreen: targetScreen)
        windowLevelCoordinator?.syncAuxiliaryPanelLevels()
    }

    @objc func toggleLauncherFromMenu(_ sender: Any?) {
        launcherController?.toggle()
    }

    private func handleDeepLinkURL(_ url: URL) {
        guard let command = try? URLSchemeRouter.parse(url) else { return }
        switch command {
        case .toggle:
            launcherController?.toggle()
        case .openSettings:
            openSettings()
        case .open(let space, let category, let folder):
            openToTarget(space: space, category: category, folder: folder)
        case .search(let query):
            store.openSubfolderID = nil
            store.openFolderID = nil
            store.openSmartFolderID = nil
            store.searchQuery = query
            launcherController?.show()
        case .setMode(let mode):
            store.updatePreferences { $0.presentationMode = mode }
            launcherController?.show()
        case .setEra(let era):
            store.updatePreferences { $0.appearance.applyEraDefaults(era) }
            launcherController?.show()
        }
    }

    private func openToTarget(space: String?, category: String?, folder: String?) {
        if let space {
            _ = store.switchToSpace(named: space)
        }
        if let category {
            if let smart = SmartView.allCases.first(where: { $0.displayName.caseInsensitiveCompare(category) == .orderedSame }) {
                store.selectedFilter = .smart(smart)
            } else if let builtIn = BuiltInCategory.allCases.first(where: { $0.displayName.caseInsensitiveCompare(category) == .orderedSame }) {
                store.selectedFilter = .builtIn(builtIn)
            } else if let custom = store.customCategories.first(where: { $0.name.caseInsensitiveCompare(category) == .orderedSame }) {
                store.selectedFilter = .custom(custom.id)
            }
        }
        if let folderName = folder,
           let matchedFolder = store.entries.compactMap(\.folder).first(where: { $0.name.caseInsensitiveCompare(folderName) == .orderedSame }) {
            store.openSubfolderID = nil
            store.openSmartFolderID = nil
            store.openFolderID = matchedFolder.id
        } else {
            store.openSubfolderID = nil
            store.openFolderID = nil
            store.openSmartFolderID = nil
        }
        launcherController?.show()
    }

    private func wireAppIntentsBridge() {
        let bridge = AppIntentBridge.shared
        bridge.onToggle = { [weak self] in
            self?.launcherController?.toggle()
        }
        bridge.onOpenTarget = { [weak self] space, category, folder in
            self?.openToTarget(space: space, category: category, folder: folder)
        }
        bridge.onSwitchEra = { [weak self] era in
            self?.store.updatePreferences { $0.appearance.applyEraDefaults(era) }
        }
        bridge.onSetPresentationMode = { [weak self] mode in
            self?.store.updatePreferences { prefs in
                if let mode {
                    prefs.presentationMode = mode
                } else {
                    prefs.presentationMode = prefs.presentationMode == .floating ? .fullscreen : .floating
                }
            }
        }
    }

    private func wireGestureCallbacks() {
        gestureEngine.onTriggerGesture = { [weak self] gesture in
            guard let self, let launcher = self.launcherController else { return }
            HapticFeedback.perform(.alignment, enabled: self.store.preferences.appearance.hapticFeedbackEnabled)
            if gesture.isToggle {
                launcher.toggle()
            } else if gesture.opensLauncher {
                if !launcher.isPanelVisible {
                    launcher.show()
                }
            } else {
                if launcher.isPanelVisible {
                    launcher.hide(restorePreviousApp: true)
                }
            }
        }

        gestureEngine.onHotCornerTriggered = { [weak self] _ in
            guard let self, let launcher = self.launcherController else { return }
            HapticFeedback.perform(.alignment, enabled: self.store.preferences.appearance.hapticFeedbackEnabled)
            launcher.toggle()
        }

        gestureEngine.onHardwareLaunchpadKeyTriggered = { [weak self] in
            guard let self, let launcher = self.launcherController else { return }
            HapticFeedback.perform(.alignment, enabled: self.store.preferences.appearance.hapticFeedbackEnabled)
            launcher.toggle()
        }

        gestureEngine.onPinchProgress = { [weak self] progress in
            self?.launcherController?.updateInteractivePinch(progress: progress)
        }
    }

    private func wireExternalShortcutObserver() {
        shortcutToggleObserver = DistributedNotificationCenter.default().addObserver(
            forName: Self.shortcutToggleNotification,
            object: "com.151kmh.GlassPad",
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.launcherController?.toggleFromExternalShortcut()
            }
        }
    }

    private func syncActivationPolicy() {
        let prefs = store.preferences
        let shouldShowInDock = prefs.visibilityMode.showsDockIcon
            || (store.isSettingsWindowOpen && prefs.showSettingsInDockWhenOpen)
        let targetPolicy: NSApplication.ActivationPolicy = shouldShowInDock ? .regular : .accessory
        if NSApp.activationPolicy() != targetPolicy {
            NSApp.setActivationPolicy(targetPolicy)
        }
        statusBarController?.setVisible(prefs.visibilityMode.showsMenuBarIcon)
    }

    private func applyPreferences(_ prefs: GlassPadPreferences) {
        let prev = lastAppliedPreferences
        lastAppliedPreferences = prefs

        if prev == nil || prev?.visibilityMode != prefs.visibilityMode || prev?.showSettingsInDockWhenOpen != prefs.showSettingsInDockWhenOpen {
            syncActivationPolicy()
        }

        if let prev, prev.presentationMode != prefs.presentationMode {
            launcherController?.transitionPresentationMode(to: prefs.presentationMode, animated: true)
        } else if let prev, prev.floatingWindowRect != nil, prefs.floatingWindowRect == nil, prefs.presentationMode == .floating {
            launcherController?.transitionPresentationMode(to: .floating, animated: true)
        } else if prev == nil || prev?.appearance != prefs.appearance {
            launcherController?.reapplyGlassAppearanceOnly()
        }

        if prev == nil || prev?.hotKey != prefs.hotKey || prev?.hotKeyEnabled != prefs.hotKeyEnabled {
            hotKeyManager.register(descriptor: prefs.hotKey, enabled: prefs.hotKeyEnabled) { [weak self] in
                self?.launcherController?.toggle()
            }
        }

        if prev == nil || prev?.gestures != prefs.gestures {
            gestureEngine.configure(with: prefs.gestures) { [weak self] in
                self?.launcherController?.isPanelVisible ?? false
            }
        }
    }

    private func restartFileSystemWatcher(customDirectories: [String]) {
        let dirs = AppDiscoveryService.effectiveScanDirectories(customPaths: customDirectories)
        fileSystemMonitor?.startWatching(directories: dirs)
    }
}
