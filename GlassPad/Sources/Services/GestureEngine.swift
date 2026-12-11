import AppKit
import ApplicationServices
import Foundation
import Observation
import os

/// Effective mode of GlassPad's global event tap.
enum TapAccessMode: String, Equatable, Sendable {
    case inactive
    case listenOnly
    case activeOverride
}

/// Target panes in macOS System Settings for gesture permissions and conflict cleanup.
enum SystemSettingsDestination: Equatable, Sendable {
    case accessibility
    case inputMonitoring
    case trackpadMoreGestures
    case trackpadPointClick
}

/// Read-only snapshot of macOS Trackpad & Dock gesture preferences.
struct SystemGesturePrefsSnapshot: Equatable, Sendable {
    var showLaunchpadGestureEnabled: Bool?
    var showDesktopGestureEnabled: Bool?
    var showAppExposeGestureEnabled: Bool?
    var showMissionControlGestureEnabled: Bool?
    var fourFingerPinchGesture: Int?
    var fiveFingerPinchGesture: Int?
    var fourFingerVertSwipeGesture: Int?
    var threeFingerTapGesture: Int?
    var threeFingerDragEnabled: Bool? = nil
    var trackpadAppBrowseEnabled: Bool? = nil

    static func readCurrent() -> SystemGesturePrefsSnapshot {
        let dockDomain = "com.apple.dock"
        let appleMTDomain = "com.apple.AppleMultitouchTrackpad"
        let btMTDomain = "com.apple.driver.AppleBluetoothMultitouch.trackpad"
        let spotlightDomain = "com.apple.Spotlight"

        for domain in [dockDomain, appleMTDomain, btMTDomain, spotlightDomain] {
            let cfDom = domain as CFString
            CFPreferencesAppSynchronize(cfDom)
            CFPreferencesSynchronize(cfDom, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            CFPreferencesSynchronize(cfDom, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        }

        let dockPlist = readPlistDict(domain: dockDomain)
        let applePlist = readPlistDict(domain: appleMTDomain)
        let btPlist = readPlistDict(domain: btMTDomain)
        let spotlightPlist = readPlistDict(domain: spotlightDomain)

        func readValue(_ key: String, domain: String, plist: [String: Any]?) -> Any? {
            let cfKey = key as CFString
            let cfDom = domain as CFString
            if let v = CFPreferencesCopyValue(cfKey, cfDom, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) {
                return v
            }
            if let v = CFPreferencesCopyValue(cfKey, cfDom, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost) {
                return v
            }
            return plist?[key]
        }

        func readBool(_ key: String, domain: String, plist: [String: Any]?) -> Bool? {
            guard let val = readValue(key, domain: domain, plist: plist) else { return nil }
            if let b = val as? Bool { return b }
            if let n = val as? NSNumber { return n.boolValue }
            return nil
        }

        func readInt(domains: [(String, [String: Any]?)], keys: [String]) -> Int? {
            for (domain, plist) in domains {
                for key in keys {
                    if let num = readValue(key, domain: domain, plist: plist) as? NSNumber {
                        return num.intValue
                    }
                }
            }
            return nil
        }

        let mtDomains: [(String, [String: Any]?)] = [
            (appleMTDomain, applePlist),
            (btMTDomain, btPlist),
            (dockDomain, dockPlist),
        ]

        let drag3Enabled = readBool("TrackpadThreeFingerDrag", domain: appleMTDomain, plist: applePlist)
            ?? readBool("TrackpadThreeFingerDrag", domain: btMTDomain, plist: btPlist)

        return SystemGesturePrefsSnapshot(
            showLaunchpadGestureEnabled: readBool("showLaunchpadGestureEnabled", domain: dockDomain, plist: dockPlist),
            showDesktopGestureEnabled: readBool("showDesktopGestureEnabled", domain: dockDomain, plist: dockPlist),
            showAppExposeGestureEnabled: readBool("showAppExposeGestureEnabled", domain: dockDomain, plist: dockPlist),
            showMissionControlGestureEnabled: readBool("showMissionControlGestureEnabled", domain: dockDomain, plist: dockPlist),
            fourFingerPinchGesture: readInt(domains: mtDomains, keys: [
                "TrackpadFourFingerPinchGesture",
                "com.apple.trackpad.fourFingerPinchSwipeGesture",
            ]),
            fiveFingerPinchGesture: readInt(domains: mtDomains, keys: [
                "TrackpadFiveFingerPinchGesture",
                "com.apple.trackpad.fiveFingerPinchSwipeGesture",
            ]),
            fourFingerVertSwipeGesture: readInt(domains: mtDomains, keys: [
                "TrackpadFourFingerVertSwipeGesture",
                "com.apple.trackpad.fourFingerVertSwipeGesture",
            ]),
            threeFingerTapGesture: readInt(domains: mtDomains, keys: [
                "TrackpadThreeFingerTapGesture",
                "com.apple.trackpad.threeFingerTapGesture",
            ]),
            threeFingerDragEnabled: drag3Enabled,
            trackpadAppBrowseEnabled: readBool("trackpadAppBrowseEnabled", domain: spotlightDomain, plist: spotlightPlist)
        )
    }

    private static func readPlistDict(domain: String) -> [String: Any]? {
        let prefsDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences", isDirectory: true)
        let url = prefsDir.appendingPathComponent("\(domain).plist", isDirectory: false)
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]),
              let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = obj as? [String: Any] else {
            return nil
        }
        return dict
    }
}

/// Describes a specific macOS system gesture setting that conflicts with an enabled GlassPad trigger.
struct GestureSystemConflict: Identifiable, Equatable, Sendable {
    let id: String
    let triggerTitle: String
    let macOSSettingName: String
    let settingsPath: String
    let instruction: String
    let destination: SystemSettingsDestination
    let isEnabledInMacOS: Bool?
}

/// Coordinates global trackpad gestures, interactive pinch tracking, and Hot Corners.
@MainActor
@Observable
final class GestureEngine {
    private struct SyncTapState: Sendable {
        var config: GestureConfiguration
        var isLauncherOpen: Bool
        var analyzer = TouchGestureAnalyzer()
        var lastTouchTimestamp: TimeInterval = -1
        var suppressUntilUptime: TimeInterval = -10
        var activeOverride: Bool
        var capTo60Hz: Bool = false
        var lastActiveScrollUptime: TimeInterval = -10
        var lastDispatchedPinchDirection: InteractivePinchDirection?
        var lastDispatchedPinchProgress: Double = -1
        var lastDispatchedPinchUptime: TimeInterval = -10
        var activeInteractiveDirection: InteractivePinchDirection?
    }

    private final class TapBox: @unchecked Sendable {
        var machPort: CFMachPort?
        var runLoopSource: CFRunLoopSource?
        private let stateLock: OSAllocatedUnfairLock<SyncTapState>
        let onAnalysisOutput: @MainActor @Sendable (GestureAnalysisOutput, Int) -> Void
        let onTapNeedsRecovery: @MainActor @Sendable () -> Void

        init(
            initialState: SyncTapState,
            onAnalysisOutput: @escaping @MainActor @Sendable (GestureAnalysisOutput, Int) -> Void,
            onTapNeedsRecovery: @escaping @MainActor @Sendable () -> Void
        ) {
            self.stateLock = OSAllocatedUnfairLock(initialState: initialState)
            self.onAnalysisOutput = onAnalysisOutput
            self.onTapNeedsRecovery = onTapNeedsRecovery
        }

        func setLauncherOpen(_ isOpen: Bool) {
            stateLock.withLock { $0.isLauncherOpen = isOpen }
        }

        func setCapTo60Hz(_ capped: Bool) {
            stateLock.withLock { $0.capTo60Hz = capped }
        }

        func resetAnalyzer() {
            stateLock.withLock { state in
                state.analyzer.reset()
                state.lastDispatchedPinchDirection = nil
                state.lastDispatchedPinchProgress = -1
                state.lastDispatchedPinchUptime = -10
                state.lastActiveScrollUptime = -10
                state.activeInteractiveDirection = nil
                state.suppressUntilUptime = -10
            }
        }

        func noteActiveTwoFingerScroll(now: TimeInterval) {
            stateLock.withLock { state in
                guard state.activeInteractiveDirection == nil else { return }
                state.lastActiveScrollUptime = now
            }
        }

        func cancelActivePinchIfNeeded() -> InteractivePinchDirection? {
            stateLock.withLock { state in
                let dir = state.activeInteractiveDirection
                state.analyzer.reset()
                state.activeInteractiveDirection = nil
                state.lastDispatchedPinchDirection = nil
                state.lastDispatchedPinchProgress = -1
                state.suppressUntilUptime = -10
                return dir
            }
        }

        func processGestureFrame(
            timestamp: TimeInterval,
            contacts: [TouchContact]
        ) -> (shouldSuppress: Bool, output: GestureAnalysisOutput?) {
            let now = ProcessInfo.processInfo.systemUptime
            return stateLock.withLock { state in
                guard abs(timestamp - state.lastTouchTimestamp) > 0.0001 else {
                    let withinWindow = state.activeOverride && (now <= state.suppressUntilUptime || state.activeInteractiveDirection != nil)
                    return (withinWindow, nil)
                }
                state.lastTouchTimestamp = timestamp

                let frame = TouchFrame(timestamp: timestamp, points: contacts.map(\.position), contacts: contacts)
                let isRecentlyScrolling = (now - state.lastActiveScrollUptime) < 0.22
                let output = state.analyzer.process(
                    frame: frame,
                    config: state.config,
                    isLauncherOpen: state.isLauncherOpen,
                    isRecentlyScrolling: isRecentlyScrolling
                )

                if let phase = output.interactivePinch {
                    switch phase {
                    case .changed(let dir, let progress, _):
                        state.activeInteractiveDirection = dir
                        state.suppressUntilUptime = max(state.suppressUntilUptime, now + 0.25)
                        let shouldSuppress = state.activeOverride
                        if state.lastDispatchedPinchDirection == dir,
                           abs(progress - state.lastDispatchedPinchProgress) < 0.001 {
                            return (shouldSuppress, nil)
                        }
                        if state.capTo60Hz {
                            let isBoundary = progress <= 0.02 || progress >= 0.98
                            if !isBoundary,
                               state.lastDispatchedPinchDirection == dir,
                               now - state.lastDispatchedPinchUptime < 0.0160 {
                                return (shouldSuppress, nil)
                            }
                        }
                        state.lastDispatchedPinchDirection = dir
                        state.lastDispatchedPinchProgress = progress
                        state.lastDispatchedPinchUptime = now
                        return (shouldSuppress, output)

                    case .ended:
                        state.activeInteractiveDirection = nil
                        state.lastDispatchedPinchDirection = nil
                        state.lastDispatchedPinchProgress = -1
                        state.lastDispatchedPinchUptime = now
                        state.suppressUntilUptime = max(state.suppressUntilUptime, now + (output.triggered != nil ? 0.35 : 0.14))
                        let shouldSuppress = state.activeOverride && output.shouldSuppressSystemEvent
                        return (shouldSuppress, output)
                    }
                }

                if output.shouldSuppressSystemEvent {
                    let hold: TimeInterval = output.triggered != nil ? 0.35 : 0.14
                    state.suppressUntilUptime = max(state.suppressUntilUptime, now + hold)
                }

                let shouldSuppress = state.activeOverride && output.shouldSuppressSystemEvent
                let hasUIWork = output.triggered != nil || output.pinchProgress != nil
                return (shouldSuppress, hasUIWork ? output : nil)
            }
        }

        func shouldSuppressCompanionEvent() -> Bool {
            let now = ProcessInfo.processInfo.systemUptime
            return stateLock.withLock { state in
                guard state.activeOverride else { return false }
                return now <= state.suppressUntilUptime || state.activeInteractiveDirection != nil
            }
        }

        func isWithinCompanionSuppressWindow() -> Bool {
            let now = ProcessInfo.processInfo.systemUptime
            return stateLock.withLock { state in
                now <= state.suppressUntilUptime || state.activeInteractiveDirection != nil
            }
        }
    }

    private final class MonitorToken: @unchecked Sendable {
        let raw: Any
        init(_ raw: Any) { self.raw = raw }
    }

    private struct InternalMonitors: @unchecked Sendable {
        var tapBox: TapBox?
        var fallbackNSEventMonitor: MonitorToken?
        var mouseGlobalMonitor: MonitorToken?
        var mouseLocalMonitor: MonitorToken?
    }

    private final class NotificationObserverBox: @unchecked Sendable {
        var workspaceTokens: [NSObjectProtocol] = []
        var nsWorkspaceTokens: [NSObjectProtocol] = []
        var distributedTokens: [NSObjectProtocol] = []
        var prefsWatchSource: DispatchSourceFileSystemObject?
        var prefsCoalesceWorkItem: DispatchWorkItem?
        var backgroundActivityToken: NSObjectProtocol?

        deinit {
            for token in workspaceTokens {
                NotificationCenter.default.removeObserver(token)
            }
            for token in nsWorkspaceTokens {
                NSWorkspace.shared.notificationCenter.removeObserver(token)
            }
            for token in distributedTokens {
                DistributedNotificationCenter.default().removeObserver(token)
            }
            if let backgroundActivityToken {
                ProcessInfo.processInfo.endActivity(backgroundActivityToken)
            }
            prefsCoalesceWorkItem?.cancel()
            prefsCoalesceWorkItem = nil
            prefsWatchSource?.cancel()
            prefsWatchSource = nil
        }
    }

    private(set) var accessibilityGranted: Bool = false
    private(set) var inputMonitoringGranted: Bool = false
    private(set) var tapAccessMode: TapAccessMode = .inactive
    private(set) var lastPermissionFeedback: String?
    private(set) var hasRequestedPermissionThisSession: Bool = false
    private(set) var systemConflicts: [GestureSystemConflict] = []
    private(set) var lastDetectedGestureDescription: String = "Waiting for gesture…"
    private(set) var lastDetectedTimestamp: Date?

    private var config = GestureConfiguration()
    private var pauseHotCorners = false
    private var frameRateCappedTo60Hz = false
    private var analyzer = TouchGestureAnalyzer()
    private let monitorsLock = OSAllocatedUnfairLock(initialState: InternalMonitors())
    private let activeAppObserver = NotificationObserverBox()
    private var isLauncherOpenProvider: () -> Bool = { false }
    private var lastProcessedTouchTimestamp: TimeInterval = -1
    private var permissionWatchTask: Task<Void, Never>?
    private var watchSubscriberCount: Int = 0

    // Event-driven Hot Corner state (zero continuous polling timers!)
    private var activeCorner: HotCornerPosition?
    private var hotCornerDwellTask: Task<Void, Never>?
    private var hotCornerTriggeredForVisit = false

    var onTriggerGesture: ((TrackpadGestureType) -> Void)?
    var onInteractivePinch: ((InteractivePinchPhase, TrackpadGestureType?) -> Void)?
    var onHotCornerTriggered: ((HotCornerPosition) -> Void)?
    var onPinchProgress: ((Double) -> Void)?

    init() {
        refreshPermissions(restartTapIfNeeded: false)
        let activeToken = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshPermissions(restartTapIfNeeded: true)
            }
        }
        let keyWindowToken = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshPermissions(restartTapIfNeeded: true)
            }
        }
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let frontmostAppToken = workspaceCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.ensureMonitoringAlive()
            }
        }
        let wakeToken = workspaceCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.ensureMonitoringAlive()
            }
        }
        let screensWakeToken = workspaceCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.ensureMonitoringAlive()
            }
        }
        let sessionActiveToken = workspaceCenter.addObserver(
            forName: NSWorkspace.sessionDidBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.ensureMonitoringAlive()
            }
        }
        let center = DistributedNotificationCenter.default()
        let axDistributedToken = center.addObserver(
            forName: Notification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshPermissions(restartTapIfNeeded: true, forceProbeTap: true)
            }
        }
        let gestureNotifyNames = [
            "com.apple.AppleMenuGesturesDidChangeNotification",
            "com.apple.AppleMultitouchTrackpadDomainDidChangeNotification",
            "com.apple.settings.trackpad.NavigationGestureModelDidChange",
        ]
        let gestureTokens = gestureNotifyNames.map { rawName in
            center.addObserver(
                forName: Notification.Name(rawName),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshPermissions(restartTapIfNeeded: false)
                }
            }
        }
        activeAppObserver.workspaceTokens = [activeToken, keyWindowToken]
        activeAppObserver.nsWorkspaceTokens = [frontmostAppToken, wakeToken, screensWakeToken, sessionActiveToken]
        activeAppObserver.distributedTokens = [axDistributedToken] + gestureTokens
    }

    nonisolated deinit {
        teardownMonitorsSync()
    }

    nonisolated static func resolveInstalledTapMode(attemptedMode: TapAccessMode, tapIsEnabled: Bool) -> TapAccessMode {
        tapIsEnabled ? attemptedMode : .inactive
    }

    nonisolated static func shouldRebuildTapOnEnsureAlive(
        hasPort: Bool,
        isValid: Bool,
        isEnabledAfterEnableAttempt: Bool,
        currentMode: TapAccessMode,
        overrideRequested: Bool,
        accessibilityGranted: Bool
    ) -> Bool {
        guard hasPort, isValid, isEnabledAfterEnableAttempt, currentMode != .inactive else {
            return true
        }
        if overrideRequested && accessibilityGranted && currentMode != .activeOverride {
            return true
        }
        return false
    }

    static func accessibilityPermissionTitle(
        macOSMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) -> String {
        macOSMajorVersion >= 27 ? "Device Control & Data Access" : "Accessibility"
    }

    static func accessibilityPermissionSubtitle(
        macOSMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) -> String {
        macOSMajorVersion >= 27
            ? "Listed under Privacy & Security → Device Control and Data Access. Lets GlassPad intercept and override macOS gestures."
            : "Required to block and override matching macOS gestures globally."
    }

    var effectiveOverrideGranted: Bool {
        accessibilityGranted || tapAccessMode == .activeOverride
    }

    var effectiveInputAccessGranted: Bool {
        inputMonitoringGranted || tapAccessMode != .inactive || accessibilityGranted
    }

    var isGestureAccessReady: Bool {
        config.overrideSystemGestures ? effectiveOverrideGranted : effectiveInputAccessGranted
    }

    var hasAnyTrackpadPermission: Bool {
        effectiveInputAccessGranted || effectiveOverrideGranted
    }

    var permissionStatusLabel: String {
        if effectiveOverrideGranted && effectiveInputAccessGranted {
            return "\(Self.accessibilityPermissionTitle()) & Input Monitoring Granted"
        } else if effectiveOverrideGranted {
            return "\(Self.accessibilityPermissionTitle()) Granted"
        } else if effectiveInputAccessGranted {
            return "Input Monitoring Granted (\(Self.accessibilityPermissionTitle()) needed to override)"
        }
        return "Permission Required for Global Trackpad Gestures"
    }

    func setLauncherOpen(_ isOpen: Bool) {
        monitorsLock.withLock { $0.tapBox }?.setLauncherOpen(isOpen)
    }

    func refreshPermissions(restartTapIfNeeded: Bool = true, forceProbeTap: Bool = false) {
        let prevAccessibility = accessibilityGranted
        let prevInputMonitoring = inputMonitoringGranted

        let nextAccessibility = AXIsProcessTrusted()
        let nextInputMonitoring = CGPreflightListenEventAccess()
        if nextAccessibility != accessibilityGranted {
            accessibilityGranted = nextAccessibility
        }
        if nextInputMonitoring != inputMonitoringGranted {
            inputMonitoringGranted = nextInputMonitoring
        }

        // Verify any existing Mach port is still alive and actually enabled.
        let tapHealth = monitorsLock.withLock { state -> (hasPort: Bool, isHealthy: Bool) in
            guard let port = state.tapBox?.machPort else { return (false, false) }
            guard CFMachPortIsValid(port) else { return (true, false) }
            if !CGEvent.tapIsEnabled(tap: port) {
                CGEvent.tapEnable(tap: port, enable: true)
            }
            return (true, CGEvent.tapIsEnabled(tap: port))
        }
        if tapHealth.hasPort && !tapHealth.isHealthy {
            teardownTapAndKeyMonitorsSync()
            if tapAccessMode != .inactive {
                tapAccessMode = .inactive
            }
        } else if !tapHealth.hasPort && tapAccessMode != .inactive {
            tapAccessMode = .inactive
        }

        let nextConflicts = Self.resolveSystemConflicts(
            for: config,
            snapshot: SystemGesturePrefsSnapshot.readCurrent()
        )
        if nextConflicts != systemConflicts {
            systemConflicts = nextConflicts
        }

        if accessibilityGranted && !prevAccessibility {
            lastPermissionFeedback = nil
        } else if inputMonitoringGranted && !config.overrideSystemGestures && !prevInputMonitoring {
            lastPermissionFeedback = nil
        }

        if restartTapIfNeeded && config.globalTrackpadGesturesEnabled {
            let shouldUpgradeToActive = config.overrideSystemGestures && tapAccessMode != .activeOverride
            let shouldStartMissing = tapAccessMode == .inactive
            let permsChanged = (accessibilityGranted != prevAccessibility) || (inputMonitoringGranted != prevInputMonitoring)

            if shouldUpgradeToActive || shouldStartMissing || (permsChanged && tapAccessMode != .inactive) || forceProbeTap {
                teardownTapAndKeyMonitorsSync()
                tapAccessMode = .inactive
                startTrackpadAndKeyMonitoring(
                    enableTrackpad: config.globalTrackpadGesturesEnabled,
                    allowUnpreflightedProbe: true
                )
                if tapAccessMode == .activeOverride && lastPermissionFeedback != nil {
                    lastPermissionFeedback = nil
                }
            }
        }
    }

    func requestAccessibilityPermission() {
        hasRequestedPermissionThisSession = true
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refreshPermissions(restartTapIfNeeded: true, forceProbeTap: true)
    }

    func requestInputMonitoringPermission() {
        hasRequestedPermissionThisSession = true
        _ = CGRequestListenEventAccess()
        refreshPermissions(restartTapIfNeeded: true, forceProbeTap: true)
    }

    func requestAccessibilityPermissionAndOpenSettings() {
        hasRequestedPermissionThisSession = true
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refreshPermissions(restartTapIfNeeded: true, forceProbeTap: true)

        guard !effectiveOverrideGranted else {
            lastPermissionFeedback = "\(Self.accessibilityPermissionTitle()) enabled — GlassPad can override matching gestures."
            return
        }

        openSystemSettings(.accessibility)
        lastPermissionFeedback = "Opened \(Self.accessibilityPermissionTitle()). Turn on GlassPad in the list — if it is already enabled from an earlier build, click (−) to remove and re-add GlassPad.app."
    }

    func requestInputMonitoringPermissionAndOpenSettings() {
        hasRequestedPermissionThisSession = true
        _ = CGRequestListenEventAccess()
        refreshPermissions(restartTapIfNeeded: true, forceProbeTap: true)

        guard !effectiveInputAccessGranted else {
            lastPermissionFeedback = "Input Monitoring enabled."
            return
        }

        openSystemSettings(.inputMonitoring)
        lastPermissionFeedback = "Opened Input Monitoring. Enable GlassPad in the list — if it was already enabled before an update, click Re-check or Relaunch GlassPad."
    }

    func relaunchApp() {
        let appURL = Bundle.main.bundleURL
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { app, _ in
            guard app != nil else { return }
            Task { @MainActor in
                NSApp.terminate(nil)
            }
        }
    }

    func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    func openAccessibilitySettings() {
        openSystemSettings(.accessibility)
    }

    func openInputMonitoringSettings() {
        openSystemSettings(.inputMonitoring)
    }

    func openTrackpadMoreGesturesSettings() {
        openSystemSettings(.trackpadMoreGestures)
    }

    func openSystemSettings(_ destination: SystemSettingsDestination) {
        let candidates: [String]
        switch destination {
        case .accessibility:
            candidates = [
                "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
                "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
                "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension",
            ]
        case .inputMonitoring:
            candidates = [
                "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ListenEvent",
                "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent",
                "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension",
            ]
        case .trackpadMoreGestures, .trackpadPointClick:
            candidates = [
                "x-apple.systempreferences:com.apple.Trackpad-Settings.extension",
                "x-apple.systempreferences:com.apple.preference.trackpad",
            ]
        }

        for raw in candidates {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    func startPermissionWatch() {
        watchSubscriberCount += 1
        startPreferencesDirectoryWatchIfNeeded()
        if permissionWatchTask == nil {
            permissionWatchTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(500))
                    guard !Task.isCancelled, let self, self.watchSubscriberCount > 0 else { return }
                    self.refreshPermissions(restartTapIfNeeded: true)
                }
            }
        }
        refreshPermissions(restartTapIfNeeded: true)
    }

    func stopPermissionWatch() {
        watchSubscriberCount = max(0, watchSubscriberCount - 1)
        if watchSubscriberCount == 0 {
            permissionWatchTask?.cancel()
            permissionWatchTask = nil
            stopPreferencesDirectoryWatch()
        }
    }

    private func startPreferencesDirectoryWatchIfNeeded() {
        guard activeAppObserver.prefsWatchSource == nil else { return }
        let prefsDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences", isDirectory: true)
        let fd = open(prefsDir.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .attrib, .link],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            self?.scheduleCoalescedPreferencesRefresh()
        }
        source.setCancelHandler {
            close(fd)
        }
        activeAppObserver.prefsWatchSource = source
        source.resume()
    }

    private func stopPreferencesDirectoryWatch() {
        activeAppObserver.prefsCoalesceWorkItem?.cancel()
        activeAppObserver.prefsCoalesceWorkItem = nil
        activeAppObserver.prefsWatchSource?.cancel()
        activeAppObserver.prefsWatchSource = nil
    }

    private func scheduleCoalescedPreferencesRefresh() {
        activeAppObserver.prefsCoalesceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.refreshPermissions(restartTapIfNeeded: true)
            }
        }
        activeAppObserver.prefsCoalesceWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: item)
    }

    private func setBackgroundActivityActive(_ enabled: Bool) {
        if enabled {
            guard activeAppObserver.backgroundActivityToken == nil else { return }
            activeAppObserver.backgroundActivityToken = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep],
                reason: "Monitor global trackpad gestures"
            )
        } else if let token = activeAppObserver.backgroundActivityToken {
            ProcessInfo.processInfo.endActivity(token)
            activeAppObserver.backgroundActivityToken = nil
        }
    }

    func setHotCornersPaused(_ paused: Bool) {
        guard pauseHotCorners != paused else { return }
        pauseHotCorners = paused
        teardownHotCornerMonitorsSync()
        hotCornerDwellTask?.cancel()
        hotCornerDwellTask = nil
        activeCorner = nil
        hotCornerTriggeredForVisit = false
        if !paused && !config.enabledHotCorners.isEmpty {
            startEventDrivenHotCorners()
        }
    }

    func setFrameRateCappedTo60Hz(_ capped: Bool) {
        guard frameRateCappedTo60Hz != capped else { return }
        frameRateCappedTo60Hz = capped
        monitorsLock.withLock { $0.tapBox }?.setCapTo60Hz(capped)
    }

    func ensureMonitoringAlive() {
        let needsMonitoring = config.globalTrackpadGesturesEnabled
        setBackgroundActivityActive(needsMonitoring)
        guard needsMonitoring else { return }

        let nextAccessibility = AXIsProcessTrusted()
        let nextInputMonitoring = CGPreflightListenEventAccess()
        if nextAccessibility != accessibilityGranted {
            accessibilityGranted = nextAccessibility
        }
        if nextInputMonitoring != inputMonitoringGranted {
            inputMonitoringGranted = nextInputMonitoring
        }

        let stateCheck = monitorsLock.withLock { state -> (hasPort: Bool, isValid: Bool, isEnabledAfterAttempt: Bool) in
            guard let port = state.tapBox?.machPort else {
                return (false, false, false)
            }
            guard CFMachPortIsValid(port) else {
                return (true, false, false)
            }
            if !CGEvent.tapIsEnabled(tap: port) {
                CGEvent.tapEnable(tap: port, enable: true)
            }
            return (true, true, CGEvent.tapIsEnabled(tap: port))
        }

        if Self.shouldRebuildTapOnEnsureAlive(
            hasPort: stateCheck.hasPort,
            isValid: stateCheck.isValid,
            isEnabledAfterEnableAttempt: stateCheck.isEnabledAfterAttempt,
            currentMode: tapAccessMode,
            overrideRequested: config.overrideSystemGestures,
            accessibilityGranted: nextAccessibility
        ) {
            teardownTapAndKeyMonitorsSync()
            tapAccessMode = .inactive
            startTrackpadAndKeyMonitoring(
                enableTrackpad: config.globalTrackpadGesturesEnabled,
                allowUnpreflightedProbe: true
            )
        }
    }

    func resetActiveGesture() {
        analyzer.reset()
        monitorsLock.withLock { $0.tapBox }?.resetAnalyzer()
    }

    func isSuppressingCompanionScroll() -> Bool {
        monitorsLock.withLock { $0.tapBox }?.isWithinCompanionSuppressWindow() ?? false
    }

    func configure(
        with newConfig: GestureConfiguration,
        pauseHotCorners: Bool = false,
        isLauncherOpen: @escaping () -> Bool
    ) {
        self.config = newConfig
        self.pauseHotCorners = pauseHotCorners
        self.isLauncherOpenProvider = isLauncherOpen
        refreshPermissions(restartTapIfNeeded: false)
        stop()

        let needsMonitoring = newConfig.globalTrackpadGesturesEnabled
        setBackgroundActivityActive(needsMonitoring)
        if needsMonitoring {
            ContactAreaProvider.shared.start()
            startTrackpadAndKeyMonitoring(
                enableTrackpad: newConfig.globalTrackpadGesturesEnabled,
                allowUnpreflightedProbe: true
            )
        }

        if !pauseHotCorners && !newConfig.enabledHotCorners.isEmpty {
            startEventDrivenHotCorners()
        }
    }

    func handleLocalTouchEvent(_ event: NSEvent, forceRecordDescription: Bool = false) {
        if !forceRecordDescription && tapAccessMode != .inactive {
            return
        }
        let contacts = Self.activeTouchContacts(from: event)
        let frame = TouchFrame(timestamp: event.timestamp, points: contacts.map(\.position), contacts: contacts)
        processTouchFrame(frame, forceRecordDescription: forceRecordDescription)
    }

    func stop() {
        ContactAreaProvider.shared.stop()
        setBackgroundActivityActive(false)
        hotCornerDwellTask?.cancel()
        hotCornerDwellTask = nil
        activeCorner = nil
        hotCornerTriggeredForVisit = false
        lastProcessedTouchTimestamp = -1
        tapAccessMode = .inactive
        analyzer.reset()
        teardownMonitorsSync()
    }

    // MARK: - Conflict Resolution

    static func resolveSystemConflicts(
        for config: GestureConfiguration,
        snapshot: SystemGesturePrefsSnapshot,
        isMacOS26OrLater: Bool = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26
    ) -> [GestureSystemConflict] {
        var conflicts: [GestureSystemConflict] = []

        if config.globalTrackpadGesturesEnabled {
            let hasPinchIn4 = config.enabledGestures.contains(.pinchIn4)
            let hasPinchIn5 = config.enabledGestures.contains(.pinchIn5)
            if hasPinchIn4 || hasPinchIn5 {
                let title: String
                if hasPinchIn4 && hasPinchIn5 {
                    title = "4/5-Finger Pinch In"
                } else if hasPinchIn5 {
                    title = "5-Finger Pinch In"
                } else {
                    title = "4-Finger Pinch In"
                }

                let explicitAppLauncherPref = isMacOS26OrLater
                    ? (snapshot.trackpadAppBrowseEnabled ?? snapshot.showLaunchpadGestureEnabled)
                    : snapshot.showLaunchpadGestureEnabled
                let enabledState: Bool?
                if let explicitAppLauncherPref {
                    enabledState = explicitAppLauncherPref
                } else {
                    let states = [
                        hasPinchIn4 ? snapshot.fourFingerPinchGesture.map { $0 != 0 } : nil,
                        hasPinchIn5 ? snapshot.fiveFingerPinchGesture.map { $0 != 0 } : nil,
                    ].compactMap { $0 }
                    enabledState = states.isEmpty ? nil : states.contains(true)
                }

                let settingName = isMacOS26OrLater ? "Apps" : "Launchpad"
                conflicts.append(
                    GestureSystemConflict(
                        id: "pinch-in-launchpad",
                        triggerTitle: title,
                        macOSSettingName: settingName,
                        settingsPath: "System Settings → Trackpad → More Gestures",
                        instruction: isMacOS26OrLater
                            ? "Turn off 'Apps' (pinch with thumb and three fingers) so only GlassPad opens."
                            : "Turn off 'Launchpad' (pinch with thumb and three fingers) so only GlassPad opens.",
                        destination: .trackpadMoreGestures,
                        isEnabledInMacOS: enabledState
                    )
                )
            }

            let hasPinchOut4 = config.enabledGestures.contains(.pinchOutDismiss)
            let hasPinchOut5 = config.enabledGestures.contains(.pinchOut5Dismiss)
            if hasPinchOut4 || hasPinchOut5 {
                let title: String
                if hasPinchOut4 && hasPinchOut5 {
                    title = "4/5-Finger Pinch Out"
                } else if hasPinchOut5 {
                    title = "5-Finger Pinch Out"
                } else {
                    title = "4-Finger Pinch Out"
                }
                let states = [
                    hasPinchOut4 ? snapshot.fourFingerPinchGesture.map { $0 != 0 } : nil,
                    hasPinchOut5 ? snapshot.fiveFingerPinchGesture.map { $0 != 0 } : nil,
                ].compactMap { $0 }
                let pinchFallback = states.isEmpty ? nil : states.contains(true)
                conflicts.append(
                    GestureSystemConflict(
                        id: "pinch-out-desktop",
                        triggerTitle: title,
                        macOSSettingName: "Show Desktop",
                        settingsPath: "System Settings → Trackpad → More Gestures",
                        instruction: "macOS intercepts 'Show Desktop' (spread with thumb and three fingers) in WindowServer before third-party apps. Turn it off here so pinching out only closes GlassPad.",
                        destination: .trackpadMoreGestures,
                        isEnabledInMacOS: snapshot.showDesktopGestureEnabled ?? pinchFallback
                    )
                )
            }

            if config.enabledGestures.contains(.swipeDown4) {
                conflicts.append(
                    GestureSystemConflict(
                        id: "swipe-down-expose",
                        triggerTitle: "4-Finger Swipe Down",
                        macOSSettingName: "App Exposé",
                        settingsPath: "System Settings → Trackpad → More Gestures",
                        instruction: "Set 'App Exposé' to Off or 'Swipe Down with Three Fingers' so 4-finger swipe down only triggers GlassPad.",
                        destination: .trackpadMoreGestures,
                        isEnabledInMacOS: snapshot.showAppExposeGestureEnabled ?? snapshot.fourFingerVertSwipeGesture.map { $0 != 0 }
                    )
                )
            }

            if config.enabledGestures.contains(.swipeUp4) {
                conflicts.append(
                    GestureSystemConflict(
                        id: "swipe-up-mission-control",
                        triggerTitle: "4-Finger Swipe Up",
                        macOSSettingName: "Mission Control",
                        settingsPath: "System Settings → Trackpad → More Gestures",
                        instruction: "Set 'Mission Control' to Off or 'Swipe Up with Three Fingers' so 4-finger swipe up only dismisses GlassPad.",
                        destination: .trackpadMoreGestures,
                        isEnabledInMacOS: snapshot.showMissionControlGestureEnabled ?? snapshot.fourFingerVertSwipeGesture.map { $0 != 0 }
                    )
                )
            }

            if config.enabledGestures.contains(.doubleTap3) {
                conflicts.append(
                    GestureSystemConflict(
                        id: "double-tap-3-lookup",
                        triggerTitle: "3-Finger Double Tap",
                        macOSSettingName: "Look up & data detectors",
                        settingsPath: "System Settings → Trackpad → Point & Click",
                        instruction: "Open Trackpad → Point & Click and set 'Look up & data detectors' to 'Force Click with One Finger' or Off.",
                        destination: .trackpadPointClick,
                        isEnabledInMacOS: snapshot.threeFingerTapGesture.map { $0 != 0 }
                    )
                )
            }

            if (config.enabledGestures.contains(.pinchIn3) || config.enabledGestures.contains(.pinchOut3Dismiss)),
               snapshot.threeFingerDragEnabled == true {
                conflicts.append(
                    GestureSystemConflict(
                        id: "pinch-in-3-drag",
                        triggerTitle: "3-Finger Pinch",
                        macOSSettingName: "Three-finger drag",
                        settingsPath: "System Settings → Accessibility → Pointer Control → Trackpad Options",
                        instruction: "Three-finger drag is currently enabled and can compete with 3-finger pinch gestures.",
                        destination: .accessibility,
                        isEnabledInMacOS: true
                    )
                )
            }
        }

        return conflicts
    }

    // MARK: - Touch & Launchpad Key Processing

    private nonisolated static func activeTouchContacts(from event: NSEvent) -> [TouchContact] {
        let items: [(id: Int, point: CGPoint)] = event.touches(matching: .touching, in: nil).compactMap { touch in
            guard !touch.isResting, touch.type == .indirect else { return nil }
            return (id: touch.identity.hash, point: touch.normalizedPosition)
        }
        return ContactAreaProvider.shared.enrich(items)
    }

    private nonisolated static func activeTouchPoints(from event: NSEvent) -> [CGPoint] {
        event.touches(matching: .touching, in: nil).compactMap { touch in
            guard !touch.isResting, touch.type == .indirect else { return nil }
            return touch.normalizedPosition
        }
    }

    private func processTouchFrame(_ frame: TouchFrame, forceRecordDescription: Bool = false) {
        guard forceRecordDescription || abs(frame.timestamp - lastProcessedTouchTimestamp) > 0.0001 else {
            return
        }
        lastProcessedTouchTimestamp = frame.timestamp

        let output = analyzer.process(
            frame: frame,
            config: config,
            isLauncherOpen: isLauncherOpenProvider()
        )

        dispatchAnalysisOutput(output, fingerCount: frame.points.count, forceRecordDescription: forceRecordDescription)
    }

    private func dispatchAnalysisOutput(
        _ output: GestureAnalysisOutput,
        fingerCount: Int,
        forceRecordDescription: Bool
    ) {
        if forceRecordDescription {
            if let phase = output.interactivePinch {
                switch phase {
                case .changed(let direction, let progress, _):
                    let pct = Int((progress * 100).rounded())
                    lastDetectedGestureDescription = direction == .opening
                        ? "Pinching in… \(pct)%"
                        : "Pinching out… \(pct)%"
                    lastDetectedTimestamp = Date()
                case .ended(let direction, let completed, _):
                    if completed, let triggered = output.triggered {
                        lastDetectedGestureDescription = triggered.displayName
                    } else {
                        lastDetectedGestureDescription = direction == .opening
                            ? "Pinch in cancelled"
                            : "Pinch out cancelled"
                    }
                    lastDetectedTimestamp = Date()
                }
            } else if let triggered = output.triggered {
                lastDetectedGestureDescription = triggered.displayName
                lastDetectedTimestamp = Date()
            } else if fingerCount >= 3 {
                lastDetectedGestureDescription = "Detected \(fingerCount) fingers on trackpad"
                lastDetectedTimestamp = Date()
            }
            return
        }

        if let phase = output.interactivePinch {
            if case .ended(_, true, _) = phase, let triggered = output.triggered {
                lastDetectedGestureDescription = triggered.displayName
                lastDetectedTimestamp = Date()
            }
            onInteractivePinch?(phase, output.triggered)
            return
        }

        if let progress = output.pinchProgress {
            onPinchProgress?(progress)
        }

        if let triggered = output.triggered {
            lastDetectedGestureDescription = triggered.displayName
            lastDetectedTimestamp = Date()
            onTriggerGesture?(triggered)
        }
    }

    private func startTrackpadAndKeyMonitoring(
        enableTrackpad: Bool,
        allowUnpreflightedProbe: Bool = false
    ) {
        var mask: CGEventMask = 0
        if enableTrackpad {
            mask |= CGEventMask(1 << CGEventType.scrollWheel.rawValue)
            mask |= CGEventMask(1 << 19) // NSEventTypeBeginGesture
            mask |= CGEventMask(1 << 20) // NSEventTypeEndGesture
            mask |= CGEventMask(1 << 29) // NSEventTypeGesture
            mask |= CGEventMask(1 << 30) // NSEventTypeMagnify
            mask |= CGEventMask(1 << 31) // NSEventTypeSwipe
        }

        let canAttemptActiveOverride = config.overrideSystemGestures
        let syncState = SyncTapState(
            config: config,
            isLauncherOpen: isLauncherOpenProvider(),
            activeOverride: canAttemptActiveOverride,
            capTo60Hz: frameRateCappedTo60Hz
        )

        let box = TapBox(
            initialState: syncState,
            onAnalysisOutput: { [weak self] output, fingerCount in
                self?.dispatchAnalysisOutput(output, fingerCount: fingerCount, forceRecordDescription: false)
            },
            onTapNeedsRecovery: { [weak self] in
                self?.ensureMonitoringAlive()
            }
        )

        let callback: CGEventTapCallBack = { _, type, cgEvent, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(cgEvent) }
            let box = Unmanaged<TapBox>.fromOpaque(userInfo).takeUnretainedValue()

            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                var recovered = false
                if let port = box.machPort {
                    CGEvent.tapEnable(tap: port, enable: true)
                    recovered = CGEvent.tapIsEnabled(tap: port)
                }
                if !recovered {
                    if Thread.isMainThread {
                        MainActor.assumeIsolated {
                            box.onTapNeedsRecovery()
                        }
                    } else {
                        Task { @MainActor in
                            box.onTapNeedsRecovery()
                        }
                    }
                }
                if let cancelledDir = box.cancelActivePinchIfNeeded() {
                    let cancelOutput = GestureAnalysisOutput(
                        pinchProgress: 0.0,
                        interactivePinch: .ended(direction: cancelledDir, completed: false, progress: 0.0),
                        triggered: nil,
                        shouldSuppressSystemEvent: false
                    )
                    if Thread.isMainThread {
                        MainActor.assumeIsolated {
                            box.onAnalysisOutput(cancelOutput, 0)
                        }
                    } else {
                        Task { @MainActor in
                            box.onAnalysisOutput(cancelOutput, 0)
                        }
                    }
                }
                return Unmanaged.passUnretained(cgEvent)
            }

            // Fast zero-allocation companion scroll / magnify / swipe gate.
            let rawType = type.rawValue
            if type == .scrollWheel || rawType == 19 || rawType == 20 || rawType == 30 || rawType == 31 {
                if box.shouldSuppressCompanionEvent() {
                    return nil
                }
                if type == .scrollWheel {
                    let isContinuous = cgEvent.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
                    let scrollPhase = cgEvent.getIntegerValueField(.scrollWheelEventScrollPhase)
                    if isContinuous && scrollPhase != 0 {
                        let dy = cgEvent.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
                        let dx = cgEvent.getDoubleValueField(.scrollWheelEventPointDeltaAxis2)
                        if abs(dy) > 0.05 || abs(dx) > 0.05 {
                            box.noteActiveTwoFingerScroll(now: ProcessInfo.processInfo.systemUptime)
                        }
                    }
                }
                return Unmanaged.passUnretained(cgEvent)
            }

            if let nsEvent = NSEvent(cgEvent: cgEvent) {
                switch nsEvent.type {
                case .gesture:
                    let allTouches = nsEvent.touches(matching: .any, in: nil)
                    if !allTouches.isEmpty {
                        let activeContacts = GestureEngine.activeTouchContacts(from: nsEvent)
                        let result = box.processGestureFrame(timestamp: nsEvent.timestamp, contacts: activeContacts)
                        if let output = result.output {
                            let count = activeContacts.count
                            if Thread.isMainThread {
                                MainActor.assumeIsolated {
                                    box.onAnalysisOutput(output, count)
                                }
                            } else {
                                Task { @MainActor in
                                    box.onAnalysisOutput(output, count)
                                }
                            }
                        }
                        if result.shouldSuppress {
                            return nil
                        }
                    }

                case .magnify:
                    if box.shouldSuppressCompanionEvent() {
                        return nil
                    }

                default:
                    break
                }
            }
            return Unmanaged.passUnretained(cgEvent)
        }

        var installedMode: TapAccessMode = .inactive
        _ = allowUnpreflightedProbe
        if mask != 0 {
            let attempts: [(CGEventTapLocation, CGEventTapOptions, TapAccessMode)] = canAttemptActiveOverride
                ? [
                    (.cghidEventTap, .defaultTap, .activeOverride),
                    (.cgSessionEventTap, .defaultTap, .activeOverride),
                    (.cghidEventTap, .listenOnly, .listenOnly),
                    (.cgSessionEventTap, .listenOnly, .listenOnly),
                ]
                : [
                    (.cghidEventTap, .listenOnly, .listenOnly),
                    (.cgSessionEventTap, .listenOnly, .listenOnly),
                ]

            let userInfo = Unmanaged.passUnretained(box).toOpaque()
            for (location, option, mode) in attempts {
                if let port = CGEvent.tapCreate(
                    tap: location,
                    place: .headInsertEventTap,
                    options: option,
                    eventsOfInterest: mask,
                    callback: callback,
                    userInfo: userInfo
                ) {
                    let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
                    if let source {
                        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
                    }
                    CGEvent.tapEnable(tap: port, enable: true)

                    // macOS can return a non-nil .listenOnly port whose enabled state is permanently false when permissions are absent.
                    let resolvedMode = Self.resolveInstalledTapMode(
                        attemptedMode: mode,
                        tapIsEnabled: CGEvent.tapIsEnabled(tap: port)
                    )
                    if resolvedMode == .inactive {
                        if let source {
                            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
                        }
                        CFMachPortInvalidate(port)
                        continue
                    }

                    box.machPort = port
                    box.runLoopSource = source
                    monitorsLock.withLock { $0.tapBox = box }
                    installedMode = resolvedMode
                    break
                }
            }
        }
        tapAccessMode = installedMode

        // Only attach NSEvent global monitor as a fallback if CGEventTap could not be created (prevents double delivery).
        if installedMode == .inactive && enableTrackpad {
            let fallback = NSEvent.addGlobalMonitorForEvents(matching: [.gesture]) { [weak self] event in
                let allTouches = event.touches(matching: .any, in: nil)
                guard !allTouches.isEmpty else { return }
                let contacts = Self.activeTouchContacts(from: event)
                let frame = TouchFrame(timestamp: event.timestamp, points: contacts.map(\.position), contacts: contacts)
                Task { @MainActor [weak self] in
                    self?.processTouchFrame(frame)
                }
            }
            let token = fallback.map { MonitorToken($0) }
            monitorsLock.withLock { $0.fallbackNSEventMonitor = token }
        }
    }

    // MARK: - Event-Driven Hot Corners (Zero Idle Timer Wakeups)

    private func startEventDrivenHotCorners() {
        let globalMouse = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.evaluateHotCornersOnMove()
            }
        }
        let localMouse = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.evaluateHotCornersOnMove()
            }
            return event
        }
        let globalToken = globalMouse.map { MonitorToken($0) }
        let localToken = localMouse.map { MonitorToken($0) }
        monitorsLock.withLock {
            $0.mouseGlobalMonitor = globalToken
            $0.mouseLocalMonitor = localToken
        }
    }

    private func evaluateHotCornersOnMove() {
        guard !pauseHotCorners, !config.enabledHotCorners.isEmpty else { return }
        let mouse = NSEvent.mouseLocation
        let hitRadius: CGFloat = 6.0
        let exitRadius: CGFloat = 24.0

        if let current = activeCorner {
            let stillInsideExitZone = NSScreen.screens.contains {
                cornerContains(mouse, corner: current, in: $0.frame, radius: exitRadius)
            }
            if !stillInsideExitZone {
                hotCornerDwellTask?.cancel()
                hotCornerDwellTask = nil
                activeCorner = nil
                hotCornerTriggeredForVisit = false
            }
            return
        }

        for screen in NSScreen.screens {
            for corner in config.enabledHotCorners {
                if cornerContains(mouse, corner: corner, in: screen.frame, radius: hitRadius) {
                    activeCorner = corner
                    hotCornerTriggeredForVisit = false
                    let dwell = config.hotCornerDwellSeconds
                    hotCornerDwellTask?.cancel()
                    hotCornerDwellTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .milliseconds(Int(dwell * 1000)))
                        guard !Task.isCancelled,
                              let self,
                              self.activeCorner == corner,
                              !self.hotCornerTriggeredForVisit else {
                            return
                        }
                        self.hotCornerTriggeredForVisit = true
                        self.lastDetectedGestureDescription = "Hot Corner: \(corner.displayName)"
                        self.lastDetectedTimestamp = Date()
                        self.onHotCornerTriggered?(corner)
                    }
                    return
                }
            }
        }
    }

    private func cornerContains(_ point: NSPoint, corner: HotCornerPosition, in frame: NSRect, radius: CGFloat) -> Bool {
        switch corner {
        case .topLeft:
            return point.x >= frame.minX && point.x <= frame.minX + radius &&
                point.y >= frame.maxY - radius && point.y <= frame.maxY
        case .topRight:
            return point.x >= frame.maxX - radius && point.x <= frame.maxX &&
                point.y >= frame.maxY - radius && point.y <= frame.maxY
        case .bottomLeft:
            return point.x >= frame.minX && point.x <= frame.minX + radius &&
                point.y >= frame.minY && point.y <= frame.minY + radius
        case .bottomRight:
            return point.x >= frame.maxX - radius && point.x <= frame.maxX &&
                point.y >= frame.minY && point.y <= frame.minY + radius
        }
    }

    private nonisolated func teardownHotCornerMonitorsSync() {
        let captured = monitorsLock.withLock { state -> (MonitorToken?, MonitorToken?) in
            let old = (state.mouseGlobalMonitor, state.mouseLocalMonitor)
            state.mouseGlobalMonitor = nil
            state.mouseLocalMonitor = nil
            return old
        }
        if let mon = captured.0 { NSEvent.removeMonitor(mon.raw) }
        if let mon = captured.1 { NSEvent.removeMonitor(mon.raw) }
    }

    private nonisolated func teardownTapAndKeyMonitorsSync() {
        let captured = monitorsLock.withLock { state -> (TapBox?, MonitorToken?) in
            let result = (state.tapBox, state.fallbackNSEventMonitor)
            state.tapBox = nil
            state.fallbackNSEventMonitor = nil
            return result
        }

        if let mon = captured.1 { NSEvent.removeMonitor(mon.raw) }

        if let tapBox = captured.0 {
            if let source = tapBox.runLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            }
            if let port = tapBox.machPort {
                CFMachPortInvalidate(port)
            }
        }
    }

    private nonisolated func teardownMonitorsSync() {
        let captured = monitorsLock.withLock { state -> InternalMonitors in
            let old = state
            state = InternalMonitors()
            return old
        }

        if let mon = captured.fallbackNSEventMonitor { NSEvent.removeMonitor(mon.raw) }
        if let mon = captured.mouseGlobalMonitor { NSEvent.removeMonitor(mon.raw) }
        if let mon = captured.mouseLocalMonitor { NSEvent.removeMonitor(mon.raw) }

        if let tapBox = captured.tapBox {
            if let source = tapBox.runLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            }
            if let port = tapBox.machPort {
                CFMachPortInvalidate(port)
            }
        }
    }
}
