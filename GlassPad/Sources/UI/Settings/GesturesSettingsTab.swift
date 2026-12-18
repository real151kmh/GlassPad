import AppKit
import SwiftUI

struct GesturesSettingsTab: View {
    @Bindable var store: GlassPadStore
    @Bindable var gestureEngine: GestureEngine

    @State private var showTester = false

    private var gestures: GestureConfiguration { store.preferences.gestures }
    private var monitoringEnabled: Bool {
        gestures.globalTrackpadGesturesEnabled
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
                            GestureTapStatusBadge(
                                tapAccessMode: gestureEngine.tapAccessMode,
                                overrideSystemGestures: gestures.overrideSystemGestures
                            )
                        }
                    }
                }

                Text("Pinching tracks your fingers in real time — pinch in zooms out into view, pinch out zooms back away.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if monitoringEnabled {
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(
                            "Override macOS system gestures",
                            isOn: Binding(
                                get: { gestures.overrideSystemGestures },
                                set: { val in store.updatePreferences { $0.gestures.overrideSystemGestures = val } }
                            )
                        )
                        Text("Blocks matching gestures and stray background scrolling while pinching (uses \(GestureEngine.accessibilityPermissionTitle())). Note: macOS's built-in Show Desktop gesture must also be turned off below.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if !gestureEngine.isGestureAccessReady
                        || !gestureEngine.effectiveInputAccessGranted
                        || gestureEngine.lastPermissionFeedback != nil {
                        GesturePermissionsCard(
                            gestureEngine: gestureEngine,
                            overrideRequired: gestures.overrideSystemGestures,
                            compact: false
                        )
                    }
                }

                if gestures.globalTrackpadGesturesEnabled {
                    GestureActionGroupRows(
                        store: store,
                        simpleOnly: false
                    )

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
                    Text("Turn on global trackpad gestures above to bind 4- or 5-finger pinches, taps, or swipes. Permissions are only requested when enabled.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if monitoringEnabled {
                GestureConflictsSection(gestureEngine: gestureEngine)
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
}

// MARK: - Shared Action-Grouped Gestures, Permissions & Auto-Updating Conflicts

struct GestureTapStatusBadge: View {
    let tapAccessMode: TapAccessMode
    let overrideSystemGestures: Bool

    var body: some View {
        let label: String = {
            switch tapAccessMode {
            case .activeOverride:
                return "Override Active"
            case .listenOnly:
                return overrideSystemGestures ? "Listen-Only" : "Passive Active"
            case .inactive:
                return "Permission Needed"
            }
        }()
        let tint: Color = {
            switch tapAccessMode {
            case .activeOverride:
                return .green
            case .listenOnly:
                return overrideSystemGestures ? .orange : .secondary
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
}

struct GestureActionGroupRows: View {
    @Bindable var store: GlassPadStore
    var simpleOnly: Bool = false

    private var enabledGestures: Set<TrackpadGestureType> {
        store.preferences.gestures.enabledGestures
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(GestureActionGroup.allCases) { group in
                let items = simpleOnly ? group.gestures.filter(\.isSimplePreset) : group.gestures
                if !items.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(group.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, group == .open ? 2 : 4)

                        ForEach(items) { type in
                            Toggle(
                                isOn: Binding(
                                    get: { enabledGestures.contains(type) },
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
                                Label(type.shortName, systemImage: type.symbolName)
                            }
                        }
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}

struct GesturePermissionsCard: View {
    @Bindable var gestureEngine: GestureEngine
    let overrideRequired: Bool
    var compact: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if gestureEngine.isGestureAccessReady {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(
                        gestureEngine.tapAccessMode == .activeOverride
                            ? "Permissions granted — gesture override is active."
                            : "Trackpad gesture permission is active."
                    )
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.green)
                }
            } else {
                if overrideRequired && !gestureEngine.effectiveOverrideGranted {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "hand.raised.circle.fill")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(GestureEngine.accessibilityPermissionTitle())
                                .font(.callout.weight(.medium))
                            Text(GestureEngine.accessibilityPermissionSubtitle())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("Already toggled on? Locally signed updates require selecting \(Bundle.main.bundleURL.lastPathComponent) in System Settings, clicking (−) to remove the old entry, then (+) to re-add it.")
                                .font(.caption2)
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

                if !gestureEngine.effectiveInputAccessGranted {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "sensor.tag.radiowaves.forward.fill")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Input Monitoring")
                                .font(.callout.weight(.medium))
                            Text("Lets GlassPad read multi-touch trackpad input globally.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("Already toggled on after an update? Select \(Bundle.main.bundleURL.lastPathComponent) in System Settings, click (−) to remove the old entry, then (+) to re-add it.")
                                .font(.caption2)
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

                HStack(spacing: 8) {
                    if !compact {
                        Button("Reveal \(Bundle.main.bundleURL.lastPathComponent)") {
                            gestureEngine.revealAppInFinder()
                        }
                        .controlSize(.small)
                    }

                    Button("Re-check") {
                        gestureEngine.refreshPermissions(restartTapIfNeeded: true, forceProbeTap: true)
                    }
                    .controlSize(.small)

                    if !gestureEngine.isGestureAccessReady {
                        Button("Relaunch") {
                            gestureEngine.relaunchApp()
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

struct GestureConflictsSection: View {
    @Bindable var gestureEngine: GestureEngine
    var onlyUnresolved: Bool = false

    private var displayedConflicts: [GestureSystemConflict] {
        onlyUnresolved
            ? gestureEngine.systemConflicts.filter { $0.isEnabledInMacOS != false }
            : gestureEngine.systemConflicts
    }

    var body: some View {
        Section {
            if gestureEngine.systemConflicts.isEmpty {
                Label(
                    "No built-in macOS shortcuts conflict with your enabled gestures.",
                    systemImage: "checkmark.circle.fill"
                )
                .foregroundStyle(.green)
                .font(.callout)
            } else if displayedConflicts.isEmpty {
                Label(
                    "All matching macOS system gestures are turned off.",
                    systemImage: "checkmark.circle.fill"
                )
                .foregroundStyle(.green)
                .font(.callout)
            } else {
                Text("Disable matching macOS shortcuts so macOS doesn't open its built-in overlay alongside GlassPad.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(displayedConflicts) { conflict in
                    conflictRow(conflict)
                }
            }
        } header: {
            HStack {
                Text("Turn Off Conflicting macOS Gestures")
                Spacer()
                Text("Updates automatically")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .animation(.easeOut(duration: 0.16), value: gestureEngine.systemConflicts)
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
                Button(openButtonTitle(for: conflict.destination)) {
                    gestureEngine.openSystemSettings(conflict.destination)
                }
                .controlSize(.small)
            }
        }
        .padding(.vertical, 2)
    }

    private func openButtonTitle(for destination: SystemSettingsDestination) -> String {
        switch destination {
        case .accessibility, .inputMonitoring:
            return "Open Privacy…"
        case .trackpadMoreGestures, .trackpadPointClick:
            return "Open Trackpad…"
        }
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
