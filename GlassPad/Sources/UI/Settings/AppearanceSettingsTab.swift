import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AppearanceSettingsTab: View {
    @Bindable var store: GlassPadStore
    let showBanner: (String, Bool) -> Void

    @State private var accessibility = AccessibilityDisplayObserver.shared
    @State private var newProfileName = ""
    @State private var installedFontFamilies: [String] = []
    @State private var showGlassFineTuning = false
    @State private var showSavedThemes = false

    private var appearance: AppearanceSettings { store.preferences.appearance }

    var body: some View {
        Form {
            if accessibility.reduceTransparency || accessibility.reduceMotion {
                Section("Accessibility Active") {
                    if accessibility.reduceTransparency {
                        Label("macOS Reduce Transparency is active — surface uses high-legibility opacity.", systemImage: "eye")
                            .font(.caption)
                    }
                    if accessibility.reduceMotion {
                        Label("macOS Reduce Motion is active — animations cross-fade cleanly.", systemImage: "figure.walk")
                            .font(.caption)
                    }
                }
            }

            Section("macOS Style") {
                MacOSEraPresetPickerView(
                    selectedEra: appearance.glassEra,
                    compact: false
                ) { era in
                    store.updatePreferences { prefs in
                        prefs.applyMacOSPreset(for: era, resetWindowBounds: true)
                    }
                    showBanner("Applied \(era.displayName) defaults.", false)
                }
                .padding(.vertical, 4)

                HStack {
                    Text(appearance.glassEra.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if appearance.glassEra != GlassEra.currentSystemDefault {
                        Button("Match This Mac (\(GlassEra.currentSystemDefault.shortName))") {
                            let nativeEra = GlassEra.currentSystemDefault
                            store.updatePreferences { prefs in
                                prefs.applyMacOSPreset(for: nativeEra, resetWindowBounds: true)
                            }
                            showBanner("Matched defaults for \(nativeEra.displayName).", false)
                        }
                        .font(.caption)
                    }
                }
            }

            Section("Glass & Color") {
                Picker(
                    "Glass Style",
                    selection: Binding(
                        get: { appearance.glassStyle },
                        set: { style in store.updatePreferences { $0.appearance.glassStyle = style } }
                    )
                ) {
                    ForEach(GlassStyleOption.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .pickerStyle(.segmented)

                HStack {
                    ColorPicker(
                        "Glass Tint Color",
                        selection: Binding(
                            get: { appearance.glassTintColor.swiftUIColor },
                            set: { newColor in
                                store.updatePreferences { $0.appearance.glassTintColor = toCodableColor(newColor) }
                            }
                        ),
                        supportsOpacity: false
                    )

                    if !appearance.glassTintColor.isAchromatic {
                        Button("Reset to Neutral") {
                            store.updatePreferences {
                                $0.appearance.glassTintColor = .neutralObsidian
                            }
                        }
                        .font(.caption)
                    }
                }

                sliderRow(
                    title: "Tint Strength",
                    value: Binding(
                        get: { appearance.glassTintIntensity },
                        set: { v in store.updatePreferences { $0.appearance.glassTintIntensity = v } }
                    ),
                    range: 0.0...0.65,
                    unit: "%"
                )

                sliderRow(
                    title: "Translucency",
                    value: Binding(
                        get: { appearance.translucency },
                        set: { v in store.updatePreferences { $0.appearance.translucency = v } }
                    ),
                    range: 0.35...1.0,
                    unit: "%"
                )

                sliderRow(
                    title: "Blur Intensity",
                    value: Binding(
                        get: { appearance.blurIntensity },
                        set: { v in store.updatePreferences { $0.appearance.blurIntensity = v } }
                    ),
                    range: 0.0...1.0,
                    unit: "%"
                )

                sliderRow(
                    title: "Corner Radius",
                    value: Binding(
                        get: { appearance.windowCornerRadius },
                        set: { v in store.updatePreferences { $0.appearance.windowCornerRadius = v } }
                    ),
                    range: 10...40,
                    isPercent: false,
                    unit: " pt"
                )

                HStack {
                    Text("Accent Color")
                    Spacer()
                    Button("System") {
                        store.updatePreferences { $0.appearance.accentMode = .system }
                    }
                    .buttonStyle(.bordered)

                    ForEach(CodableColor.curatedSwatches, id: \.name) { swatch in
                        Button {
                            store.updatePreferences { $0.appearance.accentMode = .custom(swatch.color) }
                        } label: {
                            Circle()
                                .fill(swatch.color.swiftUIColor)
                                .frame(width: 17, height: 17)
                                .overlay(Circle().strokeBorder(Color.primary.opacity(0.28), lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .help(swatch.name)
                    }

                    ColorPicker(
                        "Custom",
                        selection: Binding(
                            get: { appearance.accentMode.resolvedColor },
                            set: { newColor in
                                store.updatePreferences { $0.appearance.accentMode = .custom(toCodableColor(newColor)) }
                            }
                        ),
                        supportsOpacity: false
                    )
                    .labelsHidden()
                }

                Picker(
                    "Backdrop",
                    selection: Binding(
                        get: { appearance.backdropSource },
                        set: { source in store.updatePreferences { $0.appearance.backdropSource = source } }
                    )
                ) {
                    ForEach(BackdropSource.allCases) { source in
                        Text(source.displayName).tag(source)
                    }
                }

                if appearance.backdropSource != .liveWindowBlur {
                    sliderRow(
                        title: "Backdrop Image Blur",
                        value: Binding(
                            get: { appearance.backdropImageBlur },
                            set: { v in store.updatePreferences { $0.appearance.backdropImageBlur = v } }
                        ),
                        range: 0.0...1.0,
                        unit: "%"
                    )
                }

                if appearance.backdropSource == .customImage {
                    HStack(spacing: 10) {
                        Text(
                            appearance.customBackdropPath.map { URL(fileURLWithPath: $0).lastPathComponent }
                                ?? "No custom image selected"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                        Spacer()

                        if appearance.customBackdropPath != nil {
                            Button("Clear") {
                                let oldPath = store.preferences.appearance.customBackdropPath
                                store.updatePreferences {
                                    $0.appearance.customBackdropPath = nil
                                    $0.appearance.backdropSource = .liveWindowBlur
                                }
                                BackdropImageService.clearCustomBackdrop(at: oldPath)
                            }
                            .font(.caption)
                        }

                        Button("Choose Image…") {
                            chooseCustomBackdropImage()
                        }
                        .font(.caption)
                    }
                }

                DisclosureGroup("Fine-Tune Glass & Fullscreen Backdrop", isExpanded: $showGlassFineTuning) {
                    sliderRow(
                        title: "Rim Highlight",
                        value: Binding(
                            get: { appearance.specularRimGlow },
                            set: { v in store.updatePreferences { $0.appearance.specularRimGlow = v } }
                        ),
                        range: 0.0...1.0,
                        unit: "%"
                    )

                    sliderRow(
                        title: "Fullscreen Backdrop Blur",
                        value: Binding(
                            get: { appearance.fullscreenBlurIntensity },
                            set: { v in store.updatePreferences { $0.appearance.fullscreenBlurIntensity = v } }
                        ),
                        range: 0.0...1.0,
                        unit: "%"
                    )

                    sliderRow(
                        title: "Wallpaper Dimming",
                        value: Binding(
                            get: { appearance.fullscreenDimOpacity },
                            set: { v in store.updatePreferences { $0.appearance.fullscreenDimOpacity = v } }
                        ),
                        range: 0.0...0.70,
                        unit: "%"
                    )

                    Toggle(
                        "Refractive toolbar & search pills (higher GPU)",
                        isOn: Binding(
                            get: { store.preferences.enableNestedControlGlass },
                            set: { v in store.updatePreferences { $0.enableNestedControlGlass = v } }
                        )
                    )
                    Text("Disabled by default so the search bar and toolbar use ultra-low-power flat hairline chrome.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Icons & Labels") {
                Picker(
                    "Icon Style",
                    selection: Binding(
                        get: { appearance.iconAppearanceMode },
                        set: { mode in store.updatePreferences { $0.appearance.iconAppearanceMode = mode } }
                    )
                ) {
                    ForEach(IconAppearanceMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                Toggle(
                    "Frame non-squircle icons cleanly",
                    isOn: Binding(
                        get: { appearance.uniformSquircleIcons },
                        set: { v in store.updatePreferences { $0.appearance.uniformSquircleIcons = v } }
                    )
                )

                Toggle(
                    "Show app names",
                    isOn: Binding(
                        get: { appearance.showLabels },
                        set: { v in store.updatePreferences { $0.appearance.showLabels = v } }
                    )
                )

                if appearance.showLabels {
                    Picker(
                        "Label Lines",
                        selection: Binding(
                            get: { appearance.labelLineLimit },
                            set: { v in store.updatePreferences { $0.appearance.labelLineLimit = v } }
                        )
                    ) {
                        Text("1 Line").tag(1)
                        Text("2 Lines").tag(2)
                    }
                    .pickerStyle(.segmented)

                    sliderRow(
                        title: "Text Size",
                        value: Binding(
                            get: { appearance.labelFontSize },
                            set: { v in store.updatePreferences { $0.appearance.labelFontSize = v } }
                        ),
                        range: 10...18,
                        isPercent: false,
                        unit: " pt"
                    )

                    Picker(
                        "Label Weight",
                        selection: Binding(
                            get: { appearance.labelWeight },
                            set: { v in store.updatePreferences { $0.appearance.labelWeight = v } }
                        )
                    ) {
                        ForEach(LabelFontWeight.allCases) { w in
                            Text(w.displayName).tag(w)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker(
                        "Font Family",
                        selection: Binding(
                            get: { fontSelectionTag },
                            set: { newTag in
                                store.updatePreferences { $0.appearance.fontChoice = fontChoice(fromTag: newTag) }
                            }
                        )
                    ) {
                        Text("System Default (SF Pro)").tag("builtin:system")
                        Text("SF Pro Rounded").tag("builtin:rounded")
                        Text("SF Mono").tag("builtin:mono")
                        Text("New York (Serif)").tag("builtin:serif")
                        Text("Lucida Grande").tag("builtin:lucida")
                        if !installedFontFamilies.isEmpty {
                            Divider()
                            ForEach(installedFontFamilies, id: \.self) { family in
                                Text(family).tag("custom:\(family)")
                            }
                        }
                    }
                }
            }

            Section {
                DisclosureGroup("Saved Theme Profiles", isExpanded: $showSavedThemes) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(store.allThemeProfiles) { profile in
                                let isActive = store.preferences.activeThemeProfileID == profile.id
                                Button {
                                    store.applyThemeProfile(profile)
                                    showBanner("Applied profile \"\(profile.name)\".", false)
                                } label: {
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(profile.appearance.glassTintColor.swiftUIColor)
                                            .frame(width: 9, height: 9)
                                        Text(profile.name)
                                            .font(.callout.weight(isActive ? .semibold : .regular))
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        Capsule().fill(isActive ? Color.accentColor.opacity(0.20) : Color.primary.opacity(0.07))
                                    )
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button("Duplicate") {
                                        _ = store.duplicateThemeProfile(profile)
                                    }
                                    if !profile.isBuiltIn {
                                        Button("Delete", role: .destructive) {
                                            store.deleteThemeProfile(id: profile.id)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        TextField("", text: $newProfileName, prompt: Text("Profile name…"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                        Button("Save Current") {
                            if let created = store.saveCurrentAsThemeProfile(name: newProfileName) {
                                newProfileName = ""
                                showBanner("Saved profile \"\(created.name)\".", false)
                            }
                        }
                        .disabled(newProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            if installedFontFamilies.isEmpty {
                installedFontFamilies = NSFontManager.shared.availableFontFamilies.sorted()
            }
        }
    }

    private var fontSelectionTag: String {
        switch appearance.fontChoice {
        case .system: return "builtin:system"
        case .rounded: return "builtin:rounded"
        case .mono: return "builtin:mono"
        case .serif: return "builtin:serif"
        case .lucidaGrande: return "builtin:lucida"
        case .custom(let family): return "custom:\(family)"
        }
    }

    private func fontChoice(fromTag tag: String) -> FontChoice {
        switch tag {
        case "builtin:system": return .system
        case "builtin:rounded": return .rounded
        case "builtin:mono": return .mono
        case "builtin:serif": return .serif
        case "builtin:lucida": return .lucidaGrande
        default:
            if tag.hasPrefix("custom:") {
                return .custom(familyName: String(tag.dropFirst("custom:".count)))
            }
            return .system
        }
    }

    private func sliderRow(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        isPercent: Bool = true,
        unit: String
    ) -> some View {
        HStack {
            Text(title)
            Slider(value: value, in: range)
            Text(isPercent ? "\(Int((value.wrappedValue * 100).rounded()))\(unit)" : "\(Int(value.wrappedValue.rounded()))\(unit)")
                .monospacedDigit()
                .frame(width: 54, alignment: .trailing)
        }
    }

    private func toCodableColor(_ color: Color) -> CodableColor {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .neutralObsidianCompat
        return CodableColor(
            red: Double(ns.redComponent),
            green: Double(ns.greenComponent),
            blue: Double(ns.blueComponent)
        )
    }

    private func chooseCustomBackdropImage() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.prompt = "Set Backdrop"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let previousPath = store.preferences.appearance.customBackdropPath
            let savedURL = try BackdropImageService.importCustomBackdrop(from: url)
            store.updatePreferences {
                $0.appearance.customBackdropPath = savedURL.path
                $0.appearance.backdropSource = .customImage
            }
            if let previousPath, previousPath != savedURL.path {
                BackdropImageService.clearCustomBackdrop(at: previousPath)
            }
            showBanner("Updated custom backdrop image.", false)
        } catch {
            showBanner(error.localizedDescription, true)
        }
    }
}

private extension NSColor {
    static var neutralObsidianCompat: NSColor {
        NSColor(calibratedRed: 0.08, green: 0.08, blue: 0.09, alpha: 1.0)
    }
}
