import AppKit
import Carbon
import Foundation
import QuartzCore

/// Keyboard and trackpad navigation actions intercepted by `LauncherPanel`.
enum LauncherKeyAction: Sendable {
    case moveLeft
    case moveRight
    case moveUp
    case moveDown
    case launchSelected(newInstance: Bool)
    case quickLaunchSlot(Int)
    case revealSelectedInFinder
    case showInfoSelected
    case showQuickActionsSelected
    case focusSearch
    case recallPreviousSearch
    case toggleSpace
    case cycleCategory(forward: Bool)
    case escape
    case togglePeekHidden
    case openSettings
    case togglePresentationMode
    case toggleViewDisplayStyle
    case centerWindow
    case createNewFolder
    case toggleEditMode
    case undo
    case redo
    case zoomIn
    case zoomOut
    case zoomReset
    case switchSpaceSlot(Int)
    case cycleSpace(delta: Int)
}

/// Pure, unit-testable trackpad & scroll-wheel paging gate that locks axis and allows at most 1 page per physical gesture.
struct ScrollPageGate: Sendable {
    enum AxisLock: Equatable, Sendable {
        case none
        case horizontal
        case vertical
    }

    struct Decision: Equatable, Sendable {
        let consumed: Bool
        let pageDelta: Int?
        let dragOffsetX: CGFloat
    }

    static let commitThreshold: CGFloat = 120.0
    static let fastFlickDelta: CGFloat = 45.0
    static let fastFlickMinAccumulated: CGFloat = 65.0
    static let axisLockRatio: CGFloat = 1.5
    static let discreteCooldown: TimeInterval = 0.30

    private(set) var axisLock: AxisLock = .none
    private(set) var accumulatedX: CGFloat = 0
    private(set) var accumulatedY: CGFloat = 0
    private(set) var hasCommittedThisGesture: Bool = false
    private(set) var lastDiscreteTriggerTime: TimeInterval = -10.0

    mutating func resetGesture() {
        axisLock = .none
        accumulatedX = 0
        accumulatedY = 0
        hasCommittedThisGesture = false
    }

    mutating func process(
        deltaX: CGFloat,
        deltaY: CGFloat,
        phase: NSEvent.Phase,
        momentumPhase: NSEvent.Phase,
        hasPreciseDeltas: Bool,
        allowVerticalStepping: Bool,
        timestamp: TimeInterval
    ) -> Decision {
        // Discrete clicky mouse wheels: fixed cooldown so one wheel detent steps cleanly.
        if !hasPreciseDeltas {
            if abs(deltaX) > abs(deltaY) * Self.axisLockRatio, abs(deltaX) > 0.1 {
                guard timestamp - lastDiscreteTriggerTime >= Self.discreteCooldown else {
                    return Decision(consumed: true, pageDelta: nil, dragOffsetX: 0)
                }
                lastDiscreteTriggerTime = timestamp
                return Decision(consumed: true, pageDelta: deltaX < 0 ? 1 : -1, dragOffsetX: 0)
            }
            if allowVerticalStepping, abs(deltaY) > abs(deltaX) * Self.axisLockRatio, abs(deltaY) > 0.1 {
                guard timestamp - lastDiscreteTriggerTime >= Self.discreteCooldown else {
                    return Decision(consumed: true, pageDelta: nil, dragOffsetX: 0)
                }
                lastDiscreteTriggerTime = timestamp
                return Decision(consumed: true, pageDelta: deltaY < 0 ? 1 : -1, dragOffsetX: 0)
            }
            return Decision(consumed: false, pageDelta: nil, dragOffsetX: 0)
        }

        // Trackpad momentum phase must NEVER flip additional pages after finger lift.
        if !momentumPhase.isEmpty {
            let wasHorizontal = axisLock == .horizontal || hasCommittedThisGesture
            if momentumPhase.contains(.ended) || momentumPhase.contains(.cancelled) {
                resetGesture()
            }
            return Decision(consumed: wasHorizontal, pageDelta: nil, dragOffsetX: 0)
        }

        if phase.contains(.began) {
            resetGesture()
        }

        if phase.contains(.ended) || phase.contains(.cancelled) {
            let wasHorizontal = axisLock == .horizontal || hasCommittedThisGesture
            resetGesture()
            return Decision(consumed: wasHorizontal, pageDelta: nil, dragOffsetX: 0)
        }

        if hasCommittedThisGesture {
            return Decision(consumed: true, pageDelta: nil, dragOffsetX: 0)
        }

        accumulatedX += deltaX
        accumulatedY += deltaY

        let totalMotion = abs(accumulatedX) + abs(accumulatedY)
        if axisLock == .none && totalMotion >= 8.0 {
            if abs(accumulatedX) > abs(accumulatedY) * Self.axisLockRatio {
                axisLock = .horizontal
            } else if abs(accumulatedY) > abs(accumulatedX) * Self.axisLockRatio {
                axisLock = .vertical
            }
        }

        switch axisLock {
        case .none:
            return Decision(consumed: false, pageDelta: nil, dragOffsetX: 0)

        case .horizontal:
            let shouldCommit = abs(accumulatedX) >= Self.commitThreshold
                || (abs(deltaX) >= Self.fastFlickDelta && abs(accumulatedX) >= Self.fastFlickMinAccumulated)
            if shouldCommit {
                let direction = accumulatedX < 0 ? 1 : -1
                hasCommittedThisGesture = true
                return Decision(consumed: true, pageDelta: direction, dragOffsetX: 0)
            }
            let dampedOffset = max(-72.0, min(72.0, accumulatedX * 0.42))
            return Decision(consumed: true, pageDelta: nil, dragOffsetX: dampedOffset)

        case .vertical:
            guard allowVerticalStepping else {
                return Decision(consumed: false, pageDelta: nil, dragOffsetX: 0)
            }
            if abs(accumulatedY) >= Self.commitThreshold {
                let direction = accumulatedY < 0 ? 1 : -1
                hasCommittedThisGesture = true
                return Decision(consumed: true, pageDelta: direction, dragOffsetX: 0)
            }
            return Decision(consumed: true, pageDelta: nil, dragOffsetX: 0)
        }
    }
}

/// Coalesces high-rate 120Hz trackpad scroll deltas into strictly `<= 60 fps` batches for Battery Saver mode.
struct Scroll60HzAccumulator: Sendable {
    static let minFrameInterval: CFTimeInterval = 0.0160

    private(set) var pendingDeltaY: CGFloat = 0
    private(set) var lastRenderTimestamp: CFTimeInterval = 0

    mutating func enqueue(deltaY: CGFloat) {
        pendingDeltaY += deltaY
    }

    mutating func consumeIfDue(timestamp: CFTimeInterval) -> CGFloat? {
        guard abs(pendingDeltaY) >= 0.01 else {
            return nil
        }
        if lastRenderTimestamp > 0 && (timestamp - lastRenderTimestamp) < Self.minFrameInterval {
            return nil
        }
        lastRenderTimestamp = timestamp
        let delta = pendingDeltaY
        pendingDeltaY = 0
        return delta
    }

    mutating func reset() {
        pendingDeltaY = 0
        lastRenderTimestamp = 0
    }
}

/// Borderless translucent `NSPanel` supporting Floating/Fullscreen modes, native vertical scroll, phase-gated paging, and keyboard shortcuts.
final class LauncherPanel: NSPanel {
    var onKeyAction: ((LauncherKeyAction) -> Bool)?
    var onHorizontalSwipe: ((Int) -> Void)?
    var onCommandHoldChanged: ((Bool) -> Void)?
    var onIndirectTouchEvent: ((NSEvent) -> Void)?
    var onScrollWheelActivity: (() -> Void)?

    var isTextEditingFolderTitle: (() -> Bool)?
    var isSearchQueryEmpty: (() -> Bool)?
    var isPagedLayoutActive: (() -> Bool)?
    var isVerticalPageSteppingEnabled: (() -> Bool)?
    var isPinchSuppressingScroll: (() -> Bool)?
    var isBatterySaver60HzScrollActive: (() -> Bool)?
    var categoryBarWindowRectProvider: (() -> NSRect?)?

    private var pageGate = ScrollPageGate()
    private weak var cachedPrimaryVerticalScrollView: NSScrollView?
    private weak var activeThrottledScrollView: NSScrollView?
    private var scrollThrottleLink: CADisplayLink?
    private var scrollAccumulator = Scroll60HzAccumulator()
    private var scrollIdleTicks = 0
    private var commandKeyHeld = false

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        _ = onKeyAction?(.escape)
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .keyDown:
            if handleKeyDownEvent(event) {
                return
            }
        case .flagsChanged:
            handleFlagsChanged(event)
        case .scrollWheel:
            if handleScrollWheelIfNeeded(event) {
                return
            }
        case .gesture:
            onIndirectTouchEvent?(event)
        default:
            break
        }
        super.sendEvent(event)
    }

    private func handleFlagsChanged(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let isOnlyCommand = flags == [.command]
        if isOnlyCommand != commandKeyHeld {
            commandKeyHeld = isOnlyCommand
            onCommandHoldChanged?(isOnlyCommand)
        }
    }

    private func handleKeyDownEvent(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let keyCode = Int(event.keyCode)
        let char = event.charactersIgnoringModifiers?.lowercased() ?? ""

        // Cmd+Shift+. -> Peek Hidden Apps
        if flags == [.command, .shift], char == "." || keyCode == kVK_ANSI_Period {
            return onKeyAction?(.togglePeekHidden) ?? false
        }
        // Cmd+Shift+N -> New Folder
        if flags == [.command, .shift], char == "n" || keyCode == kVK_ANSI_N {
            return onKeyAction?(.createNewFolder) ?? false
        }
        // Cmd+Shift+Z -> Redo
        if flags == [.command, .shift], char == "z" || keyCode == kVK_ANSI_Z {
            return onKeyAction?(.redo) ?? false
        }
        // Cmd+Z -> Undo
        if flags == [.command], char == "z" || keyCode == kVK_ANSI_Z {
            return onKeyAction?(.undo) ?? false
        }
        // Cmd+E -> Toggle Edit Mode
        if flags == [.command], char == "e" || keyCode == kVK_ANSI_E {
            return onKeyAction?(.toggleEditMode) ?? false
        }
        // Cmd+, -> Settings
        if flags == [.command], char == "," || keyCode == kVK_ANSI_Comma {
            return onKeyAction?(.openSettings) ?? false
        }
        // Cmd+M -> Toggle Floating / Fullscreen
        if flags == [.command], char == "m" || keyCode == kVK_ANSI_M {
            return onKeyAction?(.togglePresentationMode) ?? false
        }
        // Cmd+L -> Toggle Grid / Compact List View
        if flags == [.command], char == "l" || keyCode == kVK_ANSI_L {
            return onKeyAction?(.toggleViewDisplayStyle) ?? false
        }
        // Cmd+K -> Focus Search
        if flags == [.command], char == "k" || keyCode == kVK_ANSI_K {
            return onKeyAction?(.focusSearch) ?? false
        }
        // Cmd+I -> App Info Popover
        if flags == [.command], char == "i" || keyCode == kVK_ANSI_I {
            return onKeyAction?(.showInfoSelected) ?? false
        }
        // Live Zoom: Cmd+= / Cmd++ / Cmd+- / Cmd+0
        if flags == [.command] || flags == [.command, .shift] {
            if char == "=" || char == "+" || keyCode == kVK_ANSI_Equal {
                return onKeyAction?(.zoomIn) ?? false
            }
            if char == "-" || keyCode == kVK_ANSI_Minus {
                return onKeyAction?(.zoomOut) ?? false
            }
            if flags == [.command] && (char == "0" || keyCode == kVK_ANSI_0) {
                return onKeyAction?(.zoomReset) ?? false
            }
        }

        // Cmd+Option+C -> Center Floating Window
        if flags == [.command, .option], char == "c" || keyCode == kVK_ANSI_C {
            return onKeyAction?(.centerWindow) ?? false
        }
        // Cmd+Option+1...9 -> Switch Space
        if flags == [.command, .option], let digitIndex = resolvedQuickLaunchDigit(char: char, keyCode: keyCode) {
            return onKeyAction?(.switchSpaceSlot(digitIndex)) ?? false
        }
        // Ctrl+Left / Ctrl+Right -> Cycle Space
        if flags == [.control] && keyCode == kVK_LeftArrow {
            return onKeyAction?(.cycleSpace(delta: -1)) ?? false
        }
        if flags == [.control] && keyCode == kVK_RightArrow {
            return onKeyAction?(.cycleSpace(delta: 1)) ?? false
        }

        // Cmd+1 ... Cmd+9 -> Quick Launch slot 0...8
        if flags == [.command], let digitIndex = resolvedQuickLaunchDigit(char: char, keyCode: keyCode) {
            return onKeyAction?(.quickLaunchSlot(digitIndex)) ?? false
        }

        // Escape always cascades progressively
        if keyCode == kVK_Escape {
            return onKeyAction?(.escape) ?? false
        }

        if isTextEditingFolderTitle?() == true {
            return false
        }

        // Cmd+Return -> Reveal in Finder
        if (keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter) && flags.contains(.command) {
            return onKeyAction?(.revealSelectedInFinder) ?? false
        }

        // Option+Return -> Launch New Instance
        if (keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter) && flags.contains(.option) {
            return onKeyAction?(.launchSelected(newInstance: true)) ?? false
        }

        // Return -> Launch selected app
        if (keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter) && flags.isEmpty {
            return onKeyAction?(.launchSelected(newInstance: false)) ?? false
        }

        // Tab / Shift+Tab -> Cycle categories
        if keyCode == kVK_Tab {
            let forward = !flags.contains(.shift)
            return onKeyAction?(.cycleCategory(forward: forward)) ?? false
        }

        // Space -> Quick Actions / Toggle folder when search is empty
        if keyCode == kVK_Space && flags.isEmpty && (isSearchQueryEmpty?() ?? true) {
            return onKeyAction?(.toggleSpace) ?? false
        }

        switch keyCode {
        case kVK_LeftArrow:
            if isSearchQueryEmpty?() ?? true || flags.contains(.option) {
                return onKeyAction?(.moveLeft) ?? false
            }
            return false
        case kVK_RightArrow:
            if isSearchQueryEmpty?() ?? true || flags.contains(.option) {
                return onKeyAction?(.moveRight) ?? false
            }
            return false
        case kVK_UpArrow:
            if flags.contains(.option) && (isSearchQueryEmpty?() ?? true) {
                return onKeyAction?(.recallPreviousSearch) ?? false
            }
            return onKeyAction?(.moveUp) ?? false
        case kVK_DownArrow:
            return onKeyAction?(.moveDown) ?? false
        default:
            return false
        }
    }

    private func resolvedQuickLaunchDigit(char: String, keyCode: Int) -> Int? {
        if let num = Int(char), (1...9).contains(num) {
            return num - 1
        }
        switch keyCode {
        case kVK_ANSI_1: return 0
        case kVK_ANSI_2: return 1
        case kVK_ANSI_3: return 2
        case kVK_ANSI_4: return 3
        case kVK_ANSI_5: return 4
        case kVK_ANSI_6: return 5
        case kVK_ANSI_7: return 6
        case kVK_ANSI_8: return 7
        case kVK_ANSI_9: return 8
        default: return nil
        }
    }

    /// Leaves vertical grid scrolling completely native in Vertical Scroll mode,
    /// isolates category bar scrolling, and applies phase-gated 1-page-per-swipe physics in Paged mode.
    private func handleScrollWheelIfNeeded(_ event: NSEvent) -> Bool {
        if isPinchSuppressingScroll?() == true {
            return true
        }
        LiveScrollGate.markScrollActivity(holdSeconds: 0.20)

        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY

        // Category bar isolation: horizontal scroll stays on bar; vertical scroll passes straight to the grid scroll view.
        if let barRect = categoryBarWindowRectProvider?(), barRect.contains(event.locationInWindow) {
            if abs(dy) > abs(dx) * 1.5,
               let gridScrollView = primaryVerticalGridScrollView() {
                gridScrollView.scrollWheel(with: event)
                return true
            }
            return false
        }

        // Continuous vertical mode: cap to 60 fps when Battery Saver requests it; otherwise let NSScrollView run at native 120Hz.
        guard isPagedLayoutActive?() == true else {
            if isBatterySaver60HzScrollActive?() == true,
               event.hasPreciseScrollingDeltas,
               abs(dy) >= abs(dx) * 0.5,
               let scrollView = verticalScrollViewUnder(windowPoint: event.locationInWindow) ?? primaryVerticalGridScrollView() {
                if event.phase.contains(.began) {
                    scrollAccumulator.reset()
                }
                scrollAccumulator.enqueue(deltaY: dy)
                scrollIdleTicks = 0
                activeThrottledScrollView = scrollView
                ensureBatterySaverScrollLink()
                return true
            }
            return false
        }

        let decision = pageGate.process(
            deltaX: dx,
            deltaY: dy,
            phase: event.phase,
            momentumPhase: event.momentumPhase,
            hasPreciseDeltas: event.hasPreciseScrollingDeltas,
            allowVerticalStepping: isVerticalPageSteppingEnabled?() ?? false,
            timestamp: event.timestamp
        )

        if let delta = decision.pageDelta {
            onHorizontalSwipe?(delta)
        }
        return decision.consumed
    }

    func cancelBatterySaverScrollThrottle() {
        if let link = scrollThrottleLink {
            link.invalidate()
            scrollThrottleLink = nil
        }
        activeThrottledScrollView = nil
        scrollAccumulator.reset()
        scrollIdleTicks = 0
    }

    private func ensureBatterySaverScrollLink() {
        guard scrollThrottleLink == nil else { return }
        let link = displayLink(target: self, selector: #selector(handleBatterySaverScrollTick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        scrollThrottleLink = link
    }

    @objc private func handleBatterySaverScrollTick(_ link: CADisplayLink) {
        guard isVisible,
              let scrollView = activeThrottledScrollView ?? primaryVerticalGridScrollView(),
              let docView = scrollView.documentView else {
            cancelBatterySaverScrollThrottle()
            return
        }

        if let dy = scrollAccumulator.consumeIfDue(timestamp: link.timestamp) {
            scrollIdleTicks = 0
            let clipBounds = scrollView.contentView.bounds
            let maxY = max(0, docView.bounds.height - clipBounds.height)
            let step = scrollView.contentView.isFlipped ? -dy : dy
            let nextY = min(max(0, clipBounds.origin.y + step), maxY)
            if abs(nextY - clipBounds.origin.y) > 0.1 {
                scrollView.contentView.setBoundsOrigin(NSPoint(x: clipBounds.origin.x, y: nextY))
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
        } else if abs(scrollAccumulator.pendingDeltaY) < 0.01 {
            scrollIdleTicks += 1
            if scrollIdleTicks >= 3 {
                cancelBatterySaverScrollThrottle()
            }
        }
    }

    private func verticalScrollViewUnder(windowPoint: NSPoint) -> NSScrollView? {
        var view = contentView?.hitTest(windowPoint)
        while let current = view {
            if let sv = current as? NSScrollView,
               sv.hasVerticalScroller || (sv.documentView?.frame.height ?? 0) > sv.frame.height + 2 {
                return sv
            }
            view = current.superview
        }
        return nil
    }

    private func primaryVerticalGridScrollView() -> NSScrollView? {
        if let cached = cachedPrimaryVerticalScrollView, cached.window === self {
            return cached
        }
        guard let root = contentView,
              let found = findVerticalScrollView(in: root) else {
            return nil
        }
        cachedPrimaryVerticalScrollView = found
        return found
    }

    private func findVerticalScrollView(in view: NSView) -> NSScrollView? {
        if let sv = view as? NSScrollView, sv.hasVerticalScroller || (sv.documentView?.frame.height ?? 0) > sv.frame.height {
            if let barRect = categoryBarWindowRectProvider?() {
                let svRect = sv.convert(sv.bounds, to: nil)
                if svRect.height > barRect.height * 2 {
                    return sv
                }
            } else {
                return sv
            }
        }
        for sub in view.subviews {
            if let found = findVerticalScrollView(in: sub) {
                return found
            }
        }
        return nil
    }
}
