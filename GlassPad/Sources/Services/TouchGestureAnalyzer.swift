import CoreGraphics
import Foundation

/// A single normalized multi-touch snapshot (`[0, 1]` trackpad surface coordinates).
struct TouchFrame: Equatable, Sendable {
    let timestamp: TimeInterval
    let points: [CGPoint]
}

/// Result of feeding a touch frame or magnify delta into `TouchGestureAnalyzer`.
struct GestureAnalysisOutput: Equatable, Sendable {
    var pinchProgress: Double?
    var triggered: TrackpadGestureType?
}

/// Pure, deterministic analyzer recognizing multi-finger pinches, swipes, and taps from normalized trackpad frames.
struct TouchGestureAnalyzer: Sendable {
    private enum ActiveState: Sendable {
        case idle
        case tracking(
            fingerCount: Int,
            startTime: TimeInterval,
            initialSpread: CGFloat,
            initialCentroid: CGPoint,
            lastCentroid: CGPoint,
            maxFingerCount: Int
        )
    }

    private var state: ActiveState = .idle
    private var lastTriggerTime: TimeInterval = -10
    private var lastThreeFingerTapEndTime: TimeInterval = -10
    private var threeFingerTapCount: Int = 0

    mutating func reset() {
        state = .idle
    }

    /// Processes a multi-touch frame against the user's `GestureConfiguration`.
    mutating func process(
        frame: TouchFrame,
        config: GestureConfiguration,
        isLauncherOpen: Bool
    ) -> GestureAnalysisOutput {
        let count = frame.points.count
        guard count >= 3 else {
            if case .tracking(let fingerCount, let startTime, _, let initialCentroid, let lastCentroid, let maxFingers) = state {
                state = .idle
                return evaluateTouchEnd(
                    fingerCount: max(fingerCount, maxFingers),
                    duration: frame.timestamp - startTime,
                    startCentroid: initialCentroid,
                    endCentroid: lastCentroid,
                    timestamp: frame.timestamp,
                    config: config,
                    isLauncherOpen: isLauncherOpen
                )
            }
            state = .idle
            return GestureAnalysisOutput()
        }

        let centroid = Self.centroid(of: frame.points)
        let spread = Self.averageRadius(of: frame.points, centroid: centroid)

        switch state {
        case .idle:
            state = .tracking(
                fingerCount: count,
                startTime: frame.timestamp,
                initialSpread: max(spread, 0.001),
                initialCentroid: centroid,
                lastCentroid: centroid,
                maxFingerCount: count
            )
            return GestureAnalysisOutput()

        case .tracking(let startCount, let startTime, let initialSpread, let initialCentroid, _, let maxFingers):
            let updatedMax = max(maxFingers, count)
            state = .tracking(
                fingerCount: startCount,
                startTime: startTime,
                initialSpread: initialSpread,
                initialCentroid: initialCentroid,
                lastCentroid: centroid,
                maxFingerCount: updatedMax
            )

            guard frame.timestamp - lastTriggerTime > 0.45 else {
                return GestureAnalysisOutput()
            }

            // Sensitivity maps 0.1...1.0 -> pinch ratio threshold 0.30...0.10 (higher sensitivity = smaller pinch needed)
            let pinchDeltaThreshold = CGFloat(0.32 - config.sensitivity * 0.22)
            let swipeDeltaThreshold = CGFloat(0.24 - config.sensitivity * 0.14)

            let spreadRatio = (spread - initialSpread) / max(initialSpread, 0.04)

            // Pinch In (4 or 5 fingers)
            if !isLauncherOpen, spreadRatio <= -pinchDeltaThreshold {
                let candidate: TrackpadGestureType? = updatedMax >= 5 ? .pinchIn5 : (updatedMax == 4 ? .pinchIn4 : nil)
                if let candidate, config.enabledGestures.contains(candidate) {
                    lastTriggerTime = frame.timestamp
                    state = .idle
                    return GestureAnalysisOutput(pinchProgress: 1.0, triggered: candidate)
                }
            }

            // Pinch Out (dismiss when open)
            if isLauncherOpen, updatedMax >= 4, spreadRatio >= pinchDeltaThreshold,
               config.enabledGestures.contains(.pinchOutDismiss) {
                lastTriggerTime = frame.timestamp
                state = .idle
                return GestureAnalysisOutput(pinchProgress: 1.0, triggered: .pinchOutDismiss)
            }

            // 4-finger vertical swipe up / down
            if updatedMax >= 4 {
                let dy = centroid.y - initialCentroid.y
                let dx = centroid.x - initialCentroid.x
                if abs(dy) > swipeDeltaThreshold && abs(dy) > abs(dx) * 1.4 {
                    let gesture: TrackpadGestureType = dy < 0 ? .swipeDown4 : .swipeUp4
                    if config.enabledGestures.contains(gesture) {
                        lastTriggerTime = frame.timestamp
                        state = .idle
                        return GestureAnalysisOutput(pinchProgress: nil, triggered: gesture)
                    }
                }
            }

            // Continuous pinch progress feedback for interactive scaling
            if updatedMax >= 4 && spreadRatio < -0.02 {
                let progress = min(1.0, max(0.0, Double(-spreadRatio / pinchDeltaThreshold)))
                return GestureAnalysisOutput(pinchProgress: progress, triggered: nil)
            }

            return GestureAnalysisOutput()
        }
    }

    private mutating func evaluateTouchEnd(
        fingerCount: Int,
        duration: TimeInterval,
        startCentroid: CGPoint,
        endCentroid: CGPoint,
        timestamp: TimeInterval,
        config: GestureConfiguration,
        isLauncherOpen: Bool
    ) -> GestureAnalysisOutput {
        guard timestamp - lastTriggerTime > 0.35 else {
            return GestureAnalysisOutput()
        }

        let travel = hypot(endCentroid.x - startCentroid.x, endCentroid.y - startCentroid.y)
        let isQuickTap = duration > 0.01 && duration < 0.28 && travel < 0.07

        guard isQuickTap else {
            return GestureAnalysisOutput()
        }

        if fingerCount >= 4 && config.enabledGestures.contains(.tap4) {
            lastTriggerTime = timestamp
            return GestureAnalysisOutput(pinchProgress: nil, triggered: .tap4)
        }

        if fingerCount == 3 && config.enabledGestures.contains(.doubleTap3) {
            if timestamp - lastThreeFingerTapEndTime < 0.38 && threeFingerTapCount == 1 {
                threeFingerTapCount = 0
                lastThreeFingerTapEndTime = -10
                lastTriggerTime = timestamp
                return GestureAnalysisOutput(pinchProgress: nil, triggered: .doubleTap3)
            } else {
                threeFingerTapCount = 1
                lastThreeFingerTapEndTime = timestamp
            }
        }

        return GestureAnalysisOutput()
    }

    static func centroid(of points: [CGPoint]) -> CGPoint {
        guard !points.isEmpty else { return .zero }
        var sumX: CGFloat = 0
        var sumY: CGFloat = 0
        for p in points {
            sumX += p.x
            sumY += p.y
        }
        let count = CGFloat(points.count)
        return CGPoint(x: sumX / count, y: sumY / count)
    }

    static func averageRadius(of points: [CGPoint], centroid: CGPoint) -> CGFloat {
        guard !points.isEmpty else { return 0 }
        var total: CGFloat = 0
        for p in points {
            total += hypot(p.x - centroid.x, p.y - centroid.y)
        }
        return total / CGFloat(points.count)
    }
}
