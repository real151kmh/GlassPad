import CoreGraphics
import Foundation

/// A single normalized multi-touch snapshot (`[0, 1]` trackpad surface coordinates).
struct TouchFrame: Equatable, Sendable {
    let timestamp: TimeInterval
    let points: [CGPoint]
    /// Per-touch identity, position and optional contact geometry. Empty when only raw points are known.
    let contacts: [TouchContact]

    init(timestamp: TimeInterval, points: [CGPoint], contacts: [TouchContact] = []) {
        self.timestamp = timestamp
        self.points = points
        self.contacts = contacts
    }

    init(timestamp: TimeInterval, contacts: [TouchContact]) {
        self.timestamp = timestamp
        self.points = contacts.map(\.position)
        self.contacts = contacts
    }
}

/// Direction of an interactive finger-tracked pinch gesture.
enum InteractivePinchDirection: Equatable, Sendable {
    case opening
    case closing
}

/// Interactive finger-tracking phase emitted continuously while pinching open or closed.
enum InteractivePinchPhase: Equatable, Sendable {
    case changed(direction: InteractivePinchDirection, progress: Double, velocity: Double)
    case ended(direction: InteractivePinchDirection, completed: Bool, progress: Double)
}

/// Result of feeding a touch frame or magnify delta into `TouchGestureAnalyzer`.
struct GestureAnalysisOutput: Equatable, Sendable {
    var pinchProgress: Double?
    var interactivePinch: InteractivePinchPhase?
    var triggered: TrackpadGestureType?
    var shouldSuppressSystemEvent: Bool = false
}

/// Pure, deterministic analyzer recognizing multi-finger pinches, swipes, and taps from normalized trackpad frames.
struct TouchGestureAnalyzer: Sendable {
    private enum ActiveState: Sendable {
        case idle
        case tracking(
            fingerCount: Int,
            startTime: TimeInterval,
            lastTimestamp: TimeInterval,
            initialPoints: [CGPoint],
            initialSpread: CGFloat,
            initialCentroid: CGPoint,
            lastCentroid: CGPoint,
            maxFingerCount: Int,
            activeMinFingers: Int,
            interactiveDirection: InteractivePinchDirection?,
            interactiveCandidate: TrackpadGestureType?,
            lastPinchProgress: Double,
            lastPinchVelocity: Double
        )
        case awaitingRelease(
            lastTimestamp: TimeInterval,
            direction: InteractivePinchDirection
        )
    }

    private var state: ActiveState = .idle
    private var lastTriggerTime: TimeInterval = -10
    private var lastTriggerDirection: InteractivePinchDirection? = nil
    private var lastThreeFingerTapEndTime: TimeInterval = -10
    private var threeFingerTapCount: Int = 0
    private var palmClassifier = PalmClassifier()

    var hasActiveInteractivePinch: Bool {
        if case .tracking(_, _, _, _, _, _, _, _, _, .some, _, _, _) = state {
            return true
        }
        return false
    }

    mutating func reset() {
        state = .idle
        palmClassifier.reset()
    }

    /// Processes a multi-touch frame against the user's `GestureConfiguration`.
    mutating func process(
        frame: TouchFrame,
        config: GestureConfiguration,
        isLauncherOpen: Bool,
        isRecentlyScrolling: Bool = false
    ) -> GestureAnalysisOutput {
        let points: [CGPoint]
        if frame.contacts.isEmpty {
            points = Self.filterPalmPoints(frame.points)
        } else {
            points = palmClassifier.accept(frame.contacts, timestamp: frame.timestamp).map(\.position)
        }
        let count = points.count

        // Guard against stale states when macOS drops the finger-lift frame.
        switch state {
        case .awaitingRelease(let lastTimestamp, _):
            if count < 3 || frame.timestamp - lastTimestamp > 0.18 {
                if count < 3 {
                    lastTriggerTime = frame.timestamp
                }
                state = .idle
                if count < 3 {
                    return GestureAnalysisOutput()
                }
            } else {
                state = .awaitingRelease(lastTimestamp: frame.timestamp, direction: lastTriggerDirection ?? .opening)
                return GestureAnalysisOutput(shouldSuppressSystemEvent: true)
            }
        case .tracking(_, _, let prevLastTimestamp, _, _, _, _, _, _, let prevDir, let prevCandidate, let prevProgress, let prevVelocity):
            let staleTimeout: TimeInterval = prevDir != nil ? 0.65 : 0.85
            if frame.timestamp - prevLastTimestamp > staleTimeout {
                state = .idle
                if let dir = prevDir {
                    return finalizeEarlyInteractiveRelease(
                        direction: dir,
                        candidate: prevCandidate,
                        progress: prevProgress,
                        velocity: prevVelocity,
                        timestamp: prevLastTimestamp
                    )
                }
            }
        case .idle:
            break
        }

        guard count >= 3 else {
            if case .tracking(
                let fingerCount,
                let startTime,
                _,
                _,
                _,
                let initialCentroid,
                let lastCentroid,
                let maxFingers,
                _,
                let interactiveDirection,
                let interactiveCandidate,
                let lastPinchProgress,
                let lastPinchVelocity
            ) = state {
                state = .idle
                if let dir = interactiveDirection {
                    return finalizeEarlyInteractiveRelease(
                        direction: dir,
                        candidate: interactiveCandidate,
                        progress: lastPinchProgress,
                        velocity: lastPinchVelocity,
                        timestamp: frame.timestamp
                    )
                }
                return evaluateTouchEnd(
                    fingerCount: max(fingerCount, maxFingers),
                    duration: frame.timestamp - startTime,
                    startCentroid: initialCentroid,
                    endCentroid: lastCentroid,
                    timestamp: frame.timestamp,
                    config: config
                )
            }
            state = .idle
            return GestureAnalysisOutput()
        }

        // Finalize early if fingers drop below the active interactive pinch finger count (4 -> 3 or 3 -> <3).
        if case .tracking(
            _, _, _, _, _, _, _, _,
            let activeMinFingers,
            let interactiveDirection?,
            let interactiveCandidate,
            let lastPinchProgress,
            let lastPinchVelocity
        ) = state, count < activeMinFingers {
            state = .idle
            return finalizeEarlyInteractiveRelease(
                direction: interactiveDirection,
                candidate: interactiveCandidate,
                progress: lastPinchProgress,
                velocity: lastPinchVelocity,
                timestamp: frame.timestamp
            )
        }

        let centroid = Self.centroid(of: points)
        let spread = Self.averageRadius(of: points, centroid: centroid)

        switch state {
        case .awaitingRelease:
            return GestureAnalysisOutput(shouldSuppressSystemEvent: true)

        case .idle:
            state = .tracking(
                fingerCount: count,
                startTime: frame.timestamp,
                lastTimestamp: frame.timestamp,
                initialPoints: points,
                initialSpread: max(spread, 0.001),
                initialCentroid: centroid,
                lastCentroid: centroid,
                maxFingerCount: count,
                activeMinFingers: count >= 4 ? 4 : 3,
                interactiveDirection: nil,
                interactiveCandidate: nil,
                lastPinchProgress: 0,
                lastPinchVelocity: 0
            )
            let suppressInitial = (isRecentlyScrolling && count == 3) ? false : Self.shouldSuppress(
                count: count,
                isLauncherOpen: isLauncherOpen,
                spreadRatio: 0,
                spreadDelta: 0,
                dx: 0,
                dy: 0,
                config: config
            )
            return GestureAnalysisOutput(shouldSuppressSystemEvent: suppressInitial)

        case .tracking(
            let prevFingerCount,
            let startTime,
            let prevLastTimestamp,
            let prevInitialPoints,
            let prevInitialSpread,
            let prevInitialCentroid,
            _,
            let maxFingers,
            let prevMinFingers,
            let prevDirection,
            let prevCandidate,
            let prevProgress,
            let prevVelocity
        ):
            var effectiveFingerCount = prevFingerCount
            var effectiveMaxFingers = max(maxFingers, count)
            var effectiveInitialPoints = prevInitialPoints
            var effectiveInitialSpread = prevInitialSpread
            var effectiveInitialCentroid = prevInitialCentroid
            var effectiveMinFingers = prevMinFingers

            // Re-baseline staggered 3 -> 4 -> 5 finger landings before an interactive pinch starts.
            if count > maxFingers && prevDirection == nil && (frame.timestamp - startTime) <= 0.28 {
                effectiveFingerCount = count
                effectiveMaxFingers = count
                effectiveInitialPoints = points
                effectiveInitialSpread = max(spread, 0.001)
                effectiveInitialCentroid = centroid
                if count >= 4 {
                    effectiveMinFingers = 4
                }
            }

            let pinchDeltaThreshold = CGFloat(0.35 - config.sensitivity * 0.22)
            let swipeDeltaThreshold = CGFloat(0.24 - config.sensitivity * 0.14)
            let baseSpread = max(effectiveInitialSpread, 0.08)
            let curSpread = max(spread, 0.02)
            let spreadDelta = spread - effectiveInitialSpread
            let logRatio = log(curSpread / baseSpread)
            let dx = centroid.x - effectiveInitialCentroid.x
            let dy = centroid.y - effectiveInitialCentroid.y
            let centroidTravel = hypot(dx, dy)
            let requiredDominance: CGFloat = isRecentlyScrolling ? 0.55 : (count == 3 ? 0.55 : 0.40)
            let isPinchDominant = abs(spreadDelta) >= centroidTravel * requiredDominance
            let blocksScrollWithPalm = Self.isLikelyTwoFingerScrollWithPalm(
                initialPoints: effectiveInitialPoints,
                currentPoints: points
            )

            let suppressFrame: Bool = {
                if isRecentlyScrolling && count == 3 && prevDirection == nil {
                    return false
                }
                if blocksScrollWithPalm && prevDirection == nil {
                    return false
                }
                return Self.shouldSuppress(
                    count: effectiveMaxFingers,
                    isLauncherOpen: isLauncherOpen,
                    spreadRatio: logRatio,
                    spreadDelta: spreadDelta,
                    dx: dx,
                    dy: dy,
                    config: config
                )
            }()

            // Short debounce prevents same-gesture jitter while letting open -> close -> open run immediately.
            let minCooldown: TimeInterval = (lastTriggerDirection == (isLauncherOpen ? .opening : .closing)) ? 0.0 : 0.08
            guard frame.timestamp - lastTriggerTime > minCooldown else {
                state = .tracking(
                    fingerCount: effectiveFingerCount,
                    startTime: startTime,
                    lastTimestamp: frame.timestamp,
                    initialPoints: effectiveInitialPoints,
                    initialSpread: effectiveInitialSpread,
                    initialCentroid: effectiveInitialCentroid,
                    lastCentroid: centroid,
                    maxFingerCount: effectiveMaxFingers,
                    activeMinFingers: effectiveMinFingers,
                    interactiveDirection: nil,
                    interactiveCandidate: nil,
                    lastPinchProgress: 0,
                    lastPinchVelocity: 0
                )
                return GestureAnalysisOutput(shouldSuppressSystemEvent: suppressFrame)
            }

            var activeDirection = prevDirection
            var activeCandidate = prevCandidate

            if activeDirection == nil, count >= 4, !blocksScrollWithPalm {
                if !isLauncherOpen,
                   logRatio <= -0.032,
                   isPinchDominant,
                   Self.hasMultiFingerRadialMotion(initialPoints: effectiveInitialPoints, currentPoints: points, initialCentroid: effectiveInitialCentroid, isOpening: true) {
                    let candidate: TrackpadGestureType = effectiveMaxFingers >= 5 ? .pinchIn5 : .pinchIn4
                    if config.enabledGestures.contains(candidate) {
                        activeDirection = .opening
                        activeCandidate = candidate
                        effectiveMinFingers = 4
                    } else if config.enabledGestures.contains(.pinchIn3), count == 4 {
                        // Allow 3-finger pinch-in users whose 4th thumb briefly touches.
                        activeDirection = .opening
                        activeCandidate = .pinchIn3
                        effectiveMinFingers = 4
                    }
                } else if isLauncherOpen,
                          logRatio >= 0.032,
                          isPinchDominant,
                          Self.hasMultiFingerRadialMotion(initialPoints: effectiveInitialPoints, currentPoints: points, initialCentroid: effectiveInitialCentroid, isOpening: false) {
                    let candidate: TrackpadGestureType = effectiveMaxFingers >= 5 ? .pinchOut5Dismiss : .pinchOutDismiss
                    if config.enabledGestures.contains(candidate) {
                        activeDirection = .closing
                        activeCandidate = candidate
                        effectiveMinFingers = 4
                    } else if config.enabledGestures.contains(.pinchOut3Dismiss), count == 4 {
                        activeDirection = .closing
                        activeCandidate = .pinchOut3Dismiss
                        effectiveMinFingers = 4
                    }
                }

                if activeDirection == nil && effectiveMaxFingers >= 4 {
                    if abs(dy) > swipeDeltaThreshold && abs(dy) > abs(dx) * 1.4 {
                        let gesture: TrackpadGestureType = dy < 0 ? .swipeDown4 : .swipeUp4
                        if config.enabledGestures.contains(gesture) {
                            lastTriggerTime = frame.timestamp
                            state = .awaitingRelease(lastTimestamp: frame.timestamp, direction: dy < 0 ? .opening : .closing)
                            return GestureAnalysisOutput(
                                pinchProgress: nil,
                                interactivePinch: nil,
                                triggered: gesture,
                                shouldSuppressSystemEvent: true
                            )
                        }
                    }
                }
            } else if activeDirection == nil, count == 3, effectiveMaxFingers == 3, !isRecentlyScrolling, !blocksScrollWithPalm {
                let elapsed = frame.timestamp - startTime
                let has4Or5Open = config.enabledGestures.contains(.pinchIn4) || config.enabledGestures.contains(.pinchIn5)
                let has4Or5Close = config.enabledGestures.contains(.pinchOutDismiss) || config.enabledGestures.contains(.pinchOut5Dismiss)
                if !isLauncherOpen,
                   config.enabledGestures.contains(.pinchIn3),
                   logRatio <= -0.048,
                   isPinchDominant,
                   Self.hasMultiFingerRadialMotion(initialPoints: effectiveInitialPoints, currentPoints: points, initialCentroid: effectiveInitialCentroid, isOpening: true),
                   (!has4Or5Open || elapsed >= 0.06) {
                    activeDirection = .opening
                    activeCandidate = .pinchIn3
                    effectiveMinFingers = 3
                } else if isLauncherOpen,
                          config.enabledGestures.contains(.pinchOut3Dismiss),
                          logRatio >= 0.048,
                          isPinchDominant,
                          Self.hasMultiFingerRadialMotion(initialPoints: effectiveInitialPoints, currentPoints: points, initialCentroid: effectiveInitialCentroid, isOpening: false),
                          (!has4Or5Close || elapsed >= 0.06) {
                    activeDirection = .closing
                    activeCandidate = .pinchOut3Dismiss
                    effectiveMinFingers = 3
                }
            }

            if let dir = activeDirection {
                var candidate = activeCandidate
                if dir == .opening {
                    if effectiveMaxFingers >= 5 && config.enabledGestures.contains(.pinchIn5) {
                        candidate = .pinchIn5
                    } else if effectiveMaxFingers >= 4 && config.enabledGestures.contains(.pinchIn4) {
                        candidate = .pinchIn4
                        effectiveMinFingers = 4
                    }
                } else {
                    if effectiveMaxFingers >= 5 && config.enabledGestures.contains(.pinchOut5Dismiss) {
                        candidate = .pinchOut5Dismiss
                    } else if effectiveMaxFingers >= 4 && config.enabledGestures.contains(.pinchOutDismiss) {
                        candidate = .pinchOutDismiss
                        effectiveMinFingers = 4
                    }
                }

                let rawProgress = dir == .opening
                    ? Double(-logRatio / pinchDeltaThreshold)
                    : Double(logRatio / pinchDeltaThreshold)
                let progress = min(1.0, max(0.0, rawProgress))
                if rawProgress > 1.0 {
                    effectiveInitialSpread = dir == .opening
                        ? curSpread * exp(pinchDeltaThreshold)
                        : curSpread * exp(-pinchDeltaThreshold)
                } else if rawProgress < 0.0 {
                    effectiveInitialSpread = curSpread
                }
                let dt = max(frame.timestamp - prevLastTimestamp, 0.004)
                let velocity = (progress - prevProgress) / dt

                state = .tracking(
                    fingerCount: effectiveFingerCount,
                    startTime: startTime,
                    lastTimestamp: frame.timestamp,
                    initialPoints: effectiveInitialPoints,
                    initialSpread: effectiveInitialSpread,
                    initialCentroid: effectiveInitialCentroid,
                    lastCentroid: centroid,
                    maxFingerCount: effectiveMaxFingers,
                    activeMinFingers: effectiveMinFingers,
                    interactiveDirection: dir,
                    interactiveCandidate: candidate,
                    lastPinchProgress: progress,
                    lastPinchVelocity: velocity
                )
                return GestureAnalysisOutput(
                    pinchProgress: progress,
                    interactivePinch: .changed(direction: dir, progress: progress, velocity: velocity),
                    triggered: nil,
                    shouldSuppressSystemEvent: true
                )
            }

            state = .tracking(
                fingerCount: effectiveFingerCount,
                startTime: startTime,
                lastTimestamp: frame.timestamp,
                initialPoints: effectiveInitialPoints,
                initialSpread: effectiveInitialSpread,
                initialCentroid: effectiveInitialCentroid,
                lastCentroid: centroid,
                maxFingerCount: effectiveMaxFingers,
                activeMinFingers: effectiveMinFingers,
                interactiveDirection: nil,
                interactiveCandidate: nil,
                lastPinchProgress: prevProgress,
                lastPinchVelocity: prevVelocity
            )
            return GestureAnalysisOutput(shouldSuppressSystemEvent: suppressFrame)
        }
    }

    private mutating func finalizeEarlyInteractiveRelease(
        direction: InteractivePinchDirection,
        candidate: TrackpadGestureType?,
        progress: Double,
        velocity: Double,
        timestamp: TimeInterval
    ) -> GestureAnalysisOutput {
        let shouldCommit = progress >= 0.65 || (progress >= 0.40 && velocity >= -1.2) || (progress >= 0.16 && velocity >= 1.2)
        if shouldCommit {
            lastTriggerTime = timestamp
            lastTriggerDirection = direction
            return GestureAnalysisOutput(
                pinchProgress: 1.0,
                interactivePinch: .ended(direction: direction, completed: true, progress: progress),
                triggered: candidate,
                shouldSuppressSystemEvent: true
            )
        }
        return GestureAnalysisOutput(
            pinchProgress: 0.0,
            interactivePinch: .ended(direction: direction, completed: false, progress: progress),
            triggered: nil,
            shouldSuppressSystemEvent: true
        )
    }

    private mutating func evaluateTouchEnd(
        fingerCount: Int,
        duration: TimeInterval,
        startCentroid: CGPoint,
        endCentroid: CGPoint,
        timestamp: TimeInterval,
        config: GestureConfiguration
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
            return GestureAnalysisOutput(pinchProgress: nil, interactivePinch: nil, triggered: .tap4, shouldSuppressSystemEvent: true)
        }

        if fingerCount == 3 && config.enabledGestures.contains(.doubleTap3) {
            if timestamp - lastThreeFingerTapEndTime < 0.38 && threeFingerTapCount == 1 {
                threeFingerTapCount = 0
                lastThreeFingerTapEndTime = -10
                lastTriggerTime = timestamp
                return GestureAnalysisOutput(pinchProgress: nil, interactivePinch: nil, triggered: .doubleTap3, shouldSuppressSystemEvent: false)
            } else {
                threeFingerTapCount = 1
                lastThreeFingerTapEndTime = timestamp
            }
        }

        return GestureAnalysisOutput()
    }

    /// Conservatively suppresses macOS system gestures only for 3/4/5-finger motions matching GlassPad's active state and enabled triggers.
    static func shouldSuppress(
        count: Int,
        isLauncherOpen: Bool,
        spreadRatio: CGFloat,
        spreadDelta: CGFloat,
        dx: CGFloat,
        dy: CGFloat,
        config: GestureConfiguration
    ) -> Bool {
        if count == 3 {
            guard abs(spreadRatio) > 0.015,
                  abs(spreadDelta) >= hypot(dx, dy) * 0.65 else {
                return false
            }
            if spreadRatio < -0.015 {
                return !isLauncherOpen && config.enabledGestures.contains(.pinchIn3)
            }
            if spreadRatio > 0.015 {
                return isLauncherOpen && config.enabledGestures.contains(.pinchOut3Dismiss)
            }
            return false
        }

        guard count >= 4 else { return false }

        // Never block 4-finger horizontal Space switching when horizontal translation dominates.
        if abs(dx) > abs(dy) * 1.6 && abs(dx) > 0.015 && abs(spreadDelta) < abs(dx) * 0.30 {
            return false
        }

        if spreadRatio < -0.01 {
            guard !isLauncherOpen else { return false }
            let candidate: TrackpadGestureType = count >= 5 ? .pinchIn5 : .pinchIn4
            if config.enabledGestures.contains(candidate) {
                return true
            }
        }

        if spreadRatio > 0.01 {
            let candidate: TrackpadGestureType = count >= 5 ? .pinchOut5Dismiss : .pinchOutDismiss
            return isLauncherOpen && config.enabledGestures.contains(candidate)
        }

        if dy < -0.01 && abs(dy) > abs(dx) && config.enabledGestures.contains(.swipeDown4) {
            return true
        }

        if dy > 0.01 && abs(dy) > abs(dx) && config.enabledGestures.contains(.swipeUp4) {
            return true
        }

        if abs(spreadRatio) <= 0.01 && hypot(dx, dy) <= 0.015 {
            if config.enabledGestures.contains(.tap4)
                || config.enabledGestures.contains(.swipeDown4)
                || config.enabledGestures.contains(.swipeUp4) {
                return true
            }
            if !isLauncherOpen && (config.enabledGestures.contains(.pinchIn4) || config.enabledGestures.contains(.pinchIn5)) {
                return true
            }
            if isLauncherOpen && (config.enabledGestures.contains(.pinchOutDismiss) || config.enabledGestures.contains(.pinchOut5Dismiss)) {
                return true
            }
        }

        return false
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

    /// Filters out resting heel/palm contacts in the outer trackpad perimeter that sit far from the active finger cluster.
    static func filterPalmPoints(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count >= 3 else { return points }

        var kept: [CGPoint] = []
        kept.reserveCapacity(points.count)

        for i in points.indices {
            let candidate = points[i]
            let inEdgeZone = candidate.x < 0.06 || candidate.x > 0.94 || candidate.y < 0.065
            guard inEdgeZone else {
                kept.append(candidate)
                continue
            }

            var minNeighborDist = CGFloat.greatestFiniteMagnitude
            var otherSumX: CGFloat = 0
            var otherSumY: CGFloat = 0
            var otherCount: CGFloat = 0
            for j in points.indices where j != i {
                let other = points[j]
                let d = hypot(candidate.x - other.x, candidate.y - other.y)
                if d < minNeighborDist {
                    minNeighborDist = d
                }
                otherSumX += other.x
                otherSumY += other.y
                otherCount += 1
            }

            let otherCentroid = CGPoint(x: otherSumX / otherCount, y: otherSumY / otherCount)
            let distToClusterCenter = hypot(candidate.x - otherCentroid.x, candidate.y - otherCentroid.y)
            if minNeighborDist <= 0.26 && distToClusterCenter <= 0.34 {
                kept.append(candidate)
            }
        }

        return kept
    }

    /// Detects 2 fingers moving in parallel (2-finger scroll) accompanied by 1 stationary resting palm contact.
    static func isLikelyTwoFingerScrollWithPalm(
        initialPoints: [CGPoint],
        currentPoints: [CGPoint]
    ) -> Bool {
        guard initialPoints.count == 3, currentPoints.count == 3 else { return false }
        let matched = matchInitialToCurrent(initialPoints: initialPoints, currentPoints: currentPoints)
        guard matched.count == 3 else { return false }

        let byDisp = matched.sorted { $0.distance < $1.distance }
        let stationary = byDisp[0]
        let moverA = byDisp[1]
        let moverB = byDisp[2]

        guard stationary.distance < 0.018,
              moverA.distance >= 0.035,
              moverB.distance >= 0.035 else {
            return false
        }

        let dirDot = (moverA.delta.x * moverB.delta.x + moverA.delta.y * moverB.delta.y) / (moverA.distance * moverB.distance)
        guard dirDot > 0.78 else { return false }

        let initSep = hypot(moverA.initial.x - moverB.initial.x, moverA.initial.y - moverB.initial.y)
        let curSep = hypot(moverA.current.x - moverB.current.x, moverA.current.y - moverB.current.y)
        let avgMove = (moverA.distance + moverB.distance) * 0.5
        return abs(curSep - initSep) < max(0.025, 0.22 * avgMove)
    }

    /// Requires at least two distinct touches moving radially in the pinch direction before starting an interactive pinch.
    static func hasMultiFingerRadialMotion(
        initialPoints: [CGPoint],
        currentPoints: [CGPoint],
        initialCentroid: CGPoint,
        isOpening: Bool
    ) -> Bool {
        guard initialPoints.count == currentPoints.count, currentPoints.count >= 3 else { return true }
        let matched = matchInitialToCurrent(initialPoints: initialPoints, currentPoints: currentPoints)
        var radialMatches = 0

        for pair in matched {
            let rx = initialCentroid.x - pair.initial.x
            let ry = initialCentroid.y - pair.initial.y
            let rLen = hypot(rx, ry)
            guard rLen > 0.01 else { continue }
            let ux = rx / rLen
            let uy = ry / rLen
            let radialDelta = pair.delta.x * ux + pair.delta.y * uy
            if isOpening {
                if radialDelta > 0.004 { radialMatches += 1 }
            } else {
                if radialDelta < -0.004 { radialMatches += 1 }
            }
        }

        return radialMatches >= 2
    }

    private static func matchInitialToCurrent(
        initialPoints: [CGPoint],
        currentPoints: [CGPoint]
    ) -> [(initial: CGPoint, current: CGPoint, delta: CGPoint, distance: CGFloat)] {
        guard initialPoints.count == currentPoints.count else { return [] }
        var used = [Bool](repeating: false, count: currentPoints.count)
        var result: [(initial: CGPoint, current: CGPoint, delta: CGPoint, distance: CGFloat)] = []
        result.reserveCapacity(initialPoints.count)

        for initPt in initialPoints {
            var bestIdx = -1
            var bestDist = CGFloat.greatestFiniteMagnitude
            for j in currentPoints.indices where !used[j] {
                let d = hypot(currentPoints[j].x - initPt.x, currentPoints[j].y - initPt.y)
                if d < bestDist {
                    bestDist = d
                    bestIdx = j
                }
            }
            guard bestIdx >= 0 else { continue }
            used[bestIdx] = true
            let curPt = currentPoints[bestIdx]
            let delta = CGPoint(x: curPt.x - initPt.x, y: curPt.y - initPt.y)
            result.append((initial: initPt, current: curPt, delta: delta, distance: bestDist))
        }
        return result
    }
}
