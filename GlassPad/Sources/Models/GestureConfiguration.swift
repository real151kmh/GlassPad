import Foundation

/// Supported multi-touch trackpad gesture triggers.
enum TrackpadGestureType: String, Codable, CaseIterable, Identifiable, Sendable, Hashable {
    case pinchIn4
    case pinchIn5
    case pinchOutDismiss
    case tap4
    case doubleTap3
    case swipeDown4
    case swipeUp4

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .pinchIn4: return "4-Finger Pinch In (Open)"
        case .pinchIn5: return "5-Finger Pinch In (Open)"
        case .pinchOutDismiss: return "Pinch Out (Dismiss)"
        case .tap4: return "4-Finger Tap (Toggle)"
        case .doubleTap3: return "3-Finger Double Tap (Toggle)"
        case .swipeDown4: return "4-Finger Swipe Down (Open)"
        case .swipeUp4: return "4-Finger Swipe Up (Dismiss)"
        }
    }

    var symbolName: String {
        switch self {
        case .pinchIn4, .pinchIn5: return "arrow.down.right.and.arrow.up.left"
        case .pinchOutDismiss: return "arrow.up.left.and.arrow.down.right"
        case .tap4, .doubleTap3: return "hand.tap"
        case .swipeDown4: return "arrow.down.circle"
        case .swipeUp4: return "arrow.up.circle"
        }
    }

    var opensLauncher: Bool {
        switch self {
        case .pinchIn4, .pinchIn5, .swipeDown4:
            return true
        case .pinchOutDismiss, .swipeUp4:
            return false
        case .tap4, .doubleTap3:
            return true
        }
    }

    var isToggle: Bool {
        self == .tap4 || self == .doubleTap3
    }
}

/// Screen corners that can trigger GlassPad after a configurable dwell hover delay.
enum HotCornerPosition: String, Codable, CaseIterable, Identifiable, Sendable, Hashable {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        }
    }
}

/// Persisted configuration for global trackpad gestures, sensitivity, physical F4 key, and hot corners.
struct GestureConfiguration: Codable, Equatable, Sendable {
    var globalTrackpadGesturesEnabled: Bool = false
    var overrideSystemGestures: Bool = true
    var useHardwareLaunchpadKey: Bool = false
    var enabledGestures: Set<TrackpadGestureType> = [.pinchIn4, .pinchIn5, .pinchOutDismiss]
    var sensitivity: Double = 0.55
    var enabledHotCorners: Set<HotCornerPosition> = []
    var hotCornerDwellSeconds: Double = 0.28

    init() {}

    enum CodingKeys: String, CodingKey {
        case globalTrackpadGesturesEnabled, overrideSystemGestures, useHardwareLaunchpadKey, enabledGestures
        case sensitivity, enabledHotCorners, hotCornerDwellSeconds
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = GestureConfiguration()
        globalTrackpadGesturesEnabled = try c.decodeIfPresent(Bool.self, forKey: .globalTrackpadGesturesEnabled) ?? d.globalTrackpadGesturesEnabled
        overrideSystemGestures = try c.decodeIfPresent(Bool.self, forKey: .overrideSystemGestures) ?? d.overrideSystemGestures
        useHardwareLaunchpadKey = try c.decodeIfPresent(Bool.self, forKey: .useHardwareLaunchpadKey) ?? d.useHardwareLaunchpadKey
        enabledGestures = try c.decodeIfPresent(Set<TrackpadGestureType>.self, forKey: .enabledGestures) ?? d.enabledGestures
        sensitivity = try c.decodeIfPresent(Double.self, forKey: .sensitivity) ?? d.sensitivity
        enabledHotCorners = try c.decodeIfPresent(Set<HotCornerPosition>.self, forKey: .enabledHotCorners) ?? d.enabledHotCorners
        hotCornerDwellSeconds = try c.decodeIfPresent(Double.self, forKey: .hotCornerDwellSeconds) ?? d.hotCornerDwellSeconds
    }
}
