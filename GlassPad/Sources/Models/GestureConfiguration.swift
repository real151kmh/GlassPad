import Foundation

/// Action bucket organizing trackpad gestures cleanly in Settings and Setup.
enum GestureActionGroup: String, CaseIterable, Identifiable, Sendable {
    case open
    case close
    case toggle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .open: return "Open GlassPad"
        case .close: return "Close GlassPad"
        case .toggle: return "Toggle GlassPad"
        }
    }

    var gestures: [TrackpadGestureType] {
        switch self {
        case .open: return [.pinchIn3, .pinchIn4, .pinchIn5, .swipeDown4]
        case .close: return [.pinchOut3Dismiss, .pinchOutDismiss, .pinchOut5Dismiss, .swipeUp4]
        case .toggle: return [.tap4, .doubleTap3]
        }
    }
}

/// Supported multi-touch trackpad gesture triggers.
enum TrackpadGestureType: String, Codable, CaseIterable, Identifiable, Sendable, Hashable {
    case pinchIn3
    case pinchIn4
    case pinchIn5
    case pinchOut3Dismiss
    case pinchOutDismiss
    case pinchOut5Dismiss
    case tap4
    case doubleTap3
    case swipeDown4
    case swipeUp4

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .pinchIn3: return "3-Finger Pinch In (Open)"
        case .pinchIn4: return "4-Finger Pinch In (Open)"
        case .pinchIn5: return "5-Finger Pinch In (Open)"
        case .pinchOut3Dismiss: return "3-Finger Pinch Out (Dismiss)"
        case .pinchOutDismiss: return "4-Finger Pinch Out (Dismiss)"
        case .pinchOut5Dismiss: return "5-Finger Pinch Out (Dismiss)"
        case .tap4: return "4-Finger Tap (Toggle)"
        case .doubleTap3: return "3-Finger Double Tap (Toggle)"
        case .swipeDown4: return "4-Finger Swipe Down (Open)"
        case .swipeUp4: return "4-Finger Swipe Up (Dismiss)"
        }
    }

    var shortName: String {
        switch self {
        case .pinchIn3: return "Pinch 3 Fingers In"
        case .pinchIn4: return "Pinch 4 Fingers In"
        case .pinchIn5: return "Pinch 5 Fingers In"
        case .pinchOut3Dismiss: return "Pinch 3 Fingers Out"
        case .pinchOutDismiss: return "Pinch 4 Fingers Out"
        case .pinchOut5Dismiss: return "Pinch 5 Fingers Out"
        case .tap4: return "4-Finger Tap"
        case .doubleTap3: return "3-Finger Double Tap"
        case .swipeDown4: return "4-Finger Swipe Down"
        case .swipeUp4: return "4-Finger Swipe Up"
        }
    }

    var actionGroup: GestureActionGroup {
        switch self {
        case .pinchIn3, .pinchIn4, .pinchIn5, .swipeDown4:
            return .open
        case .pinchOut3Dismiss, .pinchOutDismiss, .pinchOut5Dismiss, .swipeUp4:
            return .close
        case .tap4, .doubleTap3:
            return .toggle
        }
    }

    var isSimplePreset: Bool {
        switch self {
        case .pinchIn3, .pinchIn4, .pinchIn5, .pinchOut3Dismiss, .pinchOutDismiss, .pinchOut5Dismiss, .tap4:
            return true
        case .doubleTap3, .swipeDown4, .swipeUp4:
            return false
        }
    }

    var symbolName: String {
        switch self {
        case .pinchIn3, .pinchIn4, .pinchIn5: return "arrow.down.right.and.arrow.up.left"
        case .pinchOut3Dismiss, .pinchOutDismiss, .pinchOut5Dismiss: return "arrow.up.left.and.arrow.down.right"
        case .tap4, .doubleTap3: return "hand.tap"
        case .swipeDown4: return "arrow.down.circle"
        case .swipeUp4: return "arrow.up.circle"
        }
    }

    var opensLauncher: Bool {
        switch self {
        case .pinchIn3, .pinchIn4, .pinchIn5, .swipeDown4:
            return true
        case .pinchOut3Dismiss, .pinchOutDismiss, .pinchOut5Dismiss, .swipeUp4:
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

/// Persisted configuration for global trackpad gestures, sensitivity, and hot corners.
struct GestureConfiguration: Codable, Equatable, Sendable {
    var globalTrackpadGesturesEnabled: Bool = false
    var overrideSystemGestures: Bool = true
    var enabledGestures: Set<TrackpadGestureType> = [.pinchIn4, .pinchIn5, .pinchOutDismiss, .pinchOut5Dismiss]
    var sensitivity: Double = 0.55
    var enabledHotCorners: Set<HotCornerPosition> = []
    var hotCornerDwellSeconds: Double = 0.28
    var pinchOutSplitMigrated: Bool = true

    init() {}

    enum CodingKeys: String, CodingKey {
        case globalTrackpadGesturesEnabled, overrideSystemGestures, enabledGestures
        case sensitivity, enabledHotCorners, hotCornerDwellSeconds, pinchOutSplitMigrated
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = GestureConfiguration()
        globalTrackpadGesturesEnabled = try c.decodeIfPresent(Bool.self, forKey: .globalTrackpadGesturesEnabled) ?? d.globalTrackpadGesturesEnabled
        overrideSystemGestures = try c.decodeIfPresent(Bool.self, forKey: .overrideSystemGestures) ?? d.overrideSystemGestures
        var decodedGestures = try c.decodeIfPresent(Set<TrackpadGestureType>.self, forKey: .enabledGestures) ?? d.enabledGestures
        let migrated = try c.decodeIfPresent(Bool.self, forKey: .pinchOutSplitMigrated) ?? false
        if !migrated && decodedGestures.contains(.pinchOutDismiss) {
            decodedGestures.insert(.pinchOut5Dismiss)
        }
        enabledGestures = decodedGestures
        pinchOutSplitMigrated = true
        sensitivity = try c.decodeIfPresent(Double.self, forKey: .sensitivity) ?? d.sensitivity
        enabledHotCorners = try c.decodeIfPresent(Set<HotCornerPosition>.self, forKey: .enabledHotCorners) ?? d.enabledHotCorners
        hotCornerDwellSeconds = try c.decodeIfPresent(Double.self, forKey: .hotCornerDwellSeconds) ?? d.hotCornerDwellSeconds
    }
}
