import SwiftUI

/// Side-by-side 3-card macOS Launcher Style preset selector featuring era-accurate MacBook hardware illustrations.
struct MacOSEraPresetPickerView: View {
    let selectedEra: GlassEra
    var compact: Bool = false
    let onSelect: (GlassEra) -> Void

    private let erasInOrder: [GlassEra] = [.classicFrosted, .tahoe26, .refined27]
    private let detectedEra = GlassEra.currentSystemDefault

    var body: some View {
        HStack(spacing: compact ? 10 : 12) {
            ForEach(erasInOrder) { era in
                MacOSEraPresetCard(
                    era: era,
                    isSelected: selectedEra == era,
                    isThisMac: detectedEra == era,
                    compact: compact
                ) {
                    onSelect(era)
                }
            }
        }
    }
}

private struct MacOSEraPresetCard: View {
    let era: GlassEra
    let isSelected: Bool
    let isThisMac: Bool
    let compact: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    private var isDark: Bool { colorScheme == .dark }

    private var titleText: String {
        switch era {
        case .classicFrosted: return "macOS Pre-26"
        case .tahoe26: return "macOS 26"
        case .refined27: return "macOS 27"
        }
    }

    private var captionText: String {
        switch era {
        case .classicFrosted: return "Classic Launchpad"
        case .tahoe26: return "Tahoe · Clear Glass"
        case .refined27: return "ProLED · Dark Glass"
        }
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: compact ? 8 : 10) {
                MacBookEraIllustration(era: era)
                    .frame(height: compact ? 92 : 106)
                    .overlay(alignment: .topTrailing) {
                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color.accentColor)
                                .padding(4)
                        }
                    }

                VStack(spacing: 3) {
                    HStack(spacing: 5) {
                        Text(titleText)
                            .font(.system(size: compact ? 12 : 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }

                    Text(captionText)
                        .font(.system(size: compact ? 10 : 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if isThisMac {
                        Text("This Mac")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 1.5)
                            .background(
                                Capsule().fill(isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.08))
                            )
                            .padding(.top, 1)
                    } else {
                        Color.clear.frame(height: 15)
                    }
                }
            }
            .padding(.horizontal, compact ? 8 : 10)
            .padding(.vertical, compact ? 9 : 11)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.accentColor : Color.primary.opacity(isHovered ? 0.22 : 0.11),
                        lineWidth: isSelected ? 2.0 : 0.75
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(titleText), \(captionText)\(isThisMac ? ", current macOS" : "")")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
    }

    private var cardFill: Color {
        if isSelected {
            return Color.accentColor.opacity(isDark ? 0.14 : 0.08)
        }
        if isHovered {
            return Color.primary.opacity(isDark ? 0.07 : 0.05)
        }
        return Color.primary.opacity(isDark ? 0.035 : 0.025)
    }
}

/// Handcrafted MacBook hardware + desktop UI silhouette differentiating Pre-26 thick bezels, 26 notched Pro, and 27 ProLED.
struct MacBookEraIllustration: View {
    let era: GlassEra

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let baseHeight: CGFloat = 7.5
            let screenHeight = max(40, geo.size.height - baseHeight - 2)
            let lidWidth = min(w - 8, screenHeight * 1.56)
            let baseWidth = min(w, lidWidth * 1.13)

            VStack(spacing: 0) {
                Spacer(minLength: 0)

                ZStack(alignment: .top) {
                    // Outer aluminum lid
                    RoundedRectangle(cornerRadius: lidCornerRadius, style: .continuous)
                        .fill(lidFrameGradient)
                        .overlay(
                            RoundedRectangle(cornerRadius: lidCornerRadius, style: .continuous)
                                .strokeBorder(Color.white.opacity(era == .refined27 ? 0.22 : 0.30), lineWidth: 0.6)
                        )
                        .frame(width: lidWidth, height: screenHeight)

                    // Black bezel shell
                    RoundedRectangle(cornerRadius: max(2, lidCornerRadius - 1.5), style: .continuous)
                        .fill(bezelColor)
                        .frame(width: max(10, lidWidth - 2.4), height: max(10, screenHeight - 2.4))
                        .padding(.top, 1.2)

                    // Display Glass + Era-accurate Wallpaper & Launcher Preview
                    screenContent(width: max(10, lidWidth - sideBezel * 2), height: max(10, screenHeight - topBezel - bottomBezel))
                        .clipShape(RoundedRectangle(cornerRadius: displayCornerRadius, style: .continuous))
                        .padding(.top, topBezel)

                    // Top Hardware Cutout / Camera Detail
                    cameraDetail(screenHeight: screenHeight)
                }

                // Unibody Aluminum Base / Hinge Lip
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .fill(baseBodyGradient)
                        .frame(width: baseWidth, height: baseHeight)
                        .overlay(
                            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                .strokeBorder(Color.black.opacity(0.32), lineWidth: 0.5)
                        )

                    // Thumb notch scoop
                    Capsule()
                        .fill(Color.black.opacity(era == .refined27 ? 0.55 : 0.28))
                        .frame(width: baseWidth * 0.16, height: 2.2)
                        .padding(.top, 0.6)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var lidCornerRadius: CGFloat {
        switch era {
        case .classicFrosted: return 6.5
        case .tahoe26: return 7.0
        case .refined27: return 7.5
        }
    }

    private var sideBezel: CGFloat {
        switch era {
        case .classicFrosted: return 6.0
        case .tahoe26: return 3.2
        case .refined27: return 2.2
        }
    }

    private var topBezel: CGFloat {
        switch era {
        case .classicFrosted: return 6.8
        case .tahoe26: return 3.2
        case .refined27: return 2.2
        }
    }

    private var bottomBezel: CGFloat {
        switch era {
        case .classicFrosted: return 8.2 // classic wider chin bezel
        case .tahoe26: return 3.8
        case .refined27: return 2.2 // true edge-to-edge ProLED bottom
        }
    }

    private var displayCornerRadius: CGFloat {
        switch era {
        case .classicFrosted: return 1.5
        case .tahoe26: return 4.2
        case .refined27: return 5.5
        }
    }

    private var bezelColor: Color {
        switch era {
        case .classicFrosted: return Color(white: 0.06)
        case .tahoe26: return Color(white: 0.04)
        case .refined27: return .black
        }
    }

    private var lidFrameGradient: LinearGradient {
        switch era {
        case .classicFrosted:
            return LinearGradient(
                colors: [Color(white: 0.80), Color(white: 0.64)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .tahoe26:
            return LinearGradient(
                colors: [Color(white: 0.52), Color(white: 0.36)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .refined27:
            return LinearGradient(
                colors: [Color(white: 0.24), Color(white: 0.13)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    private var baseBodyGradient: LinearGradient {
        switch era {
        case .classicFrosted:
            return LinearGradient(
                colors: [Color(white: 0.84), Color(white: 0.64)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .tahoe26:
            return LinearGradient(
                colors: [Color(white: 0.62), Color(white: 0.42)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .refined27:
            return LinearGradient(
                colors: [Color(white: 0.28), Color(white: 0.14)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    @ViewBuilder
    private func cameraDetail(screenHeight: CGFloat) -> some View {
        switch era {
        case .classicFrosted:
            VStack(spacing: 0) {
                Circle()
                    .fill(Color(red: 0.18, green: 0.42, blue: 0.34))
                    .frame(width: 2.3, height: 2.3)
                    .padding(.top, 2.3)
                Spacer(minLength: 0)
                // Tiny chin accent
                Capsule()
                    .fill(Color.white.opacity(0.28))
                    .frame(width: 11, height: 1.4)
                    .padding(.bottom, 3.0)
            }
            .frame(height: screenHeight)

        case .tahoe26:
            // Classic Apple notch dipping into the display area
            UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: 2.5,
                bottomTrailingRadius: 2.5,
                topTrailingRadius: 0
            )
            .fill(Color.black)
            .frame(width: 15, height: 6.2)
            .overlay(
                Circle()
                    .fill(Color(white: 0.22))
                    .frame(width: 1.8, height: 1.8)
            )
            .padding(.top, 2.2)

        case .refined27:
            // Ultra-minimal ProLED edge-to-edge display with pinhole camera (no notch)
            Circle()
                .fill(Color(white: 0.14))
                .frame(width: 2.2, height: 2.2)
                .overlay(
                    Circle()
                        .fill(Color(red: 0.22, green: 0.35, blue: 0.55).opacity(0.65))
                        .frame(width: 0.9, height: 0.9)
                )
                .padding(.top, 3.3)
        }
    }

    @ViewBuilder
    private func screenContent(width: CGFloat, height: CGFloat) -> some View {
        switch era {
        case .classicFrosted:
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.16, green: 0.24, blue: 0.52),
                        Color(red: 0.44, green: 0.28, blue: 0.56),
                        Color(red: 0.78, green: 0.46, blue: 0.42),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                Color.black.opacity(0.32)

                VStack(spacing: 4) {
                    Text("≤ 15")
                        .font(.system(size: 7, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.45))

                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(9.5), spacing: 6), count: 4), spacing: 5) {
                        ForEach(0..<8, id: \.self) { idx in
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(miniIconPalette[idx % miniIconPalette.count])
                                .frame(width: 9.5, height: 9.5)
                        }
                    }

                    HStack(spacing: 2.5) {
                        Circle().fill(.white.opacity(0.95)).frame(width: 2.2, height: 2.2)
                        Circle().fill(.white.opacity(0.38)).frame(width: 2.2, height: 2.2)
                        Circle().fill(.white.opacity(0.38)).frame(width: 2.2, height: 2.2)
                    }
                    .padding(.top, 2)
                }
            }
            .frame(width: width, height: height)

        case .tahoe26:
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.08, green: 0.45, blue: 0.66),
                        Color(red: 0.15, green: 0.62, blue: 0.72),
                        Color(red: 0.20, green: 0.34, blue: 0.60),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                Text("26")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.24))
                    .offset(y: -4)

                // Clear Glass Floating Panel Preview
                VStack(spacing: 4.5) {
                    Capsule()
                        .fill(.white.opacity(0.26))
                        .frame(width: width * 0.42, height: 5)
                    HStack(spacing: 4.5) {
                        ForEach(0..<3, id: \.self) { idx in
                            RoundedRectangle(cornerRadius: 2.4, style: .continuous)
                                .fill(miniIconPalette[idx])
                                .frame(width: 9.5, height: 9.5)
                        }
                    }
                    HStack(spacing: 4.5) {
                        ForEach(3..<6, id: \.self) { idx in
                            RoundedRectangle(cornerRadius: 2.4, style: .continuous)
                                .fill(miniIconPalette[idx])
                                .frame(width: 9.5, height: 9.5)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(Color.white.opacity(0.18))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.42), lineWidth: 0.6)
                )
            }
            .frame(width: width, height: height)

        case .refined27:
            ZStack {
                // Deep ProLED pure-black OLED backdrop with crisp graphite aurora
                LinearGradient(
                    colors: [
                        Color(red: 0.02, green: 0.03, blue: 0.04),
                        Color(red: 0.09, green: 0.11, blue: 0.16),
                        Color(red: 0.03, green: 0.04, blue: 0.06),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                RadialGradient(
                    colors: [Color(red: 0.25, green: 0.34, blue: 0.46).opacity(0.32), .clear],
                    center: .topTrailing,
                    startRadius: 2,
                    endRadius: width * 0.9
                )

                Text("27")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.16))
                    .offset(y: -4)

                // Darker high-contrast Refined Glass Floating Panel Preview
                VStack(spacing: 4.5) {
                    Capsule()
                        .fill(.white.opacity(0.16))
                        .frame(width: width * 0.44, height: 5)
                    HStack(spacing: 4.5) {
                        ForEach(0..<3, id: \.self) { idx in
                            RoundedRectangle(cornerRadius: 2.4, style: .continuous)
                                .fill(miniIconPalette[(idx + 2) % miniIconPalette.count])
                                .frame(width: 9.5, height: 9.5)
                        }
                    }
                    HStack(spacing: 4.5) {
                        ForEach(3..<6, id: \.self) { idx in
                            RoundedRectangle(cornerRadius: 2.4, style: .continuous)
                                .fill(miniIconPalette[(idx + 2) % miniIconPalette.count])
                                .frame(width: 9.5, height: 9.5)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(Color(white: 0.07, opacity: 0.84))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.55)
                )
            }
            .frame(width: width, height: height)
        }
    }

    private var miniIconPalette: [Color] {
        [
            Color(red: 0.24, green: 0.62, blue: 0.98),
            Color(red: 0.96, green: 0.42, blue: 0.36),
            Color(red: 0.30, green: 0.80, blue: 0.52),
            Color(red: 0.98, green: 0.72, blue: 0.24),
            Color(red: 0.62, green: 0.44, blue: 0.96),
            Color(red: 0.24, green: 0.78, blue: 0.86),
            Color(red: 0.92, green: 0.36, blue: 0.64),
            Color(red: 0.42, green: 0.56, blue: 0.94),
        ]
    }
}
