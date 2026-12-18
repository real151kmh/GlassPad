import Foundation

extension GlassPadStore {
    // MARK: - Smart Dynamic Folders

    func evaluateSmartFolder(_ smart: SmartFolder, runningBundleIDs: Set<String>, referenceDate: Date = Date()) -> [AppItem] {
        let visibleApps = allApps.filter { peekHiddenApps || !hiddenAppIDs.contains($0.id) }

        switch smart.rule {
        case .currentlyRunning:
            return visibleApps.filter { runningBundleIDs.contains($0.bundleIdentifier) }

        case .installedWithinDays(let days):
            let cutoff = TimeInterval(max(1, days) * 24 * 60 * 60)
            return visibleApps
                .filter { referenceDate.timeIntervalSince($0.addedDate) <= cutoff }
                .sorted { $0.addedDate > $1.addedDate }

        case .architecture(let arch):
            return visibleApps.filter { $0.architecture == arch }

        case .category(let cat):
            return visibleApps.filter { $0.category == cat }

        case .nameOrBundleContains(let pattern):
            let norm = pattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !norm.isEmpty else { return [] }
            return visibleApps.filter {
                displayName(for: $0).lowercased().contains(norm)
                    || $0.bundleIdentifier.lowercased().contains(norm)
            }

        case .mostUsedTop(let count):
            let limit = max(1, min(count, 48))
            return Array(
                visibleApps
                    .filter { (usageStats[$0.id]?.launchCount ?? 0) > 0 }
                    .sorted { lhs, rhs in
                        let lCount = usageStats[lhs.id]?.launchCount ?? 0
                        let rCount = usageStats[rhs.id]?.launchCount ?? 0
                        if lCount != rCount { return lCount > rCount }
                        return displayName(for: lhs).localizedCaseInsensitiveCompare(displayName(for: rhs)) == .orderedAscending
                    }
                    .prefix(limit)
            )

        case .webApps:
            return visibleApps.filter { $0.kind == .webApp }
        }
    }

    @discardableResult
    func addSmartFolder(name: String, rule: SmartFolderRule, tintColor: CodableColor? = .auroraMint) -> SmartFolder? {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(StateValidator.maxTitleLength))
        guard !trimmed.isEmpty else { return nil }
        pushUndo(label: "Add Smart Folder")
        let folder = SmartFolder(name: trimmed, rule: rule, tintColor: tintColor)
        entries.insert(.smartFolder(folder), at: 0)
        syncActiveSpaceBack()
        scheduleSave()
        return folder
    }

    func updateSmartFolder(_ updated: SmartFolder) {
        guard let idx = entries.firstIndex(where: { $0.smartFolder?.id == updated.id }) else { return }
        pushUndo(label: "Edit Smart Folder")
        entries[idx] = .smartFolder(updated)
        syncActiveSpaceBack()
        scheduleSave()
    }

    func deleteSmartFolder(id: UUID) {
        guard entries.contains(where: { $0.smartFolder?.id == id }) else { return }
        pushUndo(label: "Remove Smart Folder")
        entries.removeAll { $0.smartFolder?.id == id }
        if openSmartFolderID == id {
            openSmartFolderID = nil
        }
        syncActiveSpaceBack()
        scheduleSave()
    }

    // MARK: - Pinned Folders, Files & Apple Shortcuts

    @discardableResult
    func addPinnedItem(kind: PinnedItemKind, title: String, targetPath: String? = nil, shortcutName: String? = nil, symbolName: String? = nil) throws -> PinnedItem {
        let cleanTitle = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(StateValidator.maxTitleLength))
        guard !cleanTitle.isEmpty else {
            throw BackupValidationError.invalidName(title)
        }
        var cleanPath: String?
        if let targetPath {
            cleanPath = try StateValidator.validateDirectoryPath(targetPath)
        }
        var cleanShortcut: String?
        if let shortcutName {
            let trimmed = String(shortcutName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(StateValidator.maxTitleLength))
            guard !trimmed.isEmpty, !trimmed.contains("\0") else {
                throw BackupValidationError.invalidName(shortcutName)
            }
            cleanShortcut = trimmed
        }

        pushUndo(label: "Pin \(kind.displayName)")
        let item = PinnedItem(
            kind: kind,
            title: cleanTitle,
            targetPath: cleanPath,
            shortcutName: cleanShortcut,
            symbolName: symbolName
        )
        entries.insert(.pinned(item), at: 0)
        syncActiveSpaceBack()
        scheduleSave()
        return item
    }

    func removePinnedItem(id: UUID) {
        guard entries.contains(where: { $0.pinnedItem?.id == id }) else { return }
        pushUndo(label: "Unpin Item")
        entries.removeAll { $0.pinnedItem?.id == id }
        syncActiveSpaceBack()
        scheduleSave()
    }

    func renamePinnedItem(id: UUID, to newTitle: String) {
        let trimmed = String(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).prefix(StateValidator.maxTitleLength))
        guard !trimmed.isEmpty,
              let idx = entries.firstIndex(where: { $0.pinnedItem?.id == id }),
              case .pinned(var item) = entries[idx] else { return }
        pushUndo(label: "Rename Pinned Item")
        item.title = trimmed
        entries[idx] = .pinned(item)
        syncActiveSpaceBack()
        scheduleSave()
    }

    // MARK: - Nested Subfolders (Strict Max Depth = 2)

    @discardableResult
    func createSubfolder(in parentFolderID: UUID, appIDs: [String], name: String = "Subfolder") -> AppFolder? {
        guard let pIdx = entries.firstIndex(where: { $0.folder?.id == parentFolderID }),
              case .folder(var parent) = entries[pIdx] else {
            return nil
        }

        var seen: Set<String> = []
        let uniqueIDs = appIDs.filter { parent.appIDs.contains($0) && seen.insert($0).inserted }
        guard uniqueIDs.count >= 2 else {
            return nil
        }

        pushUndo(label: "Create Subfolder")
        let selectedSet = Set(uniqueIDs)
        parent.appIDs.removeAll { selectedSet.contains($0) }
        entries[pIdx] = .folder(parent)
        for appID in uniqueIDs {
            removeAppReferenceEverywhere(appID)
        }

        guard let updatedIdx = entries.firstIndex(where: { $0.folder?.id == parentFolderID }),
              case .folder(var refreshedParent) = entries[updatedIdx] else {
            return nil
        }

        let cleanName = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(StateValidator.maxTitleLength))
        let sub = AppFolder(name: cleanName.isEmpty ? "Subfolder" : cleanName, appIDs: uniqueIDs)
        refreshedParent.subfolders.append(sub)
        entries[updatedIdx] = .folder(refreshedParent)
        syncActiveSpaceBack()
        scheduleSave()
        return sub
    }

    @discardableResult
    func createSubfolder(in parentFolderID: UUID, draggingAppID: String, ontoAppID targetAppID: String, name: String = "Subfolder") -> AppFolder? {
        guard draggingAppID != targetAppID,
              let pIdx = entries.firstIndex(where: { $0.folder?.id == parentFolderID }),
              case .folder(var parent) = entries[pIdx],
              parent.appIDs.contains(targetAppID) else {
            return nil
        }

        pushUndo(label: "Create Subfolder")
        // Remove dragged app from parent or anywhere else
        parent.appIDs.removeAll { $0 == draggingAppID }
        parent.appIDs.removeAll { $0 == targetAppID }
        entries[pIdx] = .folder(parent)
        removeAppReferenceEverywhere(draggingAppID)

        guard let updatedIdx = entries.firstIndex(where: { $0.folder?.id == parentFolderID }),
              case .folder(var refreshedParent) = entries[updatedIdx] else {
            return nil
        }

        let cleanName = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(StateValidator.maxTitleLength))
        let sub = AppFolder(name: cleanName.isEmpty ? "Subfolder" : cleanName, appIDs: [targetAppID, draggingAppID])
        refreshedParent.subfolders.append(sub)
        entries[updatedIdx] = .folder(refreshedParent)
        syncActiveSpaceBack()
        scheduleSave()
        return sub
    }

    func addApp(_ appID: String, toSubfolder subfolderID: UUID, in parentFolderID: UUID) {
        guard appsByID[appID] != nil else { return }
        pushUndo(label: "Move to Subfolder")
        removeAppReferenceEverywhere(appID)

        guard let pIdx = entries.firstIndex(where: { $0.folder?.id == parentFolderID }),
              case .folder(var parent) = entries[pIdx],
              let sIdx = parent.subfolders.firstIndex(where: { $0.id == subfolderID }) else {
            return
        }
        if !parent.subfolders[sIdx].appIDs.contains(appID) {
            parent.subfolders[sIdx].appIDs.append(appID)
        }
        entries[pIdx] = .folder(parent)
        syncActiveSpaceBack()
        scheduleSave()
    }

    func removeApp(_ appID: String, fromSubfolder subfolderID: UUID, in parentFolderID: UUID, promoteToRoot: Bool = false) {
        guard let pIdx = entries.firstIndex(where: { $0.folder?.id == parentFolderID }),
              case .folder(var parent) = entries[pIdx],
              let sIdx = parent.subfolders.firstIndex(where: { $0.id == subfolderID }),
              let mIdx = parent.subfolders[sIdx].appIDs.firstIndex(of: appID) else {
            return
        }

        pushUndo(label: "Move Out of Subfolder")
        parent.subfolders[sIdx].appIDs.remove(at: mIdx)
        if parent.subfolders[sIdx].appIDs.isEmpty {
            parent.subfolders.remove(at: sIdx)
            if openSubfolderID == subfolderID {
                openSubfolderID = nil
            }
        }

        if promoteToRoot {
            if parent.isEffectivelyEmpty {
                entries.remove(at: pIdx)
                if openFolderID == parentFolderID {
                    openFolderID = nil
                    openSubfolderID = nil
                }
            } else {
                entries[pIdx] = .folder(parent)
            }
            if !entries.contains(where: { $0.appID == appID }) {
                entries.insert(.app(appID), at: min(pIdx + 1, entries.count))
            }
        } else {
            if !parent.appIDs.contains(appID) {
                parent.appIDs.append(appID)
            }
            entries[pIdx] = .folder(parent)
        }

        syncActiveSpaceBack()
        scheduleSave()
    }

    func renameSubfolder(_ subfolderID: UUID, in parentFolderID: UUID, to newName: String) {
        let trimmed = String(newName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(StateValidator.maxTitleLength))
        guard !trimmed.isEmpty,
              let pIdx = entries.firstIndex(where: { $0.folder?.id == parentFolderID }),
              case .folder(var parent) = entries[pIdx],
              let sIdx = parent.subfolders.firstIndex(where: { $0.id == subfolderID }) else {
            return
        }
        pushUndo(label: "Rename Subfolder")
        parent.subfolders[sIdx].name = trimmed
        entries[pIdx] = .folder(parent)
        syncActiveSpaceBack()
        scheduleSave()
    }

    func dissolveSubfolder(_ subfolderID: UUID, in parentFolderID: UUID) {
        guard let pIdx = entries.firstIndex(where: { $0.folder?.id == parentFolderID }),
              case .folder(var parent) = entries[pIdx],
              let sIdx = parent.subfolders.firstIndex(where: { $0.id == subfolderID }) else {
            return
        }
        pushUndo(label: "Dissolve Subfolder")
        let sub = parent.subfolders.remove(at: sIdx)
        for appID in sub.appIDs where !parent.appIDs.contains(appID) {
            parent.appIDs.append(appID)
        }
        entries[pIdx] = .folder(parent)
        if openSubfolderID == subfolderID {
            openSubfolderID = nil
        }
        syncActiveSpaceBack()
        scheduleSave()
    }

    // MARK: - Grid Tidy Tools & Legacy Launchpad Import

    func sortRootAlphabetically() {
        pushUndo(label: "Sort Grid A–Z")
        entries.sort { lhs, rhs in
            entryTitle(lhs).localizedCaseInsensitiveCompare(entryTitle(rhs)) == .orderedAscending
        }
        syncActiveSpaceBack()
        scheduleSave()
    }

    /// Arranges apps intuitively: everyday Apple apps first, user-installed apps A–Z, remaining built-ins A–Z, and Utilities grouped at the end.
    static func intuitivelyOrderedEntries(
        from apps: [AppItem],
        displayName: (AppItem) -> String
    ) -> [LauncherEntry] {
        let everydayOrder: [String] = [
            "com.apple.Safari",
            "com.apple.mail",
            "com.apple.MobileSMS",
            "com.apple.FaceTime",
            "com.apple.iCal",
            "com.apple.Notes",
            "com.apple.reminders",
            "com.apple.AddressBook",
            "com.apple.Maps",
            "com.apple.Photos",
            "com.apple.Music",
            "com.apple.podcasts",
            "com.apple.TV",
            "com.apple.AppStore",
            "com.apple.systempreferences",
        ]
        let everydayRank: [String: Int] = Dictionary(uniqueKeysWithValues: everydayOrder.enumerated().map { ($1.lowercased(), $0) })

        let knownUtilityNames: Set<String> = [
            "Activity Monitor", "AirPort Utility", "Audio MIDI Setup", "Bluetooth File Exchange",
            "ColorSync Utility", "Console", "Digital Color Meter", "Disk Utility",
            "Grapher", "Keychain Access", "Migration Assistant", "Script Editor",
            "Screenshot", "System Information", "Terminal", "VoiceOver Utility",
        ]

        var utilities: [AppItem] = []
        var everyday: [AppItem] = []
        var thirdParty: [AppItem] = []
        var otherSystem: [AppItem] = []

        for app in apps {
            let path = app.bundleURL.path
            let isUtility = path.hasPrefix("/System/Applications/Utilities/")
                || (app.isSystemApp && knownUtilityNames.contains(app.name))
            if isUtility {
                utilities.append(app)
            } else if everydayRank[app.bundleIdentifier.lowercased()] != nil {
                everyday.append(app)
            } else if app.isSystemApp || path.hasPrefix("/System/") {
                otherSystem.append(app)
            } else {
                thirdParty.append(app)
            }
        }

        let resolvedNames = Dictionary(uniqueKeysWithValues: apps.map { ($0.id, displayName($0)) })
        let byName: (AppItem, AppItem) -> Bool = { lhs, rhs in
            let lName = resolvedNames[lhs.id] ?? lhs.displayTitle
            let rName = resolvedNames[rhs.id] ?? rhs.displayTitle
            return lName.localizedCaseInsensitiveCompare(rName) == .orderedAscending
        }

        everyday.sort { lhs, rhs in
            let lRank = everydayRank[lhs.bundleIdentifier.lowercased()] ?? Int.max
            let rRank = everydayRank[rhs.bundleIdentifier.lowercased()] ?? Int.max
            return lRank == rRank ? byName(lhs, rhs) : lRank < rRank
        }
        thirdParty.sort(by: byName)
        otherSystem.sort(by: byName)
        utilities.sort(by: byName)

        var result: [LauncherEntry] = (everyday + thirdParty + otherSystem).map { .app($0.id) }
        if utilities.count >= 3 {
            let utilitiesFolder = AppFolder(
                name: "Utilities",
                appIDs: utilities.map(\.id),
                previewStyle: .grid3x3
            )
            result.append(.folder(utilitiesFolder))
        } else {
            result.append(contentsOf: utilities.map { .app($0.id) })
        }
        return result
    }

    func organizeActiveSpaceIntuitively() {
        pushUndo(label: "Organize Intuitively")
        openFolderID = nil
        openSubfolderID = nil
        openSmartFolderID = nil

        let preservedMeta = entries.filter {
            switch $0 {
            case .pinned, .smartFolder: return true
            case .app, .folder: return false
            }
        }
        let orderedApps = Self.intuitivelyOrderedEntries(from: allApps) { displayName(for: $0) }
        entries = preservedMeta + orderedApps
        preferences.sortOrder = .custom
        currentPage = 0
        syncActiveSpaceBack()
        scheduleSave()
        showTransientUndoToast("Apps organized")
    }

    /// Compacts folders/smart-folders/pinned items cleanly ahead of apps and eliminates duplicates.
    func compactLayout() {
        pushUndo(label: "Compact Layout")
        var pinned: [LauncherEntry] = []
        var smarts: [LauncherEntry] = []
        var folders: [LauncherEntry] = []
        var apps: [LauncherEntry] = []
        var seenIDs: Set<String> = []

        for entry in entries where seenIDs.insert(entry.id).inserted {
            switch entry {
            case .pinned: pinned.append(entry)
            case .smartFolder: smarts.append(entry)
            case .folder: folders.append(entry)
            case .app: apps.append(entry)
            }
        }
        entries = pinned + smarts + folders + apps
        syncActiveSpaceBack()
        scheduleSave()
    }

    func resetCurrentSpaceLayout() {
        pushUndo(label: "Reset Space Layout")
        openFolderID = nil
        openSubfolderID = nil
        openSmartFolderID = nil
        hiddenAppIDs.removeAll()
        entries = Self.intuitivelyOrderedEntries(from: allApps) { displayName(for: $0) }
        preferences.sortOrder = .custom
        currentPage = 0
        syncActiveSpaceBack()
        scheduleSave()
    }

    func resetLayoutToDefault() {
        resetCurrentSpaceLayout()
    }

    func applyLaunchpadImport(_ preview: LaunchpadImportPreview, createNewSpace: Bool) async {
        _ = await persistenceService.createAutoBackupSnapshot(currentStateSnapshot(), reason: "pre-launchpad-import")
        pushUndo(label: "Import Launchpad Layout")

        var importedEntries: [LauncherEntry] = preview.folders.map { .folder($0) }
        importedEntries.append(contentsOf: preview.rootAppIDs.map { .app($0) })

        let importedAppIDs = Set(preview.rootAppIDs + preview.folders.flatMap(\.appIDs))
        let remainingApps = allApps
            .filter { !importedAppIDs.contains($0.id) }
            .sorted { displayName(for: $0).localizedCaseInsensitiveCompare(displayName(for: $1)) == .orderedAscending }
            .map { LauncherEntry.app($0.id) }
        importedEntries.append(contentsOf: remainingApps)

        if createNewSpace {
            let newSpace = LauncherSpace(
                name: "Classic Launchpad",
                symbolName: "square.grid.3x3.fill",
                entries: importedEntries
            )
            spaces.append(newSpace)
            activeSpaceID = newSpace.id
            loadActiveSpaceIntoRoot()
        } else {
            entries = importedEntries
            syncActiveSpaceBack()
        }

        preferences.sortOrder = .custom
        currentPage = 0
        scheduleSave()
        showTransientUndoToast("Imported \(preview.folders.count) folders & \(preview.totalMatchedApps) apps")
    }

    private func entryTitle(_ entry: LauncherEntry) -> String {
        switch entry {
        case .app(let id):
            return appsByID[id].map { displayName(for: $0) } ?? id
        case .folder(let folder):
            return folder.name
        case .smartFolder(let smart):
            return smart.name
        case .pinned(let pinned):
            return pinned.title
        }
    }
}
