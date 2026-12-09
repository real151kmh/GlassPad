import SwiftUI

/// Calm, skippable 2-step first-run setup choosing macOS style defaults, trigger, and Start at Login.
struct OnboardingOverlayView: View {
    @Bindable var store: GlassPadStore
    let loginItemManager: LoginItemManager
    let onFinish: () -> Void

    @State private var step = 0

    private var appearance: AppearanceSettings { store.preferences.appearance }
    private let detectedEra = GlassEra.currentSystemDefault

    var body: some View {
        ZStack {
            Color.black.opacity(0.52)
                .ignoresSafeArea()

            VStack(spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Welcome to GlassPad")
                            .font(.title2.weight(.semibold))
                        Text("Made by 151kmh")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Skip") {
                        completeOnboarding()
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }

                Divider()

                if step == 0 {
                    stepOneStyle
                } else {
                    stepTwoTriggers
                }

                Divider()

                HStack {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(step == 0 ? Color.primary.opacity(0.85) : Color.primary.opacity(0.25))
                            .frame(width: 6, height: 6)
                        Circle()
                            .fill(step == 1 ? Color.primary.opacity(0.85) : Color.primary.opacity(0.25))
                            .frame(width: 6, height: 6)
                    }

                    Spacer()

                    if step > 0 {
                        Button("Back") {
                            step = 0
                        }
                    }

                    if step == 0 {
                        Button("Continue") {
                            step = 1
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        Button("Done") {
                            completeOnboarding()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
            .padding(24)
            .frame(width: 480)
            .liquidGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), appearance: appearance, tintMultiplier: 1.45)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor).opacity(0.72))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.42), radius: 26, y: 12)
        }
    }

    private var stepOneStyle: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Choose Launcher Style")
                .font(.headline)

            ForEach(GlassEra.allCases) { era in
                let isSelected = appearance.glassEra == era
                let isSystemMatch = era == detectedEra
                Button {
                    store.updatePreferences { prefs in
                        prefs.applyMacOSPreset(for: era, resetWindowBounds: true)
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 16))
                            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(era.displayName)
                                    .font(.body.weight(.medium))
                                if isSystemMatch {
                                    Text("Current macOS")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(Color.primary.opacity(0.08), in: Capsule())
                                }
                            }
                            Text(era.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(11)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(isSelected ? Color.primary.opacity(0.10) : Color.primary.opacity(0.04))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(isSelected ? Color.primary.opacity(0.24) : Color.white.opacity(0.08), lineWidth: 0.5)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var stepTwoTriggers: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Triggers & Startup")
                .font(.headline)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keyboard Shortcut")
                        .font(.body.weight(.medium))
                    Text("Works right away with no extra permissions.")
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
            .padding(11)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 11))

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Trackpad Pinch Gesture")
                        .font(.body.weight(.medium))
                    Text("Configure pinch, swipes, or F4 key anytime in Settings → Shortcuts.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle(
                    "Trackpad Pinch Gesture",
                    isOn: Binding(
                        get: { store.preferences.gestures.globalTrackpadGesturesEnabled },
                        set: { enabled in
                            store.updatePreferences { $0.gestures.globalTrackpadGesturesEnabled = enabled }
                        }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
            }
            .padding(11)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 11))

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Start GlassPad at Login")
                        .font(.body.weight(.medium))
                    Text(loginItemManager.isInstalledInApplications ? "Registers with macOS Login Items." : "Move GlassPad to /Applications first.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle(
                    "Start GlassPad at Login",
                    isOn: Binding(
                        get: { loginItemManager.isEnabled },
                        set: { loginItemManager.setEnabled($0) }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
            }
            .padding(11)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 11))
        }
    }

    private func completeOnboarding() {
        store.updatePreferences { $0.hasCompletedOnboarding = true }
        onFinish()
    }
}
