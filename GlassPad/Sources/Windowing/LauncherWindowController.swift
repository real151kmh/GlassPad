import AppKit
import Foundation
import QuartzCore
import SwiftUI

/// Controls presentation, multi-monitor positioning, centered 120Hz animations, snapping, idle memory trimming, and focus restoration.
@MainActor
final class LauncherWindowController: NSObject, NSWindowDelegate {
    private let store: GlassPadStore
    private let runningMonitor: RunningAppsMonitor
    private let loginItemManager: LoginItemManager
    private let gestureEngine: GestureEngine
    private let onOpenSettings: @MainActor () -> Void
    private let settingsWindowProvider: @MainActor () -> NSWindow?
    private let onPresentationStateChanged: @MainActor () -> Void

    private var panel: LauncherPanel?
    private var glassContainer: WindowGlassContainerView?
    private var hostingView: NSHostingView<LauncherRootView>?
    private var previousFrontmostApp: NSRunningApplication?

    static let launcherCollectionBehavior: NSWindow.CollectionBehavior = [
        .canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .transient, .ignoresCycle,
    ]
    static let launcherStyleMask: NSWindow.StyleMask = [
        .borderless, .resizable, .fullSizeContentView, .nonactivatingPanel,
    ]

    private var animationToken = UUID()
    private var modeAnimationToken = UUID()
    private var appliedPresentationMode: PresentationMode?
    private(set) var isSettingsPreviewActive = false
    private var activeInteractivePinch: InteractivePinchDirection?
    private var lastInteractivePinchProgress: Double = 0
    private var lastInteractivePinchVelocity: Double = 0
    private var currentVisualScale: CGFloat = 1.0
    private var isAnimatingOut = false
    private var isTransitioningMode = false
    private var isSnappingToCenter = false
    private var isUserDraggingWindow = false
    private var isApplyingDynamicHeight = false
    private var dynamicBaseFloatingFrame: NSRect?
    private var armedSnapTargetFrame: NSRect?
    private var suppressResignDismiss = false
    private var lastShowUptime: TimeInterval = -10
    private var lastResignAutoDismissUptime: TimeInterval = -10
    private var currentComputedColumns = 6
    private var idleMemoryTrimTask: Task<Void, Never>?
    private var pinchWatchdogTask: Task<Void, Never>?

    private final class GlobalMonitorBox: @unchecked Sendable {
        var token: Any?

        deinit {
            if let token {
                NSEvent.removeMonitor(token)
            }
        }
    }
    private let outsideClickMonitorBox = GlobalMonitorBox()

    private let snapGuideOverlay = CenterSnapGuideOverlay()
    private let frameAnimator = DisplayLinkWindowFrameAnimator()
    private let alphaAnimator = DisplayLinkWindowAlphaAnimator()
    private let refreshBooster = ProMotionRefreshBooster()
    private var defaultFloatingSize: NSSize {
        let preset = MacOSLauncherPreset.forEra(store.preferences.appearance.glassEra)
        return NSSize(width: preset.defaultWindowSize.width, height: preset.defaultWindowSize.height)
    }
    private let minFloatingSize = NSSize(width: 560, height: 400)
    private static let scaleAnimationKey = "glasspad.scale"
    private static let opacityAnimationKey = "glasspad.opacity"
    private static let modeTransitionAnimationKey = "glasspad.modeTransition"

    private static var perfDisplayLinkRange: CAFrameRateRange {
        PowerStateMonitor.shared.effectiveProfile.capFrameRateTo60Hz
            ? CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            : CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
    }

    static func closedEdgeScale(for mode: PresentationMode) -> CGFloat {
        mode == .fullscreen ? 1.10 : 1.14
    }

    static func openScale(for openProgress: CGFloat, mode: PresentationMode) -> CGFloat {
        let edge = closedEdgeScale(for: mode)
        let clamped = min(max(openProgress, 0.0), 1.0)
        return edge + (1.0 - edge) * clamped
    }

    static func shouldCommitInteractivePinch(progress: Double, velocity: Double) -> Bool {
        progress >= 0.65 || (progress >= 0.40 && velocity >= -1.2) || (progress >= 0.16 && velocity >= 1.2)
    }

    /// Dynamic floating height should only compact while a search query is actively filtering results.
    static func shouldApplyDynamicSearchHeight(isSearchActive: Bool, preferenceEnabled: Bool) -> Bool {
        isSearchActive && preferenceEnabled
    }

    private var perfDisplayLink: CADisplayLink?
    private var perfLastTimestamp: CFTimeInterval = 0
    private var perfDeltasMs: [Double] = []

    private final class ScreenObserverBox: @unchecked Sendable {
        var token: NSObjectProtocol?

        deinit {
            if let token {
                NotificationCenter.default.removeObserver(token)
            }
        }
    }
    private let screenObserver = ScreenObserverBox()

    var onKeyActionRouter: ((LauncherKeyAction) -> Bool)?
    var onHorizontalSwipeRouter: ((Int) -> Void)?
    var isEditingFolderTitleCheck: (() -> Bool)?
    var categoryBarWindowRectProvider: (() -> NSRect?)?

    init(
        store: GlassPadStore,
        runningMonitor: RunningAppsMonitor,
        loginItemManager: LoginItemManager,
        gestureEngine: GestureEngine,
        onOpenSettings: @escaping @MainActor () -> Void,
        settingsWindowProvider: @escaping @MainActor () -> NSWindow? = { nil },
        onPresentationStateChanged: @escaping @MainActor () -> Void = {}
    ) {
        self.store = store
        self.runningMonitor = runningMonitor
        self.loginItemManager = loginItemManager
        self.gestureEngine = gestureEngine
        self.onOpenSettings = onOpenSettings
        self.settingsWindowProvider = settingsWindowProvider
        self.onPresentationStateChanged = onPresentationStateChanged
        super.init()

        screenObserver.token = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleScreenParametersChanged()
            }
        }
    }

    var isPanelVisible: Bool {
        panel?.isVisible == true && !isAnimatingOut
    }

    var currentPanelLevel: NSWindow.Level? {
        panel?.level
    }

    var currentPanelScreen: NSScreen? {
        panel?.screen
    }

    var currentPresentationMode: PresentationMode {
        appliedPresentationMode ?? store.preferences.presentationMode
    }

    func prewarm() {
        ensurePanelCreated()
        applyGlassAppearance()
        panel?.contentView?.layoutSubtreeIfNeeded()
        glassContainer?.setBackdropActive(false)
    }

    func restoreFocusIfVisible() {
        guard isPanelVisible, let panel else { return }
        isSettingsPreviewActive = false
        applyWindowLevel(for: currentPresentationMode)
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        panel.makeKey()
        onPresentationStateChanged()
    }

    func toggle() {
        if isPanelVisible {
            hide(restorePreviousApp: true)
        } else {
            show()
        }
    }

    /// Toggles the launcher cleanly when triggered from an external Dock shortcut bundle, debouncing immediate resign-dismiss bounce.
    func toggleFromExternalShortcut() {
        if isPanelVisible {
            hide(restorePreviousApp: true)
        } else if ProcessInfo.processInfo.systemUptime - lastResignAutoDismissUptime < 0.45 {
            lastResignAutoDismissUptime = -10
        } else {
            show()
        }
    }

    func show(forSettingsPreview: Bool = false) {
        idleMemoryTrimTask?.cancel()
        idleMemoryTrimTask = nil
        pinchWatchdogTask?.cancel()
        pinchWatchdogTask = nil
        activeInteractivePinch = nil
        lastInteractivePinchProgress = 0
        lastInteractivePinchVelocity = 0

        let settingsWin = settingsWindowProvider()
        let isPreview = forSettingsPreview
            && (settingsWin?.isVisible == true)
            && (settingsWin?.isMiniaturized == false)
        isSettingsPreviewActive = isPreview

        if !isPreview,
           let frontApp = NSWorkspace.shared.frontmostApplication,
           frontApp.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousFrontmostApp = frontApp
        }

        ensurePanelCreated()
        guard let panel else { return }

        let targetScreen = screenContainingMouseCursor() ?? NSScreen.main ?? NSScreen.screens.first
        let key = displayKey(for: targetScreen)
        let hasExternal = NSScreen.screens.count > 1 || (targetScreen != nil && !isBuiltInDisplay(targetScreen))
        store.evaluateAutoSwitchSpace(hasExternalDisplay: hasExternal, activeDisplayKey: key)

        let mode = effectivePresentationMode(for: targetScreen)
        let expectedFrame: NSRect = switch mode {
        case .floating:
            resolvedFloatingFrame(on: targetScreen)
        case .fullscreen:
            targetScreen?.frame ?? NSRect(origin: .zero, size: defaultFloatingSize)
        }
        if appliedPresentationMode != mode || panel.frame != expectedFrame {
            applyPresentationConfiguration(for: targetScreen, animateFrame: false)
        }
        applyGlassAppearance()
        glassContainer?.setBackdropActive(true)
        syncPanelSurfaceProperties(for: mode, on: panel)

        let token = UUID()
        animationToken = token
        let wasHiddenOrAnimatingOut = isAnimatingOut || !panel.isVisible
        isAnimatingOut = false
        lastShowUptime = ProcessInfo.processInfo.systemUptime
        panel.ignoresMouseEvents = false
        store.isVisible = true
        gestureEngine.setLauncherOpen(true)
        Task { @MainActor [weak self] in
            self?.store.prewarmIconsIfNeeded()
        }

        panel.contentView?.layoutSubtreeIfNeeded()

        let accessibilityReduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let batteryReduceAnimations = PowerStateMonitor.shared.effectiveProfile.reduceAnimations
        let simplifyBackdrop = PowerStateMonitor.shared.effectiveProfile.simplifyGlassBackdrop
            || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency

        if accessibilityReduceMotion {
            frameAnimator.cancel(invokeCompletion: false)
            alphaAnimator.cancel(invokeCompletion: false)
            setZoomRasterization(false, on: panel)
            applyVisualState(alpha: 1.0, scale: 1.0, on: panel)
            orderPanelOnShow(panel, mode: mode, forSettingsPreview: isPreview, deferKeyFocus: false)
            installOutsideClickMonitorIfNeeded()
            onPresentationStateChanged()
            return
        }

        if batteryReduceAnimations {
            frameAnimator.cancel(invokeCompletion: false)
            alphaAnimator.cancel(invokeCompletion: false)
            setZoomRasterization(false, on: panel)
            if simplifyBackdrop {
                let startOpacity: Float = panel.isVisible
                    ? (panel.contentView?.layer?.presentation()?.opacity ?? panel.contentView?.layer?.opacity ?? 1.0)
                    : 0.0
                panel.alphaValue = 1.0
                applyLayerScale(1.0, on: panel)
                if let containerLayer = panel.contentView?.layer {
                    containerLayer.removeAnimation(forKey: Self.opacityAnimationKey)
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    containerLayer.opacity = startOpacity
                    CATransaction.commit()
                }
                orderPanelOnShow(panel, mode: mode, forSettingsPreview: isPreview, deferKeyFocus: false)
                installOutsideClickMonitorIfNeeded()
                onPresentationStateChanged()
                if let containerLayer = panel.contentView?.layer {
                    let anim = CABasicAnimation(keyPath: "opacity")
                    anim.fromValue = NSNumber(value: startOpacity)
                    anim.toValue = NSNumber(value: Float(1.0))
                    anim.duration = 0.14
                    anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    anim.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    containerLayer.opacity = 1.0
                    CATransaction.commit()
                    containerLayer.add(anim, forKey: Self.opacityAnimationKey)
                }
                return
            }

            let startAlpha: CGFloat = panel.isVisible ? panel.alphaValue : 0.0
            applyVisualState(alpha: startAlpha, scale: 1.0, on: panel)
            orderPanelOnShow(panel, mode: mode, forSettingsPreview: isPreview, deferKeyFocus: false)
            installOutsideClickMonitorIfNeeded()
            onPresentationStateChanged()
            alphaAnimator.animate(
                window: panel,
                from: startAlpha,
                to: 1.0,
                duration: 0.14,
                easeIn: false,
                completion: { [weak self] in
                    guard let self, self.animationToken == token, !self.isAnimatingOut, let panel = self.panel else { return }
                    self.applyVisualState(alpha: 1.0, scale: 1.0, on: panel)
                    if panel.hasShadow { panel.invalidateShadow() }
                }
            )
            return
        }

        if wasHiddenOrAnimatingOut {
            let startAlpha: CGFloat = panel.isVisible ? panel.alphaValue : 0.0
            let edgeScale = Self.closedEdgeScale(for: mode)
            let startScale: CGFloat = panel.isVisible ? currentVisualScale : edgeScale

            alphaAnimator.cancel(invokeCompletion: false)
            setZoomRasterization(true, on: panel)
            panel.hasShadow = false
            applyVisualState(alpha: startAlpha, scale: startScale, on: panel)
            orderPanelOnShow(panel, mode: mode, forSettingsPreview: isPreview, deferKeyFocus: false)
            installOutsideClickMonitorIfNeeded()
            startPerfDisplayLinkIfEnabled()
            onPresentationStateChanged()

            alphaAnimator.animate(
                window: panel,
                from: startAlpha,
                to: 1.0,
                duration: 0.18,
                easeIn: false,
                onProgress: { [weak self, weak panel] eased in
                    guard let self, let panel, self.animationToken == token, !self.isAnimatingOut else { return }
                    let scale = startScale + (1.0 - startScale) * eased
                    self.applyLayerScale(scale, on: panel)
                }
            ) { [weak self] in
                guard let self, self.animationToken == token, !self.isAnimatingOut, let panel = self.panel else { return }
                self.setZoomRasterization(false, on: panel)
                self.applyVisualState(alpha: 1.0, scale: 1.0, on: panel)
                self.syncPanelSurfaceProperties(for: mode, on: panel)
                if panel.hasShadow { panel.invalidateShadow() }
            }
        } else {
            alphaAnimator.cancel(invokeCompletion: false)
            setZoomRasterization(false, on: panel)
            applyVisualState(alpha: 1.0, scale: 1.0, on: panel)
            orderPanelOnShow(panel, mode: mode, forSettingsPreview: isPreview, deferKeyFocus: false)
            installOutsideClickMonitorIfNeeded()
            onPresentationStateChanged()
        }
    }

    func hide(restorePreviousApp: Bool = true) {
        snapGuideOverlay.hideImmediately(animated: false)
        frameAnimator.cancel(invokeCompletion: false)
        alphaAnimator.cancel(invokeCompletion: false)
        pinchWatchdogTask?.cancel()
        pinchWatchdogTask = nil
        panel?.cancelBatterySaverScrollThrottle()
        removeOutsideClickMonitor()
        refreshBooster.stop()
        isUserDraggingWindow = false
        isSnappingToCenter = false
        isApplyingDynamicHeight = false
        isSettingsPreviewActive = false
        activeInteractivePinch = nil
        lastInteractivePinchProgress = 0
        lastInteractivePinchVelocity = 0
        armedSnapTargetFrame = nil

        guard let panel else {
            store.isVisible = false
            gestureEngine.setLauncherOpen(false)
            return
        }

        if !panel.isVisible && !isAnimatingOut {
            store.isVisible = false
            gestureEngine.setLauncherOpen(false)
            return
        }

        let wasAlreadyAnimatingOut = isAnimatingOut
        if !wasAlreadyAnimatingOut {
            saveFloatingFrameIfNeeded(includeHeightWhenDynamic: false)
        }
        panel.ignoresMouseEvents = true
        store.isVisible = false
        gestureEngine.setLauncherOpen(false)

        let appToRestore = restorePreviousApp ? previousFrontmostApp : nil
        previousFrontmostApp = nil

        let token = UUID()
        animationToken = token

        scheduleIdleMemoryTrim()

        let accessibilityReduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let batteryReduceAnimations = PowerStateMonitor.shared.effectiveProfile.reduceAnimations
        let simplifyBackdrop = PowerStateMonitor.shared.effectiveProfile.simplifyGlassBackdrop
            || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        if accessibilityReduceMotion {
            finishOrderOut(panel: panel, restoreApp: appToRestore)
            return
        }

        isAnimatingOut = true
        if batteryReduceAnimations && simplifyBackdrop {
            let startOpacity: Float = panel.contentView?.layer?.presentation()?.opacity
                ?? panel.contentView?.layer?.opacity
                ?? Float(panel.alphaValue)
            if let containerLayer = panel.contentView?.layer {
                containerLayer.removeAnimation(forKey: Self.opacityAnimationKey)
                let anim = CABasicAnimation(keyPath: "opacity")
                anim.fromValue = NSNumber(value: startOpacity)
                anim.toValue = NSNumber(value: Float(0.0))
                anim.duration = 0.12
                anim.timingFunction = CAMediaTimingFunction(name: .easeIn)
                anim.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                containerLayer.opacity = 0.0
                CATransaction.commit()
                containerLayer.add(anim, forKey: Self.opacityAnimationKey)
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(125))
                guard let self, self.animationToken == token, let panel = self.panel else { return }
                self.finishOrderOut(panel: panel, restoreApp: appToRestore)
            }
            return
        }

        let mode = currentPresentationMode
        let startAlpha = panel.alphaValue
        let startScale = currentVisualScale
        let targetScale: CGFloat = batteryReduceAnimations ? 1.0 : Self.closedEdgeScale(for: mode)
        let duration: CFTimeInterval = batteryReduceAnimations ? 0.14 : 0.14
        if !batteryReduceAnimations {
            setZoomRasterization(true, on: panel)
        }
        panel.hasShadow = false

        alphaAnimator.animate(
            window: panel,
            from: startAlpha,
            to: 0.0,
            duration: duration,
            easeIn: true,
            onProgress: { [weak self, weak panel] eased in
                guard let self, let panel, self.animationToken == token, self.isAnimatingOut else { return }
                if !batteryReduceAnimations {
                    let scale = startScale + (targetScale - startScale) * eased
                    self.applyLayerScale(scale, on: panel)
                }
            }
        ) { [weak self] in
            guard let self, self.animationToken == token, let panel = self.panel else { return }
            self.finishOrderOut(panel: panel, restoreApp: appToRestore)
        }
    }

    func updateInteractivePinch(progress: Double) {
        guard isPanelVisible, let panel else { return }
        let clamped = min(max(progress, 0.0), 1.0)
        let mode = currentPresentationMode
        let alpha = CGFloat(1.0 - clamped * 0.25)
        let scale = Self.openScale(for: CGFloat(1.0 - clamped * 0.45), mode: mode)
        alphaAnimator.cancel(invokeCompletion: false)
        setZoomRasterization(true, on: panel)
        applyVisualState(alpha: alpha, scale: scale, on: panel)
    }

    func handleInteractivePinch(phase: InteractivePinchPhase) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            || PowerStateMonitor.shared.effectiveProfile.reduceAnimations

        switch phase {
        case .changed(let direction, let progress, let velocity):
            let clamped = CGFloat(min(max(progress, 0.0), 1.0))
            lastInteractivePinchProgress = Double(clamped)
            lastInteractivePinchVelocity = velocity
            scheduleInteractivePinchWatchdog()

            switch direction {
            case .opening:
                if activeInteractivePinch != .opening {
                    guard !isPanelVisible || isAnimatingOut else { return }
                    idleMemoryTrimTask?.cancel()
                    idleMemoryTrimTask = nil
                    frameAnimator.cancel(invokeCompletion: false)
                    alphaAnimator.cancel(invokeCompletion: false)
                    isSettingsPreviewActive = false
                    isAnimatingOut = false
                    activeInteractivePinch = .opening
                    onPresentationStateChanged()

                    if let frontApp = NSWorkspace.shared.frontmostApplication,
                       frontApp.bundleIdentifier != Bundle.main.bundleIdentifier {
                        previousFrontmostApp = frontApp
                    }

                    ensurePanelCreated()
                    guard let panel else { return }

                    let targetScreen = screenContainingMouseCursor() ?? NSScreen.main ?? NSScreen.screens.first
                    if NSScreen.screens.count > 1 || store.spaces.count > 1 {
                        let key = displayKey(for: targetScreen)
                        let hasExternal = NSScreen.screens.count > 1 || (targetScreen != nil && !isBuiltInDisplay(targetScreen))
                        store.evaluateAutoSwitchSpace(hasExternalDisplay: hasExternal, activeDisplayKey: key)
                    }

                    let mode = effectivePresentationMode(for: targetScreen)
                    let expectedFrame: NSRect = switch mode {
                    case .floating:
                        resolvedFloatingFrame(on: targetScreen)
                    case .fullscreen:
                        targetScreen?.frame ?? NSRect(origin: .zero, size: defaultFloatingSize)
                    }
                    if appliedPresentationMode != mode || panel.frame != expectedFrame {
                        applyPresentationConfiguration(for: targetScreen, animateFrame: false)
                    }
                    applyGlassAppearance()
                    glassContainer?.setBackdropActive(true)
                    syncPanelSurfaceProperties(for: mode, on: panel)
                    panel.hasShadow = false

                    gestureEngine.setLauncherOpen(false)
                    Task { @MainActor [weak self] in
                        self?.store.prewarmIconsIfNeeded()
                    }

                    setZoomRasterization(false, on: panel)
                    let visualAlpha = CGFloat(min(1.0, max(0.0, pow(Double(clamped), 0.85))))
                    let initialScale = reduceMotion ? 1.0 : Self.openScale(for: clamped, mode: mode)
                    applyVisualState(alpha: visualAlpha, scale: initialScale, on: panel)
                    orderPanelOnShow(panel, mode: mode, forSettingsPreview: false, deferKeyFocus: true)
                    startPerfDisplayLinkIfEnabled()
                }

                guard let panel else { return }
                let mode = currentPresentationMode
                let visualAlpha = CGFloat(min(1.0, max(0.0, pow(Double(clamped), 0.85))))
                let scale = reduceMotion ? 1.0 : Self.openScale(for: clamped, mode: mode)
                applyVisualState(alpha: visualAlpha, scale: scale, on: panel)

            case .closing:
                guard let panel, panel.isVisible else { return }
                if activeInteractivePinch != .closing {
                    frameAnimator.cancel(invokeCompletion: false)
                    alphaAnimator.cancel(invokeCompletion: false)
                    isAnimatingOut = false
                    activeInteractivePinch = .closing
                    // Keep mouse/scroll events trapped inside the panel until close commits so background apps never scroll.
                    panel.ignoresMouseEvents = false
                    panel.hasShadow = false
                    setZoomRasterization(false, on: panel)
                }
                let openProgress = 1.0 - clamped
                let visualAlpha = CGFloat(min(1.0, max(0.0, pow(Double(openProgress), 0.85))))
                let mode = currentPresentationMode
                let scale = reduceMotion ? 1.0 : Self.openScale(for: openProgress, mode: mode)
                applyVisualState(alpha: visualAlpha, scale: scale, on: panel)
            }

        case .ended(let direction, let completed, _):
            pinchWatchdogTask?.cancel()
            pinchWatchdogTask = nil
            let wasInteractiveDirection = activeInteractivePinch
            let capturedVelocity = lastInteractivePinchVelocity
            activeInteractivePinch = nil
            lastInteractivePinchProgress = 0
            lastInteractivePinchVelocity = 0

            let shouldRemainOpen = (direction == .opening && completed) || (direction == .closing && !completed)

            if direction == .opening && completed && (panel == nil || (panel?.isVisible == false && wasInteractiveDirection == nil)) {
                show(forSettingsPreview: false)
                return
            }

            guard let panel else {
                if !shouldRemainOpen {
                    store.isVisible = false
                    gestureEngine.setLauncherOpen(false)
                    removeOutsideClickMonitor()
                }
                return
            }

            if direction == .opening && !completed && !panel.isVisible {
                store.isVisible = false
                gestureEngine.setLauncherOpen(false)
                removeOutsideClickMonitor()
                return
            }

            let mode = currentPresentationMode
            let token = UUID()
            animationToken = token

            if shouldRemainOpen {
                isAnimatingOut = false
                lastShowUptime = ProcessInfo.processInfo.systemUptime
                glassContainer?.setBackdropActive(true)
                store.isVisible = true
                gestureEngine.setLauncherOpen(true)
                panel.ignoresMouseEvents = false

                if !isSettingsPreviewActive,
                   let settingsWin = settingsWindowProvider(),
                   settingsWin.level != .normal {
                    settingsWin.level = .normal
                }
                NSApp.activate()
                panel.orderFrontRegardless()
                panel.makeKeyAndOrderFront(nil)
                panel.makeKey()
                installOutsideClickMonitorIfNeeded()

                let startAlpha = panel.alphaValue
                let startScale = currentVisualScale
                if reduceMotion {
                    setZoomRasterization(false, on: panel)
                    applyVisualState(alpha: 1.0, scale: 1.0, on: panel)
                    syncPanelSurfaceProperties(for: mode, on: panel)
                    if panel.hasShadow { panel.invalidateShadow() }
                    onPresentationStateChanged()
                    return
                }

                let velocityBoost = min(0.06, abs(capturedVelocity) * 0.012)
                let duration = max(0.06, 0.17 * Double(max(0.0, 1.0 - startAlpha)) - velocityBoost)
                setZoomRasterization(true, on: panel)
                alphaAnimator.animate(
                    window: panel,
                    from: startAlpha,
                    to: 1.0,
                    duration: duration,
                    easeIn: false,
                    onProgress: { [weak self, weak panel] eased in
                        guard let self, let panel, self.animationToken == token, !self.isAnimatingOut else { return }
                        let scale = startScale + (1.0 - startScale) * eased
                        self.applyLayerScale(scale, on: panel)
                    }
                ) { [weak self] in
                    guard let self, self.animationToken == token, !self.isAnimatingOut, let panel = self.panel else { return }
                    self.setZoomRasterization(false, on: panel)
                    self.applyVisualState(alpha: 1.0, scale: 1.0, on: panel)
                    self.syncPanelSurfaceProperties(for: mode, on: panel)
                    if panel.hasShadow { panel.invalidateShadow() }
                    self.onPresentationStateChanged()
                }
            } else {
                isAnimatingOut = true
                isSettingsPreviewActive = false
                panel.ignoresMouseEvents = true
                store.isVisible = false
                gestureEngine.setLauncherOpen(false)

                let shouldRestoreApp = (direction == .closing && completed)
                if shouldRestoreApp {
                    saveFloatingFrameIfNeeded(includeHeightWhenDynamic: false)
                }
                let appToRestore = shouldRestoreApp ? previousFrontmostApp : nil
                if shouldRestoreApp {
                    previousFrontmostApp = nil
                }
                scheduleIdleMemoryTrim()

                if reduceMotion {
                    finishOrderOut(panel: panel, restoreApp: appToRestore)
                    return
                }

                let startAlpha = panel.alphaValue
                let startScale = currentVisualScale
                let targetScale = Self.closedEdgeScale(for: mode)
                let velocityBoost = min(0.05, abs(capturedVelocity) * 0.012)
                let duration = max(0.06, 0.14 * Double(max(0.0, startAlpha)) - velocityBoost)
                setZoomRasterization(true, on: panel)
                alphaAnimator.animate(
                    window: panel,
                    from: startAlpha,
                    to: 0.0,
                    duration: duration,
                    easeIn: true,
                    onProgress: { [weak self, weak panel] eased in
                        guard let self, let panel, self.animationToken == token, self.isAnimatingOut else { return }
                        let scale = startScale + (targetScale - startScale) * eased
                        self.applyLayerScale(scale, on: panel)
                    }
                ) { [weak self] in
                    guard let self, self.animationToken == token, let panel = self.panel else { return }
                    self.finishOrderOut(panel: panel, restoreApp: appToRestore)
                }
            }
        }
    }

    /// Re-applies only Glass appearance settings without triggering window movement or resizing.
    func reapplyGlassAppearanceOnly() {
        guard panel != nil else { return }
        applyGlassAppearance()
    }

    func effectivePresentationMode(for screen: NSScreen?) -> PresentationMode {
        let key = displayKey(for: screen)
        return store.preferences.displayProfiles[key]?.presentationModeOverride
            ?? store.preferences.presentationMode
    }

    func reapplyAppearanceAndMode() {
        guard panel != nil else { return }
        applyGlassAppearance()
        let desiredMode = effectivePresentationMode(for: panel?.screen ?? screenContainingMouseCursor())
        if appliedPresentationMode != desiredMode {
            transitionPresentationMode(to: desiredMode, animated: true)
        }
    }

    func transitionPresentationMode(
        to mode: PresentationMode,
        on preferredScreen: NSScreen? = nil,
        animated: Bool
    ) {
        guard let panel else { return }

        // Save the floating frame before transitioning out of floating mode!
        if appliedPresentationMode == .floating && mode == .fullscreen && isPanelVisible {
            saveFloatingFrameIfNeeded(includeHeightWhenDynamic: false)
        }

        snapGuideOverlay.hideImmediately(animated: false)
        frameAnimator.cancel(invokeCompletion: false)
        dynamicBaseFloatingFrame = nil
        isApplyingDynamicHeight = false
        isUserDraggingWindow = false
        armedSnapTargetFrame = nil

        let token = UUID()
        modeAnimationToken = token

        // Keep styleMask and ephemeral collection behavior stable so AppKit never tears/shifts frames mid-transition.
        if panel.styleMask != Self.launcherStyleMask {
            panel.styleMask = Self.launcherStyleMask
        }
        panel.collectionBehavior = Self.launcherCollectionBehavior
        panel.isExcludedFromWindowsMenu = true

        appliedPresentationMode = mode
        applyWindowLevel(for: mode)
        if isPanelVisible,
           isSettingsPreviewActive,
           mode == .floating,
           let settingsWin = settingsWindowProvider(),
           settingsWin.isVisible {
            panel.order(.below, relativeTo: settingsWin.windowNumber)
        }
        syncPanelSurfaceProperties(for: mode, on: panel)
        panel.minSize = mode == .floating ? minFloatingSize : NSSize(width: 320, height: 240)

        let targetScreen = preferredScreen ?? panel.screen ?? screenContainingMouseCursor() ?? NSScreen.main ?? NSScreen.screens.first
        let targetFrame: NSRect
        switch mode {
        case .floating:
            targetFrame = resolvedFloatingFrame(on: targetScreen)
        case .fullscreen:
            targetFrame = targetScreen?.frame ?? NSRect(origin: .zero, size: defaultFloatingSize)
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            || PowerStateMonitor.shared.effectiveProfile.reduceAnimations
        isTransitioningMode = true
        panel.setFrame(targetFrame, display: true)
        isTransitioningMode = false
        glassContainer?.configure(
            appearance: store.preferences.appearance,
            isFullscreen: mode == .fullscreen,
            screen: targetScreen,
            simplifyBackdrop: PowerStateMonitor.shared.effectiveProfile.simplifyGlassBackdrop
        )

        if !animated || !isPanelVisible || reduceMotion {
            applyLayerScale(1.0, on: panel)
            if panel.hasShadow { panel.invalidateShadow() }
            onPresentationStateChanged()
            return
        }

        // Single-clock GPU 120Hz scale + WindowServer alpha transition avoids blur ghosting and reallocation stutters.
        let fromScale: CGFloat = (mode == .fullscreen) ? 0.94 : 0.95
        let fromAlpha: CGFloat = (mode == .fullscreen) ? 0.72 : 0.78
        alphaAnimator.cancel(invokeCompletion: false)
        applyVisualState(alpha: fromAlpha, scale: fromScale, on: panel)
        onPresentationStateChanged()

        alphaAnimator.animate(
            window: panel,
            from: fromAlpha,
            to: 1.0,
            duration: 0.21,
            easeIn: false,
            onProgress: { [weak self, weak panel] eased in
                guard let self, let panel, self.modeAnimationToken == token, !self.isAnimatingOut else { return }
                let scale = fromScale + (1.0 - fromScale) * eased
                self.applyLayerScale(scale, on: panel)
            }
        ) { [weak self] in
            guard let self, self.modeAnimationToken == token, let panel = self.panel else { return }
            self.applyVisualState(alpha: 1.0, scale: 1.0, on: panel)
            if self.isSettingsPreviewActive,
               mode == .floating,
               let settingsWin = self.settingsWindowProvider(),
               settingsWin.isVisible {
                panel.order(.below, relativeTo: settingsWin.windowNumber)
            }
            if panel.hasShadow { panel.invalidateShadow() }
            self.onPresentationStateChanged()
        }
    }

    func handleSettingsDidClose() {
        isSettingsPreviewActive = false
        guard isPanelVisible else { return }
        applyWindowLevel(for: currentPresentationMode)
        restoreFocusIfVisible()
    }

    func flushFloatingFrameBeforeTerminate() {
        guard isPanelVisible, appliedPresentationMode == .floating else { return }
        saveFloatingFrameIfNeeded(includeHeightWhenDynamic: false)
    }

    func updateIdleMemoryTrimSchedule() {
        guard !isPanelVisible else { return }
        scheduleIdleMemoryTrim()
    }

    func centerFloatingWindow(animated: Bool = true, preferredScreen: NSScreen? = nil) {
        guard store.preferences.presentationMode == .floating else { return }
        let targetScreen = preferredScreen ?? panel?.screen ?? screenContainingMouseCursor() ?? NSScreen.main ?? NSScreen.screens.first
        guard let targetScreen else { return }

        if isPanelVisible, let panel {
            let centeredOrigin = FloatingWindowSnapper.centeredOrigin(
                for: panel.frame.size,
                in: targetScreen.visibleFrame
            )
            let targetFrame = NSRect(origin: centeredOrigin, size: panel.frame.size)
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                || PowerStateMonitor.shared.effectiveProfile.reduceAnimations

            armedSnapTargetFrame = nil
            isSnappingToCenter = true
            refreshBooster.boost(for: 0.35, on: panel)

            HapticFeedback.perform(
                .alignment,
                enabled: store.preferences.appearance.hapticFeedbackEnabled && !PowerStateMonitor.shared.effectiveProfile.disableHaptics
            )
            snapGuideOverlay.hideImmediately(animated: false)
            store.showTransientUndoToast("Window centered")

            if animated && !reduceMotion {
                frameAnimator.animate(window: panel, to: targetFrame, duration: 0.20) { [weak self] in
                    guard let self else { return }
                    self.isSnappingToCenter = false
                    self.saveFloatingFrameIfNeeded(includeHeightWhenDynamic: false)
                }
            } else {
                frameAnimator.cancel(invokeCompletion: false)
                panel.setFrameOrigin(targetFrame.origin)
                isSnappingToCenter = false
                saveFloatingFrameIfNeeded(includeHeightWhenDynamic: false)
            }
        } else {
            let resolved = resolvedFloatingFrame(on: targetScreen)
            let centeredOrigin = FloatingWindowSnapper.centeredOrigin(
                for: resolved.size,
                in: targetScreen.visibleFrame
            )
            let centeredFrame = NSRect(origin: centeredOrigin, size: resolved.size)
            store.saveFloatingFrameQuietly(CodableRect(centeredFrame), forDisplayKey: displayKey(for: targetScreen))
        }
    }

    func handleFloatingDragBegan() {
        isUserDraggingWindow = true
        armedSnapTargetFrame = nil
        frameAnimator.cancel(invokeCompletion: false)
        isSnappingToCenter = false
        refreshBooster.boost(for: 0.50, on: panel)
    }

    func handleFloatingDragMoved(proposedOrigin: NSPoint, cursorLocation: NSPoint) {
        guard appliedPresentationMode == .floating,
              isPanelVisible,
              let panel else { return }

        refreshBooster.boost(for: 0.35, on: panel)

        guard let screen = screenContaining(point: cursorLocation) ?? panel.screen ?? NSScreen.main else {
            return
        }

        let evaluation = FloatingWindowSnapper.evaluateSnapZone(
            frame: NSRect(origin: proposedOrigin, size: panel.frame.size),
            cursorLocation: cursorLocation,
            visibleFrame: screen.visibleFrame,
            wasArmed: armedSnapTargetFrame != nil,
            enabled: store.preferences.snapFloatingToCenter,
            bypassModifierHeld: NSEvent.modifierFlags.contains(.option)
        )

        if evaluation.isArmed {
            if armedSnapTargetFrame == nil {
                HapticFeedback.perform(
                    .alignment,
                    enabled: store.preferences.appearance.hapticFeedbackEnabled && !PowerStateMonitor.shared.effectiveProfile.disableHaptics
                )
            }
            armedSnapTargetFrame = evaluation.targetFrame
            snapGuideOverlay.showPreview(
                targetFrame: evaluation.targetFrame,
                cornerRadius: CGFloat(store.preferences.appearance.windowCornerRadius),
                relativeTo: panel
            )
        } else if armedSnapTargetFrame != nil {
            armedSnapTargetFrame = nil
            snapGuideOverlay.hideImmediately(animated: true)
        }
    }

    func handleFloatingDragEnded(finalOrigin: NSPoint, cursorLocation: NSPoint) {
        isUserDraggingWindow = false
        guard appliedPresentationMode == .floating,
              isPanelVisible,
              let panel else {
            armedSnapTargetFrame = nil
            snapGuideOverlay.hideImmediately(animated: true)
            return
        }

        let bypassSnap = NSEvent.modifierFlags.contains(.option)
        let screen = screenContaining(point: cursorLocation) ?? panel.screen ?? NSScreen.main
        var targetFrame = armedSnapTargetFrame

        if targetFrame == nil, let screen {
            let evaluation = FloatingWindowSnapper.evaluateSnapZone(
                frame: NSRect(origin: finalOrigin, size: panel.frame.size),
                cursorLocation: cursorLocation,
                visibleFrame: screen.visibleFrame,
                wasArmed: false,
                enabled: store.preferences.snapFloatingToCenter,
                bypassModifierHeld: bypassSnap
            )
            if evaluation.isArmed {
                targetFrame = evaluation.targetFrame
            }
        }

        if bypassSnap || !store.preferences.snapFloatingToCenter {
            targetFrame = nil
        }

        armedSnapTargetFrame = nil
        snapGuideOverlay.hideImmediately(animated: true)

        if let targetFrame {
            isSnappingToCenter = true
            refreshBooster.boost(for: 0.40, on: panel)
            HapticFeedback.perform(
                .alignment,
                enabled: store.preferences.appearance.hapticFeedbackEnabled && !PowerStateMonitor.shared.effectiveProfile.disableHaptics
            )
            frameAnimator.animate(window: panel, to: targetFrame, duration: 0.19) { [weak self] in
                guard let self else { return }
                self.isSnappingToCenter = false
                self.saveFloatingFrameIfNeeded(includeHeightWhenDynamic: false)
            }
            return
        }

        saveFloatingFrameIfNeeded(includeHeightWhenDynamic: false)
    }

    func updateDynamicFloatingHeight(itemCount: Int, columns: Int) {
        currentComputedColumns = max(1, columns)
        guard appliedPresentationMode == .floating,
              store.preferences.presentationMode == .floating,
              !isTransitioningMode,
              !isSnappingToCenter,
              !isUserDraggingWindow,
              isPanelVisible,
              let panel else {
            return
        }

        let isSearchActive = !store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let shouldCompact = Self.shouldApplyDynamicSearchHeight(
            isSearchActive: isSearchActive,
            preferenceEnabled: store.preferences.floatingDynamicAutoHeight
        )
        let screenVisible = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        guard shouldCompact else {
            guard let baseFrame = dynamicBaseFloatingFrame else { return }
            dynamicBaseFloatingFrame = nil
            let targetHeight = min(max(baseFrame.height, minFloatingSize.height), screenVisible.height - 8)
            var restoredFrame = panel.frame
            if abs(restoredFrame.height - targetHeight) > 2 {
                let maxY = min(panel.frame.maxY, screenVisible.maxY)
                let originY = max(screenVisible.minY, maxY - targetHeight)
                restoredFrame.origin.y = originY
                restoredFrame.size.height = targetHeight
                isApplyingDynamicHeight = true
                frameAnimator.animate(window: panel, to: restoredFrame, duration: 0.20) { [weak self] in
                    self?.isApplyingDynamicHeight = false
                }
            }
            return
        }

        if dynamicBaseFloatingFrame == nil {
            let savedHeight = resolvedFloatingFrame(on: panel.screen).height
            var captured = panel.frame
            captured.size.height = max(captured.height, savedHeight)
            dynamicBaseFloatingFrame = captured
        }

        let baseHeight = dynamicBaseFloatingFrame?.height ?? resolvedFloatingFrame(on: panel.screen).height
        let rows = max(1, Int(ceil(Double(max(1, itemCount)) / Double(currentComputedColumns))))
        let tileHeight = store.preferences.iconSize + 32 + (store.preferences.showLabels ? Double(store.preferences.labelLineLimit * 15) : 0)
        let chromeHeight: Double = 96
        let desiredHeight = CGFloat(chromeHeight + Double(rows) * (tileHeight + store.preferences.appearance.gridSpacing))
        let clampedHeight = min(max(desiredHeight, minFloatingSize.height), min(baseHeight, screenVisible.height - 8))

        if abs(panel.frame.height - clampedHeight) > 4 {
            let maxY = min(panel.frame.maxY, screenVisible.maxY)
            var nextFrame = panel.frame
            nextFrame.origin.y = max(screenVisible.minY, maxY - clampedHeight)
            nextFrame.size.height = clampedHeight
            isApplyingDynamicHeight = true
            frameAnimator.animate(window: panel, to: nextFrame, duration: 0.18) { [weak self] in
                self?.isApplyingDynamicHeight = false
            }
        }
    }

    func performWithSuppressedResignDismiss(_ work: () -> Void) {
        suppressResignDismiss = true
        work()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(160))
            self?.suppressResignDismiss = false
        }
    }

    private func scheduleInteractivePinchWatchdog() {
        pinchWatchdogTask?.cancel()
        pinchWatchdogTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled,
                  let self,
                  let dir = self.activeInteractivePinch else {
                return
            }
            let commit = Self.shouldCommitInteractivePinch(
                progress: self.lastInteractivePinchProgress,
                velocity: self.lastInteractivePinchVelocity
            )
            self.gestureEngine.resetActiveGesture()
            self.handleInteractivePinch(
                phase: .ended(direction: dir, completed: commit, progress: self.lastInteractivePinchProgress)
            )
        }
    }

    private func installOutsideClickMonitorIfNeeded() {
        guard outsideClickMonitorBox.token == nil else { return }
        outsideClickMonitorBox.token = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleGlobalOutsideClick()
            }
        }
    }

    private func removeOutsideClickMonitor() {
        if let token = outsideClickMonitorBox.token {
            NSEvent.removeMonitor(token)
            outsideClickMonitorBox.token = nil
        }
    }

    private var canAutoDismissOnOutsideInteraction: Bool {
        !suppressResignDismiss
            && activeInteractivePinch == nil
            && !isSettingsPreviewActive
            && ProcessInfo.processInfo.systemUptime - lastShowUptime >= 0.15
            && store.preferences.autoDismissOnClickOutside
            && store.inspectingApp == nil
            && store.customizingApp == nil
            && store.customizingFolderID == nil
            && store.customizingSmartFolderID == nil
            && store.quickActionsApp == nil
            && store.pendingTrashApp == nil
            && !store.showEmptyTrashConfirm
            && !store.showPinItemSheet
            && !store.showSmartFolderSheet
            && !store.showWhatsNewSheet
            && isPanelVisible
    }

    private func handleGlobalOutsideClick() {
        guard canAutoDismissOnOutsideInteraction, let panel else { return }
        let clickPt = NSEvent.mouseLocation
        if panel.frame.contains(clickPt) {
            return
        }
        if let settingsWin = settingsWindowProvider(), settingsWin.isVisible, settingsWin.frame.contains(clickPt) {
            return
        }
        for win in NSApp.windows where win !== panel && win.isVisible && win.frame.contains(clickPt) {
            if win.sheetParent != nil || win.parent === panel || WindowLevelPolicy.isAuxiliaryPanel(win) {
                return
            }
        }
        lastResignAutoDismissUptime = ProcessInfo.processInfo.systemUptime
        hide(restorePreviousApp: false)
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        let keyWin = NSApp.keyWindow
        let settingsWin = settingsWindowProvider()
        if let keyWin,
           keyWin === settingsWin
            || keyWin.sheetParent != nil
            || keyWin.parent === panel
            || WindowLevelPolicy.isAuxiliaryPanel(keyWin) {
            return
        }

        guard canAutoDismissOnOutsideInteraction else {
            return
        }
        lastResignAutoDismissUptime = ProcessInfo.processInfo.systemUptime
        hide(restorePreviousApp: false)
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        if currentPresentationMode == .fullscreen && !isTransitioningMode {
            return sender.frame.size
        }
        return frameSize
    }

    func windowDidResize(_ notification: Notification) {
        guard appliedPresentationMode == .floating,
              !isTransitioningMode,
              !isSnappingToCenter,
              !isApplyingDynamicHeight,
              !frameAnimator.isAnimating,
              !isAnimatingOut,
              isPanelVisible else { return }
        saveFloatingFrameIfNeeded(includeHeightWhenDynamic: false)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard appliedPresentationMode == .floating,
              !isTransitioningMode,
              !isApplyingDynamicHeight,
              !frameAnimator.isAnimating,
              isPanelVisible else { return }
        dynamicBaseFloatingFrame = nil
        saveFloatingFrameIfNeeded(includeHeightWhenDynamic: true)
    }

    func windowDidMove(_ notification: Notification) {
        guard appliedPresentationMode == .floating,
              !isTransitioningMode,
              !isSnappingToCenter,
              !isApplyingDynamicHeight,
              !frameAnimator.isAnimating,
              !isAnimatingOut,
              !isUserDraggingWindow,
              isPanelVisible else { return }

        saveFloatingFrameIfNeeded(includeHeightWhenDynamic: false)
    }

    // MARK: - Private Setup

    private func orderPanelOnShow(
        _ panel: LauncherPanel,
        mode: PresentationMode,
        forSettingsPreview: Bool,
        deferKeyFocus: Bool
    ) {
        panel.ignoresMouseEvents = deferKeyFocus
        panel.collectionBehavior = Self.launcherCollectionBehavior
        panel.isExcludedFromWindowsMenu = true
        applyWindowLevel(for: mode)
        if !forSettingsPreview,
           let settingsWin = settingsWindowProvider(),
           settingsWin.level != .normal {
            settingsWin.level = .normal
        }
        if forSettingsPreview,
           let settingsWin = settingsWindowProvider(),
           settingsWin.isVisible {
            onPresentationStateChanged()
            panel.order(.below, relativeTo: settingsWin.windowNumber)
        } else if deferKeyFocus {
            panel.orderFrontRegardless()
        } else {
            NSApp.activate()
            panel.orderFrontRegardless()
            panel.makeKeyAndOrderFront(nil)
            panel.makeKey()
        }
    }

    private func finishOrderOut(panel: LauncherPanel, restoreApp: NSRunningApplication?) {
        isAnimatingOut = false
        pinchWatchdogTask?.cancel()
        pinchWatchdogTask = nil
        panel.cancelBatterySaverScrollThrottle()
        removeOutsideClickMonitor()
        dynamicBaseFloatingFrame = nil
        stopPerfDisplayLinkAndFlush()
        setZoomRasterization(false, on: panel)
        if let containerLayer = panel.contentView?.layer {
            containerLayer.removeAnimation(forKey: Self.opacityAnimationKey)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            containerLayer.opacity = 1.0
            CATransaction.commit()
        }
        panel.alphaValue = 0.0
        panel.orderOut(nil)
        CATransaction.flush()
        applyLayerScale(1.0, on: panel)
        glassContainer?.setBackdropActive(false)
        store.resetTransientStateOnClose()
        onPresentationStateChanged()
        restoreApp?.activate()
    }

    private func applyVisualState(alpha: CGFloat, scale: CGFloat, on panel: LauncherPanel) {
        if let containerLayer = panel.contentView?.layer {
            containerLayer.removeAnimation(forKey: Self.opacityAnimationKey)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            containerLayer.opacity = 1.0
            CATransaction.commit()
        }
        panel.alphaValue = alpha
        applyLayerScale(scale, on: panel)
    }

    private func setZoomRasterization(_ enabled: Bool, on panel: LauncherPanel) {
        _ = enabled
        // Keep layer rasterization disabled during animated/interactive zooms to avoid synchronous Retina bitmap blit hitches.
        hostingView?.layer?.shouldRasterize = false
        panel.contentView?.layer?.shouldRasterize = false
    }

    private func applyLayerScale(_ scale: CGFloat, on panel: LauncherPanel) {
        currentVisualScale = scale
        let scaleIdentity = abs(scale - 1.0) < 0.0005
        let transform = scaleIdentity
            ? CATransform3DIdentity
            : centeredScaleTransform(scale: scale, size: panel.frame.size)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        // Always scale only hostingLayer so SkyLight never reallocates or re-blurs full-screen glass subtrees.
        if let hostingLayer = hostingView?.layer {
            hostingLayer.removeAnimation(forKey: Self.scaleAnimationKey)
            hostingLayer.anchorPoint = CGPoint(x: 0, y: 0)
            hostingLayer.position = .zero
            hostingLayer.transform = transform
        }

        if let containerLayer = panel.contentView?.layer {
            containerLayer.removeAnimation(forKey: Self.scaleAnimationKey)
            containerLayer.removeAnimation(forKey: Self.modeTransitionAnimationKey)
            containerLayer.anchorPoint = CGPoint(x: 0, y: 0)
            containerLayer.position = .zero
            containerLayer.transform = CATransform3DIdentity
        }

        CATransaction.commit()
    }

    private func syncPanelSurfaceProperties(for mode: PresentationMode, on panel: LauncherPanel) {
        let simplify = PowerStateMonitor.shared.effectiveProfile.simplifyGlassBackdrop
            || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        if simplify && mode == .fullscreen {
            let isDark = panel.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) != .aqua
            panel.hasShadow = false
            panel.isOpaque = true
            panel.backgroundColor = isDark ? NSColor(white: 0.09, alpha: 1.0) : NSColor(white: 0.95, alpha: 1.0)
        } else {
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = (mode == .floating && !simplify)
        }
    }

    private func applyWindowLevel(for mode: PresentationMode) {
        guard let panel else { return }
        let targetLevel = WindowLevelPolicy.resolvedLauncherLevel(mode: mode, settingsOpen: isSettingsPreviewActive)
        let shouldBeFloating = targetLevel.rawValue >= NSWindow.Level.floating.rawValue
        // Set isFloatingPanel BEFORE level so AppKit does not override .normal on an NSPanel.
        if panel.isFloatingPanel != shouldBeFloating {
            panel.isFloatingPanel = shouldBeFloating
        }
        if panel.level != targetLevel {
            panel.level = targetLevel
        }
    }

    private func resetTransform(on layer: CALayer?) {
        currentVisualScale = 1.0
        guard let layer else { return }
        layer.removeAnimation(forKey: Self.scaleAnimationKey)
        layer.removeAnimation(forKey: Self.opacityAnimationKey)
        layer.removeAnimation(forKey: Self.modeTransitionAnimationKey)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.anchorPoint = CGPoint(x: 0, y: 0)
        layer.position = .zero
        layer.transform = CATransform3DIdentity
        layer.opacity = 1.0
        CATransaction.commit()
    }

    private func startPerfDisplayLinkIfEnabled() {
        guard ProcessInfo.processInfo.environment["GLASSPAD_PERF_LOG"]?.isEmpty == false,
              perfDisplayLink == nil,
              let panel else {
            return
        }
        perfLastTimestamp = 0
        perfDeltasMs.removeAll(keepingCapacity: true)
        let link = panel.displayLink(target: self, selector: #selector(handlePerfDisplayLink(_:)))
        link.preferredFrameRateRange = Self.perfDisplayLinkRange
        link.add(to: .main, forMode: .common)
        perfDisplayLink = link
    }

    private func stopPerfDisplayLinkAndFlush() {
        if let link = perfDisplayLink {
            link.invalidate()
            perfDisplayLink = nil
        }
        guard let logPath = ProcessInfo.processInfo.environment["GLASSPAD_PERF_LOG"],
              !logPath.isEmpty,
              !perfDeltasMs.isEmpty else {
            return
        }
        let lines = perfDeltasMs.map { String(format: "%.3f", $0) }.joined(separator: "\n") + "\n"
        perfDeltasMs.removeAll(keepingCapacity: true)
        let url = URL(fileURLWithPath: logPath)
        if FileManager.default.fileExists(atPath: url.path),
           let handle = try? FileHandle(forWritingTo: url) {
            _ = try? handle.seekToEnd()
            if let data = lines.data(using: .utf8) {
                try? handle.write(contentsOf: data)
            }
            try? handle.close()
        } else {
            try? lines.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    @objc private func handlePerfDisplayLink(_ link: CADisplayLink) {
        let now = link.timestamp
        if perfLastTimestamp > 0 {
            let deltaMs = (now - perfLastTimestamp) * 1000.0
            if deltaMs > 0.5 && deltaMs < 500 {
                perfDeltasMs.append(deltaMs)
            }
        }
        perfLastTimestamp = now
    }

    private func scheduleIdleMemoryTrim() {
        idleMemoryTrimTask?.cancel()
        let trimSeconds = max(30, PowerStateMonitor.shared.effectiveProfile.memoryTrimSeconds)
        idleMemoryTrimTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(trimSeconds))
            guard !Task.isCancelled, let self, !self.isPanelVisible else { return }
            await self.store.trimIdleIconMemory()
        }
    }

    private func centeredScaleTransform(scale: CGFloat, size: CGSize) -> CATransform3D {
        let cx = size.width / 2.0
        let cy = size.height / 2.0
        var t = CATransform3DMakeTranslation(cx, cy, 0)
        t = CATransform3DScale(t, scale, scale, 1.0)
        t = CATransform3DTranslate(t, -cx, -cy, 0)
        return t
    }

    private func handleScreenParametersChanged() {
        let activeScreen = panel?.screen ?? screenContainingMouseCursor() ?? NSScreen.main ?? NSScreen.screens.first
        let key = displayKey(for: activeScreen)
        let hasExternal = NSScreen.screens.count > 1 || (activeScreen != nil && !isBuiltInDisplay(activeScreen))
        store.evaluateAutoSwitchSpace(hasExternalDisplay: hasExternal, activeDisplayKey: key)

        guard isPanelVisible else { return }
        applyPresentationConfiguration(for: activeScreen, animateFrame: false)
    }

    private func ensurePanelCreated() {
        if panel != nil { return }

        let rootView = LauncherRootView(
            store: store,
            runningMonitor: runningMonitor,
            loginItemManager: loginItemManager,
            onRequestClose: { [weak self] restoreApp in
                self?.hide(restorePreviousApp: restoreApp)
            },
            onRequestOpenSettings: { [weak self] in
                self?.onOpenSettings()
            },
            onRequestCenterWindow: { [weak self] in
                self?.centerFloatingWindow(animated: true)
            },
            onWindowDragBegan: { [weak self] in
                self?.handleFloatingDragBegan()
            },
            onWindowDragMoved: { [weak self] proposedOrigin, cursorLocation in
                self?.handleFloatingDragMoved(proposedOrigin: proposedOrigin, cursorLocation: cursorLocation)
            },
            onWindowDragEnded: { [weak self] finalOrigin, cursorLocation in
                self?.handleFloatingDragEnded(finalOrigin: finalOrigin, cursorLocation: cursorLocation)
            },
            onComputedGridMetrics: { [weak self] itemCount, columns in
                self?.updateDynamicFloatingHeight(itemCount: itemCount, columns: columns)
            },
            onInstallKeyRouter: { [weak self] router, swipeRouter, editingCheck, barRectProvider in
                self?.onKeyActionRouter = router
                self?.onHorizontalSwipeRouter = swipeRouter
                self?.isEditingFolderTitleCheck = editingCheck
                self?.categoryBarWindowRectProvider = barRectProvider
            }
        )

        let hosting = NSHostingView(rootView: rootView)
        hosting.wantsLayer = true
        hosting.layerContentsRedrawPolicy = .onSetNeedsDisplay
        hosting.allowedTouchTypes = [.indirect]
        hosting.wantsRestingTouches = true
        self.hostingView = hosting

        let glass = WindowGlassContainerView(hostedView: hosting)
        glass.wantsLayer = true
        glass.layerContentsRedrawPolicy = .onSetNeedsDisplay
        glass.allowedTouchTypes = [.indirect]
        self.glassContainer = glass

        let createdPanel = LauncherPanel(
            contentRect: NSRect(origin: .zero, size: defaultFloatingSize),
            styleMask: Self.launcherStyleMask,
            backing: .buffered,
            defer: false
        )
        createdPanel.delegate = self
        createdPanel.isFloatingPanel = true
        createdPanel.becomesKeyOnlyIfNeeded = false
        createdPanel.hidesOnDeactivate = false
        createdPanel.isReleasedWhenClosed = false
        createdPanel.isOpaque = false
        createdPanel.backgroundColor = .clear
        createdPanel.hasShadow = true
        createdPanel.collectionBehavior = Self.launcherCollectionBehavior
        createdPanel.isExcludedFromWindowsMenu = true
        createdPanel.animationBehavior = .none
        createdPanel.minSize = minFloatingSize
        createdPanel.contentView = glass

        createdPanel.onKeyAction = { [weak self] action in
            guard let self else { return false }
            return self.onKeyActionRouter?(action) ?? false
        }
        createdPanel.onHorizontalSwipe = { [weak self] dir in
            self?.onHorizontalSwipeRouter?(dir)
        }
        createdPanel.onCommandHoldChanged = { [weak self] held in
            self?.store.isCommandKeyHeld = held
        }
        createdPanel.onIndirectTouchEvent = { [weak self] event in
            self?.gestureEngine.handleLocalTouchEvent(event)
        }
        createdPanel.onScrollWheelActivity = { [weak self, weak createdPanel] in
            self?.refreshBooster.boost(for: 0.65, on: createdPanel)
        }
        createdPanel.isTextEditingFolderTitle = { [weak self] in
            self?.isEditingFolderTitleCheck?() ?? false
        }
        createdPanel.isSearchQueryEmpty = { [weak self] in
            self?.store.searchQuery.isEmpty ?? true
        }
        createdPanel.isPagedLayoutActive = { [weak self] in
            self?.store.preferences.layoutMode == .paged
        }
        createdPanel.isVerticalPageSteppingEnabled = { [weak self] in
            self?.store.preferences.verticalScrollSwitchesPages ?? false
        }
        createdPanel.isPinchSuppressingScroll = { [weak self] in
            self?.gestureEngine.isSuppressingCompanionScroll() ?? false
        }
        createdPanel.isBatterySaver60HzScrollActive = {
            PowerStateMonitor.shared.effectiveProfile.capFrameRateTo60Hz
        }
        createdPanel.categoryBarWindowRectProvider = { [weak self] in
            self?.categoryBarWindowRectProvider?()
        }

        self.panel = createdPanel
    }

    private func applyPresentationConfiguration(for screen: NSScreen?, animateFrame: Bool) {
        let mode = effectivePresentationMode(for: screen)
        transitionPresentationMode(to: mode, on: screen, animated: animateFrame && isPanelVisible)
        if appliedPresentationMode == nil {
            appliedPresentationMode = mode
        }
    }

    private func applyGlassAppearance() {
        let targetScreen = panel?.screen ?? screenContainingMouseCursor() ?? NSScreen.main
        let effectiveMode = effectivePresentationMode(for: targetScreen)
        glassContainer?.configure(
            appearance: store.preferences.appearance,
            isFullscreen: effectiveMode == .fullscreen,
            screen: targetScreen,
            simplifyBackdrop: PowerStateMonitor.shared.effectiveProfile.simplifyGlassBackdrop
        )
        if let panel {
            syncPanelSurfaceProperties(for: effectiveMode, on: panel)
        }
    }

    private func displayKey(for screen: NSScreen?) -> String {
        guard let screen,
              let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return "default"
        }
        return "display-\(screenNumber.uint32Value)"
    }

    private func isBuiltInDisplay(_ screen: NSScreen?) -> Bool {
        guard let screen,
              let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return true
        }
        return CGDisplayIsBuiltin(screenNumber.uint32Value) != 0
    }

    private func resolvedFloatingFrame(on screen: NSScreen?) -> NSRect {
        let visible = screen?.visibleFrame ?? NSRect(origin: .zero, size: NSSize(width: 1440, height: 900))
        let key = displayKey(for: screen)
        let savedRect = store.preferences.displayProfiles[key]?.floatingRect
            ?? store.preferences.floatingWindowRectsByDisplay[key]
            ?? store.preferences.floatingWindowRect

        if let saved = savedRect?.nsRect {
            let maxWidth = max(minFloatingSize.width, visible.width - 8)
            let maxHeight = max(minFloatingSize.height, visible.height - 8)
            let clampedWidth = min(max(saved.width, minFloatingSize.width), maxWidth)
            let clampedHeight = min(max(saved.height, minFloatingSize.height), maxHeight)
            let clampedX = min(max(saved.origin.x, visible.minX), visible.maxX - clampedWidth)
            let clampedY = min(max(saved.origin.y, visible.minY), visible.maxY - clampedHeight)
            return NSRect(x: clampedX, y: clampedY, width: clampedWidth, height: clampedHeight)
        }

        let width = min(defaultFloatingSize.width, visible.width - 64)
        let height = min(defaultFloatingSize.height, visible.height - 64)
        let origin = FloatingWindowSnapper.centeredOrigin(
            for: NSSize(width: width, height: height),
            in: visible
        )
        return NSRect(origin: origin, size: NSSize(width: width, height: height))
    }

    private func saveFloatingFrameIfNeeded(includeHeightWhenDynamic: Bool = false) {
        guard appliedPresentationMode == .floating,
              !isTransitioningMode,
              let panel else { return }

        let key = displayKey(for: panel.screen)
        var frame = panel.frame

        if let base = dynamicBaseFloatingFrame, !includeHeightWhenDynamic {
            let screenVisible = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
            let restoredHeight = max(minFloatingSize.height, base.height)
            let maxY = screenVisible.map { min(frame.maxY, $0.maxY) } ?? frame.maxY
            let minY = screenVisible?.minY ?? frame.minY
            frame.size.height = restoredHeight
            frame.origin.y = max(minY, maxY - restoredHeight)
        } else if store.preferences.floatingDynamicAutoHeight && !includeHeightWhenDynamic {
            let preservedHeight = store.preferences.displayProfiles[key]?.floatingRect?.height
                ?? store.preferences.floatingWindowRectsByDisplay[key]?.height
                ?? store.preferences.floatingWindowRect?.height
                ?? Double(frame.height)
            frame.size.height = max(minFloatingSize.height, CGFloat(preservedHeight))
        }

        guard frame.width >= minFloatingSize.width,
              frame.height >= minFloatingSize.height else { return }

        store.saveFloatingFrameQuietly(CodableRect(frame), forDisplayKey: key)
    }

    private func screenContainingMouseCursor() -> NSScreen? {
        screenContaining(point: NSEvent.mouseLocation)
    }

    private func screenContaining(point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
    }
}
