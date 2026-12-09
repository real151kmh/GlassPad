import AppKit
import SwiftUI

/// Dedicated 5-step First-Time Setup wizard covering Style, Gestures/Shortcuts, Live Permissions & Conflicts, and Startup/Battery.
struct OnboardingWizardView: View {
    @Bindable var store: GlassPadStore
    @Bindable var loginItemManager: LoginItemManager
    @Bindable var gestureEngine: GestureEngine
    @Bindable var powerState: PowerStateMonitor
    let onFinish: @MainActor (_ openLauncher: Bool) -> Void

    @State private var step = 0
    @State private var installedShortcutURL: URL?
    @State private var shortcutFeedback: String?

    private let stepTitles = ["Welcome", "Style", "Triggers", "Permissions", "Startup & Battery"]
    private var appearance: AppearanceSettings { store.preferences.appearance }
    private var gestures: GestureConfiguration { store.preferences.gestures }
    private var battery: BatterySaverSettings { store.preferences.batterySaver }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
                .padding(.horizontal, 28)
                .padding(.top, 28)
                .padding(.bottom, 16)

            Divider()

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 18) {
                    switch step {
                    case 0:
                        stepWelcome
                    case 1:
                        stepStyle
                    case 2:
                        stepTriggers
                    case 3:
                        stepPermissions
                    default:
                        stepStartupAndBattery
                    }
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            footerBar
                .padding(.horizontal, 28)
                .padding(.vertical, 16)
        }
        .frame(width: 680, height: 572)
        .onAppear {
            installedShortcutURL = DockShortcutManager.resolvedInstalledURL(customPath: store.preferences.dockShortcutPath)
        }
    }

    private var headerBar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(stepTitles[step])
                        .font(.title2.weight(.semibold))
                    Text("Step \(step + 1) of \(stepTitles.count) · GlassPad Setup")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("Skip Setup") {
                    onFinish(true)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                ForEach(0..<stepTitles.count, id: \.self) { idx in
                    Capsule()
                        .fill(idx <= step ? Color.accentColor : Color.primary.opacity(0.14))
                        .frame(height: 4)
                }
            }
        }
    }

    private var footerBar: some View {
        HStack {
            if step > 0 {
                Button("Back") {
                    step -= 1
                }
            }

            Spacer()

            if step < stepTitles.count - 1 {
                Button("Continue") {
                    step += 1
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            } else {
                Button("Finish & Open GlassPad") {
                    onFinish(true)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    // MARK: - Step 1: Welcome

    private var stepWelcome: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 16) {
                if let icon = NSApp.applicationIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 72, height: 72)
                        .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Welcome to GlassPad")
                        .font(.title.weight(.bold))
                    Text("Native macOS app launcher made by 151kmh")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            if !loginItemManager.isInstalledInApplications {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Move GlassPad.app to /Applications first", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text("macOS Login Items, global trackpad permissions, and the Apps menu work properly only once GlassPad lives in /Applications.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Button("Open /Applications") {
                            loginItemManager.openApplicationsFolder()
                        }
                        .controlSize(.small)
                        Button("Reveal Current App") {
                            loginItemManager.revealSelfInFinder()
                        }
                        .controlSize(.small)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.28), lineWidth: 0.75)
                )
            }

            VStack(alignment: .leading, spacing: 12) {
                welcomeFeatureRow(
                    symbol: "macbook",
                    title: "Tailored to Your Mac",
                    subtitle: "Choose Pre-26 Launchpad, macOS 26 Tahoe Clear Glass, or macOS 27 ProLED Dark Glass."
                )
                welcomeFeatureRow(
                    symbol: "hand.draw",
                    title: "Natural Gestures & Hotkeys",
                    subtitle: "Pinch in to zoom GlassPad out smoothly, pinch out to zoom away, or use a custom shortcut."
                )
                welcomeFeatureRow(
                    symbol: "leaf",
                    title: "Zero Bloat, Low Power",
                    subtitle: "Single-pass rendering, 100% offline with zero telemetry, and automatic Battery Saver support."
                )
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func welcomeFeatureRow(symbol: String, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Step 2: Style Preset

    private var stepStyle: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Choose Your Launcher Look")
                    .font(.headline)
                Text("Pick the macOS era preset that matches your setup. You can customize everything later in Settings.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            MacOSEraPresetPickerView(
                selectedEra: appearance.glassEra,
                compact: false
            ) { era in
                store.updatePreferences { prefs in
                    prefs.applyMacOSPreset(for: era, resetWindowBounds: true)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Picker(
                    "Window Mode",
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

                Picker(
                    "Scrolling",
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
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    // MARK: - Step 3: Shortcuts & Trackpad Triggers

    private var stepTriggers: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("How Should GlassPad Open?")
                    .font(.headline)
                Text("Enable keyboard shortcuts, the F4 Launchpad key, or multi-finger trackpad gestures.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Global Keyboard Shortcut")
                            .font(.callout.weight(.medium))
                        Text("Works immediately without privacy permissions.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HotKeyRecorderView(
                        hotKey: Binding(
                            get: { store.preferences.hotKey },
                            set: { hk in store.updatePreferences { $0.hotKey = hk } }
                        )
                    )
                }

                Divider()

                Toggle(
                    "Use physical F4 / Launchpad key",
                    isOn: Binding(
                        get: { gestures.useHardwareLaunchpadKey },
                        set: { v in store.updatePreferences { $0.gestures.useHardwareLaunchpadKey = v } }
                    )
                )

                Divider()

                Toggle(
                    "Enable global trackpad gestures",
                    isOn: Binding(
                        get: { gestures.globalTrackpadGesturesEnabled },
                        set: { v in store.updatePreferences { $0.gestures.globalTrackpadGesturesEnabled = v } }
                    )
                )

                if gestures.globalTrackpadGesturesEnabled {
                    GestureActionGroupRows(store: store, simpleOnly: true)
                        .padding(.top, 4)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    // MARK: - Step 4: Permissions & Conflicts

    private var stepPermissions: some View {
        VStack(alignment: .leading, spacing: 16) {
            let needsMonitoring = gestures.globalTrackpadGesturesEnabled || gestures.useHardwareLaunchpadKey

            VStack(alignment: .leading, spacing: 4) {
                Text("Permissions & System Gestures")
                    .font(.headline)
                Text("Everything below updates automatically the moment you toggle a setting in macOS System Settings.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if !needsMonitoring {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("No extra permissions needed")
                            .font(.callout.weight(.semibold))
                        Text("Your keyboard shortcut (\(store.preferences.hotKey.displayString)) works immediately. You can enable trackpad gestures anytime in Settings → Controls.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("1. Grant Permission")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        GestureTapStatusBadge(
                            tapAccessMode: gestureEngine.tapAccessMode,
                            overrideSystemGestures: gestures.overrideSystemGestures
                        )
                    }

                    GesturePermissionsCard(
                        gestureEngine: gestureEngine,
                        overrideRequired: gestures.overrideSystemGestures,
                        compact: false
                    )
                }
                .padding(14)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("2. Built-in macOS Shortcuts")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("Auto-updating")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    if gestureEngine.systemConflicts.isEmpty {
                        Label("No built-in macOS gestures conflict with your setup.", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.callout)
                    } else {
                        ForEach(gestureEngine.systemConflicts) { conflict in
                            HStack(alignment: .top, spacing: 10) {
                                let iconName: String = switch conflict.isEnabledInMacOS {
                                case .some(true): "exclamationmark.triangle.fill"
                                case .some(false): "checkmark.circle.fill"
                                case .none: "info.circle"
                                }
                                let iconColor: Color = switch conflict.isEnabledInMacOS {
                                case .some(true): .orange
                                case .some(false): .green
                                case .none: .secondary
                                }
                                Image(systemName: iconName)
                                    .foregroundStyle(iconColor)
                                    .padding(.top, 2)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(conflict.macOSSettingName)
                                        .font(.callout.weight(.medium))
                                    Text(conflict.instruction)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if conflict.isEnabledInMacOS != false {
                                    Button((conflict.destination == .keyboardShortcuts ? "Open Keyboard…" : (conflict.destination == .accessibility || conflict.destination == .inputMonitoring) ? "Open Privacy…" : "Open Trackpad…")) {
                                        gestureEngine.openSystemSettings(conflict.destination)
                                    }
                                    .controlSize(.small)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                .padding(14)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .onAppear {
            gestureEngine.refreshPermissions(restartTapIfNeeded: true)
            gestureEngine.startPermissionWatch()
        }
        .onDisappear {
            gestureEngine.stopPermissionWatch()
        }
    }

    // MARK: - Step 5: Startup & Battery Saver

    private var stepStartupAndBattery: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Startup, Dock & Battery Saver")
                    .font(.headline)
                Text("Finish configuring login startup, your Dock shortcut, and power efficiency.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 12) {
                Toggle(
                    "Start GlassPad at Login",
                    isOn: Binding(
                        get: { loginItemManager.isEnabled },
                        set: { loginItemManager.setEnabled($0) }
                    )
                )

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Battery Saver")
                            .font(.callout.weight(.medium))
                        Text("Current status: \(powerState.effectiveProfile.reasonLabel)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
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
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }

                if battery.mode == .automatic {
                    Toggle(
                        "Also turn on Battery Saver automatically when unplugged",
                        isOn: Binding(
                            get: { battery.activateOnBatteryPower },
                            set: { v in store.updatePreferences { $0.batterySaver.activateOnBatteryPower = v } }
                        )
                    )
                }

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Dot-Free Dock Shortcut")
                            .font(.callout.weight(.medium))
                        Text(
                            shortcutFeedback
                                ?? (installedShortcutURL == nil
                                    ? "Optional Dock icon matching macOS's built-in Apps button (zero Dock dot)."
                                    : "Installed at \(installedShortcutURL?.lastPathComponent ?? "GlassPad Launcher.app").")
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let shortcutURL = installedShortcutURL {
                        Button("Reveal in Finder") {
                            DockShortcutManager.revealInFinder(shortcutURL)
                        }
                        .controlSize(.small)
                    } else {
                        Button("Create Shortcut") {
                            do {
                                let installed = try DockShortcutManager.installShortcut()
                                store.updatePreferences { $0.dockShortcutPath = installed.path }
                                installedShortcutURL = installed
                                DockShortcutManager.revealInFinder(installed)
                                shortcutFeedback = "Created \(installed.lastPathComponent). Drag it to your Dock."
                            } catch {
                                shortcutFeedback = error.localizedDescription
                            }
                        }
                        .controlSize(.small)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .onAppear {
            powerState.refreshSystemPowerState()
        }
    }
}
