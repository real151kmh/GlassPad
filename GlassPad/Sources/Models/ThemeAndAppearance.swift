import AppKit
import Foundation
import SwiftUI

/// Codable RGBA tint color for Liquid Glass and custom accents.
struct CodableColor: Codable, Equatable, Hashable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    static let neutralObsidian = CodableColor(red: 0.08, green: 0.08, blue: 0.09)
    static let neutralGraphite = CodableColor(red: 0.18, green: 0.18, blue: 0.20)
    static let defaultOcean = CodableColor(red: 0.25, green: 0.56, blue: 0.96)
    static let auroraMint = CodableColor(red: 0.20, green: 0.80, blue: 0.72)
    static let amethyst = CodableColor(red: 0.58, green: 0.42, blue: 0.98)
    static let sunsetCoral = CodableColor(red: 0.96, green: 0.44, blue: 0.38)
    static let slateGraphite = CodableColor(red: 0.48, green: 0.54, blue: 0.64)

    static let curatedSwatches: [(name: String, color: CodableColor)] = [
        ("Neutral", .neutralObsidian),
        ("Graphite", .slateGraphite),
        ("Blue", .defaultOcean),
        ("Mint", .auroraMint),
        ("Purple", .amethyst),
        ("Coral", .sunsetCoral),
    ]

    var isAchromatic: Bool {
        max(red, max(green, blue)) - min(red, min(green, blue)) < 0.04
    }

    var swiftUIColor: Color {
        Color(red: red, green: green, blue: blue)
    }

    var nsColor: NSColor {
        NSColor(calibratedRed: red, green: green, blue: blue, alpha: 1.0)
    }

    var cacheKey: String {
        "\(Int(red * 255))-\(Int(green * 255))-\(Int(blue * 255))"
    }

    func clamped() -> CodableColor {
        CodableColor(
            red: min(max(red, 0), 1),
            green: min(max(green, 0), 1),
            blue: min(max(blue, 0), 1)
        )
    }
}

/// Visual style of the native Liquid Glass surface.
enum GlassStyleOption: String, Codable, CaseIterable, Identifiable, Sendable {
    case regular
    case clear

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .regular: return "Regular Glass"
        case .clear: return "Clear Glass"
        }
    }
}

/// Selectable macOS Liquid Glass era preset controlling refraction, elevation, and border language.
enum GlassEra: String, Codable, CaseIterable, Identifiable, Sendable {
    case tahoe26
    case refined27
    case classicFrosted

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .tahoe26: return "macOS 26 (Tahoe)"
        case .refined27: return "macOS 27"
        case .classicFrosted: return "Classic Launchpad"
        }
    }

    var shortName: String {
        switch self {
        case .tahoe26: return "macOS 26"
        case .refined27: return "macOS 27"
        case .classicFrosted: return "Launchpad"
        }
    }

    var subtitle: String {
        switch self {
        case .tahoe26:
            return "Clear floating glass matching macOS 26."
        case .refined27:
            return "Darker, high-contrast floating glass matching macOS 27."
        case .classicFrosted:
            return "Full-screen paged grid with frosted backdrop for earlier macOS."
        }
    }

    static func defaultForMacOSVersion(_ majorVersion: Int) -> GlassEra {
        if majorVersion >= 27 { return .refined27 }
        if majorVersion == 26 { return .tahoe26 }
        return .classicFrosted
    }

    static var currentSystemDefault: GlassEra {
        defaultForMacOSVersion(ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    }
}

/// Complete macOS-version-specific defaults for window geometry, grid density, spacing, and neutral glass.
struct MacOSLauncherPreset: Equatable, Sendable {
    let era: GlassEra
    let presentationMode: PresentationMode
    let layoutMode: LayoutMode
    let defaultWindowSize: CGSize
    let gridColumns: Int
    let gridRows: Int
    let iconSize: Double
    let gridSpacing: Double
    let windowCornerRadius: Double
    let glassStyle: GlassStyleOption
    let translucency: Double
    let blurIntensity: Double
    let specularRimGlow: Double
    let glassTintColor: CodableColor
    let glassTintIntensity: Double
    let fullscreenBlurIntensity: Double
    let fullscreenDimOpacity: Double
    let labelFontSize: Double
    let labelLineLimit: Int
    let labelWeight: LabelFontWeight
    let showCategoryBar: Bool

    static func forMacOSVersion(_ majorVersion: Int) -> MacOSLauncherPreset {
        forEra(GlassEra.defaultForMacOSVersion(majorVersion))
    }

    static func current() -> MacOSLauncherPreset {
        forEra(GlassEra.currentSystemDefault)
    }

    static func forEra(_ era: GlassEra) -> MacOSLauncherPreset {
        switch era {
        case .refined27:
            return MacOSLauncherPreset(
                era: .refined27,
                presentationMode: .floating,
                layoutMode: .continuous,
                defaultWindowSize: CGSize(width: 860, height: 590),
                gridColumns: 6,
                gridRows: 4,
                iconSize: 76,
                gridSpacing: 10,
                windowCornerRadius: 24,
                glassStyle: .regular,
                translucency: 0.92,
                blurIntensity: 0.88,
                specularRimGlow: 0.18,
                glassTintColor: .neutralObsidian,
                glassTintIntensity: 0.20,
                fullscreenBlurIntensity: 0.88,
                fullscreenDimOpacity: 0.34,
                labelFontSize: 11.5,
                labelLineLimit: 2,
                labelWeight: .regular,
                showCategoryBar: true
            )
        case .tahoe26:
            return MacOSLauncherPreset(
                era: .tahoe26,
                presentationMode: .floating,
                layoutMode: .continuous,
                defaultWindowSize: CGSize(width: 820, height: 560),
                gridColumns: 6,
                gridRows: 4,
                iconSize: 74,
                gridSpacing: 10,
                windowCornerRadius: 28,
                glassStyle: .clear,
                translucency: 0.88,
                blurIntensity: 0.84,
                specularRimGlow: 0.24,
                glassTintColor: .neutralObsidian,
                glassTintIntensity: 0.14,
                fullscreenBlurIntensity: 0.84,
                fullscreenDimOpacity: 0.28,
                labelFontSize: 11.5,
                labelLineLimit: 2,
                labelWeight: .medium,
                showCategoryBar: true
            )
        case .classicFrosted:
            return MacOSLauncherPreset(
                era: .classicFrosted,
                presentationMode: .fullscreen,
                layoutMode: .paged,
                defaultWindowSize: CGSize(width: 1080, height: 700),
                gridColumns: 7,
                gridRows: 5,
                iconSize: 94,
                gridSpacing: 20,
                windowCornerRadius: 18,
                glassStyle: .regular,
                translucency: 0.90,
                blurIntensity: 0.90,
                specularRimGlow: 0.10,
                glassTintColor: .neutralObsidian,
                glassTintIntensity: 0.16,
                fullscreenBlurIntensity: 0.92,
                fullscreenDimOpacity: 0.30,
                labelFontSize: 13,
                labelLineLimit: 1,
                labelWeight: .medium,
                showCategoryBar: false
            )
        }
    }
}

/// Icon harmonization mode across the launcher grid.
enum IconAppearanceMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case matchDarkLight
    case clearGlass
    case accentTinted

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "System Default"
        case .matchDarkLight: return "Match Dark / Light Mode"
        case .clearGlass: return "Clear Liquid Glass"
        case .accentTinted: return "Accent-Tinted"
        }
    }
}

/// Label weight options for app titles.
enum LabelFontWeight: String, Codable, CaseIterable, Identifiable, Sendable {
    case regular
    case medium
    case semibold

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .regular: return "Regular"
        case .medium: return "Medium"
        case .semibold: return "Semibold"
        }
    }

    var swiftUIWeight: Font.Weight {
        switch self {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        }
    }
}

/// Typography selection supporting built-in Apple designs and any installed macOS font family.
enum FontChoice: Codable, Equatable, Hashable, Sendable {
    case system
    case rounded
    case mono
    case serif
    case lucidaGrande
    case custom(familyName: String)

    var displayName: String {
        switch self {
        case .system: return "System Default (SF Pro)"
        case .rounded: return "SF Pro Rounded"
        case .mono: return "SF Mono"
        case .serif: return "New York (Serif)"
        case .lucidaGrande: return "Lucida Grande"
        case .custom(let familyName): return familyName
        }
    }

    func font(size: CGFloat, weight: LabelFontWeight) -> Font {
        switch self {
        case .system:
            return .system(size: size, weight: weight.swiftUIWeight, design: .default)
        case .rounded:
            return .system(size: size, weight: weight.swiftUIWeight, design: .rounded)
        case .mono:
            return .system(size: size, weight: weight.swiftUIWeight, design: .monospaced)
        case .serif:
            return .system(size: size, weight: weight.swiftUIWeight, design: .serif)
        case .lucidaGrande:
            return .custom("Lucida Grande", size: size).weight(weight.swiftUIWeight)
        case .custom(let familyName):
            return .custom(familyName, size: size).weight(weight.swiftUIWeight)
        }
    }
}

/// Accent color source for focus halos, active pills, and tinted icons.
enum AccentColorMode: Codable, Equatable, Hashable, Sendable {
    case system
    case custom(CodableColor)

    var resolvedColor: Color {
        switch self {
        case .system: return Color.accentColor
        case .custom(let color): return color.swiftUIColor
        }
    }

    var resolvedCodableColor: CodableColor {
        switch self {
        case .system: return .defaultOcean
        case .custom(let color): return color
        }
    }
}

/// Source selection for the optional Quick Access bar.
enum QuickAccessMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case smartMix
    case favorites
    case recentlyUsed
    case mostUsed
    case recentlyInstalled

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .smartMix: return "Smart Mix"
        case .favorites: return "Favorites Only"
        case .recentlyUsed: return "Recently Used"
        case .mostUsed: return "Most Used"
        case .recentlyInstalled: return "Recently Installed"
        }
    }

    var symbolName: String {
        switch self {
        case .smartMix: return "sparkles"
        case .favorites: return "star.fill"
        case .recentlyUsed: return "clock.arrow.circlepath"
        case .mostUsed: return "flame.fill"
        case .recentlyInstalled: return "sparkle.magnifyingglass"
        }
    }
}

/// Backdrop surface source rendered behind the launcher grid.
enum BackdropSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case liveWindowBlur
    case desktopWallpaper
    case customImage

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .liveWindowBlur: return "Live Window Blur"
        case .desktopWallpaper: return "Desktop Wallpaper"
        case .customImage: return "Custom Image"
        }
    }
}

/// Position of the optional pinned Favorites mini-dock shelf.
enum FavoritesShelfPosition: String, Codable, CaseIterable, Identifiable, Sendable {
    case top
    case bottom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .top: return "Above Grid"
        case .bottom: return "Below Grid"
        }
    }
}

/// Complete visual & layout customization model, power-user presets, and profile snapshot.
struct AppearanceSettings: Codable, Equatable, Sendable {
    var glassEra: GlassEra = GlassEra.currentSystemDefault
    var glassStyle: GlassStyleOption = .regular
    var glassTintColor: CodableColor = .neutralObsidian
    var glassTintIntensity: Double = 0.20

    var translucency: Double = 0.92
    var blurIntensity: Double = 0.88
    var specularRimGlow: Double = 0.18
    var windowCornerRadius: Double = 24

    var fullscreenBlurIntensity: Double = 0.88
    var fullscreenDimOpacity: Double = 0.34

    var iconAppearanceMode: IconAppearanceMode = .system
    var uniformSquircleIcons: Bool = false

    /// `0` means auto-fit columns to available width; `4...10` fixes column count.
    var gridColumns: Int = 5
    var gridRows: Int = 4
    var gridSpacing: Double = 14
    var iconSize: Double = 64

    var showLabels: Bool = true
    var labelLineLimit: Int = 2
    var labelFontSize: Double = 11.5
    var labelWeight: LabelFontWeight = .regular
    var fontChoice: FontChoice = .system
    var accentMode: AccentColorMode = .system

    var showRunningIndicators: Bool = true
    var showCategoryBar: Bool = true
    var showNewAppBadges: Bool = true
    var showBottomStatusBar: Bool = false
    var showFavoritesShelf: Bool = false
    var favoritesShelfPosition: FavoritesShelfPosition = .top
    var quickAccessMode: QuickAccessMode = .smartMix
    var backdropSource: BackdropSource = .liveWindowBlur
    var customBackdropPath: String? = nil
    var backdropImageBlur: Double = 0.55
    var hapticFeedbackEnabled: Bool = true

    init() {
        applyPreset(.current())
    }

    enum CodingKeys: String, CodingKey {
        case glassEra, glassStyle, glassTintColor, glassTintIntensity
        case translucency, blurIntensity, specularRimGlow, windowCornerRadius
        case fullscreenBlurIntensity, fullscreenDimOpacity
        case iconAppearanceMode, uniformSquircleIcons
        case gridColumns, gridRows, gridSpacing, iconSize
        case showLabels, labelLineLimit, labelFontSize, labelWeight, fontChoice, accentMode
        case showRunningIndicators, showCategoryBar, showNewAppBadges
        case showBottomStatusBar, showFavoritesShelf, favoritesShelfPosition
        case quickAccessMode, backdropSource, customBackdropPath, backdropImageBlur
        case hapticFeedbackEnabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppearanceSettings()
        glassEra = try c.decodeIfPresent(GlassEra.self, forKey: .glassEra) ?? d.glassEra
        glassStyle = try c.decodeIfPresent(GlassStyleOption.self, forKey: .glassStyle) ?? d.glassStyle
        glassTintColor = try c.decodeIfPresent(CodableColor.self, forKey: .glassTintColor) ?? d.glassTintColor
        glassTintIntensity = try c.decodeIfPresent(Double.self, forKey: .glassTintIntensity) ?? d.glassTintIntensity
        translucency = try c.decodeIfPresent(Double.self, forKey: .translucency) ?? d.translucency
        blurIntensity = try c.decodeIfPresent(Double.self, forKey: .blurIntensity) ?? d.blurIntensity
        specularRimGlow = try c.decodeIfPresent(Double.self, forKey: .specularRimGlow) ?? d.specularRimGlow
        windowCornerRadius = try c.decodeIfPresent(Double.self, forKey: .windowCornerRadius) ?? d.windowCornerRadius
        fullscreenBlurIntensity = try c.decodeIfPresent(Double.self, forKey: .fullscreenBlurIntensity) ?? d.fullscreenBlurIntensity
        fullscreenDimOpacity = try c.decodeIfPresent(Double.self, forKey: .fullscreenDimOpacity) ?? d.fullscreenDimOpacity
        iconAppearanceMode = try c.decodeIfPresent(IconAppearanceMode.self, forKey: .iconAppearanceMode) ?? d.iconAppearanceMode
        uniformSquircleIcons = try c.decodeIfPresent(Bool.self, forKey: .uniformSquircleIcons) ?? d.uniformSquircleIcons
        gridColumns = try c.decodeIfPresent(Int.self, forKey: .gridColumns) ?? d.gridColumns
        gridRows = try c.decodeIfPresent(Int.self, forKey: .gridRows) ?? d.gridRows
        gridSpacing = try c.decodeIfPresent(Double.self, forKey: .gridSpacing) ?? d.gridSpacing
        iconSize = try c.decodeIfPresent(Double.self, forKey: .iconSize) ?? d.iconSize
        showLabels = try c.decodeIfPresent(Bool.self, forKey: .showLabels) ?? d.showLabels
        labelLineLimit = try c.decodeIfPresent(Int.self, forKey: .labelLineLimit) ?? d.labelLineLimit
        labelFontSize = try c.decodeIfPresent(Double.self, forKey: .labelFontSize) ?? d.labelFontSize
        labelWeight = try c.decodeIfPresent(LabelFontWeight.self, forKey: .labelWeight) ?? d.labelWeight
        fontChoice = try c.decodeIfPresent(FontChoice.self, forKey: .fontChoice) ?? d.fontChoice
        accentMode = try c.decodeIfPresent(AccentColorMode.self, forKey: .accentMode) ?? d.accentMode
        showRunningIndicators = try c.decodeIfPresent(Bool.self, forKey: .showRunningIndicators) ?? d.showRunningIndicators
        showCategoryBar = try c.decodeIfPresent(Bool.self, forKey: .showCategoryBar) ?? d.showCategoryBar
        showNewAppBadges = try c.decodeIfPresent(Bool.self, forKey: .showNewAppBadges) ?? d.showNewAppBadges
        showBottomStatusBar = try c.decodeIfPresent(Bool.self, forKey: .showBottomStatusBar) ?? d.showBottomStatusBar
        showFavoritesShelf = try c.decodeIfPresent(Bool.self, forKey: .showFavoritesShelf) ?? d.showFavoritesShelf
        favoritesShelfPosition = try c.decodeIfPresent(FavoritesShelfPosition.self, forKey: .favoritesShelfPosition) ?? d.favoritesShelfPosition
        quickAccessMode = try c.decodeIfPresent(QuickAccessMode.self, forKey: .quickAccessMode) ?? d.quickAccessMode
        backdropSource = try c.decodeIfPresent(BackdropSource.self, forKey: .backdropSource) ?? d.backdropSource
        customBackdropPath = try c.decodeIfPresent(String.self, forKey: .customBackdropPath)
        backdropImageBlur = try c.decodeIfPresent(Double.self, forKey: .backdropImageBlur) ?? d.backdropImageBlur
        hapticFeedbackEnabled = try c.decodeIfPresent(Bool.self, forKey: .hapticFeedbackEnabled) ?? d.hapticFeedbackEnabled
    }

    mutating func applyEraDefaults(_ era: GlassEra, resetTint: Bool = false) {
        let preset = MacOSLauncherPreset.forEra(era)
        glassEra = era
        glassStyle = preset.glassStyle
        translucency = preset.translucency
        blurIntensity = preset.blurIntensity
        specularRimGlow = preset.specularRimGlow
        glassTintIntensity = preset.glassTintIntensity
        windowCornerRadius = preset.windowCornerRadius
        fullscreenBlurIntensity = preset.fullscreenBlurIntensity
        fullscreenDimOpacity = preset.fullscreenDimOpacity
        if resetTint || glassTintColor == .defaultOcean {
            glassTintColor = preset.glassTintColor
        }
    }

    /// Applies full macOS-version defaults (surface glass, neutral black-ish tint, grid dimensions, and typography).
    mutating func applyPreset(_ preset: MacOSLauncherPreset) {
        glassEra = preset.era
        glassStyle = preset.glassStyle
        glassTintColor = preset.glassTintColor
        glassTintIntensity = preset.glassTintIntensity
        translucency = preset.translucency
        blurIntensity = preset.blurIntensity
        specularRimGlow = preset.specularRimGlow
        windowCornerRadius = preset.windowCornerRadius
        fullscreenBlurIntensity = preset.fullscreenBlurIntensity
        fullscreenDimOpacity = preset.fullscreenDimOpacity
        gridColumns = preset.gridColumns
        gridRows = preset.gridRows
        gridSpacing = preset.gridSpacing
        iconSize = preset.iconSize
        labelFontSize = preset.labelFontSize
        labelLineLimit = preset.labelLineLimit
        labelWeight = preset.labelWeight
        showCategoryBar = preset.showCategoryBar
    }
}

/// Named, portable appearance theme profile.
struct ThemeProfile: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    var isBuiltIn: Bool
    var appearance: AppearanceSettings

    init(id: UUID = UUID(), name: String, isBuiltIn: Bool = false, appearance: AppearanceSettings) {
        self.id = id
        self.name = name
        self.isBuiltIn = isBuiltIn
        self.appearance = appearance
    }

    static let tahoeClearID = UUID(uuidString: "11111111-1111-4111-8111-111111111101") ?? UUID()
    static let refined27HighContrastID = UUID(uuidString: "11111111-1111-4111-8111-111111111102") ?? UUID()
    static let classicDarkFrostID = UUID(uuidString: "11111111-1111-4111-8111-111111111103") ?? UUID()

    static var builtInPresets: [ThemeProfile] {
        var tahoe = AppearanceSettings()
        tahoe.applyPreset(.forEra(.tahoe26))

        var refined27 = AppearanceSettings()
        refined27.applyPreset(.forEra(.refined27))

        var classic = AppearanceSettings()
        classic.applyPreset(.forEra(.classicFrosted))
        classic.uniformSquircleIcons = true

        return [
            ThemeProfile(id: refined27HighContrastID, name: "macOS 27", isBuiltIn: true, appearance: refined27),
            ThemeProfile(id: tahoeClearID, name: "macOS 26", isBuiltIn: true, appearance: tahoe),
            ThemeProfile(id: classicDarkFrostID, name: "Classic Launchpad", isBuiltIn: true, appearance: classic),
        ]
    }
}
