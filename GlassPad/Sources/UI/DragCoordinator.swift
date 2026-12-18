import AppKit
import CoreGraphics
import Foundation
import Observation

/// Isolated cursor coordinates observed strictly by the floating dragged-tile overlay so 120Hz pointer motion never invalidates grid cells.
@MainActor
@Observable
final class DragCursorState {
    var isActive: Bool = false
    var position: CGPoint = .zero
    var grabOffset: CGSize = .zero
    var draggedEntry: LauncherEntry?
    var tileSize: CGSize = CGSize(width: 112, height: 112)

    func reset() {
        isActive = false
        position = .zero
        grabOffset = .zero
        draggedEntry = nil
    }
}

/// Pure, unit-testable grid geometry math for O(1) drag hit-testing into reorder slots vs. folder creation zones.
struct GridSlotMath: Sendable {
    struct SlotHit: Equatable, Sendable {
        let index: Int
        let localXRatio: CGFloat
        let localYRatio: CGFloat

        /// Inner center target on an app tile for spring-loaded folder creation.
        var isCenterFolderZone: Bool {
            localXRatio >= 0.26 && localXRatio <= 0.74 && localYRatio >= 0.16 && localYRatio <= 0.66
        }

        /// Generous center target for dropping onto an existing folder.
        var isFolderDropZone: Bool {
            localXRatio >= 0.12 && localXRatio <= 0.88 && localYRatio >= 0.08 && localYRatio <= 0.78
        }
    }

    static func slotOrigin(
        index: Int,
        columns: Int,
        tileWidth: CGFloat,
        tileHeight: CGFloat,
        columnSpacing: CGFloat,
        rowSpacing: CGFloat,
        horizontalPadding: CGFloat,
        topPadding: CGFloat
    ) -> CGPoint {
        let safeCols = max(1, columns)
        let row = index / safeCols
        let col = index % safeCols
        let x = horizontalPadding + CGFloat(col) * (tileWidth + columnSpacing)
        let y = topPadding + CGFloat(row) * (tileHeight + rowSpacing)
        return CGPoint(x: x, y: y)
    }

    static func hitTest(
        point: CGPoint,
        itemCount: Int,
        columns: Int,
        tileWidth: CGFloat,
        tileHeight: CGFloat,
        columnSpacing: CGFloat,
        rowSpacing: CGFloat,
        horizontalPadding: CGFloat,
        topPadding: CGFloat
    ) -> SlotHit? {
        guard itemCount > 0, columns > 0, tileWidth > 0, tileHeight > 0 else { return nil }

        let colStep = tileWidth + columnSpacing
        let rowStep = tileHeight + rowSpacing
        let relX = point.x - horizontalPadding
        let relY = point.y - topPadding

        let rawCol = Int(floor(relX / max(1, colStep)))
        let rawRow = Int(floor(relY / max(1, rowStep)))

        let clampedRow = max(0, min(rawRow, (itemCount - 1) / columns))
        let maxColInRow = (clampedRow == (itemCount - 1) / columns)
            ? ((itemCount - 1) % columns)
            : (columns - 1)
        let clampedCol = max(0, min(rawCol, maxColInRow))
        let index = min(max(0, clampedRow * columns + clampedCol), itemCount - 1)

        let slotX = horizontalPadding + CGFloat(clampedCol) * colStep
        let slotY = topPadding + CGFloat(clampedRow) * rowStep
        let ratioX = (point.x - slotX) / tileWidth
        let ratioY = (point.y - slotY) / tileHeight

        return SlotHit(
            index: index,
            localXRatio: min(max(ratioX, 0), 1),
            localYRatio: min(max(ratioY, 0), 1)
        )
    }
}

/// Coordinates 120Hz drag-and-drop state with swap hysteresis, a 350ms spring-loaded folder dwell timer, and cancel rollback.
@MainActor
@Observable
final class DragCoordinator {
    enum DropIntent: Equatable, Sendable {
        case reorderBefore(entryID: String)
        case createFolder(ontoAppID: String)
        case addToFolder(folderID: UUID)
    }

    var draggingEntryID: String?
    var draggingAppID: String?
    var draggingFromFolderID: UUID?
    var activeIntent: DropIntent?

    /// Separate cursor tracker observed ONLY by the floating drag preview view.
    let cursor = DragCursorState()

    /// App ID currently dwelling in the 350ms spring-loaded folder-creation zone.
    private(set) var dwellingFolderTargetAppID: String?
    private(set) var isFolderDwellReady: Bool = false

    var watchdogTimeoutSeconds: TimeInterval = 4.0

    var isPrimaryMouseButtonDown: @MainActor () -> Bool = {
        (NSEvent.pressedMouseButtons & 1) != 0
    }

    private var dwellTask: Task<Void, Never>?
    private var watchdogTask: Task<Void, Never>?
    private var lastWatchdogPingTimestamp: TimeInterval = 0
    private var lastSwapFromIndex: Int?
    private var lastSwapToIndex: Int?
    private var lastSwapTimestamp: TimeInterval = -10
    static let reorderCooldownSeconds: TimeInterval = 0.18

    var isDragging: Bool {
        draggingEntryID != nil || draggingAppID != nil
    }

    func beginRootDrag(entry: LauncherEntry, store: GlassPadStore) {
        cancelTimers()
        store.beginDragSnapshot()
        draggingEntryID = entry.id
        draggingAppID = entry.appID
        draggingFromFolderID = nil
        activeIntent = nil
        dwellingFolderTargetAppID = nil
        isFolderDwellReady = false
        resetReorderHysteresis()
        armWatchdog(store: store)
    }

    func beginFolderItemDrag(appID: String, folderID: UUID, store: GlassPadStore) {
        cancelTimers()
        store.beginDragSnapshot()
        draggingEntryID = "app:\(appID)"
        draggingAppID = appID
        draggingFromFolderID = folderID
        activeIntent = nil
        dwellingFolderTargetAppID = nil
        isFolderDwellReady = false
        resetReorderHysteresis()
        armWatchdog(store: store)
    }

    func pingActivity(store: GlassPadStore, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        // Throttle watchdog re-arming so high-frequency 120Hz drag events do zero Task allocation churn.
        guard now - lastWatchdogPingTimestamp >= 0.50 else { return }
        lastWatchdogPingTimestamp = now
        armWatchdog(store: store)
    }

    func setActiveIntent(_ next: DropIntent?) {
        guard activeIntent != next else { return }
        activeIntent = next
    }

    func shouldAllowReorder(
        fromIndex: Int,
        toIndex: Int,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> Bool {
        guard fromIndex != toIndex else { return false }
        if now - lastSwapTimestamp < Self.reorderCooldownSeconds {
            // Suppress immediate reverse bounce between adjacent slots while items are animating into place.
            if lastSwapFromIndex == toIndex && lastSwapToIndex == fromIndex {
                return false
            }
            if now - lastSwapTimestamp < 0.08 {
                return false
            }
        }
        lastSwapFromIndex = fromIndex
        lastSwapToIndex = toIndex
        lastSwapTimestamp = now
        return true
    }

    func beginFolderDwell(ontoAppID targetAppID: String, onDwellReady: (@MainActor () -> Void)? = nil) {
        if dwellingFolderTargetAppID == targetAppID {
            setActiveIntent(.createFolder(ontoAppID: targetAppID))
            return
        }
        dwellTask?.cancel()
        dwellingFolderTargetAppID = targetAppID
        isFolderDwellReady = false
        setActiveIntent(.createFolder(ontoAppID: targetAppID))

        dwellTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self, self.dwellingFolderTargetAppID == targetAppID else {
                return
            }
            self.isFolderDwellReady = true
            onDwellReady?()
        }
    }

    func clearFolderDwell(ifMatching targetAppID: String? = nil) {
        if let targetAppID, dwellingFolderTargetAppID != targetAppID {
            return
        }
        dwellTask?.cancel()
        dwellTask = nil
        dwellingFolderTargetAppID = nil
        isFolderDwellReady = false
        if case .createFolder = activeIntent {
            activeIntent = nil
        }
    }

    func finishSuccessfulDrop(store: GlassPadStore) {
        store.commitDragSnapshot()
        clear()
    }

    func cancelAndRollback(store: GlassPadStore) {
        store.rollbackDragSnapshot()
        clear()
    }

    func clear() {
        cancelTimers()
        draggingEntryID = nil
        draggingAppID = nil
        draggingFromFolderID = nil
        activeIntent = nil
        dwellingFolderTargetAppID = nil
        isFolderDwellReady = false
        resetReorderHysteresis()
        cursor.reset()
    }

    private func resetReorderHysteresis() {
        lastSwapFromIndex = nil
        lastSwapToIndex = nil
        lastSwapTimestamp = -10
    }

    private func cancelTimers() {
        dwellTask?.cancel()
        dwellTask = nil
        watchdogTask?.cancel()
        watchdogTask = nil
        lastWatchdogPingTimestamp = 0
    }

    private func armWatchdog(store: GlassPadStore) {
        watchdogTask?.cancel()
        let interval = max(0.02, watchdogTimeoutSeconds)
        watchdogTask = Task { @MainActor [weak self] in
            // Roll back only after inactivity when the mouse button is no longer held (e.g. released outside any drop target).
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled, let self, self.isDragging else { return }
                if !self.isPrimaryMouseButtonDown() {
                    self.cancelAndRollback(store: store)
                    return
                }
            }
        }
    }
}
