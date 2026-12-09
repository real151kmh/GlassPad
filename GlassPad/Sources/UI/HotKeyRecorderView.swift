import AppKit
import SwiftUI

/// Interactive global shortcut recorder supporting US, ISO, and non-US keyboard layouts.
struct HotKeyRecorderView: View {
    @Binding var hotKey: HotKeyDescriptor
    @State private var isRecording = false
    @State private var eventMonitor: Any?

    var body: some View {
        HStack(spacing: 8) {
            Button {
                if isRecording {
                    stopRecording()
                } else {
                    startRecording()
                }
            } label: {
                Text(isRecording ? "Press shortcut…" : hotKey.displayString)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .frame(minWidth: 135)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isRecording ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                isRecording ? Color.accentColor : Color.primary.opacity(0.16),
                                lineWidth: isRecording ? 1.5 : 0.8
                            )
                    )
            }
            .buttonStyle(.plain)

            if isRecording {
                Button("Cancel") {
                    stopRecording()
                }
                .font(.caption)
            }
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        stopRecording()
        isRecording = true

        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                stopRecording()
                return nil
            }

            let keyCode = UInt32(event.keyCode)
            let carbonMods = HotKeyDescriptor.carbonModifiers(from: event.modifierFlags)
            let isFn = HotKeyDescriptor.isFunctionKey(keyCode)

            guard isFn || carbonMods != 0 else {
                NSSound.beep()
                return nil
            }

            let label = HotKeyDescriptor.displayLabel(for: event)
            hotKey = HotKeyDescriptor(keyCode: keyCode, modifiers: carbonMods, keyLabel: label)
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }
}
