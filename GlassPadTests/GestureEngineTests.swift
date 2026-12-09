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

        // Configuration Codable round-trip
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(GestureConfiguration.self, from: data)
        XCTAssertEqual(decoded, config)
    }
}
