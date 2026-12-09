import SwiftUI

/// Advanced Battery & Performance tab exposing Battery Saver policy, GPU/frame-rate reductions, and memory trimming.
struct PowerSettingsTab: View {
    @Bindable var store: GlassPadStore
    @Bindable var powerState: PowerStateMonitor
    let showBanner: (String, Bool) -> Void

    @State private var residentBytes: UInt64 = MemoryDiagnostics.residentMemoryBytes()

    private var battery: BatterySaverSettings { store.preferences.batterySaver }
    private var profile: EffectivePowerProfile { powerState.effectiveProfile }

    var body: some View {
        Form {
            Section("System Power & Status") {
                LabeledContent("Power Source") {
                    Label(
                        powerState.isOnBattery ? "Battery" : "Power Adapter",
                        systemImage: powerState.isOnBattery ? "battery.75percent" : "powerplug"
                    )
                    .foregroundStyle(powerState.isOnBattery ? .orange : .secondary)
                }

                LabeledContent("macOS Low Power Mode") {
                    Text(powerState.isLowPowerMode ? "On" : "Off")
                        .foregroundStyle(powerState.isLowPowerMode ? .green : .secondary)
                }

                LabeledContent("Battery Saver Status") {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(profile.isActive ? Color.green : Color.secondary.opacity(0.45))
                            .frame(width: 7, height: 7)
                        Text(profile.reasonLabel)
                            .foregroundStyle(profile.isActive ? .primary : .secondary)
                    }
                }
            }

            Section("Battery Saver") {
                Picker(
                    "Mode",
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
                        "Turn on automatically on battery power (even if Low Power Mode is off)",
                        isOn: Binding(
                            get: { battery.activateOnBatteryPower },
                            set: { v in store.updatePreferences { $0.batterySaver.activateOnBatteryPower = v } }
                        )
                    )
                }

                Text("Automatic follows macOS Low Power Mode with zero background polling. macOS itself lowers system-wide ProMotion in Low Power Mode.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Optimizations When Active") {
                Toggle(
                    "Use lightweight translucent surface instead of live glass blur",
                    isOn: Binding(
                        get: { battery.simplifyGlassBackdrop },
                        set: { v in store.updatePreferences { $0.batterySaver.simplifyGlassBackdrop = v } }
                    )
                )

                Toggle(
                    "Use quick alpha fades (disable zoom scaling and tile hover motion)",
                    isOn: Binding(
                        get: { battery.reduceAnimations },
                        set: { v in store.updatePreferences { $0.batterySaver.reduceAnimations = v } }
                    )
                )

                Toggle(
                    "Cap scrolling, animations & pinch tracking to 60 fps",
                    isOn: Binding(
                        get: { battery.capFrameRateTo60Hz },
                        set: { v in store.updatePreferences { $0.batterySaver.capFrameRateTo60Hz = v } }
                    )
                )

                Toggle(
                    "Disable trackpad haptic feedback",
                    isOn: Binding(
                        get: { battery.disableHaptics },
                        set: { v in store.updatePreferences { $0.batterySaver.disableHaptics = v } }
                    )
                )

                Toggle(
                    "Trim icon memory after 1 minute hidden",
                    isOn: Binding(
                        get: { battery.aggressiveMemoryTrim },
                        set: { v in store.updatePreferences { $0.batterySaver.aggressiveMemoryTrim = v } }
                    )
                )

                Toggle(
                    "Pause Hot Corner pointer monitoring while Battery Saver is active",
                    isOn: Binding(
                        get: { battery.pauseHotCornersOnBattery },
                        set: { v in store.updatePreferences { $0.batterySaver.pauseHotCornersOnBattery = v } }
                    )
                )
            }

            Section("Memory & Rendering") {
                Stepper(
                    "Normal Idle Cache Trim: \(store.preferences.idleMemoryTrimMinutes) min",
                    value: Binding(
                        get: { store.preferences.idleMemoryTrimMinutes },
                        set: { v in store.updatePreferences { $0.idleMemoryTrimMinutes = v } }
                    ),
                    in: 1...15
                )

                HStack {
                    LabeledContent(
                        "Resident Memory",
                        value: ByteCountFormatter.string(fromByteCount: Int64(residentBytes), countStyle: .memory)
                    )
                    Spacer()
                    Button("Trim Memory Now") {
                        Task {
                            await store.trimIdleIconMemory()
                            residentBytes = MemoryDiagnostics.residentMemoryBytes()
                            showBanner("Trimmed decoded icon cache from memory.", false)
                        }
                    }
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            powerState.refreshSystemPowerState()
            residentBytes = MemoryDiagnostics.residentMemoryBytes()
        }
    }
}
