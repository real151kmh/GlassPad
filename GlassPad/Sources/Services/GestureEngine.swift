import AppKit
import ApplicationServices
import Carbon
import Foundation
import IOKit.hidsystem
import Observation
import os

/// Coordinates global trackpad gestures, physical F4/Launchpad key capture, and zero-idle-wakeup Hot Corners.
@MainActor
@Observable
final class GestureEngine {
    private final class TapBox: @unchecked Sendable {
        var machPort: CFMachPort?
        var runLoopSource: CFRunLoopSource?
        let onTouchFrame: @MainActor @Sendable (TouchFrame) -> Void
        let onLaunchpadKey: @MainActor @Sendable () -> Void

        init(
            onTouchFrame: @escaping @MainActor @Sendable (TouchFrame) -> Void,
            onLaunchpadKey: @escaping @MainActor @Sendable () -> Void
        ) {
            self.onTouchFrame = onTouchFrame
            self.onLaunchpadKey = onLaunchpadKey
        }
    }

    private final class MonitorToken: @unchecked Sendable {
        let raw: Any
        init(_ raw: Any) { self.raw = raw }
    }

    private struct InternalMonitors: @unchecked Sendable {
        var tapBox: TapBox?
        var fallbackNSEventMonitor: MonitorToken?
        var hardwareKeyGlobalMonitor: MonitorToken?
        var hardwareKeyLocalMonitor: MonitorToken?
        var mouseGlobalMonitor: MonitorToken?
        var mouseLocalMonitor: MonitorToken?
    }

    private(set) var accessibilityGranted: Bool = false
    private(set) var inputMonitoringGranted: Bool = false
    private(set) var lastDetectedGestureDescription: String = "Waiting for gesture…"
    private(set) var lastDetectedTimestamp: Date?

    private var config = GestureConfiguration()
    private var analyzer = TouchGestureAnalyzer()
    private let monitorsLock = OSAllocatedUnfairLock(initialState: InternalMonitors())
    private var isLauncherOpenProvider: () -> Bool = { false }
    private var lastProcessedTouchTimestamp: TimeInterval = -1

    // Event-driven Hot Corner state (zero continuous polling timers!)
    private var activeCorner: HotCornerPosition?
    private var hotCornerDwellTask: Task<Void, Never>?
    private var hotCornerTriggeredForVisit = false

    var onTriggerGesture: ((TrackpadGestureType) -> Void)?
    var onHotCornerTriggered: ((HotCornerPosition) -> Void)?
    var onHardwareLaunchpadKeyTriggered: (() -> Void)?
    var onPinchProgress: ((Double) -> Void)?

    init() {
        refreshPermissions()
    }

    nonisolated deinit {
        teardownMonitorsSync()
    }

    var hasAnyTrackpadPermission: Bool {
        accessibilityGranted || inputMonitoringGranted
    }

    var permissionStatusLabel: String {
        if accessibilityGranted && inputMonitoringGranted {
            return "Accessibility & Input Monitoring Granted"
        } else if accessibilityGranted {
            return "Accessibility Granted"
        } else if inputMonitoringGranted {
            return "Input Monitoring Granted"
        }
        return "Permission Required for Global Trackpad Gestures"
    }

    func refreshPermissions() {
        accessibilityGranted = AXIsProcessTrusted()
        inputMonitoringGranted = CGPreflightListenEventAccess()
    }

    func requestAccessibilityPermission() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refreshPermissions()
    }

    func requestInputMonitoringPermission() {
        _ = CGRequestListenEventAccess()
        refreshPermissions()
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func openInputMonitoringSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    func openTrackpadMoreGesturesSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func configure(
        with newConfig: GestureConfiguration,
        isLauncherOpen: @escaping () -> Bool
    ) {
        self.config = newConfig
        self.isLauncherOpenProvider = isLauncherOpen
        refreshPermissions()
        stop()

        if newConfig.globalTrackpadGesturesEnabled || newConfig.useHardwareLaunchpadKey {
            startTrackpadAndKeyMonitoring(
                enableTrackpad: newConfig.globalTrackpadGesturesEnabled,
                enableLaunchpadKey: newConfig.useHardwareLaunchpadKey
            )
        }

        if !newConfig.enabledHotCorners.isEmpty {
            startEventDrivenHotCorners()
        }
    }

    func handleLocalTouchEvent(_ event: NSEvent, forceRecordDescription: Bool = false) {
        let touches = event.touches(matching: .any, in: nil)
        let points = touches.map(\.normalizedPosition)
        let frame = TouchFrame(timestamp: event.timestamp, points: points)
        processTouchFrame(frame, forceRecordDescription: forceRecordDescription)
    }

    func stop() {
        hotCornerDwellTask?.cancel()
        hotCornerDwellTask = nil
        activeCorner = nil
        hotCornerTriggeredForVisit = false
        lastProcessedTouchTimestamp = -1
        analyzer.reset()
        teardownMonitorsSync()
    }

    // MARK: - Touch & Launchpad Key Processing

    private func processTouchFrame(_ frame: TouchFrame, forceRecordDescription: Bool = false) {
        // Deduplicate duplicate timestamps so a frame is never counted twice
        guard forceRecordDescription || abs(frame.timestamp - lastProcessedTouchTimestamp) > 0.0001 else {
            return
        }
        lastProcessedTouchTimestamp = frame.timestamp

        let output = analyzer.process(
            frame: frame,
            config: config,
            isLauncherOpen: isLauncherOpenProvider()
        )

        if let progress = output.pinchProgress {
            onPinchProgress?(progress)
        }

        if let triggered = output.triggered {
            lastDetectedGestureDescription = triggered.displayName
            lastDetectedTimestamp = Date()
            if !forceRecordDescription {
                onTriggerGesture?(triggered)
            }
        } else if forceRecordDescription && frame.points.count >= 3 {
            lastDetectedGestureDescription = "Detected \(frame.points.count) fingers on trackpad"
            lastDetectedTimestamp = Date()
        }
    }

    private func handleHardwareLaunchpadKey() {
        lastDetectedGestureDescription = "Physical Launchpad Key (F4)"
        lastDetectedTimestamp = Date()
        onHardwareLaunchpadKeyTriggered?()
    }

    private func startTrackpadAndKeyMonitoring(enableTrackpad: Bool, enableLaunchpadKey: Bool) {
        var mask: CGEventMask = 0
        if enableTrackpad {
            mask |= CGEventMask(1 << 29) // NSEventTypeGesture
        }
        if enableLaunchpadKey {
            mask |= CGEventMask(1 << CGEventType.keyDown.rawValue)
            mask |= CGEventMask(1 << 14) // NX_SYSDEFINED media / Launchpad key
        }

        let box = TapBox(
            onTouchFrame: { [weak self] frame in
                self?.processTouchFrame(frame)
            },
            onLaunchpadKey: { [weak self] in
                self?.handleHardwareLaunchpadKey()
            }
        )

        let callback: CGEventTapCallBack = { _, type, cgEvent, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(cgEvent) }
            let box = Unmanaged<TapBox>.fromOpaque(userInfo).takeUnretainedValue()

            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let port = box.machPort {
                    CGEvent.tapEnable(tap: port, enable: true)
                }
                return Unmanaged.passUnretained(cgEvent)
            }

            if let nsEvent = NSEvent(cgEvent: cgEvent) {
                if nsEvent.type == .gesture {
                    let touches = nsEvent.touches(matching: .any, in: nil)
                    if !touches.isEmpty {
                        let frame = TouchFrame(
                            timestamp: nsEvent.timestamp,
                            points: touches.map(\.normalizedPosition)
                        )
                        Task { @MainActor in
                            box.onTouchFrame(frame)
                        }
                    }
                } else if GestureEngine.isLaunchpadHardwareKeyEvent(nsEvent) {
                    Task { @MainActor in
                        box.onLaunchpadKey()
                    }
                }
            }
            return Unmanaged.passUnretained(cgEvent)
        }

        var tapSucceeded = false
        if mask != 0,
           let port = CGEvent.tapCreate(
               tap: .cghidEventTap,
               place: .headInsertEventTap,
               options: .listenOnly,
               eventsOfInterest: mask,
               callback: callback,
               userInfo: Unmanaged.passUnretained(box).toOpaque()
           ) {
            box.machPort = port
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
            box.runLoopSource = source
            if let source {
                CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            }
            CGEvent.tapEnable(tap: port, enable: true)
            monitorsLock.withLock { $0.tapBox = box }
            tapSucceeded = true
        }

        // Only attach NSEvent global monitor as a fallback if CGEventTap could not be created (prevents double delivery)
        if !tapSucceeded && enableTrackpad {
            let fallback = NSEvent.addGlobalMonitorForEvents(matching: [.gesture]) { [weak self] event in
                let touches = event.touches(matching: .any, in: nil)
                guard !touches.isEmpty else { return }
                let frame = TouchFrame(timestamp: event.timestamp, points: touches.map(\.normalizedPosition))
                Task { @MainActor [weak self] in
                    self?.processTouchFrame(frame)
                }
            }
            let token = fallback.map { MonitorToken($0) }
            monitorsLock.withLock { $0.fallbackNSEventMonitor = token }
        }

        if enableLaunchpadKey && !tapSucceeded {
            let globalKeyMon = NSEvent.addGlobalMonitorForEvents(matching: [.systemDefined, .keyDown]) { [weak self] event in
                if Self.isLaunchpadHardwareKeyEvent(event) {
                    Task { @MainActor [weak self] in
                        self?.handleHardwareLaunchpadKey()
                    }
                }
            }
            let localKeyMon = NSEvent.addLocalMonitorForEvents(matching: [.systemDefined, .keyDown]) { [weak self] event in
                if Self.isLaunchpadHardwareKeyEvent(event) {
                    Task { @MainActor [weak self] in
                        self?.handleHardwareLaunchpadKey()
                    }
                    return nil
                }
                return event
            }
            let globalToken = globalKeyMon.map { MonitorToken($0) }
            let localToken = localKeyMon.map { MonitorToken($0) }
            monitorsLock.withLock {
                $0.hardwareKeyGlobalMonitor = globalToken
                $0.hardwareKeyLocalMonitor = localToken
            }
        }
    }

    private nonisolated static func isLaunchpadHardwareKeyEvent(_ event: NSEvent) -> Bool {
        if event.type == .keyDown {
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            // Physical F4 or Apple Launchpad HID keycode (131) with no modifiers
            if mods.isEmpty && (Int(event.keyCode) == kVK_F4 || event.keyCode == 131) {
                return true
            }
            return false
        }

        if event.type == .systemDefined && event.subtype.rawValue == 8 {
            let keyCode = (event.data1 & 0xFFFF0000) >> 16
            let keyState = ((event.data1 & 0xFF00) >> 8)
            let isKeyDown = keyState == 0x0A
            if isKeyDown && keyCode == Int(NX_KEYTYPE_LAUNCH_PANEL) {
                return true
            }
        }
        return false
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
        guard !config.enabledHotCorners.isEmpty else { return }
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

    private nonisolated func teardownMonitorsSync() {
        let captured = monitorsLock.withLock { state -> InternalMonitors in
            let old = state
            state = InternalMonitors()
            return old
        }

        if let mon = captured.fallbackNSEventMonitor { NSEvent.removeMonitor(mon.raw) }
        if let mon = captured.hardwareKeyGlobalMonitor { NSEvent.removeMonitor(mon.raw) }
        if let mon = captured.hardwareKeyLocalMonitor { NSEvent.removeMonitor(mon.raw) }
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
