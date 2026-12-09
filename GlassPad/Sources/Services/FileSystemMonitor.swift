import CoreServices
import Foundation
import os

/// Monitors application directories for real-time installs, updates, and removals using `FSEvents`.
final class FileSystemMonitor: @unchecked Sendable {
    private final class CallbackBox: @unchecked Sendable {
        let onEvent: @Sendable () -> Void

        init(onEvent: @escaping @Sendable () -> Void) {
            self.onEvent = onEvent
        }
    }

    private struct StreamState: @unchecked Sendable {
        var stream: FSEventStreamRef?
        var generation: UInt64 = 0
        var callbackBox: CallbackBox?
    }

    private let queue = DispatchQueue(label: "com.151kmh.GlassPad.fsevents", qos: .utility)
    private let stateLock = OSAllocatedUnfairLock(initialState: StreamState())
    private let debounceInterval: TimeInterval
    private let onChangeHandler: @Sendable () -> Void

    init(debounceInterval: TimeInterval = 0.4, onChange: @escaping @Sendable () -> Void) {
        self.debounceInterval = debounceInterval
        self.onChangeHandler = onChange
    }

    deinit {
        stop()
    }

    /// Starts (or restarts) watching the provided directory URLs.
    func startWatching(directories: [URL]) {
        stop()

        let existingPaths = directories
            .map { $0.standardizedFileURL.path }
            .filter { FileManager.default.fileExists(atPath: $0) }

        guard !existingPaths.isEmpty else { return }

        let box = CallbackBox { [weak self] in
            self?.scheduleDebouncedNotification()
        }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passRetained(box).toOpaque(),
            retain: { info in
                guard let info else { return nil }
                return UnsafeRawPointer(Unmanaged<CallbackBox>.fromOpaque(info).retain().toOpaque())
            },
            release: { info in
                guard let info else { return }
                Unmanaged<CallbackBox>.fromOpaque(info).release()
            },
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, clientCallBackInfo, _, _, _, _ in
            guard let clientCallBackInfo else { return }
            let box = Unmanaged<CallbackBox>.fromOpaque(clientCallBackInfo).takeUnretainedValue()
            box.onEvent()
        }

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagNoDefer
                | kFSEventStreamCreateFlagIgnoreSelf
        )

        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            existingPaths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.25,
            flags
        ) else {
            if let info = context.info {
                Unmanaged<CallbackBox>.fromOpaque(info).release()
            }
            return
        }

        // Release our extra initial retain now that FSEventStream holds its own reference via context.retain
        if let info = context.info {
            Unmanaged<CallbackBox>.fromOpaque(info).release()
        }

        let streamHolder = StreamState(stream: stream, generation: 0, callbackBox: box)
        stateLock.withLock { state in
            state.stream = streamHolder.stream
            state.callbackBox = streamHolder.callbackBox
            state.generation &+= 1
        }

        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
    }

    /// Stops and releases the active FSEventStream cleanly.
    func stop() {
        let oldState = stateLock.withLock { state -> StreamState in
            let captured = state
            state.stream = nil
            state.generation &+= 1
            state.callbackBox = nil
            return captured
        }

        if let stream = oldState.stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }

    private func scheduleDebouncedNotification() {
        let targetGen = stateLock.withLock { state -> UInt64 in
            state.generation &+= 1
            return state.generation
        }

        let handler = onChangeHandler
        queue.asyncAfter(deadline: .now() + debounceInterval) { [weak self] in
            guard let self else { return }
            let currentGen = self.stateLock.withLock { $0.generation }
            if currentGen == targetGen {
                handler()
            }
        }
    }
}
