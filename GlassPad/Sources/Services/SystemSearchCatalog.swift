import Foundation

/// Curated macOS System Settings pane entry searchable inside GlassPad.
struct SystemSettingsPane: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let title: String
    let keywords: [String]
    let symbolName: String
    let urlString: String

    static let catalog: [SystemSettingsPane] = [
        SystemSettingsPane(id: "wifi", title: "Wi-Fi Settings", keywords: ["wifi", "wireless", "internet"], symbolName: "wifi", urlString: "x-apple.systempreferences:com.apple.wifi-settings-extension"),
        SystemSettingsPane(id: "bluetooth", title: "Bluetooth Settings", keywords: ["bluetooth", "headphones", "pair"], symbolName: "wave.3.right.circle", urlString: "x-apple.systempreferences:com.apple.BluetoothSettings"),
        SystemSettingsPane(id: "network", title: "Network Settings", keywords: ["network", "ethernet", "vpn", "dns"], symbolName: "network", urlString: "x-apple.systempreferences:com.apple.Network-Settings.extension"),
        SystemSettingsPane(id: "sound", title: "Sound Settings", keywords: ["sound", "audio", "volume", "microphone", "speaker"], symbolName: "speaker.wave.3", urlString: "x-apple.systempreferences:com.apple.Sound-Settings.extension"),
        SystemSettingsPane(id: "displays", title: "Displays Settings", keywords: ["display", "monitor", "resolution", "brightness", "promotion"], symbolName: "display", urlString: "x-apple.systempreferences:com.apple.Displays-Settings.extension"),
        SystemSettingsPane(id: "wallpaper", title: "Wallpaper Settings", keywords: ["wallpaper", "background", "desktop picture"], symbolName: "photo", urlString: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension"),
        SystemSettingsPane(id: "trackpad", title: "Trackpad Settings", keywords: ["trackpad", "gestures", "tap", "pinch", "scroll"], symbolName: "rectangle.and.hand.point.up.left", urlString: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension"),
        SystemSettingsPane(id: "keyboard", title: "Keyboard Settings", keywords: ["keyboard", "shortcuts", "input sources"], symbolName: "keyboard", urlString: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"),
        SystemSettingsPane(id: "battery", title: "Battery Settings", keywords: ["battery", "power", "energy", "low power"], symbolName: "battery.100", urlString: "x-apple.systempreferences:com.apple.Battery-Settings.extension"),
        SystemSettingsPane(id: "appearance", title: "Appearance Settings", keywords: ["appearance", "dark mode", "accent color", "liquid glass"], symbolName: "paintbrush", urlString: "x-apple.systempreferences:com.apple.Appearance-Settings.extension"),
        SystemSettingsPane(id: "dock", title: "Desktop & Dock Settings", keywords: ["dock", "desktop", "hot corners", "mission control"], symbolName: "dock.rectangle", urlString: "x-apple.systempreferences:com.apple.Desktop-Settings.extension"),
        SystemSettingsPane(id: "notifications", title: "Notifications Settings", keywords: ["notifications", "alerts", "badges"], symbolName: "bell.badge", urlString: "x-apple.systempreferences:com.apple.Notifications-Settings.extension"),
        SystemSettingsPane(id: "focus", title: "Focus Settings", keywords: ["focus", "do not disturb", "dnd"], symbolName: "moon.fill", urlString: "x-apple.systempreferences:com.apple.Focus-Settings.extension"),
        SystemSettingsPane(id: "privacy", title: "Privacy & Security Settings", keywords: ["privacy", "security", "accessibility", "input monitoring", "permissions"], symbolName: "lock.shield", urlString: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"),
        SystemSettingsPane(id: "general", title: "General Settings", keywords: ["general", "about", "airdrop", "handoff"], symbolName: "gear", urlString: "x-apple.systempreferences:com.apple.SystemProfiler.AboutExtension"),
        SystemSettingsPane(id: "update", title: "Software Update", keywords: ["software update", "macos update", "upgrade"], symbolName: "arrow.triangle.2.circlepath", urlString: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension"),
        SystemSettingsPane(id: "storage", title: "Storage Settings", keywords: ["storage", "disk", "space"], symbolName: "internaldrive", urlString: "x-apple.systempreferences:com.apple.settings.Storage"),
        SystemSettingsPane(id: "loginitems", title: "Login Items & Extensions", keywords: ["login items", "startup", "extensions"], symbolName: "person.badge.key", urlString: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"),
        SystemSettingsPane(id: "accessibility", title: "Accessibility Settings", keywords: ["accessibility", "reduce motion", "reduce transparency", "zoom"], symbolName: "accessibility", urlString: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension"),
        SystemSettingsPane(id: "lockscreen", title: "Lock Screen Settings", keywords: ["lock screen", "screen saver", "password"], symbolName: "lock", urlString: "x-apple.systempreferences:com.apple.Lock-Screen-Settings.extension"),
        SystemSettingsPane(id: "users", title: "Users & Groups Settings", keywords: ["users", "groups", "account"], symbolName: "person.2", urlString: "x-apple.systempreferences:com.apple.Users-Groups-Settings.extension"),
    ]
}

/// Optional opt-in safe system commands executed solely via native Apple APIs (zero shell invocation).
enum QuickSystemCommand: String, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case lockScreen
    case sleepDisplay
    case emptyTrash

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lockScreen: return "Lock Screen"
        case .sleepDisplay: return "Sleep Display"
        case .emptyTrash: return "Empty Trash"
        }
    }

    var subtitle: String {
        switch self {
        case .lockScreen: return "Start Screen Saver / Lock"
        case .sleepDisplay: return "Put display to sleep"
        case .emptyTrash: return "Move items out of Trash (asks confirmation)"
        }
    }

    var keywords: [String] {
        switch self {
        case .lockScreen: return ["lock", "screen", "screensaver"]
        case .sleepDisplay: return ["sleep", "display", "monitor", "screen off"]
        case .emptyTrash: return ["empty", "trash", "bin", "cleanup"]
        }
    }

    var symbolName: String {
        switch self {
        case .lockScreen: return "lock.fill"
        case .sleepDisplay: return "moon.zzz.fill"
        case .emptyTrash: return "trash.fill"
        }
    }

    var requiresConfirmation: Bool {
        self == .emptyTrash
    }
}
