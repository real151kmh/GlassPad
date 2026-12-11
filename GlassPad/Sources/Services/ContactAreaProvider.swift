import CoreFoundation
import CoreGraphics
import Foundation
import os

/// One finger/palm contact as reported by the trackpad hardware.
struct ContactSample: Equatable, Sendable {
    let x: Float
    let y: Float
    let size: Float
    let major: Float
    let minor: Float
}

/// Pairs public `NSTouch` points with hardware contact samples. Mismatched or ambiguous pairings yield no area
/// so a wrong guess can never cause a wrong palm decision.
enum ContactAreaMatcher {
    static func enrich(items: [(id: Int, point: CGPoint)], samples: [ContactSample]) -> [TouchContact] {
        let bare = items.map { TouchContact(id: $0.id, position: $0.point) }
        guard !items.isEmpty, !samples.isEmpty else { return bare }

        var best: (error: CGFloat, indices: [Int])?
        for flipY in [false, true] {
            var total: CGFloat = 0
            var indices: [Int] = []
            for item in items {
                var bestDistance = CGFloat.greatestFiniteMagnitude
                var bestIndex = -1
                for (index, sample) in samples.enumerated() {
                    let sy = flipY ? 1 - CGFloat(sample.y) : CGFloat(sample.y)
                    let d = hypot(CGFloat(sample.x) - item.point.x, sy - item.point.y)
                    if d < bestDistance {
                        bestDistance = d
                        bestIndex = index
                    }
                }
                total += bestDistance
                indices.append(bestIndex)
            }
            let mean = total / CGFloat(items.count)
            if let current = best, current.error <= mean { continue }
            best = (mean, indices)
        }

        guard let chosen = best,
              chosen.error <= 0.05,
              Set(chosen.indices).count == chosen.indices.count else {
            return bare
        }

        var result: [TouchContact] = []
        result.reserveCapacity(items.count)
        for (item, index) in zip(items, chosen.indices) {
            let sample = samples[index]
            result.append(
                TouchContact(
                    id: item.id,
                    position: item.point,
                    area: sample.size,
                    major: sample.major,
                    minor: sample.minor
                )
            )
        }
        return result
    }
}

private struct ContactSnapshot: Sendable {
    var uptime: TimeInterval = -10
    var samples: [ContactSample] = []
    var layoutRejected = false
}

private let contactSnapshotLock = OSAllocatedUnfairLock(initialState: ContactSnapshot())

private typealias ContactFrameCallback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Void
private typealias ContactCreateList = @convention(c) () -> Unmanaged<CFArray>?
private typealias ContactRegister = @convention(c) (UnsafeMutableRawPointer?, ContactFrameCallback) -> Void
private typealias ContactStart = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void
private typealias ContactStop = @convention(c) (UnsafeMutableRawPointer?) -> Void

/// Reads one raw contact frame. The record layout is validated on every frame; any out-of-range value permanently
/// disables area sensing for this launch so an unexpected OS layout can only degrade to timing/position heuristics.
private func ingestContactFrame(_ touches: UnsafeMutableRawPointer?, count: Int32) {
    guard let touches, count >= 0, count <= 16 else { return }
    let stride = 96
    var samples: [ContactSample] = []
    var rejected = false

    for index in 0..<Int(count) {
        let base = touches + index * stride
        let state = base.load(fromByteOffset: 20, as: Int32.self)
        guard state >= 3 && state <= 5 else { continue }
        let x = base.load(fromByteOffset: 32, as: Float.self)
        let y = base.load(fromByteOffset: 36, as: Float.self)
        let size = base.load(fromByteOffset: 48, as: Float.self)
        let major = base.load(fromByteOffset: 60, as: Float.self)
        let minor = base.load(fromByteOffset: 64, as: Float.self)
        guard x.isFinite, y.isFinite, size.isFinite, major.isFinite, minor.isFinite,
              x > -0.05, x < 1.05, y > -0.05, y < 1.05,
              size >= 0, size < 1000, major >= 0, major < 1000, minor >= 0, minor < 1000 else {
            rejected = true
            break
        }
        samples.append(ContactSample(x: x, y: y, size: size, major: major, minor: minor))
    }

    let now = ProcessInfo.processInfo.systemUptime
    let finalSamples = samples
    let wasRejected = rejected
    contactSnapshotLock.withLock { snapshot in
        if wasRejected { snapshot.layoutRejected = true }
        snapshot.samples = finalSamples
        snapshot.uptime = now
    }
}

private let contactFrameCallback: ContactFrameCallback = { _, touches, count, _, _ in
    ingestContactFrame(touches, count: count)
}

/// Supplies per-finger contact area/shape from the trackpad hardware so palms can be told apart from fingertips.
/// Entirely optional: if the framework, symbols, devices or data layout are unavailable, contacts simply carry no area.
/// Disable with: `defaults write com.151kmh.GlassPad glasspad.disableContactAreaSensing -bool YES`.
final class ContactAreaProvider: @unchecked Sendable {
    static let shared = ContactAreaProvider()

    private struct Running: @unchecked Sendable {
        let devices: CFArray
        let unregister: ContactRegister
        let stop: ContactStop
    }

    private let running = OSAllocatedUnfairLock<Running?>(initialState: nil)

    private init() {}

    func start() {
        guard !UserDefaults.standard.bool(forKey: "glasspad.disableContactAreaSensing") else { return }
        running.withLock { current in
            guard current == nil else { return }
            let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
            guard let handle = dlopen(path, RTLD_NOW),
                  let createSymbol = dlsym(handle, "MTDeviceCreateList"),
                  let registerSymbol = dlsym(handle, "MTRegisterContactFrameCallback"),
                  let unregisterSymbol = dlsym(handle, "MTUnregisterContactFrameCallback"),
                  let startSymbol = dlsym(handle, "MTDeviceStart"),
                  let stopSymbol = dlsym(handle, "MTDeviceStop") else {
                return
            }
            let createList = unsafeBitCast(createSymbol, to: ContactCreateList.self)
            let register = unsafeBitCast(registerSymbol, to: ContactRegister.self)
            let unregister = unsafeBitCast(unregisterSymbol, to: ContactRegister.self)
            let startDevice = unsafeBitCast(startSymbol, to: ContactStart.self)
            let stopDevice = unsafeBitCast(stopSymbol, to: ContactStop.self)

            guard let devices = createList()?.takeRetainedValue() else { return }
            let count = CFArrayGetCount(devices)
            guard count > 0 else { return }
            for index in 0..<count {
                guard let raw = CFArrayGetValueAtIndex(devices, index) else { continue }
                let device = UnsafeMutableRawPointer(mutating: raw)
                register(device, contactFrameCallback)
                startDevice(device, 0)
            }
            current = Running(devices: devices, unregister: unregister, stop: stopDevice)
        }
    }

    func stop() {
        running.withLock { current in
            guard let active = current else { return }
            for index in 0..<CFArrayGetCount(active.devices) {
                guard let raw = CFArrayGetValueAtIndex(active.devices, index) else { continue }
                let device = UnsafeMutableRawPointer(mutating: raw)
                active.unregister(device, contactFrameCallback)
                active.stop(device)
            }
            current = nil
        }
        contactSnapshotLock.withLock { snapshot in
            snapshot.samples = []
            snapshot.uptime = -10
        }
    }

    /// Attaches hardware contact geometry to public touch points when a fresh, well-matched snapshot exists.
    func enrich(_ items: [(id: Int, point: CGPoint)]) -> [TouchContact] {
        let now = ProcessInfo.processInfo.systemUptime
        let snapshot = contactSnapshotLock.withLock { $0 }
        guard !snapshot.layoutRejected, now - snapshot.uptime < 0.08 else {
            return items.map { TouchContact(id: $0.id, position: $0.point) }
        }
        return ContactAreaMatcher.enrich(items: items, samples: snapshot.samples)
    }
}
