import AppKit
import Observation
import SwiftUI

/// Observes macOS Reduce Transparency and Reduce Motion accessibility settings in real time.
@MainActor
@Observable
final class AccessibilityDisplayObserver {
    private final class TokenBox: @unchecked Sendable {
        var token: NSObjectProtocol?

        deinit {
            if let token {
                NSWorkspace.shared.notificationCenter.removeObserver(token)
            }
        }
    }

    static let shared = AccessibilityDisplayObserver()

    private(set) var reduceTransparency: Bool
    private(set) var reduceMotion: Bool
    private let tokenBox = TokenBox()

    private init() {
        self.reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        self.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        tokenBox.token = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    func refresh() {
        reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
}

/// Optional trackpad haptic feedback performer.
@MainActor
enum HapticFeedback {
    static func perform(_ pattern: NSHapticFeedbackManager.FeedbackPattern = .alignment, enabled: Bool) {
        guard enabled else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}

/// Adaptive Contrast & Legibility profile refining label shadows, halo contrast, and glass surface readability.
struct AdaptiveContrastProfile: Sendable {
    let labelShadowColor: Color
    let labelShadowRadius: CGFloat
    let haloFillOpacity: Double
    let haloBorderOpacity: Double

    static func resolve(
        colorScheme: ColorScheme,
        era: GlassEra,
        translucency: Double,
        isFullscreen: Bool
    ) -> AdaptiveContrastProfile {
        let lowOpacityGlass = translucency < 0.72 || era == .tahoe26
        if colorScheme == .dark {
            return AdaptiveContrastProfile(
                labelShadowColor: Color.black.opacity(isFullscreen || lowOpacityGlass ? 0.52 : 0.34),
                labelShadowRadius: isFullscreen ? 2.5 : 1.6,
                haloFillOpacity: lowOpacityGlass ? 0.12 : 0.08,
                haloBorderOpacity: 0.28
            )
        } else {
            return AdaptiveContrastProfile(
                labelShadowColor: Color.black.opacity(isFullscreen ? 0.30 : 0.14),
                labelShadowRadius: isFullscreen ? 1.8 : 0.8,
                haloFillOpacity: lowOpacityGlass ? 0.22 : 0.14,
                haloBorderOpacity: 0.34
            )
        }
    }
}

// MARK: - SwiftUI Native Liquid Glass Era Modifiers

struct LiquidGlassSurfaceModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let era: GlassEra
    let style: GlassStyleOption
    let tint: Color?
    let tintIntensity: Double
    let specularRimGlow: Double
    let translucency: Double
    let blurIntensity: Double
    let isInteractive: Bool

    @Environment(\.colorScheme) private var colorScheme
    @State private var accessibility = AccessibilityDisplayObserver.shared
    @State private var powerState = PowerStateMonitor.shared

    func body(content: Content) -> some View {
        let simplify = accessibility.reduceTransparency || powerState.effectiveProfile.simplifyGlassBackdrop
        if simplify {
            let fillOpacity = accessibility.reduceTransparency ? 0.96 : 0.88
            let tintOpacity = accessibility.reduceTransparency ? 0.0 : tintIntensity * 0.14
            content
                .background(
                    shape
                        .fill(Color(nsColor: .windowBackgroundColor).opacity(fillOpacity))
                        .overlay(shape.fill((tint ?? .clear).opacity(tintOpacity)))
                        .overlay(shape.stroke(Color.primary.opacity(0.14), lineWidth: 0.75))
                )
        } else if era != .classicFrosted, #available(macOS 26.0, *) {
            content
                .glassEffect(resolvedGlass, in: shape)
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(rimTopOpacity),
                                Color.white.opacity(rimBottomOpacity)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.5
                    )
                    .allowsHitTesting(false)
                )
        } else {
            let baseOpacity = era == .classicFrosted ? max(0.68, translucency) : translucency
            content
                .background(
                    shape
                        .fill(.ultraThinMaterial)
                        .opacity(min(1.0, baseOpacity * (0.45 + blurIntensity * 0.55)))
                        .overlay(
                            shape.fill((tint ?? .clear).opacity(tintIntensity * 0.30))
                        )
                        .overlay(
                            shape.strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(0.08 + specularRimGlow * 0.08),
                                        Color.white.opacity(0.03 + specularRimGlow * 0.04)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.5
                            )
                        )
                )
        }
    }

    private var rimTopOpacity: Double {
        let base = era == .tahoe26 ? 0.14 : 0.11
        return min(0.14, base * max(0.35, specularRimGlow))
    }

    private var rimBottomOpacity: Double {
        let base = era == .tahoe26 ? 0.05 : 0.04
        return min(0.06, base * max(0.35, specularRimGlow))
    }

    @available(macOS 26.0, *)
    private var resolvedGlass: Glass {
        let baseGlass: Glass = (style == .clear) ? .clear : .regular
        let effectiveTintOpacity: Double = era == .refined27
            ? min(0.75, tintIntensity * 1.15)
            : tintIntensity

        let resolvedTint: Color? = {
            guard let tint, effectiveTintOpacity > 0.01 else { return nil }
            if let nsTint = NSColor(tint).usingColorSpace(.sRGB) {
                let sat = nsTint.saturationComponent
                if sat < 0.05 {
                    return colorScheme == .dark ? Color(white: 0.07) : Color(white: 0.95)
                }
            }
            return tint
        }()

        let allowInteractive = isInteractive && !powerState.effectiveProfile.simplifyGlassBackdrop
        if let resolvedTint {
            let tintedGlass = baseGlass.tint(resolvedTint.opacity(effectiveTintOpacity))
            return allowInteractive ? tintedGlass.interactive() : tintedGlass
        }
        return allowInteractive ? baseGlass.interactive() : baseGlass
    }
}

/// GPU-light translucent vector pill surface avoiding nested live SkyLight glass passes over the launcher backdrop.
struct ChromeCapsuleSurfaceModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let appearance: AppearanceSettings
    let enableNestedGlass: Bool
    let tintMultiplier: Double
    let interactive: Bool

    @Environment(\.colorScheme) private var colorScheme
    @State private var accessibility = AccessibilityDisplayObserver.shared
    @State private var powerState = PowerStateMonitor.shared

    private var isDark: Bool { colorScheme == .dark }

    func body(content: Content) -> some View {
        if enableNestedGlass
            && !accessibility.reduceTransparency
            && !powerState.effectiveProfile.simplifyGlassBackdrop {
            content.liquidGlass(
                in: shape,
                appearance: appearance,
                tintMultiplier: tintMultiplier,
                interactive: interactive
            )
        } else {
            let fillOpacity = accessibility.reduceTransparency
                ? (isDark ? 0.24 : 0.16)
                : (isDark ? 0.095 : 0.06)
            let topRim = isDark ? 0.15 : 0.22
            let bottomRim = isDark ? 0.05 : 0.08
            content
                .background(
                    shape
                        .fill((isDark ? Color.white : Color.black).opacity(fillOpacity))
                        .overlay(
                            shape.strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(topRim),
                                        Color.white.opacity(bottomRim)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.5
                            )
                        )
                )
        }
    }
}

extension View {
    func chromeCapsuleSurface<S: InsettableShape>(
        in shape: S,
        appearance: AppearanceSettings,
        enableNestedGlass: Bool,
        tintMultiplier: Double = 0.45,
        interactive: Bool = false
    ) -> some View {
        modifier(
            ChromeCapsuleSurfaceModifier(
                shape: shape,
                appearance: appearance,
                enableNestedGlass: enableNestedGlass,
                tintMultiplier: tintMultiplier,
                interactive: interactive
            )
        )
    }
    func liquidGlass<S: InsettableShape>(
        in shape: S,
        appearance: AppearanceSettings,
        tintOverride: Color? = nil,
        tintMultiplier: Double = 1.0,
        interactive: Bool = false
    ) -> some View {
        modifier(
            LiquidGlassSurfaceModifier(
                shape: shape,
                era: appearance.glassEra,
                style: appearance.glassStyle,
                tint: tintOverride ?? appearance.glassTintColor.swiftUIColor,
                tintIntensity: appearance.glassTintIntensity * tintMultiplier,
                specularRimGlow: appearance.specularRimGlow,
                translucency: appearance.translucency,
                blurIntensity: appearance.blurIntensity,
                isInteractive: interactive
            )
        )
    }

    func liquidGlass<S: InsettableShape>(
        in shape: S,
        style: GlassStyleOption = .regular,
        tint: Color? = nil,
        tintIntensity: Double = 0.0,
        interactive: Bool = false
    ) -> some View {
        modifier(
            LiquidGlassSurfaceModifier(
                shape: shape,
                era: .refined27,
                style: style,
                tint: tint,
                tintIntensity: tintIntensity,
                specularRimGlow: 0.65,
                translucency: 0.90,
                blurIntensity: 0.78,
                isInteractive: interactive
            )
        )
    }

    func glassScrollEdgeFade(topHeight: CGFloat = 12, bottomHeight: CGFloat = 24) -> some View {
        modifier(GlassScrollEdgeFadeModifier(topHeight: topHeight, bottomHeight: bottomHeight))
    }

    func horizontalEdgeFade(edgeWidth: CGFloat = 18) -> some View {
        modifier(HorizontalEdgeFadeModifier(edgeWidth: edgeWidth))
    }

    func tileLabelShadow(isFullscreen: Bool, isDark: Bool) -> some View {
        self
    }
}

private struct GlassScrollEdgeFadeModifier: ViewModifier {
    let topHeight: CGFloat
    let bottomHeight: CGFloat
    @State private var powerState = PowerStateMonitor.shared

    @ViewBuilder
    func body(content: Content) -> some View {
        if powerState.effectiveProfile.simplifyGlassBackdrop {
            content
        } else if #available(macOS 26.0, *) {
            // Native Metal scroll-edge softening avoids full-viewport offscreen gradient masks on every scroll frame.
            content.scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
        } else {
            content.mask(
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: topHeight)
                    Rectangle().fill(Color.black)
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: bottomHeight)
                }
            )
        }
    }
}

private struct HorizontalEdgeFadeModifier: ViewModifier {
    let edgeWidth: CGFloat

    func body(content: Content) -> some View {
        content
    }
}

struct LiquidGlassGroup<Content: View>: View {
    let spacing: CGFloat
    let content: Content

    init(spacing: CGFloat = 12, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
    }
}

// MARK: - AppKit Native NSGlassEffectView / NSVisualEffectView Container

/// Hosts the launcher's SwiftUI content above a single-pass `NSGlassEffectView` (macOS 26+/27+), `NSVisualEffectView`,
/// static wallpaper/image layer, or flat Battery Saver surface with zero active GPU work when hidden.
@MainActor
final class WindowGlassContainerView: NSView {
    private struct RenderConfig: Equatable {
        let era: GlassEra
        let style: GlassStyleOption
        let tint: CodableColor
        let intensity: Double
        let translucency: Double
        let blurIntensity: Double
        let specularGlow: Double
        let cornerRadius: CGFloat
        let fullscreenBlur: Double
        let fullscreenDim: Double
        let backdropSource: BackdropSource
        let customBackdropPath: String?
        let backdropImageBlur: Double
        let screenWallpaperPath: String?
        let isFullscreen: Bool
        let simplifyBackdrop: Bool
    }

    private enum BackingKind: Equatable {
        case glassEffect
        case visualEffect
        case flatOpaque
    }

    private var glassBackingView: NSView?
    private var backingKind: BackingKind = .flatOpaque
    private var backdropHostView: NSView?
    private var backdropScrimView: NSView?
    private let hostedView: NSView
    private var dimOverlayView: NSView?

    private var currentConfig: RenderConfig?
    private var currentEra: GlassEra = .refined27
    private var currentStyle: GlassStyleOption = .regular
    private var currentTint: NSColor?
    private var currentIntensity: Double = 0.16
    private var currentTranslucency: Double = 0.90
    private var currentBlurIntensity: Double = 0.78
    private var currentSpecularGlow: Double = 0.65
    private var currentCornerRadius: CGFloat = 24
    private var currentFullscreenBlur: Double = 0.82
    private var currentFullscreenDim: Double = 0.24
    private var currentBackdropSource: BackdropSource = .liveWindowBlur
    private var currentCustomBackdropPath: String?
    private var currentBackdropImageBlur: Double = 0.55
    private var currentScreenWallpaperURL: URL?
    private var lastRenderedBackdropKey: String = ""
    private var backdropRenderTask: Task<Void, Never>?
    private var isFullscreen: Bool = false
    private var simplifyBackdrop: Bool = false
    private var isBackdropActive: Bool = false
    private var cachedMaskCornerRadius: CGFloat?
    private var cachedMaskImage: NSImage?

    private final class ObserverHolder: @unchecked Sendable {
        var token: NSObjectProtocol?

        deinit {
            if let token {
                NSWorkspace.shared.notificationCenter.removeObserver(token)
            }
        }
    }
    private let observerHolder = ObserverHolder()

    init(hostedView: NSView) {
        self.hostedView = hostedView
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        hostedView.translatesAutoresizingMaskIntoConstraints = false
        rebuildBackingView()

        observerHolder.token = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.rebuildBackingView()
            }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyVisualParameters()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func setBackdropActive(_ active: Bool) {
        guard isBackdropActive != active else { return }
        isBackdropActive = active
        applyBackdropActivityState()
    }

    func configure(
        appearance: AppearanceSettings,
        isFullscreen: Bool,
        screen: NSScreen? = nil,
        simplifyBackdrop: Bool = PowerStateMonitor.shared.effectiveProfile.simplifyGlassBackdrop,
        deferMaskRemoval: Bool = false
    ) {
        let wallpaperURL: URL? = if appearance.backdropSource == .desktopWallpaper,
                                     let targetScreen = screen ?? window?.screen ?? NSScreen.main {
            NSWorkspace.shared.desktopImageURL(for: targetScreen)
        } else {
            nil
        }

        let nextConfig = RenderConfig(
            era: appearance.glassEra,
            style: appearance.glassStyle,
            tint: appearance.glassTintColor,
            intensity: appearance.glassTintIntensity,
            translucency: appearance.translucency,
            blurIntensity: appearance.blurIntensity,
            specularGlow: appearance.specularRimGlow,
            cornerRadius: CGFloat(appearance.windowCornerRadius),
            fullscreenBlur: appearance.fullscreenBlurIntensity,
            fullscreenDim: appearance.fullscreenDimOpacity,
            backdropSource: appearance.backdropSource,
            customBackdropPath: appearance.customBackdropPath,
            backdropImageBlur: appearance.backdropImageBlur,
            screenWallpaperPath: wallpaperURL?.path,
            isFullscreen: isFullscreen,
            simplifyBackdrop: simplifyBackdrop
        )

        if nextConfig == currentConfig && glassBackingView != nil {
            applyBackdropActivityState()
            return
        }
        currentConfig = nextConfig

        currentEra = appearance.glassEra
        currentStyle = appearance.glassStyle
        currentTint = appearance.glassTintColor.nsColor
        currentIntensity = appearance.glassTintIntensity
        currentTranslucency = appearance.translucency
        currentBlurIntensity = appearance.blurIntensity
        currentSpecularGlow = appearance.specularRimGlow
        currentCornerRadius = CGFloat(appearance.windowCornerRadius)
        currentFullscreenBlur = appearance.fullscreenBlurIntensity
        currentFullscreenDim = appearance.fullscreenDimOpacity
        currentBackdropSource = appearance.backdropSource
        currentCustomBackdropPath = appearance.customBackdropPath
        currentBackdropImageBlur = appearance.backdropImageBlur
        currentScreenWallpaperURL = wallpaperURL
        self.isFullscreen = isFullscreen
        self.simplifyBackdrop = simplifyBackdrop

        let desiredKind = desiredBackingKind()
        if glassBackingView == nil || desiredKind != backingKind {
            rebuildBackingView()
        } else {
            applyVisualParameters(deferMaskRemoval: deferMaskRemoval)
        }
    }

    private func desiredBackingKind() -> BackingKind {
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        if reduceTransparency || simplifyBackdrop || currentBackdropSource != .liveWindowBlur {
            return .flatOpaque
        }
        if currentEra != .classicFrosted, #available(macOS 26.0, *) {
            return .glassEffect
        }
        return .visualEffect
    }

    private func rebuildBackingView() {
        hostedView.removeFromSuperview()
        backdropScrimView?.removeFromSuperview()
        backdropScrimView = nil
        backdropHostView?.removeFromSuperview()
        backdropHostView = nil
        dimOverlayView?.removeFromSuperview()
        dimOverlayView = nil
        glassBackingView?.removeFromSuperview()
        glassBackingView = nil
        lastRenderedBackdropKey = ""

        let kind = desiredBackingKind()
        backingKind = kind

        switch kind {
        case .glassEffect:
            if #available(macOS 26.0, *) {
                let glassView = NSGlassEffectView(frame: bounds)
                glassView.autoresizingMask = [.width, .height]
                glassView.wantsLayer = true
                glassView.layer?.cornerCurve = .continuous
                glassView.contentView = nil
                addSubview(glassView)
                glassBackingView = glassView

                let dim = NSView(frame: bounds)
                dim.autoresizingMask = [.width, .height]
                dim.wantsLayer = true
                dim.layer?.cornerCurve = .continuous
                addSubview(dim)
                self.dimOverlayView = dim
            }

        case .visualEffect:
            let visualEffect = NSVisualEffectView(frame: bounds)
            visualEffect.autoresizingMask = [.width, .height]
            visualEffect.material = isFullscreen ? .fullScreenUI : .hudWindow
            visualEffect.blendingMode = .behindWindow
            visualEffect.state = isBackdropActive ? .active : .inactive
            visualEffect.wantsLayer = true
            visualEffect.layer?.cornerCurve = .continuous
            addSubview(visualEffect)

            let dim = NSView(frame: bounds)
            dim.autoresizingMask = [.width, .height]
            dim.wantsLayer = true
            visualEffect.addSubview(dim)
            self.dimOverlayView = dim
            glassBackingView = visualEffect

        case .flatOpaque:
            let opaqueView = NSView(frame: bounds)
            opaqueView.autoresizingMask = [.width, .height]
            opaqueView.wantsLayer = true
            opaqueView.layer?.cornerCurve = .continuous
            addSubview(opaqueView)
            glassBackingView = opaqueView
            dimOverlayView = opaqueView
        }

        installBackdropImageViews()
        addSubview(hostedView)
        pinContent(hostedView, inside: self)
        applyVisualParameters()
    }

    private func applyBackdropActivityState() {
        let activeBlur = isFullscreen ? currentFullscreenBlur : currentBlurIntensity
        let useLiveBlur = isBackdropActive
            && currentBackdropSource == .liveWindowBlur
            && !simplifyBackdrop
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency

        if let visual = glassBackingView as? NSVisualEffectView {
            visual.state = useLiveBlur ? .active : .inactive
            visual.isHidden = !isBackdropActive || currentBackdropSource != .liveWindowBlur || activeBlur <= 0.04
        } else if let glassBackingView, backingKind == .glassEffect {
            glassBackingView.isHidden = !useLiveBlur
        }
    }

    private func installBackdropImageViews() {
        let host = NSView(frame: bounds)
        host.autoresizingMask = [.width, .height]
        host.wantsLayer = true
        host.layer?.contentsGravity = .resizeAspectFill
        host.layer?.cornerCurve = .continuous
        host.isHidden = true

        let scrim = NSView(frame: bounds)
        scrim.autoresizingMask = [.width, .height]
        scrim.wantsLayer = true
        host.addSubview(scrim)

        addSubview(host)
        self.backdropHostView = host
        self.backdropScrimView = scrim
    }

    private func updateBackdropImage(corner: CGFloat, isDark: Bool) {
        guard let backdropHostView else { return }

        guard currentBackdropSource != .liveWindowBlur else {
            backdropRenderTask?.cancel()
            backdropRenderTask = nil
            lastRenderedBackdropKey = ""
            backdropHostView.isHidden = true
            backdropHostView.layer?.contents = nil
            return
        }

        backdropHostView.isHidden = false
        backdropHostView.layer?.cornerRadius = corner
        backdropHostView.layer?.cornerCurve = .continuous
        backdropHostView.layer?.masksToBounds = corner > 0
        backdropHostView.alphaValue = CGFloat(min(1.0, max(0.35, currentTranslucency)))

        let scrimAlpha: CGFloat
        if isFullscreen {
            scrimAlpha = CGFloat(min(0.82, max(0.16, currentFullscreenDim + 0.14)))
        } else {
            scrimAlpha = isDark ? 0.36 : 0.24
        }
        backdropScrimView?.layer?.backgroundColor = (isDark
            ? NSColor(white: 0.04, alpha: scrimAlpha)
            : NSColor(white: 0.96, alpha: scrimAlpha)
        ).cgColor

        let source = currentBackdropSource
        let customPath = currentCustomBackdropPath
        let wallpaperURL = currentScreenWallpaperURL
        let blur = currentBackdropImageBlur
        let targetSize = bounds.size.width > 100 && bounds.size.height > 100
            ? bounds.size
            : CGSize(width: 1440, height: 900)
        let key = "\(source.rawValue)|\(customPath ?? "")|\(wallpaperURL?.path ?? "")|\(Int((blur * 100).rounded()))"
        guard key != lastRenderedBackdropKey else { return }
        lastRenderedBackdropKey = key

        backdropRenderTask?.cancel()
        backdropRenderTask = Task { @MainActor [weak self] in
            let cgImage = await BackdropImageService.shared.renderBackdrop(
                source: source,
                customPath: customPath,
                screenWallpaperURL: wallpaperURL,
                blurAmount: blur,
                targetSize: targetSize
            )
            guard !Task.isCancelled, let self, self.lastRenderedBackdropKey == key else { return }
            self.backdropHostView?.layer?.contents = cgImage
        }
    }

    private func applyVisualParameters(deferMaskRemoval: Bool = false) {
        let corner = isFullscreen ? 0 : currentCornerRadius
        let tintAlpha = currentEra == .refined27 ? min(0.55, currentIntensity * 0.95) : min(0.45, currentIntensity)
        let activeBlur = isFullscreen ? currentFullscreenBlur : currentBlurIntensity
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency

        // Keep root container unmasked so AppKit never runs a full-window offscreen Retina stencil pass on every frame.
        layer?.cornerRadius = 0
        layer?.masksToBounds = false

        let resolvedTint: NSColor? = {
            guard let base = currentTint?.usingColorSpace(.sRGB) else { return nil }
            if base.saturationComponent < 0.05 {
                let gray = isDark ? min(0.12, max(0.03, base.brightnessComponent * 0.25)) : 0.96
                return NSColor(white: gray, alpha: tintAlpha)
            }
            return base.withAlphaComponent(tintAlpha)
        }()

        let nextMaskImage: NSImage?
        if corner > 0 && backingKind == .visualEffect {
            if cachedMaskCornerRadius != corner || cachedMaskImage == nil {
                cachedMaskCornerRadius = corner
                cachedMaskImage = Self.roundedMaskImage(cornerRadius: corner)
            }
            nextMaskImage = cachedMaskImage
        } else {
            nextMaskImage = nil
        }

        if let dimOverlayView {
            if backingKind != .flatOpaque {
                dimOverlayView.layer?.cornerRadius = corner
                dimOverlayView.layer?.cornerCurve = .continuous
                dimOverlayView.layer?.masksToBounds = false
            }
            if reduceTransparency {
                dimOverlayView.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.97).cgColor
            } else if simplifyBackdrop {
                dimOverlayView.layer?.backgroundColor = (isDark
                    ? NSColor(white: 0.09, alpha: 1.0)
                    : NSColor(white: 0.95, alpha: 1.0)
                ).cgColor
            } else {
                let solidityOffset = max(0.0, (1.0 - currentTranslucency) * 0.52)
                let blurCompensation = max(0.0, (1.0 - activeBlur) * 0.22)
                let dimColor: NSColor
                if isFullscreen {
                    let darkFactor = isDark ? currentFullscreenDim : max(0.10, currentFullscreenDim * 0.45)
                    dimColor = isDark
                        ? NSColor(white: 0.04, alpha: CGFloat(min(0.88, darkFactor + solidityOffset * 0.4)))
                        : NSColor(white: 0.96, alpha: CGFloat(min(0.82, darkFactor + solidityOffset * 0.4)))
                } else {
                    switch currentEra {
                    case .tahoe26:
                        let baseDark = currentStyle == .clear ? 0.16 : 0.24
                        let baseLight = currentStyle == .clear ? 0.10 : 0.16
                        dimColor = isDark
                            ? NSColor(red: 0.10, green: 0.13, blue: 0.18, alpha: CGFloat(min(0.84, baseDark + solidityOffset + blurCompensation)))
                            : NSColor(white: 0.99, alpha: CGFloat(min(0.80, baseLight + solidityOffset + blurCompensation)))
                    case .refined27:
                        let baseDark = currentStyle == .clear ? 0.30 : 0.44
                        let baseLight = currentStyle == .clear ? 0.18 : 0.28
                        dimColor = isDark
                            ? NSColor(white: 0.05, alpha: CGFloat(min(0.88, baseDark + solidityOffset + blurCompensation)))
                            : NSColor(white: 0.97, alpha: CGFloat(min(0.84, baseLight + solidityOffset + blurCompensation)))
                    case .classicFrosted:
                        let baseDark = 0.34
                        let baseLight = 0.22
                        dimColor = isDark
                            ? NSColor(white: 0.05, alpha: CGFloat(min(0.88, baseDark + solidityOffset + blurCompensation)))
                            : NSColor(white: 0.97, alpha: CGFloat(min(0.84, baseLight + solidityOffset + blurCompensation)))
                    }
                }
                dimOverlayView.layer?.backgroundColor = dimColor.cgColor
            }
        }

        if let glassBackingView {
            glassBackingView.wantsLayer = true
            if #available(macOS 26.0, *), let glassView = glassBackingView as? NSGlassEffectView {
                glassView.cornerRadius = corner
                glassView.layer?.cornerRadius = corner
                glassView.layer?.cornerCurve = .continuous
                glassView.layer?.masksToBounds = corner > 0
                // Always use single-pass .regular for the full-window backdrop; .clear performs near-zero blur and leaks sharp behind-window text without a costly secondary NSVisualEffectView.
                glassView.style = .regular
                glassView.tintColor = tintAlpha > 0.01 ? resolvedTint : nil
                if #available(macOS 27.0, *) {
                    glassView.effectIsInteractive = false
                }
                glassView.layer?.borderWidth = 0
                if !isFullscreen {
                    let strokeColor = isDark ? NSColor.white : NSColor.black
                    let rimStrength = min(max(currentSpecularGlow, 0.0), 1.0)
                    let rimAlpha = currentEra == .tahoe26
                        ? min(0.42, 0.08 + rimStrength * 0.28)
                        : (0.04 + rimStrength * 0.24)
                    dimOverlayView?.layer?.borderWidth = 0.5
                    dimOverlayView?.layer?.borderColor = strokeColor.withAlphaComponent(CGFloat(rimAlpha)).cgColor
                } else {
                    dimOverlayView?.layer?.borderWidth = 0
                }
            } else {
                dimOverlayView?.layer?.borderWidth = 0
                glassBackingView.layer?.cornerRadius = corner
                glassBackingView.layer?.cornerCurve = .continuous
                glassBackingView.layer?.masksToBounds = corner > 0
                if let visual = glassBackingView as? NSVisualEffectView {
                    visual.material = isFullscreen ? .fullScreenUI : (isDark ? .hudWindow : .popover)
                    visual.blendingMode = .behindWindow
                    visual.alphaValue = activeBlur <= 0.04 ? 0.35 : 1.0
                    if !deferMaskRemoval {
                        visual.maskImage = nextMaskImage
                    }
                }

                if !isFullscreen {
                    let strokeColor = isDark ? NSColor.white : NSColor.black
                    if simplifyBackdrop && backingKind == .flatOpaque {
                        glassBackingView.layer?.borderWidth = 1.0
                        glassBackingView.layer?.borderColor = strokeColor.withAlphaComponent(0.14).cgColor
                    } else {
                        let rimStrength = min(max(currentSpecularGlow, 0.0), 1.0)
                        let baseBorderWidth: CGFloat = currentEra == .classicFrosted ? 0.75 : 0.5
                        let rimAlpha = currentEra == .tahoe26
                            ? min(0.42, 0.08 + rimStrength * 0.28)
                            : (0.04 + rimStrength * 0.24)
                        glassBackingView.layer?.borderWidth = baseBorderWidth
                        glassBackingView.layer?.borderColor = strokeColor.withAlphaComponent(CGFloat(rimAlpha)).cgColor
                    }
                } else {
                    glassBackingView.layer?.borderWidth = 0
                }
            }
        }

        updateBackdropImage(corner: corner, isDark: isDark)
        applyBackdropActivityState()
    }

    private static func roundedMaskImage(cornerRadius: CGFloat) -> NSImage {
        let edge = max(16.0, ceil(cornerRadius * 2.0 + 4.0))
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: cornerRadius + 1, left: cornerRadius + 1, bottom: cornerRadius + 1, right: cornerRadius + 1)
        image.resizingMode = .stretch
        return image
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let hit = super.hitTest(point) {
            return hit
        }
        let localPoint = convert(point, from: superview)
        if bounds.contains(localPoint), window?.ignoresMouseEvents == false {
            return self
        }
        return nil
    }

    private func pinContent(_ child: NSView, inside parent: NSView) {
        NSLayoutConstraint.activate([
            child.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            child.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            child.topAnchor.constraint(equalTo: parent.topAnchor),
            child.bottomAnchor.constraint(equalTo: parent.bottomAnchor),
        ])
    }
}

/// Allows dragging the floating `NSPanel` cleanly from perimeter & header areas (and double-clicking to center)
/// while preserving perimeter resize borders and deterministic end-of-drag snap detection.
struct WindowDragHandle: NSViewRepresentable {
    var onDoubleClick: (@MainActor () -> Void)? = nil
    var onDragBegan: (@MainActor () -> Void)? = nil
    var onDragMoved: (@MainActor (NSPoint, NSPoint) -> Void)? = nil
    var onDragEnded: (@MainActor (NSPoint, NSPoint) -> Void)? = nil

    func makeNSView(context: Context) -> DragHandleNSView {
        let view = DragHandleNSView()
        view.onDoubleClick = onDoubleClick
        view.onDragBegan = onDragBegan
        view.onDragMoved = onDragMoved
        view.onDragEnded = onDragEnded
        return view
    }

    func updateNSView(_ nsView: DragHandleNSView, context: Context) {
        nsView.onDoubleClick = onDoubleClick
        nsView.onDragBegan = onDragBegan
        nsView.onDragMoved = onDragMoved
        nsView.onDragEnded = onDragEnded
    }

    final class DragHandleNSView: NSView {
        var onDoubleClick: (@MainActor () -> Void)?
        var onDragBegan: (@MainActor () -> Void)?
        var onDragMoved: (@MainActor (NSPoint, NSPoint) -> Void)?
        var onDragEnded: (@MainActor (NSPoint, NSPoint) -> Void)?

        override var mouseDownCanMoveWindow: Bool { false }

        override func mouseDown(with event: NSEvent) {
            guard let win = window else {
                super.mouseDown(with: event)
                return
            }

            // Preserve perimeter resize borders (~7pt) for resizable borderless windows.
            if win.styleMask.contains(.resizable) {
                let loc = event.locationInWindow
                let size = win.frame.size
                let edge: CGFloat = 7.0
                if loc.x <= edge || loc.x >= size.width - edge || loc.y <= edge || loc.y >= size.height - edge {
                    super.mouseDown(with: event)
                    return
                }
            }

            if event.clickCount == 2, let onDoubleClick {
                onDoubleClick()
                return
            }

            let startMouse = NSEvent.mouseLocation
            let startOrigin = win.frame.origin
            var didBeginDrag = false

            win.trackEvents(
                matching: [.leftMouseDragged, .leftMouseUp],
                timeout: .infinity,
                mode: .eventTracking
            ) { [weak self] trackedEvent, stop in
                guard let trackedEvent else {
                    stop.pointee = true
                    return
                }

                MainActor.assumeIsolated {
                    guard let self else {
                        stop.pointee = true
                        return
                    }

                    switch trackedEvent.type {
                    case .leftMouseDragged:
                        let currentMouse = NSEvent.mouseLocation
                        let dx = currentMouse.x - startMouse.x
                        let dy = currentMouse.y - startMouse.y

                        if !didBeginDrag {
                            guard hypot(dx, dy) >= 2.5 else { return }
                            didBeginDrag = true
                            self.onDragBegan?()
                        }

                        var nextOrigin = NSPoint(
                            x: round(startOrigin.x + dx),
                            y: round(startOrigin.y + dy)
                        )

                        let activeScreen = NSScreen.screens.first { NSMouseInRect(currentMouse, $0.frame, false) }
                            ?? win.screen
                            ?? NSScreen.main
                        if let vis = activeScreen?.visibleFrame {
                            let maxY = vis.maxY - win.frame.height
                            let minY = vis.minY - win.frame.height + 48.0
                            nextOrigin.y = min(max(nextOrigin.y, minY), maxY)
                        }

                        win.setFrameOrigin(nextOrigin)
                        self.onDragMoved?(nextOrigin, currentMouse)

                    case .leftMouseUp:
                        stop.pointee = true
                        if didBeginDrag {
                            self.onDragEnded?(win.frame.origin, NSEvent.mouseLocation)
                        }

                    default:
                        break
                    }
                }
            }
        }
    }
}
