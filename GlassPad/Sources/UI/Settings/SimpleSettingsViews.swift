import SwiftUI

// MARK: - Simple Settings Tabs (Clean, Everyday Subcategories Mirroring Advanced)

struct SimpleBasicsSettingsTab: View {
    @Bindable var store: GlassPadStore
    @Bindable var loginItemManager: LoginItemManager
    let onOpenSetupWizard: @MainActor () -> Void
    let showBanner: (String, Bool) -> Void

    @State private var installedShortcutURL: URL?

    var body: some View {
        Form {
            if !loginItemManager.isInstalledInApplications {
                Section("Move to Applications") {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Install GlassPad.app in /Applications", systemImage: "exclamationmark.triangle.fill")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.orange)
                        Text("Start at Login and system gesture permissions work reliably only when GlassPad is inside /Applications.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            Button("Open /Applications") {
                                loginItemManager.openApplicationsFolder()
                            }
                            Button("Reveal in Finder") {
                                loginItemManager.revealSelfInFinder()
                            }
                        }
                    }
                }
            }

            Section("Startup & Menu Presence") {
                Toggle(
                    "Start GlassPad when I log in",
                    isOn: Binding(
                        get: { loginItemManager.isEnabled },
                        set: { loginItemManager.setEnabled($0) }
                    )
                )

                Picker(
                    "Show GlassPad in",
                    selection: Binding(
                        get: { store.preferences.visibilityMode },
                        set: { mode in store.updatePreferences { $0.visibilityMode = mode } }
                    )
                ) {
                    ForEach(AppVisibilityMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Dot-Free Dock Shortcut")
                            .font(.body)
                        Text(
                            installedShortcutURL == nil
                                ? "Optional Dock icon that opens GlassPad without a running indicator dot."
                                : "Installed at \(installedShortcutURL?.lastPathComponent ?? "GlassPad Launcher.app")."
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let shortcutURL = installedShortcutURL {
                        Button("Reveal") {
                            DockShortcutManager.revealInFinder(shortcutURL)
                        }
                    } else {
                        Button("Create Shortcut") {
                            do {
                                let installed = try DockShortcutManager.installShortcut()
                                store.updatePreferences { $0.dockShortcutPath = installed.path }
                                installedShortcutURL = installed
                                DockShortcutManager.revealInFinder(installed)
                                showBanner("Created Dock Launcher shortcut. Drag it onto your Dock.", false)
                            } catch {
                                showBanner(error.localizedDescription, true)
                            }
                        }
                    }
                }
            }

            Section("Window Behavior") {
                Picker(
                    "Window Style",
                    selection: Binding(
                        get: { store.preferences.presentationMode },
                        set: { mode in store.updatePreferences { $0.presentationMode = mode } }
                    )
                ) {
                    ForEach(PresentationMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Toggle(
                    "Close when clicking outside",
                    isOn: Binding(
                        get: { store.preferences.autoDismissOnClickOutside },
                        set: { v in store.updatePreferences { $0.autoDismissOnClickOutside = v } }
                    )
                )

                Toggle(
                    "Close right after opening an app",
                    isOn: Binding(
                        get: { store.preferences.autoDismissOnLaunch },
                        set: { v in store.updatePreferences { $0.autoDismissOnLaunch = v } }
                    )
                )
            }

            Section("Setup") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("First-Time Setup Guide")
                        Text("Walk through macOS look presets, gestures, permissions, and startup options.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Open Setup…") {
                        onOpenSetupWizard()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            installedShortcutURL = DockShortcutManager.resolvedInstalledURL(customPath: store.preferences.dockShortcutPath)
        }
    }
}

struct SimpleLookSettingsTab: View {
    @Bindable var store: GlassPadStore
    let showBanner: (String, Bool) -> Void

    private var appearance: AppearanceSettings { store.preferences.appearance }

    var body: some View {
        Form {
            Section("Choose macOS Look Preset") {
                MacOSEraPresetPickerView(
                    selectedEra: appearance.glassEra,
                    compact: false
                ) { era in
                    store.updatePreferences { prefs in
                        prefs.applyMacOSPreset(for: era, resetWindowBounds: true)
                    }
                    showBanner("Applied \(era.displayName) preset.", false)
                }
                .padding(.vertical, 4)

                Text(appearance.glassEra.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Grid & Scrolling") {
                Picker(
                    "Scroll Style",
                    selection: Binding(
                        get: { store.preferences.layoutMode },
                        set: { mode in store.updatePreferences { $0.layoutMode = mode } }
                    )
                ) {
                    ForEach(LayoutMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                HStack {
                    Text("Icon Size")
                    Slider(
                        value: Binding(
                            get: { appearance.iconSize },
                            set: { v in store.updatePreferences { $0.appearance.iconSize = v } }
                        ),
                        in: 48...104
                    )
                    Text("\(Int(appearance.iconSize)) pt")
                        .monospacedDigit()
                        .frame(width: 50, alignment: .trailing)
                }

                HStack {
                    Text("Spacing")
                    Slider(
                        value: Binding(
                            get: { appearance.gridSpacing },
                            set: { v in store.updatePreferences { $0.appearance.gridSpacing = v } }
                        ),
                        in: 8...28
                    )
                    Text("\(Int(appearance.gridSpacing)) pt")
                        .monospacedDigit()
                        .frame(width: 50, alignment: .trailing)
                }
            }

            Section("Show & Hide") {
                Toggle(
                    "Show app names",
                    isOn: Binding(
                        get: { appearance.showLabels },
                        set: { v in store.updatePreferences { $0.appearance.showLabels = v } }
                    )
                )

                Toggle(
                    "Show category tabs",
                    isOn: Binding(
                        get: { appearance.showCategoryBar },
                        set: { v in store.updatePreferences { $0.appearance.showCategoryBar = v } }
                    )
                )

                Toggle(
                    "Show Quick Access strip",
                    isOn: Binding(
                        get: { appearance.showFavoritesShelf },
                        set: { v in store.updatePreferences { $0.appearance.showFavoritesShelf = v } }
                    )
                )

                Toggle(
                    "Show dot under running apps",
                    isOn: Binding(
                        get: { appearance.showRunningIndicators },
                        set: { v in store.updatePreferences { $0.appearance.showRunningIndicators = v } }
                    )
                )

                HStack {
                    Text("Highlight Color")
                    Spacer()
                    Button("System") {
                        store.updatePreferences { $0.appearance.accentMode = .system }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    ForEach(CodableColor.curatedSwatches, id: \.name) { swatch in
                        Button {
                            store.updatePreferences { $0.appearance.accentMode = .custom(swatch.color) }
                        } label: {
                            Circle()
                                .fill(swatch.color.swiftUIColor)
                                .frame(width: 16, height: 16)
                                .overlay(Circle().strokeBorder(Color.primary.opacity(0.28), lineWidth: 0.75))
                        }
                        .buttonStyle(.plain)
                        .help(swatch.name)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct SimpleControlsSettingsTab: View {
    @Bindable var store: GlassPadStore
    @Bindable var gestureEngine: GestureEngine

    private var gestures: GestureConfiguration { store.preferences.gestures }
    private var monitoringEnabled: Bool {
        gestures.globalTrackpadGesturesEnabled || gestures.useHardwareLaunchpadKey
    }

    var body: some View {
        Form {
            Section("Keyboard & F4 Key") {
                Toggle(
                    "Use keyboard shortcut to open GlassPad",
                    isOn: Binding(
                        get: { store.preferences.hotKeyEnabled },
                        set: { v in store.updatePreferences { $0.hotKeyEnabled = v } }
                    )
                )

                HStack {
                    Text("Shortcut")
                    Spacer()
                    HotKeyRecorderView(
                        hotKey: Binding(
                            get: { store.preferences.hotKey },
                            set: { hk in store.updatePreferences { $0.hotKey = hk } }
                        )
                    )
                }
                .disabled(!store.preferences.hotKeyEnabled)

                Toggle(
                    "Open GlassPad with hardware Launchpad (F4) key",
                    isOn: Binding(
                        get: { gestures.useHardwareLaunchpadKey },
                        set: { v in store.updatePreferences { $0.gestures.useHardwareLaunchpadKey = v } }
                    )
                )
            }

            Section("Trackpad Gestures") {
                Toggle(
                    isOn: Binding(
                        get: { gestures.globalTrackpadGesturesEnabled },
                        set: { v in store.updatePreferences { $0.gestures.globalTrackpadGesturesEnabled = v } }
                    )
                ) {
                    HStack(spacing: 8) {
                        Text("Open & close with trackpad pinches")
                        if monitoringEnabled {
                            GestureTapStatusBadge(
                                tapAccessMode: gestureEngine.tapAccessMode,
                                overrideSystemGestures: gestures.overrideSystemGestures
                            )
                        }
                    }
                }

                if gestures.globalTrackpadGesturesEnabled {
                    GestureActionGroupRows(
                        store: store,
                        simpleOnly: true
                    )
                }

                if monitoringEnabled
                    && (!gestureEngine.isGestureAccessReady
                        || !gestureEngine.effectiveInputAccessGranted
                        || gestureEngine.lastPermissionFeedback != nil) {
                    GesturePermissionsCard(
                        gestureEngine: gestureEngine,
                        overrideRequired: gestures.overrideSystemGestures,
                        compact: true
                    )
                }
            }

            if monitoringEnabled {
                GestureConflictsSection(gestureEngine: gestureEngine, onlyUnresolved: true)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            gestureEngine.refreshPermissions(restartTapIfNeeded: true)
            gestureEngine.startPermissionWatch()
        }
        .onDisappear {
            gestureEngine.stopPermissionWatch()
        }
    }
}

struct SimpleBatterySettingsTab: View {
    @Bindable var store: GlassPadStore
    @Bindable var powerState: PowerStateMonitor

    private var battery: BatterySaverSettings { store.preferences.batterySaver }
    private var profile: EffectivePowerProfile { powerState.effectiveProfile }

    var body: some View {
        Form {
            Section("Battery Saver") {
                LabeledContent("Status") {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(profile.isActive ? Color.green : Color.secondary.opacity(0.45))
                            .frame(width: 7, height: 7)
                        Text(profile.reasonLabel)
                            .foregroundStyle(profile.isActive ? .primary : .secondary)
                    }
                }

                Picker(
                    "Battery Saver",
                    selection: Binding(
                        get: { battery.mode },
                        set: { mode in store.updatePreferences { $0.batterySaver.mode = mode } }
                    )
                ) {
                    ForEach(BatterySaverMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                if battery.mode == .automatic {
                    Toggle(
                        "Turn on automatically whenever unplugged",
                        isOn: Binding(
                            get: { battery.activateOnBatteryPower },
                            set: { v in store.updatePreferences { $0.batterySaver.activateOnBatteryPower = v } }
                        )
                    )
                }

                Text("When active, GlassPad swaps heavy blur and zoom animations for lightweight surfaces, caps frame rate to 60Hz, and trims idle icon memory sooner.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            powerState.refreshSystemPowerState()
        }
    }
}
