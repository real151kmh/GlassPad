import Foundation

extension GlassPadStore {
    private static let maxUndoDepth = 40

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    func pushUndo(label: String) {
        pushUndoSnapshot(label: label, entries: entries)
    }

    func pushUndoSnapshot(label: String, entries snapshotEntries: [LauncherEntry]) {
        syncActiveSpaceBack()
        let snap = LayoutUndoSnapshot(
            label: label,
            entries: snapshotEntries,
            favoriteAppIDs: favoriteAppIDs,
            hiddenAppIDs: hiddenAppIDs,
            customCategories: customCategories,
            activeSpaceID: activeSpaceID,
            spaces: spaces
        )
        undoStack.append(snap)
        if undoStack.count > Self.maxUndoDepth {
            undoStack.removeFirst()
        }
        redoStack.removeAll()
    }

    @discardableResult
    func undo() -> Bool {
        guard let previous = undoStack.popLast() else { return false }
        let current = captureCurrentSnapshot(label: previous.label)
        redoStack.append(current)
        restoreSnapshot(previous)
        showTransientUndoToast("Undid: \(previous.label)")
        scheduleSave()
        return true
    }

    @discardableResult
    func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        let current = captureCurrentSnapshot(label: next.label)
        undoStack.append(current)
        restoreSnapshot(next)
        showTransientUndoToast("Redid: \(next.label)")
        scheduleSave()
        return true
    }

    private func captureCurrentSnapshot(label: String) -> LayoutUndoSnapshot {
        syncActiveSpaceBack()
        return LayoutUndoSnapshot(
            label: label,
            entries: entries,
            favoriteAppIDs: favoriteAppIDs,
            hiddenAppIDs: hiddenAppIDs,
            customCategories: customCategories,
            activeSpaceID: activeSpaceID,
            spaces: spaces
        )
    }

    private func restoreSnapshot(_ snap: LayoutUndoSnapshot) {
        spaces = snap.spaces
        activeSpaceID = snap.activeSpaceID
        entries = snap.entries
        favoriteAppIDs = snap.favoriteAppIDs
        hiddenAppIDs = snap.hiddenAppIDs
        customCategories = snap.customCategories
        syncActiveSpaceBack()
        openFolderID = nil
        openSubfolderID = nil
        openSmartFolderID = nil
    }
}
