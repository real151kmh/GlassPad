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
        _ = analyzer.process(frame: TouchFrame(timestamp: 1.1, points: pinched4), config: config, isLauncherOpen: false)
        let out4 = analyzer.process(frame: TouchFrame(timestamp: 1.15, points: []), config: config, isLauncherOpen: false)
        XCTAssertEqual(out4.triggered, .pinchIn4)

        // 5 fingers spread -> pinch inward
        let spread5 = spread4 + [CGPoint(x: 0.5, y: 0.9)]
        let pinched5 = pinched4 + [CGPoint(x: 0.5, y: 0.52)]
        _ = analyzer.process(frame: TouchFrame(timestamp: 2.0, points: spread5), config: config, isLauncherOpen: false)
        _ = analyzer.process(frame: TouchFrame(timestamp: 2.1, points: pinched5), config: config, isLauncherOpen: false)
        let out5 = analyzer.process(frame: TouchFrame(timestamp: 2.15, points: []), config: config, isLauncherOpen: false)
        XCTAssertEqual(out5.triggered, .pinchIn5)

        // Pinch Out while launcher is open -> dismiss
        _ = analyzer.process(frame: TouchFrame(timestamp: 3.0, points: pinched4), config: config, isLauncherOpen: true)
        _ = analyzer.process(frame: TouchFrame(timestamp: 3.1, points: spread4), config: config, isLauncherOpen: true)
        let pinchOut = analyzer.process(frame: TouchFrame(timestamp: 3.15, points: []), config: config, isLauncherOpen: true)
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

        let pinchMoved = analyzer.process(frame: TouchFrame(timestamp: 1.14, points: pinched5), config: config, isLauncherOpen: false)
        XCTAssertTrue(pinchMoved.shouldSuppressSystemEvent)
        if case .changed(let dir, let progress, _) = pinchMoved.interactivePinch {
            XCTAssertEqual(dir, .opening)
            XCTAssertEqual(progress, 1.0, accuracy: 0.001)
        } else {
            XCTFail("Expected interactive .changed for staggered 5-finger pinch")
        }

        let out = analyzer.process(frame: TouchFrame(timestamp: 1.18, points: []), config: config, isLauncherOpen: false)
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
        tapOnly.enabledGestures = [.tap4]
        XCTAssertTrue(GestureEngine.resolveSystemConflicts(for: tapOnly, snapshot: snapshot, isMacOS26OrLater: true).isEmpty)

        // All conflicting triggers produce explicit entries
        var fullConfig = GestureConfiguration()
        fullConfig.globalTrackpadGesturesEnabled = true
        fullConfig.enabledGestures = [.pinchIn4, .pinchIn5, .pinchOutDismiss, .pinchOut5Dismiss, .swipeDown4, .swipeUp4, .doubleTap3]

        let conflicts = GestureEngine.resolveSystemConflicts(for: fullConfig, snapshot: snapshot, isMacOS26OrLater: true)
        XCTAssertEqual(conflicts.map(\.id), [
            "pinch-in-launchpad",
            "pinch-out-desktop",
            "swipe-down-expose",
            "swipe-up-mission-control",
            "double-tap-3-lookup",
        ])
        XCTAssertEqual(conflicts[0].isEnabledInMacOS, true)
        XCTAssertEqual(conflicts[1].isEnabledInMacOS, true)
        XCTAssertEqual(conflicts[2].isEnabledInMacOS, false)
        XCTAssertEqual(conflicts[3].isEnabledInMacOS, true)
        XCTAssertEqual(conflicts[4].isEnabledInMacOS, false)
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
        _ = analyzer.process(frame: TouchFrame(timestamp: 1.15, points: pinched3), config: config, isLauncherOpen: false)
        let fullOpen = analyzer.process(frame: TouchFrame(timestamp: 1.19, points: []), config: config, isLauncherOpen: false)
        XCTAssertEqual(fullOpen.triggered, .pinchIn3)
        XCTAssertTrue(fullOpen.shouldSuppressSystemEvent)

        // 3-finger pinch-out dismisses when launcher is open
        _ = analyzer.process(frame: TouchFrame(timestamp: 2.00, points: pinched3), config: config, isLauncherOpen: true)
        _ = analyzer.process(frame: TouchFrame(timestamp: 2.15, points: spread3), config: config, isLauncherOpen: true)
        let fullClose = analyzer.process(frame: TouchFrame(timestamp: 2.19, points: []), config: config, isLauncherOpen: true)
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
        _ = staggered.process(frame: TouchFrame(timestamp: 3.12, points: pinched4), config: dualConfig, isLauncherOpen: false)
        let dualOut = staggered.process(frame: TouchFrame(timestamp: 3.16, points: []), config: dualConfig, isLauncherOpen: false)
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

    func testAwaitingReleasePreventsPhantomReverseAndAllowsFastRePinch() {
        var analyzer = TouchGestureAnalyzer()
        var config = GestureConfiguration()
        config.globalTrackpadGesturesEnabled = true
        config.sensitivity = 0.55

        let spread4 = [
            CGPoint(x: 0.2, y: 0.2),
            CGPoint(x: 0.8, y: 0.2),
            CGPoint(x: 0.2, y: 0.8),
            CGPoint(x: 0.8, y: 0.8),
        ]
        let slightlyRelaxedPinch4 = [
            CGPoint(x: 0.447, y: 0.447),
            CGPoint(x: 0.553, y: 0.447),
            CGPoint(x: 0.447, y: 0.553),
            CGPoint(x: 0.553, y: 0.553),
        ]
        let pinched4 = [
            CGPoint(x: 0.45, y: 0.45),
            CGPoint(x: 0.55, y: 0.45),
            CGPoint(x: 0.45, y: 0.55),
            CGPoint(x: 0.55, y: 0.55),
        ]

        _ = analyzer.process(frame: TouchFrame(timestamp: 1.00, points: spread4), config: config, isLauncherOpen: false)
        _ = analyzer.process(frame: TouchFrame(timestamp: 1.08, points: pinched4), config: config, isLauncherOpen: false)

        // Slight finger relaxation before lift keeps tracking opening with high progress and never phantom-dismisses.
        let relaxHold = analyzer.process(frame: TouchFrame(timestamp: 1.12, points: slightlyRelaxedPinch4), config: config, isLauncherOpen: false)
        XCTAssertNil(relaxHold.triggered)
        XCTAssertTrue(relaxHold.shouldSuppressSystemEvent)

        // Fingers lift -> commits opening without requiring re-pinch
        let lift = analyzer.process(frame: TouchFrame(timestamp: 1.16, points: []), config: config, isLauncherOpen: false)
        XCTAssertEqual(lift.triggered, .pinchIn4)

        // Immediate opposite pinch-out after lift works cleanly (no 0.45s dead lockout)
        _ = analyzer.process(frame: TouchFrame(timestamp: 1.24, points: pinched4), config: config, isLauncherOpen: true)
        _ = analyzer.process(frame: TouchFrame(timestamp: 1.32, points: spread4), config: config, isLauncherOpen: true)
        let quickClose = analyzer.process(frame: TouchFrame(timestamp: 1.36, points: []), config: config, isLauncherOpen: true)
        XCTAssertEqual(quickClose.triggered, .pinchOutDismiss)
    }

    func testStaleTimestampGapResetsTrackingAndThumbAnchoredPinchSucceeds() {
        var analyzer = TouchGestureAnalyzer()
        var config = GestureConfiguration()
        config.globalTrackpadGesturesEnabled = true
        config.sensitivity = 0.55

        let spread4 = [
            CGPoint(x: 0.2, y: 0.2),
            CGPoint(x: 0.8, y: 0.2),
            CGPoint(x: 0.2, y: 0.8),
            CGPoint(x: 0.8, y: 0.8),
        ]
        // Simulate a stale partial open frame whose lift frame was dropped
        _ = analyzer.process(frame: TouchFrame(timestamp: 1.00, points: spread4), config: config, isLauncherOpen: false)
        let mid = analyzer.process(
            frame: TouchFrame(timestamp: 1.06, points: [
                CGPoint(x: 0.236, y: 0.236),
                CGPoint(x: 0.764, y: 0.236),
                CGPoint(x: 0.236, y: 0.764),
                CGPoint(x: 0.764, y: 0.764),
            ]),
            config: config,
            isLauncherOpen: false
        )
        XCTAssertNotNil(mid.interactivePinch)

        // After > 0.65s gap, stale gesture resolves cleanly without staying stuck
        let staleFlush = analyzer.process(frame: TouchFrame(timestamp: 1.75, points: spread4), config: config, isLauncherOpen: false)
        if case .ended(let dir, let completed, _) = staleFlush.interactivePinch {
            XCTAssertEqual(dir, .opening)
            XCTAssertTrue(completed)
        } else {
            XCTFail("Expected stale-gap resolution .ended phase")
        }

        // Real MacBook thumb-anchored pinch: thumb stays at bottom-left while 3 fingers sweep toward it (centroid shifts noticeably).
        var thumbAnalyzer = TouchGestureAnalyzer()
        let anchoredStart = [
            CGPoint(x: 0.20, y: 0.20),
            CGPoint(x: 0.78, y: 0.78),
            CGPoint(x: 0.68, y: 0.84),
            CGPoint(x: 0.85, y: 0.68),
        ]
        let anchoredEnd = [
            CGPoint(x: 0.20, y: 0.20),
            CGPoint(x: 0.36, y: 0.36),
            CGPoint(x: 0.32, y: 0.38),
            CGPoint(x: 0.38, y: 0.32),
        ]
        _ = thumbAnalyzer.process(frame: TouchFrame(timestamp: 2.00, points: anchoredStart), config: config, isLauncherOpen: false)
        _ = thumbAnalyzer.process(frame: TouchFrame(timestamp: 2.12, points: anchoredEnd), config: config, isLauncherOpen: false)
        let anchoredOut = thumbAnalyzer.process(frame: TouchFrame(timestamp: 2.16, points: []), config: config, isLauncherOpen: false)
        XCTAssertEqual(anchoredOut.triggered, .pinchIn4)
    }

    func testDynamicBidirectionalPinchInThenOutWithoutLiftingCancelsAndReOpens() {
        var analyzer = TouchGestureAnalyzer()
        var config = GestureConfiguration()
        config.globalTrackpadGesturesEnabled = true
        config.sensitivity = 0.55

        let spread4 = [
            CGPoint(x: 0.20, y: 0.20),
            CGPoint(x: 0.80, y: 0.20),
            CGPoint(x: 0.20, y: 0.80),
            CGPoint(x: 0.80, y: 0.80),
        ]
        let tightPinch4 = [
            CGPoint(x: 0.45, y: 0.45),
            CGPoint(x: 0.55, y: 0.45),
            CGPoint(x: 0.45, y: 0.55),
            CGPoint(x: 0.55, y: 0.55),
        ]
        let semiOpen4 = [
            CGPoint(x: 0.34, y: 0.34),
            CGPoint(x: 0.66, y: 0.34),
            CGPoint(x: 0.34, y: 0.66),
            CGPoint(x: 0.66, y: 0.66),
        ]

        // 1. Pinch in all the way past 1.0, then without lifting spread back out -> progress drops < 0.2 and lift cancels
        _ = analyzer.process(frame: TouchFrame(timestamp: 1.00, points: spread4), config: config, isLauncherOpen: false)
        let overshot = analyzer.process(frame: TouchFrame(timestamp: 1.12, points: tightPinch4), config: config, isLauncherOpen: false)
        if case .changed(let dir, let p, _) = overshot.interactivePinch {
            XCTAssertEqual(dir, .opening)
            XCTAssertEqual(p, 1.0, accuracy: 0.001)
        } else {
            XCTFail("Expected .changed opening at 1.0")
        }
        XCTAssertNil(overshot.triggered)

        // Reverse in the same gesture without lifting
        let reversedOut = analyzer.process(frame: TouchFrame(timestamp: 1.24, points: spread4), config: config, isLauncherOpen: false)
        if case .changed(let dir, let p, _) = reversedOut.interactivePinch {
            XCTAssertEqual(dir, .opening)
            XCTAssertLessThan(p, 0.20)
        } else {
            XCTFail("Expected reversed .changed opening progress < 0.2")
        }
        let cancelledLift = analyzer.process(frame: TouchFrame(timestamp: 1.28, points: []), config: config, isLauncherOpen: false)
        if case .ended(let dir, let completed, _) = cancelledLift.interactivePinch {
            XCTAssertEqual(dir, .opening)
            XCTAssertFalse(completed)
        } else {
            XCTFail("Expected cancelled .ended opening")
        }
        XCTAssertNil(cancelledLift.triggered)

        // 2. Pinch in -> out to 0 -> pinch back in to 1.0 in the same gesture -> lift commits
        _ = analyzer.process(frame: TouchFrame(timestamp: 2.00, points: spread4), config: config, isLauncherOpen: false)
        _ = analyzer.process(frame: TouchFrame(timestamp: 2.08, points: tightPinch4), config: config, isLauncherOpen: false)
        let backToZero = analyzer.process(frame: TouchFrame(timestamp: 2.16, points: spread4), config: config, isLauncherOpen: false)
        if case .changed(_, let pZero, _) = backToZero.interactivePinch {
            XCTAssertEqual(pZero, 0.0, accuracy: 0.01)
        }
        let rePinchedIn = analyzer.process(frame: TouchFrame(timestamp: 2.24, points: tightPinch4), config: config, isLauncherOpen: false)
        if case .changed(let dir, let pFull, _) = rePinchedIn.interactivePinch {
            XCTAssertEqual(dir, .opening)
            XCTAssertEqual(pFull, 1.0, accuracy: 0.001)
        } else {
            XCTFail("Expected re-pinch in to reach 1.0")
        }
        let committedLift = analyzer.process(frame: TouchFrame(timestamp: 2.28, points: []), config: config, isLauncherOpen: false)
        if case .ended(let dir, let completed, _) = committedLift.interactivePinch {
            XCTAssertEqual(dir, .opening)
            XCTAssertTrue(completed)
        } else {
            XCTFail("Expected committed .ended opening")
        }
        XCTAssertEqual(committedLift.triggered, .pinchIn4)

        // 3. When open: pinch out to dismiss, then without lifting pinch back in -> stays open
        _ = analyzer.process(frame: TouchFrame(timestamp: 3.00, points: tightPinch4), config: config, isLauncherOpen: true)
        _ = analyzer.process(frame: TouchFrame(timestamp: 3.08, points: semiOpen4), config: config, isLauncherOpen: true)
        let closeOutFull = analyzer.process(frame: TouchFrame(timestamp: 3.16, points: spread4), config: config, isLauncherOpen: true)
        if case .changed(let dir, let pClose, _) = closeOutFull.interactivePinch {
            XCTAssertEqual(dir, .closing)
            XCTAssertEqual(pClose, 1.0, accuracy: 0.001)
        } else {
            XCTFail("Expected .changed closing at 1.0")
        }
        let pulledBackIn = analyzer.process(frame: TouchFrame(timestamp: 3.24, points: tightPinch4), config: config, isLauncherOpen: true)
        if case .changed(let dir, let pReopen, _) = pulledBackIn.interactivePinch {
            XCTAssertEqual(dir, .closing)
            XCTAssertEqual(pReopen, 0.0, accuracy: 0.01)
        } else {
            XCTFail("Expected reversed .changed closing near 0.0")
        }
        let stayOpenLift = analyzer.process(frame: TouchFrame(timestamp: 3.28, points: []), config: config, isLauncherOpen: true)
        if case .ended(let dir, let completed, _) = stayOpenLift.interactivePinch {
            XCTAssertEqual(dir, .closing)
            XCTAssertFalse(completed)
        } else {
            XCTFail("Expected cancelled .ended closing so launcher stays open")
        }
        XCTAssertNil(stayOpenLift.triggered)
    }

    func testSeparateFourAndFiveFingerPinchOutTogglesAndMigration() throws {
        let pinched4 = [
            CGPoint(x: 0.45, y: 0.45),
            CGPoint(x: 0.55, y: 0.45),
            CGPoint(x: 0.45, y: 0.55),
            CGPoint(x: 0.55, y: 0.55),
        ]
        let spread4 = [
            CGPoint(x: 0.20, y: 0.20),
            CGPoint(x: 0.80, y: 0.20),
            CGPoint(x: 0.20, y: 0.80),
            CGPoint(x: 0.80, y: 0.80),
        ]
        let pinched5 = pinched4 + [CGPoint(x: 0.50, y: 0.52)]
        let spread5 = spread4 + [CGPoint(x: 0.50, y: 0.90)]

        // Only 4-finger pinch out enabled -> 4-finger dismisses, 5-finger does not
        var fourOnlyConfig = GestureConfiguration()
        fourOnlyConfig.globalTrackpadGesturesEnabled = true
        fourOnlyConfig.enabledGestures = [.pinchIn4, .pinchOutDismiss]

        var analyzer4 = TouchGestureAnalyzer()
        _ = analyzer4.process(frame: TouchFrame(timestamp: 1.0, points: pinched4), config: fourOnlyConfig, isLauncherOpen: true)
        _ = analyzer4.process(frame: TouchFrame(timestamp: 1.1, points: spread4), config: fourOnlyConfig, isLauncherOpen: true)
        let close4 = analyzer4.process(frame: TouchFrame(timestamp: 1.15, points: []), config: fourOnlyConfig, isLauncherOpen: true)
        XCTAssertEqual(close4.triggered, .pinchOutDismiss)

        _ = analyzer4.process(frame: TouchFrame(timestamp: 2.0, points: pinched5), config: fourOnlyConfig, isLauncherOpen: true)
        _ = analyzer4.process(frame: TouchFrame(timestamp: 2.1, points: spread5), config: fourOnlyConfig, isLauncherOpen: true)
        let ignored5 = analyzer4.process(frame: TouchFrame(timestamp: 2.15, points: []), config: fourOnlyConfig, isLauncherOpen: true)
        XCTAssertNil(ignored5.triggered)

        // Only 5-finger pinch out enabled -> 5-finger dismisses, 4-finger does not
        var fiveOnlyConfig = GestureConfiguration()
        fiveOnlyConfig.globalTrackpadGesturesEnabled = true
        fiveOnlyConfig.enabledGestures = [.pinchIn5, .pinchOut5Dismiss]

        var analyzer5 = TouchGestureAnalyzer()
        _ = analyzer5.process(frame: TouchFrame(timestamp: 3.0, points: pinched5), config: fiveOnlyConfig, isLauncherOpen: true)
        _ = analyzer5.process(frame: TouchFrame(timestamp: 3.1, points: spread5), config: fiveOnlyConfig, isLauncherOpen: true)
        let close5 = analyzer5.process(frame: TouchFrame(timestamp: 3.15, points: []), config: fiveOnlyConfig, isLauncherOpen: true)
        XCTAssertEqual(close5.triggered, .pinchOut5Dismiss)

        _ = analyzer5.process(frame: TouchFrame(timestamp: 4.0, points: pinched4), config: fiveOnlyConfig, isLauncherOpen: true)
        _ = analyzer5.process(frame: TouchFrame(timestamp: 4.1, points: spread4), config: fiveOnlyConfig, isLauncherOpen: true)
        let ignored4 = analyzer5.process(frame: TouchFrame(timestamp: 4.15, points: []), config: fiveOnlyConfig, isLauncherOpen: true)
        XCTAssertNil(ignored4.triggered)

        // Legacy JSON migration adds .pinchOut5Dismiss once, while migrated JSON preserves explicit opt-out
        let legacyJSON = #"{"globalTrackpadGesturesEnabled":true,"enabledGestures":["pinchIn4","pinchOutDismiss"]}"#.data(using: .utf8)!
        let migratedLegacy = try JSONDecoder().decode(GestureConfiguration.self, from: legacyJSON)
        XCTAssertTrue(migratedLegacy.enabledGestures.contains(.pinchOut5Dismiss))
        XCTAssertTrue(migratedLegacy.pinchOutSplitMigrated)

        let explicitOffJSON = #"{"globalTrackpadGesturesEnabled":true,"enabledGestures":["pinchIn4","pinchOutDismiss"],"pinchOutSplitMigrated":true}"#.data(using: .utf8)!
        let preservedOff = try JSONDecoder().decode(GestureConfiguration.self, from: explicitOffJSON)
        XCTAssertFalse(preservedOff.enabledGestures.contains(.pinchOut5Dismiss))
    }

    func testDisabledZombieTapIsRejectedAndBackgroundRecoveryTriggersRebuild() {
        XCTAssertEqual(
            GestureEngine.resolveInstalledTapMode(attemptedMode: .listenOnly, tapIsEnabled: false),
            .inactive
        )
        XCTAssertEqual(
            GestureEngine.resolveInstalledTapMode(attemptedMode: .activeOverride, tapIsEnabled: false),
            .inactive
        )
        XCTAssertEqual(
            GestureEngine.resolveInstalledTapMode(attemptedMode: .listenOnly, tapIsEnabled: true),
            .listenOnly
        )
        XCTAssertEqual(
            GestureEngine.resolveInstalledTapMode(attemptedMode: .activeOverride, tapIsEnabled: true),
            .activeOverride
        )

        XCTAssertTrue(
            GestureEngine.shouldRebuildTapOnEnsureAlive(
                hasPort: false,
                isValid: false,
                isEnabledAfterEnableAttempt: false,
                currentMode: .inactive,
                overrideRequested: true,
                accessibilityGranted: false
            )
        )
        XCTAssertTrue(
            GestureEngine.shouldRebuildTapOnEnsureAlive(
                hasPort: true,
                isValid: false,
                isEnabledAfterEnableAttempt: false,
                currentMode: .listenOnly,
                overrideRequested: false,
                accessibilityGranted: false
            )
        )
        XCTAssertTrue(
            GestureEngine.shouldRebuildTapOnEnsureAlive(
                hasPort: true,
                isValid: true,
                isEnabledAfterEnableAttempt: false,
                currentMode: .listenOnly,
                overrideRequested: false,
                accessibilityGranted: false
            )
        )
        XCTAssertTrue(
            GestureEngine.shouldRebuildTapOnEnsureAlive(
                hasPort: true,
                isValid: true,
                isEnabledAfterEnableAttempt: true,
                currentMode: .listenOnly,
                overrideRequested: true,
                accessibilityGranted: true
            )
        )
        XCTAssertFalse(
            GestureEngine.shouldRebuildTapOnEnsureAlive(
                hasPort: true,
                isValid: true,
                isEnabledAfterEnableAttempt: true,
                currentMode: .activeOverride,
                overrideRequested: true,
                accessibilityGranted: true
            )
        )
        XCTAssertFalse(
            GestureEngine.shouldRebuildTapOnEnsureAlive(
                hasPort: true,
                isValid: true,
                isEnabledAfterEnableAttempt: true,
                currentMode: .listenOnly,
                overrideRequested: false,
                accessibilityGranted: false
            )
        )
    }

    func testPalmRejectionBlocksEdgePalmAndTwoFingerScrollTriggers() {
        // 1. Edge heel/palm contact far from 2 scrolling fingers is filtered out
        let withEdgePalm = [
            CGPoint(x: 0.48, y: 0.52),
            CGPoint(x: 0.56, y: 0.52),
            CGPoint(x: 0.03, y: 0.03),
        ]
        XCTAssertEqual(TouchGestureAnalyzer.filterPalmPoints(withEdgePalm).count, 2)

        // Genuine 4-finger corner pinch stays intact even if near outer margin when clustered with neighbors
        let genuine4 = [
            CGPoint(x: 0.25, y: 0.25),
            CGPoint(x: 0.75, y: 0.25),
            CGPoint(x: 0.25, y: 0.75),
            CGPoint(x: 0.75, y: 0.75),
        ]
        XCTAssertEqual(TouchGestureAnalyzer.filterPalmPoints(genuine4).count, 4)

        // 2. Two fingers scrolling vertically in parallel + stationary inner palm contact never triggers pinchIn3/pinchIn4
        var scrollAnalyzer = TouchGestureAnalyzer()
        var config = GestureConfiguration()
        config.globalTrackpadGesturesEnabled = true
        config.enabledGestures = [.pinchIn3, .pinchIn4, .pinchOutDismiss, .pinchOut3Dismiss]

        let scrollStart = [
            CGPoint(x: 0.45, y: 0.65),
            CGPoint(x: 0.55, y: 0.65),
            CGPoint(x: 0.20, y: 0.12),
        ]
        let scrollDown = [
            CGPoint(x: 0.45, y: 0.42),
            CGPoint(x: 0.55, y: 0.42),
            CGPoint(x: 0.20, y: 0.125),
        ]
        let s1 = scrollAnalyzer.process(frame: TouchFrame(timestamp: 1.0, points: scrollStart), config: config, isLauncherOpen: false, isRecentlyScrolling: true)
        let s2 = scrollAnalyzer.process(frame: TouchFrame(timestamp: 1.08, points: scrollDown), config: config, isLauncherOpen: false, isRecentlyScrolling: true)
        let s3 = scrollAnalyzer.process(frame: TouchFrame(timestamp: 1.14, points: []), config: config, isLauncherOpen: false, isRecentlyScrolling: false)
        XCTAssertNil(s1.interactivePinch)
        XCTAssertNil(s2.interactivePinch)
        XCTAssertFalse(s2.shouldSuppressSystemEvent)
        XCTAssertNil(s3.triggered)

        // Even without scrollWheel lockout flag, pure 2-finger scroll + stationary 3rd touch is blocked by kinematics
        var noLockoutAnalyzer = TouchGestureAnalyzer()
        _ = noLockoutAnalyzer.process(frame: TouchFrame(timestamp: 2.0, points: scrollStart), config: config, isLauncherOpen: false, isRecentlyScrolling: false)
        let k2 = noLockoutAnalyzer.process(frame: TouchFrame(timestamp: 2.08, points: scrollDown), config: config, isLauncherOpen: false, isRecentlyScrolling: false)
        let k3 = noLockoutAnalyzer.process(frame: TouchFrame(timestamp: 2.14, points: []), config: config, isLauncherOpen: false, isRecentlyScrolling: false)
        XCTAssertNil(k2.interactivePinch)
        XCTAssertNil(k3.triggered)

        // 3. Genuine 3-finger pinch still triggers when NOT scrolling
        var valid3Analyzer = TouchGestureAnalyzer()
        let spread3 = [
            CGPoint(x: 0.25, y: 0.30),
            CGPoint(x: 0.75, y: 0.30),
            CGPoint(x: 0.50, y: 0.78),
        ]
        let pinched3 = [
            CGPoint(x: 0.45, y: 0.44),
            CGPoint(x: 0.55, y: 0.44),
            CGPoint(x: 0.50, y: 0.52),
        ]
        _ = valid3Analyzer.process(frame: TouchFrame(timestamp: 3.0, points: spread3), config: config, isLauncherOpen: false)
        let v2 = valid3Analyzer.process(frame: TouchFrame(timestamp: 3.1, points: pinched3), config: config, isLauncherOpen: false)
        let v3 = valid3Analyzer.process(frame: TouchFrame(timestamp: 3.15, points: []), config: config, isLauncherOpen: false)
        XCTAssertNotNil(v2.interactivePinch)
        XCTAssertEqual(v3.triggered, .pinchIn3)
    }

    func testPalmClassifierUsesAreaShapeIntentAndStickiness() {
        func finger(_ id: Int, _ x: CGFloat, _ y: CGFloat) -> TouchContact {
            TouchContact(id: id, position: CGPoint(x: x, y: y), area: 1.0, major: 1.0, minor: 0.9)
        }
        let hand = [finger(1, 0.40, 0.50), finger(2, 0.50, 0.52), finger(3, 0.60, 0.50)]

        // Surface area: an oversized contact inside the finger cluster is still rejected.
        var area = PalmClassifier()
        let bigPalm = TouchContact(id: 9, position: CGPoint(x: 0.50, y: 0.40), area: 4.5, major: 1.1, minor: 1.0)
        let accepted = area.accept(hand + [bigPalm], timestamp: 1.0)
        XCTAssertEqual(accepted.map(\.id).sorted(), [1, 2, 3])

        // Shape: strongly elongated contact is rejected even with normal area.
        var shape = PalmClassifier()
        let elongated = TouchContact(id: 8, position: CGPoint(x: 0.50, y: 0.40), area: 1.2, major: 3.2, minor: 1.0)
        XCTAssertFalse(shape.accept(hand + [elongated], timestamp: 1.0).contains { $0.id == 8 })

        // Intent: a stationary contact resting long before the fingers arrive is a palm.
        var intent = PalmClassifier()
        let resting = TouchContact(id: 7, position: CGPoint(x: 0.30, y: 0.30), area: 1.0, major: 1.0, minor: 0.9)
        _ = intent.accept([resting], timestamp: 0.80)
        _ = intent.accept([resting], timestamp: 1.00)
        let landing = [resting, finger(11, 0.5, 0.6), finger(12, 0.6, 0.6), finger(13, 0.7, 0.6)]
        let withLanding = intent.accept(landing, timestamp: 1.30)
        XCTAssertFalse(withLanding.contains { $0.id == 7 })
        XCTAssertEqual(withLanding.count, 3)

        // Stickiness: once judged a palm, it stays rejected even after it moves and shrinks.
        var sticky = PalmClassifier()
        _ = sticky.accept(hand + [bigPalm], timestamp: 1.0)
        let movedPalm = TouchContact(id: 9, position: CGPoint(x: 0.52, y: 0.43), area: 1.0, major: 1.0, minor: 0.9)
        XCTAssertFalse(sticky.accept(hand + [movedPalm], timestamp: 1.1).contains { $0.id == 9 })

        // No geometry available: three plain fingers are always accepted.
        var plain = PalmClassifier()
        let bare = hand.map { TouchContact(id: $0.id, position: $0.position) }
        XCTAssertEqual(plain.accept(bare, timestamp: 1.0).count, 3)

        // The analyzer treats a big-area contact as a palm instead of a 4th finger.
        var analyzer = TouchGestureAnalyzer()
        var config = GestureConfiguration()
        config.globalTrackpadGesturesEnabled = true
        config.enabledGestures = [.pinchIn3]
        let spread = [finger(1, 0.25, 0.30), finger(2, 0.75, 0.30), finger(3, 0.50, 0.78)]
        let pinched = [finger(1, 0.45, 0.44), finger(2, 0.55, 0.44), finger(3, 0.50, 0.52)]
        let palmStart = TouchContact(id: 9, position: CGPoint(x: 0.50, y: 0.20), area: 5.0, major: 2.0, minor: 1.5)
        _ = analyzer.process(frame: TouchFrame(timestamp: 5.0, contacts: spread + [palmStart]), config: config, isLauncherOpen: false)
        let mid = analyzer.process(frame: TouchFrame(timestamp: 5.1, contacts: pinched + [palmStart]), config: config, isLauncherOpen: false)
        let end = analyzer.process(frame: TouchFrame(timestamp: 5.15, contacts: []), config: config, isLauncherOpen: false)
        XCTAssertNotNil(mid.interactivePinch)
        XCTAssertEqual(end.triggered, .pinchIn3)
    }

    func testContactAreaMatcherDetectsOrientationAndRejectsBadMatches() {
        let items: [(id: Int, point: CGPoint)] = [
            (1, CGPoint(x: 0.30, y: 0.70)),
            (2, CGPoint(x: 0.60, y: 0.75)),
            (3, CGPoint(x: 0.50, y: 0.20)),
        ]
        // Hardware samples with flipped Y still match and carry area.
        let flipped = items.enumerated().map { index, item in
            ContactSample(x: Float(item.point.x), y: Float(1 - item.point.y), size: Float(1 + index), major: 1, minor: 1)
        }
        let matched = ContactAreaMatcher.enrich(items: items, samples: flipped)
        XCTAssertEqual(matched.compactMap(\.area), [1, 2, 3])

        // Same orientation also matches.
        let straight = items.enumerated().map { index, item in
            ContactSample(x: Float(item.point.x), y: Float(item.point.y), size: Float(4 + index), major: 1, minor: 1)
        }
        XCTAssertEqual(ContactAreaMatcher.enrich(items: items, samples: straight).compactMap(\.area), [4, 5, 6])

        // Unrelated samples yield no area, never a wrong one.
        let unrelated = [ContactSample(x: 0.95, y: 0.95, size: 9, major: 1, minor: 1)]
        XCTAssertTrue(ContactAreaMatcher.enrich(items: items, samples: unrelated).allSatisfy { $0.area == nil })
        XCTAssertTrue(ContactAreaMatcher.enrich(items: items, samples: []).allSatisfy { $0.area == nil })
    }
}
