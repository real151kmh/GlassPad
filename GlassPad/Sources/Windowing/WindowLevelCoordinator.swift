import AppKit
import CoreGraphics
import Foundation
import QuartzCore

/// Pure window-stacking policy keeping GlassPad, Settings, and system auxiliary panels harmonized.
enum WindowLevelPolicy: Sendable {
    static var floatingLauncherLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
    }

    static var fullscreenLauncherLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
    }

    /// Resolves GlassPad's launcher window level based on mode and whether Settings preview is active.
    ///
    /// During Settings live preview, both floating/fullscreen preview panels step down to `.floating`
    /// while Settings moves one level above them. In normal launcher use, GlassPad renders strictly above
    /// regular apps, always-on-top floating windows, Dock, and status items.
    static func resolvedLauncherLevel(mode: PresentationMode, settingsOpen: Bool) -> NSWindow.Level {
        if settingsOpen {
            return .floating
        }
        switch mode {
        case .floating:
            return floatingLauncherLevel
        case .fullscreen:
            return fullscreenLauncherLevel
        }
    }

    /// Resolves GlassPad Settings' level: `.normal` unless GlassPad is actively previewed alongside Settings.
    static func resolvedSettingsLevel(
        launcherLevel: NSWindow.Level?,
        launcherVisible: Bool,
        launcherIsFullscreen: Bool,
        isSettingsPreview: Bool = true
    ) -> NSWindow.Level {
        _ = launcherIsFullscreen
        guard launcherVisible, isSettingsPreview, let base = launcherLevel else {
            return .normal
        }
        return NSWindow.Level(rawValue: base.rawValue + 1)
    }

    /// Returns `true` for standard AppKit utility/modal panels that must never fall behind GlassPad or Settings.
    @MainActor
    static func isAuxiliaryPanel(_ window: NSWindow) -> Bool {
        window is NSColorPanel
            || window is NSFontPanel
            || window is NSOpenPanel
            || window is NSSavePanel
    }

    /// Ensures auxiliary panels always sit strictly above any visible GlassPad window or Settings window.
    static func resolvedAuxiliaryPanelLevel(
        baseLevel: NSWindow.Level,
        highestAppWindowLevel: NSWindow.Level?
    ) -> NSWindow.Level {
        guard let highestAppWindowLevel else { return baseLevel }
        return NSWindow.Level(rawValue: max(baseLevel.rawValue, highestAppWindowLevel.rawValue + 2))
    }
}

/// Pure magnetic snap evaluation for centering the floating launcher window (magnetic zone + Windows-style top-edge trigger with hysteresis).
struct FloatingWindowSnapper: Sendable {
    static let axisSnapThreshold: CGFloat = 24.0
    static let centerSnapThreshold: CGFloat = 34.0

    // Windows-Snap-inspired center zone & top-edge trigger thresholds with hysteresis.
    static let armCenterRadius: CGFloat = 64.0
    static let disarmCenterRadius: CGFloat = 88.0
    static let topEdgeArmInset: CGFloat = 20.0
    static let topEdgeDisarmInset: CGFloat = 36.0
    static let topEdgeArmWidthFraction: CGFloat = 0.55
    static let topEdgeDisarmWidthFraction: CGFloat = 0.66

    struct Result: Equatable, Sendable {
        let origin: NSPoint
        let snappedX: Bool
        let snappedY: Bool

        var snappedAny: Bool { snappedX || snappedY }
        var snappedBoth: Bool { snappedX && snappedY }
    }

    struct SnapZoneEvaluation: Equatable, Sendable {
        enum TriggerKind: Equatable, Sendable {
            case none
            case centerMagnetic
            case topEdgeCenter
        }

        let isArmed: Bool
        let triggerKind: TriggerKind
        let targetFrame: NSRect
    }

    static func centeredOrigin(for size: NSSize, in visibleFrame: NSRect) -> NSPoint {
        NSPoint(
            x: round(visibleFrame.midX - size.width / 2.0),
            y: round(visibleFrame.midY - size.height / 2.0)
        )
    }

    static func evaluate(
        frame: NSRect,
        visibleFrame: NSRect,
        enabled: Bool,
        bypassModifierHeld: Bool
    ) -> Result {
        guard enabled, !bypassModifierHeld else {
            return Result(origin: frame.origin, snappedX: false, snappedY: false)
        }

        let center = centeredOrigin(for: frame.size, in: visibleFrame)
        let dx = abs(frame.origin.x - center.x)
        let dy = abs(frame.origin.y - center.y)

        if hypot(dx, dy) <= centerSnapThreshold {
            return Result(origin: center, snappedX: true, snappedY: true)
        }

        let snapX = dx <= axisSnapThreshold
        let snapY = dy <= axisSnapThreshold
        let snappedOrigin = NSPoint(
            x: snapX ? center.x : frame.origin.x,
            y: snapY ? center.y : frame.origin.y
        )
        return Result(origin: snappedOrigin, snappedX: snapX, snappedY: snapY)
    }

    /// Evaluates Windows-Snap-style Center Snap arming with hysteresis around the screen center and top-center edge.
    static func evaluateSnapZone(
        frame: NSRect,
        cursorLocation: NSPoint,
        visibleFrame: NSRect,
        wasArmed: Bool,
        enabled: Bool,
        bypassModifierHeld: Bool
    ) -> SnapZoneEvaluation {
        let centered = centeredOrigin(for: frame.size, in: visibleFrame)
        let targetFrame = NSRect(origin: centered, size: frame.size)

        guard enabled, !bypassModifierHeld else {
            return SnapZoneEvaluation(isArmed: false, triggerKind: .none, targetFrame: targetFrame)
        }

        let frameMidX = frame.midX
        let frameMidY = frame.midY
        let centerDist = hypot(frameMidX - visibleFrame.midX, frameMidY - visibleFrame.midY)
        let centerThreshold = wasArmed ? disarmCenterRadius : armCenterRadius
        if centerDist <= centerThreshold {
            return SnapZoneEvaluation(isArmed: true, triggerKind: .centerMagnetic, targetFrame: targetFrame)
        }

        let topInset = wasArmed ? topEdgeDisarmInset : topEdgeArmInset
        let widthFraction = wasArmed ? topEdgeDisarmWidthFraction : topEdgeArmWidthFraction
        let halfSpan = (visibleFrame.width * widthFraction) / 2.0
        let inTopBand = cursorLocation.y >= (visibleFrame.maxY - topInset)
            && cursorLocation.y <= (visibleFrame.maxY + 24.0)
        let inHorizontalBand = abs(cursorLocation.x - visibleFrame.midX) <= halfSpan

        if inTopBand && inHorizontalBand {
            return SnapZoneEvaluation(isArmed: true, triggerKind: .topEdgeCenter, targetFrame: targetFrame)
        }

        return SnapZoneEvaluation(isArmed: false, triggerKind: .none, targetFrame: targetFrame)
    }
}

/// Observes system auxiliary panels (`NSColorPanel`, `NSFontPanel`, `NSOpenPanel`, `NSSavePanel`)
/// and keeps them layered strictly above visible GlassPad windows without touching unloaded singletons.
@MainActor
final class AuxiliaryPanelLevelCoordinator {
    private let launcherLevelProvider: @MainActor () -> NSWindow.Level?
    private let settingsLevelProvider: @MainActor () -> NSWindow.Level?

    private final class ObserverBox: @unchecked Sendable {
        var tokens: [NSObjectProtocol] = []

        deinit {
            for token in tokens {
                NotificationCenter.default.removeObserver(token)
            }
        }
    }
    private let observers = ObserverBox()

    init(
        launcherLevelProvider: @escaping @MainActor () -> NSWindow.Level?,
        settingsLevelProvider: @escaping @MainActor () -> NSWindow.Level?
    ) {
        self.launcherLevelProvider = launcherLevelProvider
        self.settingsLevelProvider = settingsLevelProvider
        installObservers()
    }

    func syncAuxiliaryPanelLevels() {
        let highestAppLevel = [launcherLevelProvider(), settingsLevelProvider()]
            .compactMap { $0 }
            .max(by: { $0.rawValue < $1.rawValue })

        for window in NSApp.windows {
            guard window.isVisible,
                  window.sheetParent == nil,
                  WindowLevelPolicy.isAuxiliaryPanel(window) else {
                continue
            }

            let baseLevel: NSWindow.Level = (window is NSOpenPanel || window is NSSavePanel)
                ? .modalPanel
                : .floating
            let targetLevel = WindowLevelPolicy.resolvedAuxiliaryPanelLevel(
                baseLevel: baseLevel,
                highestAppWindowLevel: highestAppLevel
            )

            if let highestAppLevel, highestAppLevel.rawValue >= NSWindow.Level.floating.rawValue {
                var behavior = window.collectionBehavior
                behavior.insert(.moveToActiveSpace)
                behavior.insert(.fullScreenAuxiliary)
                window.collectionBehavior = behavior
            }

            let previousLevel = window.level
            if previousLevel != targetLevel {
                window.level = targetLevel
                if targetLevel.rawValue > previousLevel.rawValue {
                    window.orderFront(nil)
                }
            }
        }
    }

    func dismissColorPanelIfOrphaned(hasActiveColorConsumer: Bool) {
        guard !hasActiveColorConsumer, NSColorPanel.sharedColorPanelExists else { return }
        let colorPanel = NSColorPanel.shared
        if colorPanel.isVisible {
            colorPanel.orderOut(nil)
        }
        if colorPanel.level != .floating {
            colorPanel.level = .floating
        }
    }

    private func installObservers() {
        let center = NotificationCenter.default
        let windowEvents: [Notification.Name] = [
            NSWindow.didBecomeKeyNotification,
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.willCloseNotification,
        ]

        for name in windowEvents {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let win = notification.object as? NSWindow else { return }
                Task { @MainActor [weak self] in
                    if WindowLevelPolicy.isAuxiliaryPanel(win) {
                        self?.syncAuxiliaryPanelLevels()
                    }
                }
            }
            observers.tokens.append(token)
        }

        let activeToken = center.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncAuxiliaryPanelLevels()
            }
        }
        observers.tokens.append(activeToken)
    }
}

/// Non-activating, click-through Windows-Snap-style glass preview overlay rendering the exact centered target rect directly underneath the dragged window.
@MainActor
final class CenterSnapGuideOverlay {
    private static let bloomAnimKey = "glasspad.snap.bloom"

    private static var preferredAnimationRange: CAFrameRateRange {
        PowerStateMonitor.shared.effectiveProfile.capFrameRateTo60Hz
            ? CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            : CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
    }

    private var previewPanel: NSPanel?
    private var cardContainer: NSView?
    private var blurView: NSVisualEffectView?
    private var tintLayerView: NSView?
    private var innerRimView: NSView?
    private var badgeContainer: NSView?
    private var badgeLabel: NSTextField?

    private let alphaAnimator = DisplayLinkWindowAlphaAnimator()
    private var animationToken = UUID()
    private var isShowing = false
    private var currentTargetFrame: NSRect = .zero
    private var currentCornerRadius: CGFloat = 24.0

    func showPreview(
        targetFrame: NSRect,
        cornerRadius: CGFloat,
        relativeTo parentWindow: NSWindow
    ) {
        ensureOverlayCreated()
        guard let previewPanel, let cardContainer else { return }

        let corner = max(12, cornerRadius)
        if isShowing && currentTargetFrame == targetFrame && abs(currentCornerRadius - corner) < 0.5 && previewPanel.isVisible {
            if previewPanel.level != parentWindow.level {
                previewPanel.level = parentWindow.level
            }
            previewPanel.order(.below, relativeTo: parentWindow.windowNumber)
            return
        }

        let wasAlreadyShowing = isShowing && previewPanel.isVisible
        isShowing = true
        currentTargetFrame = targetFrame
        currentCornerRadius = corner
        let token = UUID()
        animationToken = token

        previewPanel.level = parentWindow.level
        previewPanel.setFrame(targetFrame, display: false)
        layoutCard(in: targetFrame.size, cornerRadius: corner)

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            || PowerStateMonitor.shared.effectiveProfile.reduceAnimations
        if wasAlreadyShowing || reduceMotion {
            alphaAnimator.cancel(invokeCompletion: false)
            resetLayerTransform(cardContainer.layer)
            previewPanel.alphaValue = 1.0
            previewPanel.order(.below, relativeTo: parentWindow.windowNumber)
            return
        }

        alphaAnimator.cancel(invokeCompletion: false)
        previewPanel.alphaValue = 0.0
        previewPanel.order(.below, relativeTo: parentWindow.windowNumber)

        if let layer = cardContainer.layer {
            let fromTransform = centeredScaleTransform(scale: 0.91, size: targetFrame.size)
            layer.removeAnimation(forKey: Self.bloomAnimKey)
            layer.anchorPoint = CGPoint(x: 0, y: 0)
            layer.position = .zero
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = CATransform3DIdentity
            CATransaction.commit()

            let anim = CABasicAnimation(keyPath: "transform")
            anim.fromValue = NSValue(caTransform3D: fromTransform)
            anim.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            anim.duration = 0.16
            anim.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            anim.preferredFrameRateRange = Self.preferredAnimationRange
            layer.add(anim, forKey: Self.bloomAnimKey)
        }

        alphaAnimator.animate(
            window: previewPanel,
            from: 0.0,
            to: 1.0,
            duration: 0.14,
            easeIn: false,
            completion: { [weak self] in
                guard let self, self.animationToken == token, self.isShowing else { return }
                self.previewPanel?.alphaValue = 1.0
            }
        )
    }

    func hideImmediately(animated: Bool = true) {
        guard isShowing || previewPanel?.isVisible == true else { return }
        isShowing = false
        let token = UUID()
        animationToken = token

        guard let previewPanel, previewPanel.isVisible else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            || PowerStateMonitor.shared.effectiveProfile.reduceAnimations

        if !animated || reduceMotion {
            alphaAnimator.cancel(invokeCompletion: false)
            resetLayerTransform(cardContainer?.layer)
            previewPanel.alphaValue = 0.0
            previewPanel.orderOut(nil)
            return
        }

        if let layer = cardContainer?.layer {
            let currentTransform = layer.presentation()?.transform ?? CATransform3DIdentity
            let targetTransform = centeredScaleTransform(scale: 0.94, size: previewPanel.frame.size)
            layer.removeAnimation(forKey: Self.bloomAnimKey)
            layer.anchorPoint = CGPoint(x: 0, y: 0)
            layer.position = .zero
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = targetTransform
            CATransaction.commit()

            let anim = CABasicAnimation(keyPath: "transform")
            anim.fromValue = NSValue(caTransform3D: currentTransform)
            anim.toValue = NSValue(caTransform3D: targetTransform)
            anim.duration = 0.14
            anim.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0.0, 1.0, 1.0)
            anim.preferredFrameRateRange = Self.preferredAnimationRange
            layer.add(anim, forKey: Self.bloomAnimKey)
        }

        alphaAnimator.animate(
            window: previewPanel,
            from: previewPanel.alphaValue,
            to: 0.0,
            duration: 0.14,
            easeIn: true,
            completion: { [weak self] in
                guard let self, self.animationToken == token, !self.isShowing else { return }
                self.resetLayerTransform(self.cardContainer?.layer)
                self.previewPanel?.orderOut(nil)
                self.previewPanel?.alphaValue = 1.0
            }
        )
    }

    private func layoutCard(in size: NSSize, cornerRadius: CGFloat) {
        guard let cardContainer, let blurView, let tintLayerView, let innerRimView, let badgeContainer else { return }

        let boundsRect = NSRect(origin: .zero, size: size)
        cardContainer.frame = boundsRect

        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let simplify = reduceTransparency || PowerStateMonitor.shared.effectiveProfile.simplifyGlassBackdrop

        blurView.frame = boundsRect
        blurView.isHidden = simplify
        blurView.state = simplify ? .inactive : .active
        blurView.layer?.cornerRadius = cornerRadius
        blurView.layer?.cornerCurve = .continuous
        blurView.layer?.masksToBounds = true

        tintLayerView.frame = boundsRect
        tintLayerView.layer?.cornerRadius = cornerRadius
        tintLayerView.layer?.cornerCurve = .continuous
        tintLayerView.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
        tintLayerView.layer?.borderWidth = 2.0
        tintLayerView.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.76).cgColor

        innerRimView.frame = boundsRect.insetBy(dx: 2.0, dy: 2.0)
        innerRimView.layer?.cornerRadius = max(4, cornerRadius - 2.0)
        innerRimView.layer?.cornerCurve = .continuous
        innerRimView.layer?.borderWidth = 0.5
        innerRimView.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor

        let pillWidth: CGFloat = 132
        let pillHeight: CGFloat = 28
        let pillX = round((size.width - pillWidth) / 2.0)
        let pillY = max(14, size.height - pillHeight - 16)
        badgeContainer.frame = NSRect(x: pillX, y: pillY, width: pillWidth, height: pillHeight)
        badgeContainer.layer?.cornerRadius = pillHeight / 2.0
        badgeContainer.layer?.cornerCurve = .continuous
        badgeLabel?.frame = NSRect(x: 0, y: 5, width: pillWidth, height: 18)
    }

    private func ensureOverlayCreated() {
        if previewPanel != nil { return }

        let created = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        created.isOpaque = false
        created.backgroundColor = .clear
        created.hasShadow = true
        created.ignoresMouseEvents = true
        created.isFloatingPanel = true
        created.hidesOnDeactivate = false
        created.isReleasedWhenClosed = false
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .transient, .ignoresCycle]
        created.isExcludedFromWindowsMenu = true
        created.animationBehavior = .none

        let root = NSView(frame: .zero)
        root.wantsLayer = true
        created.contentView = root

        let container = NSView(frame: .zero)
        container.wantsLayer = true
        root.addSubview(container)

        let blur = NSVisualEffectView(frame: .zero)
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        container.addSubview(blur)

        let tint = NSView(frame: .zero)
        tint.wantsLayer = true
        container.addSubview(tint)

        let rim = NSView(frame: .zero)
        rim.wantsLayer = true
        container.addSubview(rim)

        let pill = NSView(frame: .zero)
        pill.wantsLayer = true
        pill.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.62).cgColor
        pill.layer?.borderWidth = 0.5
        pill.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        container.addSubview(pill)

        let label = NSTextField(labelWithString: "Snap to Center")
        label.alignment = .center
        label.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        label.textColor = NSColor.white.withAlphaComponent(0.95)
        pill.addSubview(label)

        self.previewPanel = created
        self.cardContainer = container
        self.blurView = blur
        self.tintLayerView = tint
        self.innerRimView = rim
        self.badgeContainer = pill
        self.badgeLabel = label
    }

    private func centeredScaleTransform(scale: CGFloat, size: CGSize) -> CATransform3D {
        let cx = size.width / 2.0
        let cy = size.height / 2.0
        var t = CATransform3DMakeTranslation(cx, cy, 0)
        t = CATransform3DScale(t, scale, scale, 1.0)
        t = CATransform3DTranslate(t, -cx, -cy, 0)
        return t
    }

    private func resetLayerTransform(_ layer: CALayer?) {
        guard let layer else { return }
        layer.removeAnimation(forKey: Self.bloomAnimKey)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.anchorPoint = CGPoint(x: 0, y: 0)
        layer.position = .zero
        layer.transform = CATransform3DIdentity
        CATransaction.commit()
    }
}

/// Tracks active `.scrollWheel` gestures so grid tiles suppress expensive hover-enter animations during fast scrolling.
@MainActor
enum LiveScrollGate {
    private(set) static var activeUntilUptime: TimeInterval = 0

    static var isScrolling: Bool {
        ProcessInfo.processInfo.systemUptime < activeUntilUptime
    }

    static func markScrollActivity(holdSeconds: TimeInterval = 0.14) {
        let next = ProcessInfo.processInfo.systemUptime + holdSeconds
        if next > activeUntilUptime {
            activeUntilUptime = next
        }
    }
}

/// 120Hz ProMotion `CADisplayLink` window frame animator replacing AppKit's 60Hz-capped `NSWindow.animator()`.
@MainActor
final class DisplayLinkWindowFrameAnimator: NSObject {
    private static var adaptiveFrameRateRange: CAFrameRateRange {
        PowerStateMonitor.shared.effectiveProfile.capFrameRateTo60Hz
            ? CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            : CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
    }

    private weak var window: NSWindow?
    private var displayLink: CADisplayLink?
    private var fromFrame: NSRect = .zero
    private var toFrame: NSRect = .zero
    private var isTranslationOnly = false
    private var duration: CFTimeInterval = 0.20
    private var startTimestamp: CFTimeInterval = 0
    private var lastRenderedTimestamp: CFTimeInterval = 0
    private var completion: (@MainActor () -> Void)?

    private(set) var isAnimating = false

    func animate(
        window: NSWindow,
        to targetFrame: NSRect,
        duration: CFTimeInterval = 0.20,
        completion: (@MainActor () -> Void)? = nil
    ) {
        cancel(invokeCompletion: false)

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            || PowerStateMonitor.shared.effectiveProfile.reduceAnimations
        if reduceMotion || duration <= 0.01 {
            window.setFrame(targetFrame, display: true)
            completion?()
            return
        }

        let startFrame = window.frame
        let maxDelta = max(
            abs(startFrame.origin.x - targetFrame.origin.x),
            abs(startFrame.origin.y - targetFrame.origin.y),
            abs(startFrame.size.width - targetFrame.size.width),
            abs(startFrame.size.height - targetFrame.size.height)
        )
        if maxDelta < 0.5 {
            window.setFrame(targetFrame, display: true)
            completion?()
            return
        }

        self.window = window
        self.fromFrame = startFrame
        self.toFrame = targetFrame
        self.isTranslationOnly = abs(startFrame.size.width - targetFrame.size.width) < 0.25
            && abs(startFrame.size.height - targetFrame.size.height) < 0.25
        self.duration = duration
        self.startTimestamp = 0
        self.lastRenderedTimestamp = 0
        self.completion = completion
        self.isAnimating = true

        let link = window.displayLink(target: self, selector: #selector(handleTick(_:)))
        link.preferredFrameRateRange = Self.adaptiveFrameRateRange
        link.add(to: .main, forMode: .common)
        self.displayLink = link
    }

    func cancel(invokeCompletion: Bool = false) {
        if let link = displayLink {
            link.invalidate()
            displayLink = nil
        }
        let finish = completion
        completion = nil
        window = nil
        isAnimating = false
        isTranslationOnly = false
        startTimestamp = 0
        lastRenderedTimestamp = 0
        if invokeCompletion {
            finish?()
        }
    }

    static func easedProgress(linear: Double, useEaseIn: Bool) -> Double {
        let clamped = min(max(linear, 0.0), 1.0)
        return useEaseIn
            ? (clamped * clamped)
            : (1.0 - pow(1.0 - clamped, 3.0))
    }

    @objc private func handleTick(_ link: CADisplayLink) {
        guard let window else {
            cancel(invokeCompletion: false)
            return
        }

        if startTimestamp <= 0 {
            startTimestamp = link.timestamp
        }

        let elapsed = max(0, link.timestamp - startTimestamp)
        let linear = min(1.0, elapsed / max(0.016, duration))
        if PowerStateMonitor.shared.effectiveProfile.capFrameRateTo60Hz,
           linear < 1.0,
           lastRenderedTimestamp > 0,
           (link.timestamp - lastRenderedTimestamp) < 0.0160 {
            return
        }
        lastRenderedTimestamp = link.timestamp
        // Smooth ease-out quartic curve tailored for 120Hz magnetic settle & resize.
        let eased = 1.0 - pow(1.0 - linear, 4.0)

        let nextOrigin = NSPoint(
            x: round(fromFrame.origin.x + (toFrame.origin.x - fromFrame.origin.x) * eased),
            y: round(fromFrame.origin.y + (toFrame.origin.y - fromFrame.origin.y) * eased)
        )

        if isTranslationOnly {
            window.setFrameOrigin(nextOrigin)
        } else {
            let current = NSRect(
                origin: nextOrigin,
                size: NSSize(
                    width: round(fromFrame.size.width + (toFrame.size.width - fromFrame.size.width) * eased),
                    height: round(fromFrame.size.height + (toFrame.size.height - fromFrame.size.height) * eased)
                )
            )
            window.setFrame(current, display: true)
        }

        if linear >= 1.0 {
            if isTranslationOnly {
                window.setFrameOrigin(toFrame.origin)
            } else {
                window.setFrame(toFrame, display: true)
            }
            cancel(invokeCompletion: true)
        }
    }
}

/// 120Hz ProMotion `CADisplayLink` window alpha animator preventing WindowServer glass ghosting during open/close/mode fades.
@MainActor
final class DisplayLinkWindowAlphaAnimator: NSObject {
    private static var adaptiveFrameRateRange: CAFrameRateRange {
        PowerStateMonitor.shared.effectiveProfile.capFrameRateTo60Hz
            ? CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            : CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
    }

    private weak var window: NSWindow?
    private var displayLink: CADisplayLink?
    private var fromAlpha: CGFloat = 1.0
    private var toAlpha: CGFloat = 1.0
    private var duration: CFTimeInterval = 0.18
    private var startTimestamp: CFTimeInterval = 0
    private var lastRenderedTimestamp: CFTimeInterval = 0
    private var useEaseIn: Bool = false
    private var onProgress: (@MainActor (_ eased: CGFloat) -> Void)?
    private var completion: (@MainActor () -> Void)?

    func animate(
        window: NSWindow,
        from initialAlpha: CGFloat? = nil,
        to targetAlpha: CGFloat,
        duration: CFTimeInterval,
        easeIn: Bool = false,
        onProgress: (@MainActor (_ eased: CGFloat) -> Void)? = nil,
        completion: (@MainActor () -> Void)? = nil
    ) {
        cancel(invokeCompletion: false)

        let resolvedFrom = initialAlpha ?? window.alphaValue
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion || duration <= 0.01 || abs(resolvedFrom - targetAlpha) < 0.005 {
            window.alphaValue = targetAlpha
            onProgress?(1.0)
            completion?()
            return
        }

        window.alphaValue = resolvedFrom
        self.window = window
        self.fromAlpha = resolvedFrom
        self.toAlpha = targetAlpha
        self.duration = duration
        self.startTimestamp = 0
        self.lastRenderedTimestamp = 0
        self.useEaseIn = easeIn
        self.onProgress = onProgress
        self.completion = completion

        let link = window.displayLink(target: self, selector: #selector(handleTick(_:)))
        link.preferredFrameRateRange = Self.adaptiveFrameRateRange
        link.add(to: .main, forMode: .common)
        self.displayLink = link
    }

    func cancel(invokeCompletion: Bool = false) {
        if let link = displayLink {
            link.invalidate()
            displayLink = nil
        }
        let finish = completion
        completion = nil
        onProgress = nil
        window = nil
        startTimestamp = 0
        lastRenderedTimestamp = 0
        if invokeCompletion {
            finish?()
        }
    }

    static func easedProgress(linear: Double, useEaseIn: Bool) -> Double {
        let clamped = min(max(linear, 0.0), 1.0)
        return useEaseIn
            ? (clamped * clamped)
            : (1.0 - pow(1.0 - clamped, 3.0))
    }

    @objc private func handleTick(_ link: CADisplayLink) {
        guard let window else {
            cancel(invokeCompletion: false)
            return
        }

        if startTimestamp <= 0 {
            startTimestamp = link.timestamp
        }

        let elapsed = max(0, link.timestamp - startTimestamp)
        let linear = min(1.0, elapsed / max(0.016, duration))
        if PowerStateMonitor.shared.effectiveProfile.capFrameRateTo60Hz,
           linear < 1.0,
           lastRenderedTimestamp > 0,
           (link.timestamp - lastRenderedTimestamp) < 0.0160 {
            return
        }
        lastRenderedTimestamp = link.timestamp
        let eased = Self.easedProgress(linear: linear, useEaseIn: useEaseIn)
        let progressCallback = onProgress
        window.alphaValue = fromAlpha + (toAlpha - fromAlpha) * CGFloat(eased)
        progressCallback?(CGFloat(eased))

        if linear >= 1.0 {
            window.alphaValue = toAlpha
            progressCallback?(1.0)
            cancel(invokeCompletion: true)
        }
    }
}
