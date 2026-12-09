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

    private var animationToken = UUID()
    private var modeAnimationToken = UUID()
    private var appliedPresentationMode: PresentationMode?
    private var isAnimatingOut = false
    private var isTransitioningMode = false
    private var isSnappingToCenter = false
    private var isUserDraggingWindow = false
    private var isApplyingDynamicHeight = false
    private var dynamicBaseFloatingFrame: NSRect?
    private var armedSnapTargetFrame: NSRect?
    private var suppressResignDismiss = false
    private var lastResignAutoDismissUptime: TimeInterval = -10
    private var currentComputedColumns = 6
    private var idleMemoryTrimTask: Task<Void, Never>?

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
    private static let proMotionFrameRate = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)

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
    }

    func restoreFocusIfVisible() {
        guard isPanelVisible, let panel else { return }
        applyWindowLevel(for: currentPresentationMode)
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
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

        if !forSettingsPreview,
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

        applyPresentationConfiguration(for: targetScreen, animateFrame: false)
        applyGlassAppearance()

        let token = UUID()
        animationToken = token
        let wasHiddenOrAnimatingOut = isAnimatingOut || !panel.isVisible
        isAnimatingOut = false
        store.isVisible = true
        Task { @MainActor [weak self] in
            self?.store.prewarmIconsIfNeeded()
        }

        let mode = store.preferences.presentationMode
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        if reduceMotion {
            frameAnimator.cancel(invokeCompletion: false)
            alphaAnimator.cancel(invokeCompletion: false)
            panel.alphaValue = 1.0
            resetTransform(on: panel.contentView?.layer)
            orderPanelOnShow(panel, mode: mode, forSettingsPreview: forSettingsPreview)
            onPresentationStateChanged()
            return
        }

        let finalFrame = panel.frame
        let startScale: CGFloat = mode == .fullscreen ? 1.022 : 0.96
        let fromTransform = centeredScaleTransform(scale: startScale, size: finalFrame.size)
        let startAlpha: CGFloat = wasHiddenOrAnimatingOut ? (panel.isVisible ? panel.alphaValue : 0.0) : 1.0

        alphaAnimator.cancel(invokeCompletion: false)
        panel.alphaValue = startAlpha
        orderPanelOnShow(panel, mode: mode, forSettingsPreview: forSettingsPreview)
        refreshBooster.boost(for: 0.35, on: panel)
        startPerfDisplayLinkIfEnabled()
        onPresentationStateChanged()

        if wasHiddenOrAnimatingOut, let layer = panel.contentView?.layer {
            let currentTransform = layer.presentation()?.transform ?? fromTransform

            layer.removeAnimation(forKey: Self.scaleAnimationKey)
            layer.removeAnimation(forKey: Self.opacityAnimationKey)
            layer.anchorPoint = CGPoint(x: 0, y: 0)
            layer.position = .zero

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = CATransform3DIdentity
            layer.opacity = 1.0
            CATransaction.commit()

            let transformAnim = CABasicAnimation(keyPath: "transform")
            transformAnim.fromValue = NSValue(caTransform3D: currentTransform)
            transformAnim.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            transformAnim.duration = 0.19
            transformAnim.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            transformAnim.preferredFrameRateRange = Self.proMotionFrameRate
            layer.add(transformAnim, forKey: Self.scaleAnimationKey)

            alphaAnimator.animate(
                window: panel,
                from: startAlpha,
                to: 1.0,
                duration: 0.19,
                easeIn: false
            ) { [weak self] in
                guard let self, self.animationToken == token, !self.isAnimatingOut else { return }
                self.resetTransform(on: self.panel?.contentView?.layer)
                self.panel?.alphaValue = 1.0
                self.panel?.invalidateShadow()
            }
        } else {
            resetTransform(on: panel.contentView?.layer)
            panel.alphaValue = 1.0
        }
    }

    func hide(restorePreviousApp: Bool = true) {
        snapGuideOverlay.hideImmediately(animated: false)
        frameAnimator.cancel(invokeCompletion: false)
        alphaAnimator.cancel(invokeCompletion: false)
        refreshBooster.stop()
        isUserDraggingWindow = false
        isSnappingToCenter = false
        isApplyingDynamicHeight = false
        armedSnapTargetFrame = nil

        guard let panel else {
            store.isVisible = false
            return
        }

        if !panel.isVisible && !isAnimatingOut {
            store.isVisible = false
            return
        }

        saveFloatingFrameIfNeeded(includeHeightWhenDynamic: false)
        store.isVisible = false
        store.resetTransientStateOnClose()

        let appToRestore = restorePreviousApp ? previousFrontmostApp : nil
        previousFrontmostApp = nil

        let token = UUID()
        animationToken = token

        scheduleIdleMemoryTrim()

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            stopPerfDisplayLinkAndFlush()
            isAnimatingOut = false
            dynamicBaseFloatingFrame = nil
            resetTransform(on: panel.contentView?.layer)
            panel.alphaValue = 1.0
            panel.orderOut(nil)
            onPresentationStateChanged()
            appToRestore?.activate()
            return
        }

        isAnimatingOut = true
        let mode = currentPresentationMode
        let targetScale: CGFloat = mode == .fullscreen ? 1.02 : 0.96
        let currentSize = panel.frame.size
        let targetTransform = centeredScaleTransform(scale: targetScale, size: currentSize)

        if let layer = panel.contentView?.layer {
            let fromTransform = layer.presentation()?.transform ?? layer.transform
            layer.removeAnimation(forKey: Self.scaleAnimationKey)
            layer.removeAnimation(forKey: Self.opacityAnimationKey)
            layer.anchorPoint = CGPoint(x: 0, y: 0)
            layer.position = .zero

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = targetTransform
            layer.opacity = 1.0
            CATransaction.commit()

            let transformAnim = CABasicAnimation(keyPath: "transform")
            transformAnim.fromValue = NSValue(caTransform3D: fromTransform)
            transformAnim.toValue = NSValue(caTransform3D: targetTransform)
            transformAnim.duration = 0.14
            transformAnim.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0.0, 1.0, 1.0)
            transformAnim.preferredFrameRateRange = Self.proMotionFrameRate
            layer.add(transformAnim, forKey: Self.scaleAnimationKey)
        }

        alphaAnimator.animate(
            window: panel,
            from: panel.alphaValue,
            to: 0.0,
            duration: 0.14,
            easeIn: true
        ) { [weak self] in
            guard let self, self.animationToken == token else { return }
            self.isAnimatingOut = false
            self.dynamicBaseFloatingFrame = nil
            self.stopPerfDisplayLinkAndFlush()
            self.resetTransform(on: self.panel?.contentView?.layer)
            self.panel?.orderOut(nil)
            self.panel?.alphaValue = 1.0
            self.onPresentationStateChanged()
            appToRestore?.activate()
        }
    }

    func updateInteractivePinch(progress: Double) {
        guard isPanelVisible, let panel, let layer = panel.contentView?.layer else { return }
        let clamped = min(max(progress, 0.0), 1.0)
        let scale = 1.0 - clamped * 0.05
        alphaAnimator.cancel(invokeCompletion: false)
        layer.removeAnimation(forKey: Self.scaleAnimationKey)
        layer.removeAnimation(forKey: Self.opacityAnimationKey)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = centeredScaleTransform(scale: scale, size: panel.frame.size)
        layer.opacity = 1.0
        CATransaction.commit()
        panel.alphaValue = CGFloat(1.0 - clamped * 0.25)
    }

    /// Re-applies only Glass appearance settings without triggering window movement or resizing.
    func reapplyGlassAppearanceOnly() {
        guard panel != nil else { return }
        applyGlassAppearance()
    }

    func reapplyAppearanceAndMode() {
        guard panel != nil else { return }
        applyGlassAppearance()
        let desiredMode = store.preferences.presentationMode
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

        // Keep styleMask stable so AppKit never tears/shifts frames mid-transition; fullscreen resize is gated in windowWillResize.
        if !panel.styleMask.contains(.resizable) {
            panel.styleMask = [.borderless, .resizable, .fullSizeContentView]
        }

        appliedPresentationMode = mode
        applyWindowLevel(for: mode)
        if isPanelVisible,
           store.isSettingsWindowOpen,
           mode == .floating,
           let settingsWin = settingsWindowProvider(),
           settingsWin.isVisible {
            panel.order(.below, relativeTo: settingsWin.windowNumber)
        }
        panel.hasShadow = (mode == .floating)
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
        isTransitioningMode = true
        panel.setFrame(targetFrame, display: true)
        isTransitioningMode = false
        glassContainer?.configure(appearance: store.preferences.appearance, isFullscreen: mode == .fullscreen)

        if !animated || !isPanelVisible || reduceMotion {
            resetTransform(on: panel.contentView?.layer)
            panel.invalidateShadow()
            onPresentationStateChanged()
            return
        }

        // Single-layout GPU 120Hz scale + WindowServer alpha transition avoids blur ghosting and reallocation stutters.
        let fromScale: CGFloat = (mode == .fullscreen) ? 0.94 : 1.045
        let fromAlpha: CGFloat = (mode == .fullscreen) ? 0.72 : 0.78
        let fromTransform = centeredScaleTransform(scale: fromScale, size: targetFrame.size)
        alphaAnimator.cancel(invokeCompletion: false)
        panel.alphaValue = fromAlpha
        onPresentationStateChanged()

        if let layer = panel.contentView?.layer {
            layer.removeAnimation(forKey: Self.scaleAnimationKey)
            layer.removeAnimation(forKey: Self.opacityAnimationKey)
            layer.removeAnimation(forKey: Self.modeTransitionAnimationKey)
            layer.anchorPoint = CGPoint(x: 0, y: 0)
            layer.position = .zero

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = CATransform3DIdentity
            layer.opacity = 1.0
            CATransaction.commit()

            let transformAnim = CABasicAnimation(keyPath: "transform")
            transformAnim.fromValue = NSValue(caTransform3D: fromTransform)
            transformAnim.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            transformAnim.duration = 0.21
            transformAnim.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.2, 1.0)
            transformAnim.preferredFrameRateRange = Self.proMotionFrameRate
            layer.add(transformAnim, forKey: Self.modeTransitionAnimationKey)
        }

        alphaAnimator.animate(
            window: panel,
            from: fromAlpha,
            to: 1.0,
            duration: 0.21,
            easeIn: false
        ) { [weak self] in
            guard let self, self.modeAnimationToken == token, let panel = self.panel else { return }
            self.resetTransform(on: panel.contentView?.layer)
            panel.alphaValue = 1.0
            if self.store.isSettingsWindowOpen,
               mode == .floating,
               let settingsWin = self.settingsWindowProvider(),
               settingsWin.isVisible {
                panel.order(.below, relativeTo: settingsWin.windowNumber)
            }
            panel.invalidateShadow()
            self.onPresentationStateChanged()
        }
    }

    func handleSettingsDidClose() {
        guard isPanelVisible else { return }
        applyWindowLevel(for: currentPresentationMode)
        restoreFocusIfVisible()
    }

    func flushFloatingFrameBeforeTerminate() {
        guard isPanelVisible, appliedPresentationMode == .floating else { return }
        saveFloatingFrameIfNeeded(includeHeightWhenDynamic: false)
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

            armedSnapTargetFrame = nil
            isSnappingToCenter = true
            refreshBooster.boost(for: 0.35, on: panel)

            HapticFeedback.perform(.alignment, enabled: store.preferences.appearance.hapticFeedbackEnabled)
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
                HapticFeedback.perform(.alignment, enabled: store.preferences.appearance.hapticFeedbackEnabled)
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
            HapticFeedback.perform(.alignment, enabled: store.preferences.appearance.hapticFeedbackEnabled)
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

        guard !suppressResignDismiss,
              !store.isSettingsWindowOpen,
              store.preferences.autoDismissOnClickOutside,
              store.inspectingApp == nil,
              store.customizingApp == nil,
              store.customizingFolderID == nil,
              store.customizingSmartFolderID == nil,
              store.quickActionsApp == nil,
              store.pendingTrashApp == nil,
              !store.showEmptyTrashConfirm,
              !store.showPinItemSheet,
              !store.showSmartFolderSheet,
              !store.showWhatsNewSheet,
              isPanelVisible else {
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

    private func orderPanelOnShow(_ panel: LauncherPanel, mode: PresentationMode, forSettingsPreview: Bool) {
        applyWindowLevel(for: mode)
        if forSettingsPreview,
           let settingsWin = settingsWindowProvider(),
           settingsWin.isVisible {
            if mode == .floating {
                panel.order(.below, relativeTo: settingsWin.windowNumber)
            } else {
                panel.orderFront(nil)
            }
        } else {
            NSApp.activate()
            panel.makeKeyAndOrderFront(nil)
        }
    }

    private func applyWindowLevel(for mode: PresentationMode) {
        guard let panel else { return }
        let targetLevel = WindowLevelPolicy.resolvedLauncherLevel(mode: mode, settingsOpen: store.isSettingsWindowOpen)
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
        link.preferredFrameRateRange = Self.proMotionFrameRate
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
        let minutes = max(1, store.preferences.idleMemoryTrimMinutes)
        idleMemoryTrimTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(minutes * 60))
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
            styleMask: [.borderless, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        createdPanel.delegate = self
        createdPanel.isFloatingPanel = true
        createdPanel.hidesOnDeactivate = false
        createdPanel.isReleasedWhenClosed = false
        createdPanel.isOpaque = false
        createdPanel.backgroundColor = .clear
        createdPanel.hasShadow = true
        createdPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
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
        createdPanel.categoryBarWindowRectProvider = { [weak self] in
            self?.categoryBarWindowRectProvider?()
        }

        self.panel = createdPanel
    }

    private func applyPresentationConfiguration(for screen: NSScreen?, animateFrame: Bool) {
        let mode = store.preferences.presentationMode
        transitionPresentationMode(to: mode, on: screen, animated: animateFrame && isPanelVisible)
        if appliedPresentationMode == nil {
            appliedPresentationMode = mode
        }
    }

    private func applyGlassAppearance() {
        glassContainer?.configure(
            appearance: store.preferences.appearance,
            isFullscreen: store.preferences.presentationMode == .fullscreen
        )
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
