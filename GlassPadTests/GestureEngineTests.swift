import XCTest
@testable import GlassPad

final class GestureEngineTests: XCTestCase {
    func testPinchIn4PinchIn5AndPinchOutDismiss() {
        var analyzer = TouchGestureAnalyzer()
        var config = GestureConfiguration()
        config.globalTrackpadGesturesEnabled = true
        config.sensitivity = 0.6

        // 4 fingers spread -> pinch inward
        let spread4 = [
            CGPoint(x: 0.2, y: 0.2),
            CGPoint(x: 0.8, y: 0.2),
            CGPoint(x: 0.2, y: 0.8),
            CGPoint(x: 0.8, y: 0.8),
        ]
        let pinched4 = [
            CGPoint(x: 0.45, y: 0.45),
            CGPoint(x: 0.55, y: 0.45),
            CGPoint(x: 0.45, y: 0.55),
            CGPoint(x: 0.55, y: 0.55),
        ]

        _ = analyzer.process(frame: TouchFrame(timestamp: 1.0, points: spread4), config: config, isLauncherOpen: false)
        let out4 = analyzer.process(frame: TouchFrame(timestamp: 1.1, points: pinched4), config: config, isLauncherOpen: false)
        XCTAssertEqual(out4.triggered, .pinchIn4)

        // 5 fingers spread -> pinch inward
        let spread5 = spread4 + [CGPoint(x: 0.5, y: 0.9)]
        let pinched5 = pinched4 + [CGPoint(x: 0.5, y: 0.52)]
        _ = analyzer.process(frame: TouchFrame(timestamp: 2.0, points: spread5), config: config, isLauncherOpen: false)
        let out5 = analyzer.process(frame: TouchFrame(timestamp: 2.1, points: pinched5), config: config, isLauncherOpen: false)
        XCTAssertEqual(out5.triggered, .pinchIn5)

        // Pinch Out while launcher is open -> dismiss
        _ = analyzer.process(frame: TouchFrame(timestamp: 3.0, points: pinched4), config: config, isLauncherOpen: true)
        let pinchOut = analyzer.process(frame: TouchFrame(timestamp: 3.1, points: spread4), config: config, isLauncherOpen: true)
        XCTAssertEqual(pinchOut.triggered, .pinchOutDismiss)
    }

    func testSwipesTapsAndConfigurationSerialization() throws {
        var analyzer = TouchGestureAnalyzer()
        var config = GestureConfiguration()
        config.enabledGestures = [.swipeDown4, .swipeUp4, .tap4, .doubleTap3]
        config.enabledHotCorners = [.topLeft, .bottomRight]
        config.hotCornerDwellSeconds = 0.35

        // 4-finger swipe down
        let top4 = [
            CGPoint(x: 0.3, y: 0.75),
            CGPoint(x: 0.43, y: 0.75),
            CGPoint(x: 0.56, y: 0.75),
            CGPoint(x: 0.7, y: 0.75),
        ]
        let bottom4 = [
            CGPoint(x: 0.3, y: 0.25),
            CGPoint(x: 0.43, y: 0.25),
            CGPoint(x: 0.56, y: 0.25),
            CGPoint(x: 0.7, y: 0.25),
        ]
        _ = analyzer.process(frame: TouchFrame(timestamp: 1.0, points: top4), config: config, isLauncherOpen: false)
        let swipeDown = analyzer.process(frame: TouchFrame(timestamp: 1.1, points: bottom4), config: config, isLauncherOpen: false)
        XCTAssertEqual(swipeDown.triggered, .swipeDown4)

        // 4-finger tap (quick down + lift)
        _ = analyzer.process(frame: TouchFrame(timestamp: 2.0, points: top4), config: config, isLauncherOpen: false)
        let tap4 = analyzer.process(frame: TouchFrame(timestamp: 2.08, points: []), config: config, isLauncherOpen: false)
        XCTAssertEqual(tap4.triggered, .tap4)

        // 3-finger double tap
        let threeFingers = Array(top4.prefix(3))
        _ = analyzer.process(frame: TouchFrame(timestamp: 3.0, points: threeFingers), config: config, isLauncherOpen: false)
        let firstTap = analyzer.process(frame: TouchFrame(timestamp: 3.06, points: []), config: config, isLauncherOpen: false)
        XCTAssertNil(firstTap.triggered)
        _ = analyzer.process(frame: TouchFrame(timestamp: 3.16, points: threeFingers), config: config, isLauncherOpen: false)
        let secondTap = analyzer.process(frame: TouchFrame(timestamp: 3.22, points: []), config: config, isLauncherOpen: false)
        XCTAssertEqual(secondTap.triggered, .doubleTap3)

        // Configuration Codable round-trip including overrideSystemGestures
        XCTAssertTrue(GestureConfiguration().overrideSystemGestures)
        config.overrideSystemGestures = false
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(GestureConfiguration.self, from: data)
        XCTAssertEqual(decoded, config)

        // Legacy JSON missing overrideSystemGestures defaults to true
        let legacyJSON = #"{"globalTrackpadGesturesEnabled":true,"sensitivity":0.55}"#.data(using: .utf8)!
        let decodedLegacy = try JSONDecoder().decode(GestureConfiguration.self, from: legacyJSON)
        XCTAssertTrue(decodedLegacy.globalTrackpadGesturesEnabled)
        XCTAssertTrue(decodedLegacy.overrideSystemGestures)
    }

    func testStaggeredFingerLandingRebaselinesWithoutBreakingPinchIn() {
        var analyzer = TouchGestureAnalyzer()
        var config = GestureConfiguration()
        config.globalTrackpadGesturesEnabled = true
        config.sensitivity = 0.55

        // Staggered landing: 3 tight fingers -> 4 wide fingers -> 5 wide fingers within 0.28s -> pinch in
        let land3 = [
            CGPoint(x: 0.45, y: 0.45),
            CGPoint(x: 0.50, y: 0.48),
            CGPoint(x: 0.55, y: 0.45),
        ]
        let land4 = [
            CGPoint(x: 0.2, y: 0.2),
            CGPoint(x: 0.8, y: 0.2),
            CGPoint(x: 0.2, y: 0.8),
            CGPoint(x: 0.8, y: 0.8),
        ]
        let land5 = land4 + [CGPoint(x: 0.5, y: 0.92)]
        let pinched5 = [
            CGPoint(x: 0.45, y: 0.45),
            CGPoint(x: 0.55, y: 0.45),
            CGPoint(x: 0.45, y: 0.55),
            CGPoint(x: 0.55, y: 0.55),
            CGPoint(x: 0.50, y: 0.53),
        ]

        _ = analyzer.process(frame: TouchFrame(timestamp: 1.00, points: land3), config: config, isLauncherOpen: false)
        _ = analyzer.process(frame: TouchFrame(timestamp: 1.03, points: land4), config: config, isLauncherOpen: false)
        let settle5 = analyzer.process(frame: TouchFrame(timestamp: 1.06, points: land5), config: config, isLauncherOpen: false)
        XCTAssertNil(settle5.triggered)

        let out = analyzer.process(frame: TouchFrame(timestamp: 1.14, points: pinched5), config: config, isLauncherOpen: false)
        XCTAssertEqual(out.triggered, .pinchIn5)
        XCTAssertTrue(out.shouldSuppressSystemEvent)
    }

    func testInteractivePinchOpenFollowsProgressCommitsAndCancels() {
        var analyzer = TouchGestureAnalyzer()
        var config = GestureConfiguration()
        config.globalTrackpadGesturesEnabled = true
        config.sensitivity = 0.55 // pinchDeltaThreshold ≈ 0.199

        let spread4 = [
            CGPoint(x: 0.2, y: 0.2),
            CGPoint(x: 0.8, y: 0.2),
            CGPoint(x: 0.2, y: 0.8),
            CGPoint(x: 0.8, y: 0.8),
        ]
        let slightIn4 = [
            CGPoint(x: 0.215, y: 0.215),
            CGPoint(x: 0.785, y: 0.215),
            CGPoint(x: 0.215, y: 0.785),
            CGPoint(x: 0.785, y: 0.785),
        ]
        let halfIn4 = [
            CGPoint(x: 0.236, y: 0.236),
            CGPoint(x: 0.764, y: 0.236),
            CGPoint(x: 0.236, y: 0.764),
            CGPoint(x: 0.764, y: 0.764),
        ]

        _ = analyzer.process(frame: TouchFrame(timestamp: 1.00, points: spread4), config: config, isLauncherOpen: false)

        // Slow tiny pinch (~0.25 progress) released -> cancels
        let midCancel = analyzer.process(frame: TouchFrame(timestamp: 1.50, points: slightIn4), config: config, isLauncherOpen: false)
        if case .changed(let dir, let progress, _) = midCancel.interactivePinch {
            XCTAssertEqual(dir, .opening)
            XCTAssertGreaterThan(progress, 0.0)
            XCTAssertLessThan(progress, 0.42)
        } else {
            XCTFail("Expected .changed opening phase")
        }
        XCTAssertNil(midCancel.triggered)
        XCTAssertTrue(midCancel.shouldSuppressSystemEvent)

        let cancelled = analyzer.process(frame: TouchFrame(timestamp: 1.60, points: []), config: config, isLauncherOpen: false)
        if case .ended(let dir, let completed, _) = cancelled.interactivePinch {
            XCTAssertEqual(dir, .opening)
            XCTAssertFalse(completed)
        } else {
            XCTFail("Expected .ended cancelled opening phase")
        }
        XCTAssertNil(cancelled.triggered)

        // Pinch past ~50% and lift -> commits
        _ = analyzer.process(frame: TouchFrame(timestamp: 2.00, points: spread4), config: config, isLauncherOpen: false)
        let midCommit = analyzer.process(frame: TouchFrame(timestamp: 2.15, points: halfIn4), config: config, isLauncherOpen: false)
        if case .changed(let dir, let progress, _) = midCommit.interactivePinch {
            XCTAssertEqual(dir, .opening)
            XCTAssertGreaterThanOrEqual(progress, 0.42)
        } else {
            XCTFail("Expected .changed >= 0.42 opening phase")
        }

        let committed = analyzer.process(frame: TouchFrame(timestamp: 2.20, points: []), config: config, isLauncherOpen: false)
        if case .ended(let dir, let completed, _) = committed.interactivePinch {
            XCTAssertEqual(dir, .opening)
            XCTAssertTrue(completed)
        } else {
            XCTFail("Expected .ended committed opening phase")
        }
        XCTAssertEqual(committed.triggered, .pinchIn4)
    }

    func testInteractivePinchCloseFollowsProgressCommitsAndCancels() {
        var analyzer = TouchGestureAnalyzer()
        var config = GestureConfiguration()
        config.globalTrackpadGesturesEnabled = true
        config.sensitivity = 0.55

        let pinched4 = [
            CGPoint(x: 0.40, y: 0.40),
            CGPoint(x: 0.60, y: 0.40),
            CGPoint(x: 0.40, y: 0.60),
            CGPoint(x: 0.60, y: 0.60),
        ]
        let slightOut4 = [
            CGPoint(x: 0.395, y: 0.395),
            CGPoint(x: 0.605, y: 0.395),
            CGPoint(x: 0.395, y: 0.605),
            CGPoint(x: 0.605, y: 0.605),
        ]
        let midOut4 = [
            CGPoint(x: 0.388, y: 0.388),
            CGPoint(x: 0.612, y: 0.388),
            CGPoint(x: 0.388, y: 0.612),
            CGPoint(x: 0.612, y: 0.612),
        ]

        _ = analyzer.process(frame: TouchFrame(timestamp: 1.00, points: pinched4), config: config, isLauncherOpen: true)
        let smallOut = analyzer.process(frame: TouchFrame(timestamp: 1.60, points: slightOut4), config: config, isLauncherOpen: true)
        if case .changed(let dir, let progress, _) = smallOut.interactivePinch {
            XCTAssertEqual(dir, .closing)
            XCTAssertGreaterThan(progress, 0.0)
            XCTAssertLessThan(progress, 0.42)
        } else {
            XCTFail("Expected .changed closing phase")
        }

        let cancelled = analyzer.process(frame: TouchFrame(timestamp: 1.65, points: []), config: config, isLauncherOpen: true)
        if case .ended(let dir, let completed, _) = cancelled.interactivePinch {
            XCTAssertEqual(dir, .closing)
            XCTAssertFalse(completed)
        } else {
            XCTFail("Expected .ended cancelled closing phase")
        }

        // Larger spread (>42%) released early to 3 fingers -> commits dismiss
        _ = analyzer.process(frame: TouchFrame(timestamp: 2.00, points: pinched4), config: config, isLauncherOpen: true)
        let biggerOut = analyzer.process(frame: TouchFrame(timestamp: 2.15, points: midOut4), config: config, isLauncherOpen: true)
        if case .changed(let dir, let progress, _) = biggerOut.interactivePinch {
            XCTAssertEqual(dir, .closing)
            XCTAssertGreaterThanOrEqual(progress, 0.42)
        } else {
            XCTFail("Expected .changed >= 0.42 closing phase")
        }

        let committed = analyzer.process(frame: TouchFrame(timestamp: 2.20, points: Array(midOut4.prefix(3))), config: config, isLauncherOpen: true)
        if case .ended(let dir, let completed, _) = committed.interactivePinch {
            XCTAssertEqual(dir, .closing)
            XCTAssertTrue(completed)
        } else {
            XCTFail("Expected .ended committed closing phase")
        }
        XCTAssertEqual(committed.triggered, .pinchOutDismiss)
    }

    func testSelectiveSystemEventSuppressionPreservesHorizontalSwipeAndClosedShowDesktop() {
        var config = GestureConfiguration()
        config.globalTrackpadGesturesEnabled = true
        config.enabledGestures = [.pinchIn4, .pinchIn5, .pinchOutDismiss]

        // 4-finger horizontal Space switch must NOT be suppressed
        XCTAssertFalse(
            TouchGestureAnalyzer.shouldSuppress(
                count: 4,
                isLauncherOpen: false,
                spreadRatio: 0.0,
                spreadDelta: 0.002,
                dx: 0.14,
                dy: 0.01,
                config: config
            )
        )

        // Pinch-out (Show Desktop) while launcher is closed must NOT be suppressed
        XCTAssertFalse(
            TouchGestureAnalyzer.shouldSuppress(
                count: 4,
                isLauncherOpen: false,
                spreadRatio: 0.12,
                spreadDelta: 0.04,
                dx: 0.0,
                dy: 0.0,
                config: config
            )
        )

        // Pinch-in while launcher is closed MUST be suppressed
        XCTAssertTrue(
            TouchGestureAnalyzer.shouldSuppress(
                count: 4,
                isLauncherOpen: false,
                spreadRatio: -0.08,
                spreadDelta: -0.03,
                dx: 0.0,
                dy: 0.0,
                config: config
            )
        )

        // Pinch-out while launcher is open MUST be suppressed
        XCTAssertTrue(
            TouchGestureAnalyzer.shouldSuppress(
                count: 4,
                isLauncherOpen: true,
                spreadRatio: 0.08,
                spreadDelta: 0.03,
                dx: 0.0,
                dy: 0.0,
                config: config
            )
        )
    }

    @MainActor
    func testLaunchpadHardwareKeyMatchingKeyDownAndKeyUp() {
        XCTAssertEqual(GestureEngine.matchLaunchpadKey(isKeyDown: true, isKeyUp: false, keyCode: 131, hasModifiers: false), .keyDown)
        XCTAssertEqual(GestureEngine.matchLaunchpadKey(isKeyDown: false, isKeyUp: true, keyCode: 131, hasModifiers: false), .keyUp)
        XCTAssertEqual(GestureEngine.matchLaunchpadKey(isKeyDown: true, isKeyUp: false, keyCode: 131, hasModifiers: true), .none)

        let launchPanelDown = (Int(NX_KEYTYPE_LAUNCH_PANEL) << 16) | (0x0A << 8)
        let launchPanelUp = (Int(NX_KEYTYPE_LAUNCH_PANEL) << 16) | (0x0B << 8)
        XCTAssertEqual(GestureEngine.matchSystemDefinedLaunchpadKey(subtype: 8, data1: launchPanelDown), .keyDown)
        XCTAssertEqual(GestureEngine.matchSystemDefinedLaunchpadKey(subtype: 8, data1: launchPanelUp), .keyUp)
        XCTAssertEqual(GestureEngine.matchSystemDefinedLaunchpadKey(subtype: 7, data1: launchPanelDown), .none)
    }

    @MainActor
    func testSystemConflictResolverMapsEachEnabledTrigger() {
        let snapshot = SystemGesturePrefsSnapshot(
            showLaunchpadGestureEnabled: nil,
            showDesktopGestureEnabled: true,
            showAppExposeGestureEnabled: false,
            showMissionControlGestureEnabled: true,
            fourFingerPinchGesture: 2,
            fiveFingerPinchGesture: 2,
            fourFingerVertSwipeGesture: 2,
            threeFingerTapGesture: 0
        )

        // .tap4 alone produces zero conflicts
        var tapOnly = GestureConfiguration()
        tapOnly.globalTrackpadGesturesEnabled = true
        tapOnly.useHardwareLaunchpadKey = false
        tapOnly.enabledGestures = [.tap4]
        XCTAssertTrue(GestureEngine.resolveSystemConflicts(for: tapOnly, snapshot: snapshot, isMacOS26OrLater: true).isEmpty)

        // All conflicting triggers + F4 key produce explicit entries
        var fullConfig = GestureConfiguration()
        fullConfig.globalTrackpadGesturesEnabled = true
        fullConfig.useHardwareLaunchpadKey = true
        fullConfig.enabledGestures = [.pinchIn4, .pinchIn5, .pinchOutDismiss, .swipeDown4, .swipeUp4, .doubleTap3]

        let conflicts = GestureEngine.resolveSystemConflicts(for: fullConfig, snapshot: snapshot, isMacOS26OrLater: true)
        XCTAssertEqual(conflicts.map(\.id), [
            "pinch-in-launchpad",
            "pinch-out-desktop",
            "swipe-down-expose",
            "swipe-up-mission-control",
            "double-tap-3-lookup",
            "hardware-f4-launchpad",
        ])
        XCTAssertEqual(conflicts[0].isEnabledInMacOS, true)
        XCTAssertEqual(conflicts[1].isEnabledInMacOS, true)
        XCTAssertEqual(conflicts[2].isEnabledInMacOS, false)
        XCTAssertEqual(conflicts[3].isEnabledInMacOS, true)
        XCTAssertEqual(conflicts[4].isEnabledInMacOS, false)
        XCTAssertNil(conflicts[5].isEnabledInMacOS)
        XCTAssertEqual(conflicts[4].destination, .trackpadPointClick)
    }

    func testThreeFingerPinchAndActionGroupingCoverage() {
        // Every TrackpadGestureType belongs to exactly one GestureActionGroup
        let grouped = GestureActionGroup.allCases.flatMap(\.gestures)
        XCTAssertEqual(Set(grouped), Set(TrackpadGestureType.allCases))
        XCTAssertEqual(grouped.count, TrackpadGestureType.allCases.count)

        var analyzer = TouchGestureAnalyzer()
        var config = GestureConfiguration()
        config.globalTrackpadGesturesEnabled = true
        config.enabledGestures = [.pinchIn3, .pinchOut3Dismiss]
        config.sensitivity = 0.6

        let spread3 = [
            CGPoint(x: 0.25, y: 0.25),
            CGPoint(x: 0.75, y: 0.25),
            CGPoint(x: 0.50, y: 0.78),
        ]
        let slightlyIn3 = [
            CGPoint(x: 0.27, y: 0.27),
            CGPoint(x: 0.73, y: 0.27),
            CGPoint(x: 0.50, y: 0.75),
        ]
        let pinched3 = [
            CGPoint(x: 0.45, y: 0.44),
            CGPoint(x: 0.55, y: 0.44),
            CGPoint(x: 0.50, y: 0.55),
        ]

        // 3-finger pinch-in tracks interactively and triggers .pinchIn3
        _ = analyzer.process(frame: TouchFrame(timestamp: 1.00, points: spread3), config: config, isLauncherOpen: false)
        let midOpen = analyzer.process(frame: TouchFrame(timestamp: 1.08, points: slightlyIn3), config: config, isLauncherOpen: false)
        if case .changed(let dir, let progress, _) = midOpen.interactivePinch {
            XCTAssertEqual(dir, .opening)
            XCTAssertGreaterThan(progress, 0.0)
        } else {
            XCTFail("Expected .changed opening phase for 3-finger pinch")
        }
        let fullOpen = analyzer.process(frame: TouchFrame(timestamp: 1.15, points: pinched3), config: config, isLauncherOpen: false)
        XCTAssertEqual(fullOpen.triggered, .pinchIn3)
        XCTAssertTrue(fullOpen.shouldSuppressSystemEvent)

        // 3-finger pinch-out dismisses when launcher is open
        _ = analyzer.process(frame: TouchFrame(timestamp: 2.00, points: pinched3), config: config, isLauncherOpen: true)
        let fullClose = analyzer.process(frame: TouchFrame(timestamp: 2.15, points: spread3), config: config, isLauncherOpen: true)
        XCTAssertEqual(fullClose.triggered, .pinchOut3Dismiss)
        XCTAssertTrue(fullClose.shouldSuppressSystemEvent)

        // Staggered 3 -> 4 finger landing with both pinchIn3 & pinchIn4 enabled resolves cleanly to .pinchIn4
        var dualConfig = config
        dualConfig.enabledGestures = [.pinchIn3, .pinchIn4, .pinchOutDismiss]
        var staggered = TouchGestureAnalyzer()
        let land4 = spread3 + [CGPoint(x: 0.80, y: 0.80)]
        let pinched4 = pinched3 + [CGPoint(x: 0.54, y: 0.54)]
        _ = staggered.process(frame: TouchFrame(timestamp: 3.00, points: spread3), config: dualConfig, isLauncherOpen: false)
        let beforeGrace = staggered.process(frame: TouchFrame(timestamp: 3.02, points: slightlyIn3), config: dualConfig, isLauncherOpen: false)
        XCTAssertNil(beforeGrace.interactivePinch)
        _ = staggered.process(frame: TouchFrame(timestamp: 3.04, points: land4), config: dualConfig, isLauncherOpen: false)
        let dualOut = staggered.process(frame: TouchFrame(timestamp: 3.12, points: pinched4), config: dualConfig, isLauncherOpen: false)
        XCTAssertEqual(dualOut.triggered, .pinchIn4)
    }

    @MainActor
    func testAccessibilityPermissionTitleMatchesMacOSVersion() {
        XCTAssertEqual(GestureEngine.accessibilityPermissionTitle(macOSMajorVersion: 27), "Device Control & Data Access")
        XCTAssertEqual(GestureEngine.accessibilityPermissionTitle(macOSMajorVersion: 26), "Accessibility")
        XCTAssertEqual(GestureEngine.accessibilityPermissionTitle(macOSMajorVersion: 15), "Accessibility")
    }

    @MainActor
    func testSpotlightTrackpadAppBrowseConflictOverrideOnMacOS26Plus() {
        var config = GestureConfiguration()
        config.globalTrackpadGesturesEnabled = true
        config.useHardwareLaunchpadKey = false
        config.enabledGestures = [.pinchIn4, .pinchOutDismiss]

        // On macOS 26/27, turning off Apps writes com.apple.Spotlight.trackpadAppBrowseEnabled = false
        // even while TrackpadFourFingerPinchGesture stays 2 because Show Desktop shares it.
        let disabledSnapshot = SystemGesturePrefsSnapshot(
            showLaunchpadGestureEnabled: nil,
            showDesktopGestureEnabled: true,
            fourFingerPinchGesture: 2,
            fiveFingerPinchGesture: 2,
            trackpadAppBrowseEnabled: false
        )
        let disabledConflicts = GestureEngine.resolveSystemConflicts(
            for: config,
            snapshot: disabledSnapshot,
            isMacOS26OrLater: true
        )
        XCTAssertEqual(disabledConflicts.first(where: { $0.id == "pinch-in-launchpad" })?.isEnabledInMacOS, false)
        XCTAssertEqual(disabledConflicts.first(where: { $0.id == "pinch-out-desktop" })?.isEnabledInMacOS, true)

        let enabledSnapshot = SystemGesturePrefsSnapshot(
            showLaunchpadGestureEnabled: nil,
            showDesktopGestureEnabled: true,
            fourFingerPinchGesture: 2,
            fiveFingerPinchGesture: 2,
            trackpadAppBrowseEnabled: true
        )
        let enabledConflicts = GestureEngine.resolveSystemConflicts(
            for: config,
            snapshot: enabledSnapshot,
            isMacOS26OrLater: true
        )
        XCTAssertEqual(enabledConflicts.first(where: { $0.id == "pinch-in-launchpad" })?.isEnabledInMacOS, true)
    }
}
