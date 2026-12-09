import AppKit
import Carbon
import Foundation

/// Presentation mode of the GlassPad launcher window.
enum PresentationMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case floating
    case fullscreen

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .floating: return "Floating Window"
        case .fullscreen: return "Fullscreen Overlay"
        }
    }
}

/// Grid scrolling/pagination style.
enum LayoutMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case continuous
    case paged

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .continuous: return "Vertical Scroll"
        case .paged: return "Paged"
        }
    }
}

/// Sorting mode for apps in the launcher.
enum SortOrder: String, Codable, CaseIterable, Identifiable, Sendable {
    case custom
    case alphabetical
    case mostUsed
    case recentlyAdded

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .custom: return "Custom Order"
        case .alphabetical: return "Alphabetical (A–Z)"
        case .mostUsed: return "Most Used"
        case .recentlyAdded: return "Recently Added"
        }
    }
}

/// Controls Dock icon and Menu Bar status item visibility.
enum AppVisibilityMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case dockAndMenuBar
    case menuBarOnly
    case dockOnly
    case backgroundOnly

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .dockAndMenuBar: return "Dock & Menu Bar"
        case .menuBarOnly: return "Menu Bar Only"
        case .dockOnly: return "Dock Only"
        case .backgroundOnly: return "Background Only (Dock Shortcut / Hotkey)"
        }
    }

    var showsDockIcon: Bool {
        self == .dockAndMenuBar || self == .dockOnly
    }

    var showsMenuBarIcon: Bool {
        self == .dockAndMenuBar || self == .menuBarOnly
    }
}

/// Codable frame rectangle for remembering Floating Window bounds.
struct CodableRect: Codable, Equatable, Hashable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    init(_ rect: NSRect) {
        self.x = rect.origin.x
        self.y = rect.origin.y
        self.width = rect.size.width
        self.height = rect.size.height
    }

    var nsRect: NSRect {
        NSRect(x: x, y: y, width: width, height: height)
    }
}

/// Global keyboard shortcut descriptor supporting US, ISO, and non-US layouts via Carbon key codes + localized key label.
struct HotKeyDescriptor: Codable, Equatable, Hashable, Sendable {
    var keyCode: UInt32
    var modifiers: UInt32
    var keyLabel: String?

    static let optionSpace = HotKeyDescriptor(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey), keyLabel: "Space")
    static let cmdShiftSpace = HotKeyDescriptor(keyCode: UInt32(kVK_Space), modifiers: UInt32(cmdKey | shiftKey), keyLabel: "Space")
    static let f4Key = HotKeyDescriptor(keyCode: UInt32(kVK_F4), modifiers: 0, keyLabel: "F4")

    static let presets: [(label: String, descriptor: HotKeyDescriptor)] = [
        ("Option + Space (Default)", .optionSpace),
        ("Command + Shift + Space", .cmdShiftSpace),
        ("F4", .f4Key),
    ]

    init(keyCode: UInt32, modifiers: UInt32, keyLabel: String? = nil) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyLabel = keyLabel
    }

    var displayString: String {
        var parts: [String] = []
        if (modifiers & UInt32(controlKey)) != 0 { parts.append("⌃") }
        if (modifiers & UInt32(optionKey)) != 0 { parts.append("⌥") }
        if (modifiers & UInt32(shiftKey)) != 0 { parts.append("⇧") }
        if (modifiers & UInt32(cmdKey)) != 0 { parts.append("⌘") }
        let resolvedLabel = (keyLabel?.isEmpty == false ? keyLabel : nil) ?? Self.keyName(for: keyCode)
        parts.append(resolvedLabel)
        return parts.joined()
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        return result
    }

    static func isFunctionKey(_ keyCode: UInt32) -> Bool {
        let fnKeys: Set<UInt32> = [
            UInt32(kVK_F1), UInt32(kVK_F2), UInt32(kVK_F3), UInt32(kVK_F4),
            UInt32(kVK_F5), UInt32(kVK_F6), UInt32(kVK_F7), UInt32(kVK_F8),
            UInt32(kVK_F9), UInt32(kVK_F10), UInt32(kVK_F11), UInt32(kVK_F12),
        ]
        return fnKeys.contains(keyCode)
    }

    static func displayLabel(for event: NSEvent) -> String {
        let code = UInt32(event.keyCode)
        if code == UInt32(kVK_Space) { return "Space" }
        if code == UInt32(kVK_Return) { return "Return" }
        if code == UInt32(kVK_Tab) { return "Tab" }
        if isFunctionKey(code) { return keyName(for: code) }
        if let chars = event.charactersIgnoringModifiers?.trimmingCharacters(in: .whitespacesAndNewlines),
           !chars.isEmpty {
            return chars.uppercased()
        }
        return keyName(for: code)
    }

    private static func keyName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "Return"
        case kVK_Tab: return "Tab"
        case kVK_ISO_Section: return "§"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_Grave: return "`"
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Backslash: return "\\"
        default: return "Key\(keyCode)"
        }
    }
}

/// Battery Saver activation mode.
enum BatterySaverMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    case automatic
    case on

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off: return "Off"
        case .automatic: return "Automatic"
        case .on: return "On"
        }
    }
}

/// Granular power & GPU reduction options applied while Battery Saver is active.
struct BatterySaverSettings: Codable, Equatable, Sendable {
    var mode: BatterySaverMode = .automatic
    var activateOnBatteryPower: Bool = false
    var simplifyGlassBackdrop: Bool = true
    var reduceAnimations: Bool = true
    var capFrameRateTo60Hz: Bool = true
    var disableHaptics: Bool = true
    var aggressiveMemoryTrim: Bool = true
    var pauseHotCornersOnBattery: Bool = false

    init() {}

    enum CodingKeys: String, CodingKey {
        case mode, activateOnBatteryPower, simplifyGlassBackdrop, reduceAnimations
        case capFrameRateTo60Hz, disableHaptics, aggressiveMemoryTrim, pauseHotCornersOnBattery
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = BatterySaverSettings()
        mode = try c.decodeIfPresent(BatterySaverMode.self, forKey: .mode) ?? d.mode
        activateOnBatteryPower = try c.decodeIfPresent(Bool.self, forKey: .activateOnBatteryPower) ?? d.activateOnBatteryPower
        simplifyGlassBackdrop = try c.decodeIfPresent(Bool.self, forKey: .simplifyGlassBackdrop) ?? d.simplifyGlassBackdrop
        reduceAnimations = try c.decodeIfPresent(Bool.self, forKey: .reduceAnimations) ?? d.reduceAnimations
        capFrameRateTo60Hz = try c.decodeIfPresent(Bool.self, forKey: .capFrameRateTo60Hz) ?? d.capFrameRateTo60Hz
        disableHaptics = try c.decodeIfPresent(Bool.self, forKey: .disableHaptics) ?? d.disableHaptics
        aggressiveMemoryTrim = try c.decodeIfPresent(Bool.self, forKey: .aggressiveMemoryTrim) ?? d.aggressiveMemoryTrim
        pauseHotCornersOnBattery = try c.decodeIfPresent(Bool.self, forKey: .pauseHotCornersOnBattery) ?? d.pauseHotCornersOnBattery
    }
}

/// Complete persisted user preferences for GlassPad (backward-compatible across 0.x beta and 1.x JSON backups).
struct GlassPadPreferences: Codable, Equatable, Sendable {
    var presentationMode: PresentationMode = .floating
    var layoutMode: LayoutMode = .continuous
    var viewDisplayStyle: ViewDisplayStyle = .grid
    var verticalScrollSwitchesPages: Bool = false
    var sortOrder: SortOrder = .custom
    var visibilityMode: AppVisibilityMode = .dockAndMenuBar

    var hotKeyEnabled: Bool = true
    var hotKey: HotKeyDescriptor = .optionSpace

    var autoDismissOnClickOutside: Bool = true
    var autoDismissOnLaunch: Bool = true
    var snapFloatingToCenter: Bool = true
    var floatingDynamicAutoHeight: Bool = false
    var rememberLastSearchAndCategory: Bool = false
    var floatingWindowRect: CodableRect?
    var floatingWindowRectsByDisplay: [String: CodableRect] = [:]
    var displayProfiles: [String: DisplayLayoutProfile] = [:]

    var includeSystemSettingsInSearch: Bool = true
    var includeQuickCommandsInSearch: Bool = false
    var includeHiddenAppsInSearch: Bool = false
    var hasCompletedOnboarding: Bool = false
    var lastSeenWhatsNewVersion: String?
    var tombstoneGraceHours: Int = 24
    var idleMemoryTrimMinutes: Int = 5
    var recentSearchQueries: [String] = []

    var appearance: AppearanceSettings = AppearanceSettings()
    var gestures: GestureConfiguration = GestureConfiguration()
    var batterySaver: BatterySaverSettings = BatterySaverSettings()
    var enableNestedControlGlass: Bool = false
    var activeThemeProfileID: UUID?

    var customScanDirectories: [String] = []
    var showSettingsInDockWhenOpen: Bool = true
    var directLaunchOpensSettings: Bool = false
    var dockShortcutPath: String? = nil

    var glassStyle: GlassStyleOption {
        get { appearance.glassStyle }
        set { appearance.glassStyle = newValue }
    }

    var glassTintIntensity: Double {
        get { appearance.glassTintIntensity }
        set { appearance.glassTintIntensity = newValue }
    }

    var glassTintColor: CodableColor {
        get { appearance.glassTintColor }
        set { appearance.glassTintColor = newValue }
    }

    var gridColumns: Int {
        get { appearance.gridColumns }
        set { appearance.gridColumns = newValue }
    }

    var gridRows: Int {
        get { appearance.gridRows }
        set { appearance.gridRows = newValue }
    }

    var iconSize: Double {
        get { appearance.iconSize }
        set { appearance.iconSize = newValue }
    }

    var showLabels: Bool {
        get { appearance.showLabels }
        set { appearance.showLabels = newValue }
    }

    var labelLineLimit: Int {
        get { appearance.labelLineLimit }
        set { appearance.labelLineLimit = newValue }
    }

    var showRunningIndicators: Bool {
        get { appearance.showRunningIndicators }
        set { appearance.showRunningIndicators = newValue }
    }

    var showCategoryBar: Bool {
        get { appearance.showCategoryBar }
        set { appearance.showCategoryBar = newValue }
    }

    init() {
        let preset = MacOSLauncherPreset.current()
        presentationMode = preset.presentationMode
        layoutMode = preset.layoutMode
        appearance.applyPreset(preset)
    }

    static func forMacOSVersion(_ majorVersion: Int) -> GlassPadPreferences {
        var prefs = GlassPadPreferences()
        let preset = MacOSLauncherPreset.forMacOSVersion(majorVersion)
        prefs.presentationMode = preset.presentationMode
        prefs.layoutMode = preset.layoutMode
        prefs.appearance.applyPreset(preset)
        return prefs
    }

    mutating func applyMacOSPreset(for era: GlassEra, resetWindowBounds: Bool = true) {
        let preset = MacOSLauncherPreset.forEra(era)
        presentationMode = preset.presentationMode
        layoutMode = preset.layoutMode
        appearance.applyPreset(preset)
        activeThemeProfileID = nil
        if resetWindowBounds {
            floatingWindowRect = nil
            floatingWindowRectsByDisplay.removeAll()
            for key in displayProfiles.keys {
                displayProfiles[key]?.floatingRect = nil
            }
        }
    }

    enum CodingKeys: String, CodingKey {
        case presentationMode, layoutMode, viewDisplayStyle, verticalScrollSwitchesPages, sortOrder, visibilityMode
        case hotKeyEnabled, hotKey
        case autoDismissOnClickOutside, autoDismissOnLaunch, snapFloatingToCenter
        case floatingDynamicAutoHeight, rememberLastSearchAndCategory
        case floatingWindowRect, floatingWindowRectsByDisplay, displayProfiles
        case includeSystemSettingsInSearch, includeQuickCommandsInSearch, includeHiddenAppsInSearch, hasCompletedOnboarding
        case lastSeenWhatsNewVersion, tombstoneGraceHours, idleMemoryTrimMinutes, recentSearchQueries
        case appearance, gestures, batterySaver, enableNestedControlGlass, activeThemeProfileID, customScanDirectories
        case showSettingsInDockWhenOpen, directLaunchOpensSettings, dockShortcutPath
        case glassStyle, glassTintIntensity, glassTintColor
        case gridColumns, gridRows, iconSize, showLabels, labelLineLimit
        case showRunningIndicators, showCategoryBar
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = GlassPadPreferences()

        presentationMode = try c.decodeIfPresent(PresentationMode.self, forKey: .presentationMode) ?? d.presentationMode
        layoutMode = try c.decodeIfPresent(LayoutMode.self, forKey: .layoutMode) ?? d.layoutMode
        viewDisplayStyle = try c.decodeIfPresent(ViewDisplayStyle.self, forKey: .viewDisplayStyle) ?? d.viewDisplayStyle
        verticalScrollSwitchesPages = try c.decodeIfPresent(Bool.self, forKey: .verticalScrollSwitchesPages) ?? d.verticalScrollSwitchesPages
        sortOrder = try c.decodeIfPresent(SortOrder.self, forKey: .sortOrder) ?? d.sortOrder
        visibilityMode = try c.decodeIfPresent(AppVisibilityMode.self, forKey: .visibilityMode) ?? d.visibilityMode
        hotKeyEnabled = try c.decodeIfPresent(Bool.self, forKey: .hotKeyEnabled) ?? d.hotKeyEnabled
        hotKey = try c.decodeIfPresent(HotKeyDescriptor.self, forKey: .hotKey) ?? d.hotKey
        autoDismissOnClickOutside = try c.decodeIfPresent(Bool.self, forKey: .autoDismissOnClickOutside) ?? d.autoDismissOnClickOutside
        autoDismissOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .autoDismissOnLaunch) ?? d.autoDismissOnLaunch
        snapFloatingToCenter = try c.decodeIfPresent(Bool.self, forKey: .snapFloatingToCenter) ?? d.snapFloatingToCenter
        floatingDynamicAutoHeight = try c.decodeIfPresent(Bool.self, forKey: .floatingDynamicAutoHeight) ?? d.floatingDynamicAutoHeight
        rememberLastSearchAndCategory = try c.decodeIfPresent(Bool.self, forKey: .rememberLastSearchAndCategory) ?? d.rememberLastSearchAndCategory
        floatingWindowRect = try c.decodeIfPresent(CodableRect.self, forKey: .floatingWindowRect)
        floatingWindowRectsByDisplay = try c.decodeIfPresent([String: CodableRect].self, forKey: .floatingWindowRectsByDisplay) ?? [:]
        displayProfiles = try c.decodeIfPresent([String: DisplayLayoutProfile].self, forKey: .displayProfiles) ?? [:]
        includeSystemSettingsInSearch = try c.decodeIfPresent(Bool.self, forKey: .includeSystemSettingsInSearch) ?? d.includeSystemSettingsInSearch
        includeQuickCommandsInSearch = try c.decodeIfPresent(Bool.self, forKey: .includeQuickCommandsInSearch) ?? d.includeQuickCommandsInSearch
        includeHiddenAppsInSearch = try c.decodeIfPresent(Bool.self, forKey: .includeHiddenAppsInSearch) ?? d.includeHiddenAppsInSearch
        hasCompletedOnboarding = try c.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? d.hasCompletedOnboarding
        lastSeenWhatsNewVersion = try c.decodeIfPresent(String.self, forKey: .lastSeenWhatsNewVersion)
        tombstoneGraceHours = try c.decodeIfPresent(Int.self, forKey: .tombstoneGraceHours) ?? d.tombstoneGraceHours
        idleMemoryTrimMinutes = try c.decodeIfPresent(Int.self, forKey: .idleMemoryTrimMinutes) ?? d.idleMemoryTrimMinutes
        recentSearchQueries = try c.decodeIfPresent([String].self, forKey: .recentSearchQueries) ?? []
        gestures = try c.decodeIfPresent(GestureConfiguration.self, forKey: .gestures) ?? d.gestures
        batterySaver = try c.decodeIfPresent(BatterySaverSettings.self, forKey: .batterySaver) ?? d.batterySaver
        enableNestedControlGlass = try c.decodeIfPresent(Bool.self, forKey: .enableNestedControlGlass) ?? d.enableNestedControlGlass
        activeThemeProfileID = try c.decodeIfPresent(UUID.self, forKey: .activeThemeProfileID)
        customScanDirectories = try c.decodeIfPresent([String].self, forKey: .customScanDirectories) ?? []
        showSettingsInDockWhenOpen = try c.decodeIfPresent(Bool.self, forKey: .showSettingsInDockWhenOpen) ?? d.showSettingsInDockWhenOpen
        directLaunchOpensSettings = try c.decodeIfPresent(Bool.self, forKey: .directLaunchOpensSettings) ?? d.directLaunchOpensSettings
        dockShortcutPath = try c.decodeIfPresent(String.self, forKey: .dockShortcutPath)

        if let decodedAppearance = try c.decodeIfPresent(AppearanceSettings.self, forKey: .appearance) {
            appearance = decodedAppearance
        } else {
            var migrated = AppearanceSettings()
            migrated.glassStyle = try c.decodeIfPresent(GlassStyleOption.self, forKey: .glassStyle) ?? migrated.glassStyle
            migrated.glassTintIntensity = try c.decodeIfPresent(Double.self, forKey: .glassTintIntensity) ?? migrated.glassTintIntensity
            migrated.glassTintColor = try c.decodeIfPresent(CodableColor.self, forKey: .glassTintColor) ?? migrated.glassTintColor
            migrated.gridColumns = try c.decodeIfPresent(Int.self, forKey: .gridColumns) ?? migrated.gridColumns
            migrated.gridRows = try c.decodeIfPresent(Int.self, forKey: .gridRows) ?? migrated.gridRows
            migrated.iconSize = try c.decodeIfPresent(Double.self, forKey: .iconSize) ?? migrated.iconSize
            migrated.showLabels = try c.decodeIfPresent(Bool.self, forKey: .showLabels) ?? migrated.showLabels
            migrated.labelLineLimit = try c.decodeIfPresent(Int.self, forKey: .labelLineLimit) ?? migrated.labelLineLimit
            migrated.showRunningIndicators = try c.decodeIfPresent(Bool.self, forKey: .showRunningIndicators) ?? migrated.showRunningIndicators
            migrated.showCategoryBar = try c.decodeIfPresent(Bool.self, forKey: .showCategoryBar) ?? migrated.showCategoryBar
            appearance = migrated
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(presentationMode, forKey: .presentationMode)
        try c.encode(layoutMode, forKey: .layoutMode)
        try c.encode(viewDisplayStyle, forKey: .viewDisplayStyle)
        try c.encode(verticalScrollSwitchesPages, forKey: .verticalScrollSwitchesPages)
        try c.encode(sortOrder, forKey: .sortOrder)
        try c.encode(visibilityMode, forKey: .visibilityMode)
        try c.encode(hotKeyEnabled, forKey: .hotKeyEnabled)
        try c.encode(hotKey, forKey: .hotKey)
        try c.encode(autoDismissOnClickOutside, forKey: .autoDismissOnClickOutside)
        try c.encode(autoDismissOnLaunch, forKey: .autoDismissOnLaunch)
        try c.encode(snapFloatingToCenter, forKey: .snapFloatingToCenter)
        try c.encode(floatingDynamicAutoHeight, forKey: .floatingDynamicAutoHeight)
        try c.encode(rememberLastSearchAndCategory, forKey: .rememberLastSearchAndCategory)
        try c.encodeIfPresent(floatingWindowRect, forKey: .floatingWindowRect)
        try c.encode(floatingWindowRectsByDisplay, forKey: .floatingWindowRectsByDisplay)
        try c.encode(displayProfiles, forKey: .displayProfiles)
        try c.encode(includeSystemSettingsInSearch, forKey: .includeSystemSettingsInSearch)
        try c.encode(includeQuickCommandsInSearch, forKey: .includeQuickCommandsInSearch)
        try c.encode(includeHiddenAppsInSearch, forKey: .includeHiddenAppsInSearch)
        try c.encode(hasCompletedOnboarding, forKey: .hasCompletedOnboarding)
        try c.encodeIfPresent(lastSeenWhatsNewVersion, forKey: .lastSeenWhatsNewVersion)
        try c.encode(tombstoneGraceHours, forKey: .tombstoneGraceHours)
        try c.encode(idleMemoryTrimMinutes, forKey: .idleMemoryTrimMinutes)
        try c.encode(recentSearchQueries, forKey: .recentSearchQueries)
        try c.encode(appearance, forKey: .appearance)
        try c.encode(gestures, forKey: .gestures)
        try c.encode(batterySaver, forKey: .batterySaver)
        try c.encode(enableNestedControlGlass, forKey: .enableNestedControlGlass)
        try c.encodeIfPresent(activeThemeProfileID, forKey: .activeThemeProfileID)
        try c.encode(customScanDirectories, forKey: .customScanDirectories)
        try c.encode(showSettingsInDockWhenOpen, forKey: .showSettingsInDockWhenOpen)
        try c.encode(directLaunchOpensSettings, forKey: .directLaunchOpensSettings)
        try c.encodeIfPresent(dockShortcutPath, forKey: .dockShortcutPath)
    }
}
