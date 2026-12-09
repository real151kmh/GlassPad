import Foundation
import IOKit.ps
import Observation
import os

/// Resolved runtime Battery Saver configuration derived purely from system power state and user preferences.
struct EffectivePowerProfile: Equatable, Sendable {
    let isActive: Bool
    let reasonLabel: String
    let simplifyGlassBackdrop: Bool
    let reduceAnimations: Bool
    let capFrameRateTo60Hz: Bool
    let disableHaptics: Bool
    let memoryTrimSeconds: Int
    let pauseHotCorners: Bool
}

/// Pure, unit-testable policy resolving `BatterySaverSettings` + hardware/OS power state.
enum BatterySaverPolicy: Sendable {
    static func resolve(
        settings: BatterySaverSettings,
        isLowPowerMode: Bool,
        isOnBattery: Bool,
        defaultIdleTrimMinutes: Int
    ) -> EffectivePowerProfile {
        let baseTrimSeconds = max(60, defaultIdleTrimMinutes * 60)

        let active: Bool
        let reason: String
        switch settings.mode {
        case .off:
            active = false
            reason = "Off"
        case .on:
            active = true
            reason = "Always On"
        case .automatic:
            if isLowPowerMode {
                active = true
                reason = "macOS Low Power Mode"
            } else if settings.activateOnBatteryPower && isOnBattery {
                active = true
                reason = "On Battery Power"
            } else {
                active = false
                reason = isOnBattery ? "Off (Battery)" : "Off (Plugged In)"
            }
        }

        guard active else {
            return EffectivePowerProfile(
                isActive: false,
                reasonLabel: reason,
                simplifyGlassBackdrop: false,
                reduceAnimations: false,
                capFrameRateTo60Hz: false,
                disableHaptics: false,
                memoryTrimSeconds: baseTrimSeconds,
                pauseHotCorners: false
            )
        }

        return EffectivePowerProfile(
            isActive: true,
            reasonLabel: reason,
            simplifyGlassBackdrop: settings.simplifyGlassBackdrop,
            reduceAnimations: settings.reduceAnimations,
            capFrameRateTo60Hz: settings.capFrameRateTo60Hz,
            disableHaptics: settings.disableHaptics,
            memoryTrimSeconds: settings.aggressiveMemoryTrim ? 60 : baseTrimSeconds,
            pauseHotCorners: settings.pauseHotCornersOnBattery
        )
    }
}

/// Event-driven monitor observing macOS Low Power Mode and IOKit AC/Battery transitions with zero idle polling.
@MainActor
@Observable
final class PowerStateMonitor {
    static let shared = PowerStateMonitor()

    private final class ObserverResources: @unchecked Sendable {
        var powerStateObserver: NSObjectProtocol?
        var runLoopSource: CFRunLoopSource?
    }

    private(set) var isLowPowerMode: Bool
    private(set) var isOnBattery: Bool
    private(set) var settings: BatterySaverSettings = BatterySaverSettings()
    private(set) var defaultIdleTrimMinutes: Int = 5
    private(set) var effectiveProfile: EffectivePowerProfile

    var onEffectiveProfileChanged: (@MainActor (EffectivePowerProfile) -> Void)?

    private let resourcesLock = OSAllocatedUnfairLock(initialState: ObserverResources())

    init() {
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let onBattery = Self.readIsOnBatteryPower()
        self.isLowPowerMode = lowPower
        self.isOnBattery = onBattery
        self.effectiveProfile = BatterySaverPolicy.resolve(
            settings: BatterySaverSettings(),
            isLowPowerMode: lowPower,
            isOnBattery: onBattery,
            defaultIdleTrimMinutes: 5
        )
        installEventObservers()
    }

    nonisolated deinit {
        let captured = resourcesLock.withLock { box -> ObserverResources in
            let copy = ObserverResources()
            copy.powerStateObserver = box.powerStateObserver
            copy.runLoopSource = box.runLoopSource
            box.powerStateObserver = nil
            box.runLoopSource = nil
            return copy
        }
        if let token = captured.powerStateObserver {
            NotificationCenter.default.removeObserver(token)
        }
        if let source = captured.runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFRunLoopSourceInvalidate(source)
        }
    }

    func update(settings: BatterySaverSettings, defaultIdleTrimMinutes: Int) {
        let normalizedMinutes = max(1, defaultIdleTrimMinutes)
        if self.settings != settings {
            self.settings = settings
        }
        if self.defaultIdleTrimMinutes != normalizedMinutes {
            self.defaultIdleTrimMinutes = normalizedMinutes
        }
        recomputeProfile()
    }

    func refreshSystemPowerState() {
        let nextLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let nextOnBattery = Self.readIsOnBatteryPower()
        if nextLowPower != isLowPowerMode {
            isLowPowerMode = nextLowPower
        }
        if nextOnBattery != isOnBattery {
            isOnBattery = nextOnBattery
        }
        recomputeProfile()
    }

    private func recomputeProfile() {
        let next = BatterySaverPolicy.resolve(
            settings: settings,
            isLowPowerMode: isLowPowerMode,
            isOnBattery: isOnBattery,
            defaultIdleTrimMinutes: defaultIdleTrimMinutes
        )
        guard next != effectiveProfile else { return }
        effectiveProfile = next
        onEffectiveProfileChanged?(next)
    }

    private func installEventObservers() {
        let lowPowerToken = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshSystemPowerState()
            }
        }

        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            let monitor = Unmanaged<PowerStateMonitor>.fromOpaque(context).takeUnretainedValue()
            Task { @MainActor [weak monitor] in
                monitor?.refreshSystemPowerState()
            }
        }

        let contextPtr = Unmanaged.passUnretained(self).toOpaque()
        let unmanagedSource = IOPSNotificationCreateRunLoopSource(callback, contextPtr)
        let source = unmanagedSource?.takeRetainedValue()
        if let source {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }

        let initialBox = ObserverResources()
        initialBox.powerStateObserver = lowPowerToken
        initialBox.runLoopSource = source

        resourcesLock.withLock { box in
            box.powerStateObserver = initialBox.powerStateObserver
            box.runLoopSource = initialBox.runLoopSource
        }
    }

    private nonisolated static func readIsOnBatteryPower() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sourceType = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else {
            return false
        }
        return sourceType == (kIOPSBatteryPowerValue as String)
    }
}
