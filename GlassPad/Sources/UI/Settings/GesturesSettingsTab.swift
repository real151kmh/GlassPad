import AppKit
import SwiftUI

struct GesturesSettingsTab: View {
    @Bindable var store: GlassPadStore
    @Bindable var gestureEngine: GestureEngine

    @State private var showTester = false

    private var gestures: GestureConfiguration { store.preferences.gestures }
    private var monitoringEnabled: Bool {
        gestures.globalTrackpadGesturesEnabled || gestures.useHardwareLaunchpadKey
    }

    var body: some View {
        Form {
            Section("Trackpad Gestures") {
                Toggle(
                    isOn: Binding(
                        get: { gestures.globalTrackpadGesturesEnabled },
                        set: { val in store.updatePreferences { $0.gestures.globalTrackpadGesturesEnabled = val } }
                    )
                ) {
                    HStack(spacing: 8) {
                        Text("Enable global trackpad gestures")
                        if monitoringEnabled {
                            tapStatusBadge
                        }
                    }
                }

                Text("Pinch gestures track your fingers smoothly while opening and closing.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if monitoringEnabled {
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(
                            "Override macOS system gesture",
                            isOn: Binding(
                                get: { gestures.overrideSystemGestures },
                                set: { val in store.updatePreferences { $0.gestures.overrideSystemGestures = val } }
                            )
                        )
                        Text("Intercepts matching 4/5-finger gestures and the F4 key before macOS handles them (uses Accessibility).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if !gestureEngine.accessibilityGranted || !gestureEngine.inputMonitoringGranted || gestureEngine.lastPermissionFeedback != nil {
                        permissionsCard
                    }
                }

                if gestures.globalTrackpadGesturesEnabled {
                    ForEach(TrackpadGestureType.allCases) { type in
                        Toggle(
                            isOn: Binding(
                                get: { gestures.enabledGestures.contains(type) },
                                set: { enabled in
                                    store.updatePreferences { prefs in
                                        if enabled {
                                            prefs.gestures.enabledGestures.insert(type)
                                        } else {
                                            prefs.gestures.enabledGestures.remove(type)
                                        }
                                    }
                                }
                            )
                        ) {
                            Label(type.displayName, systemImage: type.symbolName)
                        }
                    }

                    HStack {
                        Text("Sensitivity")
                        Slider(
                            value: Binding(
                                get: { gestures.sensitivity },
                                set: { v in store.updatePreferences { $0.gestures.sensitivity = v } }
                            ),
                            in: 0.1...1.0
                        )
                        Text("\(Int(gestures.sensitivity * 100))%")
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }

                    DisclosureGroup("Test Gestures", isExpanded: $showTester) {
                        VStack(alignment: .leading, spacing: 8) {
                            LiveGestureTesterPad(gestureEngine: gestureEngine)
                                .frame(height: 96)

                            HStack {
                                Label(gestureEngine.lastDetectedGestureDescription, systemImage: "waveform.path.ecg")
                                    .font(.callout)
                                Spacer()
                                if let time = gestureEngine.lastDetectedTimestamp {
                                    Text(time.formatted(date: .omitted, time: .standard))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } else {
                    Text("Turn on global trackpad gestures above to bind 4/5-finger pinches, taps, or swipes. Permissions are only requested when enabled.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if monitoringEnabled {
                Section("Turn Off Conflicting macOS Gestures") {
                    if gestureEngine.systemConflicts.isEmpty {
                        Label(
                            "No built-in macOS shortcuts conflict with your enabled gestures.",
                            systemImage: "checkmark.circle.fill"
                        )
                        .foregroundStyle(.green)
                        .font(.callout)
                    } else {
                        Text("Disable active macOS shortcuts below so WindowServer doesn't open macOS's built-in overlay alongside GlassPad.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        ForEach(gestureEngine.systemConflicts) { conflict in
                            conflictRow(conflict)
                        }
                    }
                }
            }

            Section("Keyboard Shortcut") {
                Toggle(
                    "Enable global toggle shortcut",
                    isOn: Binding(
                        get: { store.preferences.hotKeyEnabled },
                        set: { val in store.updatePreferences { $0.hotKeyEnabled = val } }
                    )
                )

                HStack {
                    Text("Toggle Shortcut")
                    Spacer()
                    HotKeyRecorderView(
                        hotKey: Binding(
                            get: { store.preferences.hotKey },
                            set: { hk in store.updatePreferences { $0.hotKey = hk } }
                        )
                    )
                }
                .disabled(!store.preferences.hotKeyEnabled)

                HStack(spacing: 8) {
                    Text("Presets:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(HotKeyDescriptor.presets, id: \.label) { preset in
                        Button(preset.descriptor.displayString) {
                            store.updatePreferences { $0.hotKey = preset.descriptor }
                        }
                        .font(.caption)
                        .disabled(!store.preferences.hotKeyEnabled)
                    }
                }

                Toggle(
                    "Capture physical F4 / Launchpad key",
                    isOn: Binding(
                        get: { gestures.useHardwareLaunchpadKey },
                        set: { val in store.updatePreferences { $0.gestures.useHardwareLaunchpadKey = val } }
                    )
                )
            }

            Section("Hot Corners") {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(HotCornerPosition.allCases) { corner in
                        Toggle(
                            corner.displayName,
                            isOn: Binding(
                                get: { gestures.enabledHotCorners.contains(corner) },
                                set: { enabled in
                                    store.updatePreferences { prefs in
                                        if enabled {
                                            prefs.gestures.enabledHotCorners.insert(corner)
                                        } else {
                                            prefs.gestures.enabledHotCorners.remove(corner)
                                        }
                                    }
                                }
                            )
                        )
                    }
                }

                if !gestures.enabledHotCorners.isEmpty {
                    HStack {
                        Text("Hover Delay")
                        Slider(
                            value: Binding(
                                get: { gestures.hotCornerDwellSeconds },
                                set: { v in store.updatePreferences { $0.gestures.hotCornerDwellSeconds = v } }
                            ),
                            in: 0.1...1.0,
                            step: 0.05
                        )
                        Text(String(format: "%.2fs", gestures.hotCornerDwellSeconds))
                            .monospacedDigit()
                            .frame(width: 50, alignment: .trailing)
                    }
                }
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

    @ViewBuilder
    private var tapStatusBadge: some View {
        let label: String = {
            switch gestureEngine.tapAccessMode {
            case .activeOverride:
                return "Override Active"
            case .listenOnly:
                return gestures.overrideSystemGestures ? "Listen-Only" : "Passive Active"
            case .inactive:
                return "Permission Needed"
            }
        }()
        let tint: Color = {
            switch gestureEngine.tapAccessMode {
            case .activeOverride:
                return .green
            case .listenOnly:
                return gestures.overrideSystemGestures ? .orange : .secondary
            case .inactive:
                return .orange
            }
        }()

        Text(label)
            .font(.caption.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.14), in: Capsule())
    }

    @ViewBuilder
    private var permissionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !gestureEngine.accessibilityGranted {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "hand.raised.circle.fill")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Accessibility")
                            .font(.callout.weight(.medium))
                        Text("Required to block & override macOS gestures globally.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Allow…") {
                        gestureEngine.requestAccessibilityPermissionAndOpenSettings()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }

            if !gestureEngine.inputMonitoringGranted {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "sensor.tag.radiowaves.forward.fill")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Input Monitoring")
                            .font(.callout.weight(.medium))
                        Text("Allows receiving global multi-touch trackpad input.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Allow…") {
                        gestureEngine.requestInputMonitoringPermissionAndOpenSettings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            if let feedback = gestureEngine.lastPermissionFeedback {
                Text(feedback)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !gestureEngine.accessibilityGranted || !gestureEngine.inputMonitoringGranted {
                HStack(spacing: 8) {
                    Button("Reveal GlassPad.app") {
                        gestureEngine.revealAppInFinder()
                    }
                    .controlSize(.small)

                    Button("Re-check") {
                        gestureEngine.refreshPermissions(restartTapIfNeeded: true)
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func conflictRow(_ conflict: GestureSystemConflict) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: conflictIconName(conflict.isEnabledInMacOS))
                .foregroundStyle(conflictIconColor(conflict.isEnabledInMacOS))
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(conflict.macOSSettingName)
                        .font(.callout.weight(.medium))
                        .fixedSize(horizontal: true, vertical: false)
                    if let enabled = conflict.isEnabledInMacOS {
                        Text(enabled ? "Active in macOS" : "Off")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(enabled ? .orange : .green)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background((enabled ? Color.orange : Color.green).opacity(0.14), in: Capsule())
                    }
                }

                Text("Triggered by \(conflict.triggerTitle)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                Text(conflict.instruction)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text(conflict.settingsPath)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 8)

            if conflict.isEnabledInMacOS != false {
                Button(conflict.destination == .keyboardShortcuts ? "Open Keyboard…" : "Open Trackpad…") {
                    gestureEngine.openSystemSettings(conflict.destination)
                }
                .controlSize(.small)
            }
        }
        .padding(.vertical, 2)
    }

    private func conflictIconName(_ isEnabledInMacOS: Bool?) -> String {
        switch isEnabledInMacOS {
        case .some(false):
            return "checkmark.circle.fill"
        case .some(true):
            return "exclamationmark.triangle.fill"
        case .none:
            return "info.circle"
        }
    }

    private func conflictIconColor(_ isEnabledInMacOS: Bool?) -> Color {
        switch isEnabledInMacOS {
        case .some(false):
            return .green
        case .some(true):
            return .orange
        case .none:
            return .secondary
        }
    }
}

private struct LiveGestureTesterPad: NSViewRepresentable {
    let gestureEngine: GestureEngine

    func makeNSView(context: Context) -> TouchTesterNSView {
        let view = TouchTesterNSView()
        view.onTouch = { event in
            gestureEngine.handleLocalTouchEvent(event, forceRecordDescription: true)
        }
        return view
    }

    func updateNSView(_ nsView: TouchTesterNSView, context: Context) {
        nsView.onTouch = { event in
            gestureEngine.handleLocalTouchEvent(event, forceRecordDescription: true)
        }
    }

    final class TouchTesterNSView: NSView {
        var onTouch: (@MainActor (NSEvent) -> Void)?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            allowedTouchTypes = [.indirect]
            wantsRestingTouches = true
            layer?.cornerRadius = 10
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.08).cgColor
            layer?.borderWidth = 0.5
            layer?.borderColor = NSColor.separatorColor.cgColor
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) is not supported")
        }

        override func touchesBegan(with event: NSEvent) {
            onTouch?(event)
        }

        override func touchesMoved(with event: NSEvent) {
            onTouch?(event)
        }

        override func touchesEnded(with event: NSEvent) {
            onTouch?(event)
        }

        override func touchesCancelled(with event: NSEvent) {
            onTouch?(event)
        }
    }
}
