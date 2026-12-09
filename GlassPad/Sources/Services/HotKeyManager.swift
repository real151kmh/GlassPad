import Carbon
import Foundation
import os

/// Registers a global Carbon hotkey (`RegisterEventHotKey`) without requiring Accessibility permissions.
@MainActor
final class HotKeyManager {
    private final class HotKeyBox: @unchecked Sendable {
        let onTrigger: @MainActor @Sendable () -> Void

        init(onTrigger: @escaping @MainActor @Sendable () -> Void) {
            self.onTrigger = onTrigger
        }
    }

    private struct RegistrationState: @unchecked Sendable {
        var hotKeyRef: EventHotKeyRef?
        var handlerRef: EventHandlerRef?
        var callbackBox: HotKeyBox?
    }

    private let stateLock = OSAllocatedUnfairLock(initialState: RegistrationState())
    private let hotKeySignature: OSType = 0x47504144 // 'GPAD'
    private let hotKeyIDNumber: UInt32 = 1

    nonisolated deinit {
        unregisterSync()
    }

    /// Registers (or re-registers) a global hotkey that invokes `onTrigger` on the main actor.
    func register(descriptor: HotKeyDescriptor, enabled: Bool, onTrigger: @escaping @MainActor @Sendable () -> Void) {
        unregisterSync()
        guard enabled else { return }

        let box = HotKeyBox(onTrigger: onTrigger)
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        var installedHandler: EventHandlerRef?
        let callback: EventHandlerUPP = { _, eventRef, userData in
            guard let eventRef, let userData else {
                return OSStatus(eventNotHandledErr)
            }

            var pressedID = EventHotKeyID()
            let status = GetEventParameter(
                eventRef,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &pressedID
            )
            guard status == noErr, pressedID.signature == 0x47504144 else {
                return OSStatus(eventNotHandledErr)
            }

            let box = Unmanaged<HotKeyBox>.fromOpaque(userData).takeUnretainedValue()
            Task { @MainActor in
                box.onTrigger()
            }
            return noErr
        }

        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            Unmanaged.passUnretained(box).toOpaque(),
            &installedHandler
        )
        guard handlerStatus == noErr else { return }

        var hotKeyRef: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: hotKeySignature, id: hotKeyIDNumber)
        let registerStatus = RegisterEventHotKey(
            descriptor.keyCode,
            descriptor.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        guard registerStatus == noErr, let hotKeyRef else {
            if let installedHandler {
                RemoveEventHandler(installedHandler)
            }
            return
        }

        let newState = RegistrationState(
            hotKeyRef: hotKeyRef,
            handlerRef: installedHandler,
            callbackBox: box
        )
        stateLock.withLock { state in
            state = newState
        }
    }

    func unregister() {
        unregisterSync()
    }

    private nonisolated func unregisterSync() {
        let old = stateLock.withLock { state -> RegistrationState in
            let copy = state
            state.hotKeyRef = nil
            state.handlerRef = nil
            state.callbackBox = nil
            return copy
        }

        if let hotKeyRef = old.hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let handlerRef = old.handlerRef {
            RemoveEventHandler(handlerRef)
        }
    }
}
