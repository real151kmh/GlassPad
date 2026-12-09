import AppKit
import SwiftUI

struct GesturesSettingsTab: View {
    @Bindable var store: GlassPadStore
    @Bindable var gestureEngine: GestureEngine

    @State private var showTester = false
    @State private var showConflictHelp = false

    private var gestures: GestureConfiguration { store.preferences.gestures }

    var body: some View {
        Form {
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

            Section("Trackpad Gestures") {
                Toggle(
                    "Enable global trackpad gestures",
                    isOn: Binding(
                        get: { gestures.globalTrackpadGesturesEnabled },
                        set: { val in store.updatePreferences { $0.gestures.globalTrackpadGesturesEnabled = val } }
                    )
                )

                if gestures.globalTrackpadGesturesEnabled || gestures.useHardwareLaunchpadKey {
                    HStack(spacing: 10) {
                        Image(systemName: gestureEngine.hasAnyTrackpadPermission ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(gestureEngine.hasAnyTrackpadPermission ? .green : .orange)
                        Text(gestureEngine.permissionStatusLabel)
                            .font(.callout)
                        Spacer()
                        if !gestureEngine.hasAnyTrackpadPermission {
                            Button("Grant") {
                                gestureEngine.requestInputMonitoringPermission()
                            }
                            .font(.caption)
                            Button("Privacy Settings…") {
                                gestureEngine.openInputMonitoringSettings()
                            }
                            .font(.caption)
                        } else {
                            Button("Refresh") {
                                gestureEngine.refreshPermissions()
                            }
                            .font(.caption)
                        }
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

                    DisclosureGroup("Disable Built-in Launchpad Pinch Conflict", isExpanded: $showConflictHelp) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Open System Settings → Trackpad → More Gestures and disable Launchpad if macOS intercepts the pinch gesture first.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("Open Trackpad Settings…") {
                                gestureEngine.openTrackpadMoreGesturesSettings()
                            }
                            .font(.caption)
                        }
                        .padding(.vertical, 2)
                    }
                } else {
                    Text("Turn on global trackpad gestures above to bind 4/5-finger pinches, taps, or swipes. Request Input Monitoring only when enabled.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
