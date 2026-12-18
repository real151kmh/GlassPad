import AppKit
import Foundation
import Observation

/// Result of pressing `Esc` in GlassPad, evaluated in strict progressive order.
enum EscapeOutcome: Equatable, Sendable {
    case clearedSearch
    case closedOverlay
    case exitedEditMode
    case dismissLauncher
}

/// Snapshot captured for Undo/Redo across layout, folder, hide, and Space mutations.
struct LayoutUndoSnapshot: Equatable, Sendable {
    let label: String
    let entries: [LauncherEntry]
    let favoriteAppIDs: Set<String>
    let hiddenAppIDs: Set<String>
    let customCategories: [CustomCategory]
    let activeSpaceID: UUID
    let spaces: [LauncherSpace]
}

/// Central `@MainActor` state store coordinating Spaces, tombstones, undo/redo, folders, search, and persistence.
@MainActor
@Observable
final class GlassPadStore {
    static let currentAppVersion = "1.4.0"

    // MARK: - Persisted Domain State
    private(set) var allApps: [AppItem] = []
    private(set) var appsByID: [String: AppItem] = [:]
    private var persistedKnownAppsByID: [String: AppItem] = [:]
    var entries: [LauncherEntry] = []
    var hiddenAppIDs: Set<String> = []
    var favoriteAppIDs: Set<String> = []
    var customCategories: [CustomCategory] = []
    var usageStats: [String: AppUsageRecord] = [:]
    var appCustomizations: [String: AppCustomization] = [:]
    var categoryOrder: [String] = []
    var themeProfiles: [ThemeProfile] = []
    var spaces: [LauncherSpace] = [LauncherSpace(id: LauncherSpace.defaultPersonalID, name: "Personal", symbolName: "person.crop.circle")]
    var activeSpaceID: UUID = LauncherSpace.defaultPersonalID
    var tombstones: [AppTombstone] = []
    var recentDroppedFiles: [String: [String]] = [:]
    var preferences: GlassPadPreferences = GlassPadPreferences()

    // MARK: - Ephemeral Launcher UI State
    var searchQuery: String = "" {
        didSet {
            if searchQuery != oldValue {
                currentPage = 0
                selectedEntryID = nil
            }
        }
    }
    var selectedFilter: FilterSelection = .smart(.all) {
        didSet {
            if selectedFilter != oldValue {
                currentPage = 0
                selectedEntryID = nil
            }
        }
    }
    var peekHiddenApps: Bool = false
    var openFolderID: UUID?
    var openSubfolderID: UUID?
    var openSmartFolderID: UUID?
    var currentPage: Int = 0
    var selectedEntryID: String?
    var inspectingApp: AppItem?
    var customizingApp: AppItem?
    var customizingFolderID: UUID?
    var customizingSmartFolderID: UUID?
    var quickActionsApp: AppItem?
    var pendingTrashApp: AppItem?
    var showEmptyTrashConfirm: Bool = false
    var showPinItemSheet: Bool = false
    var showSmartFolderSheet: Bool = false
    var showWhatsNewSheet: Bool = false
    var launchPulseAppID: String?

    var isEditMode: Bool = false {
        didSet {
            if !isEditMode {
                selectedAppIDs.removeAll()
                isPickingAppsForNewFolder = false
            }
        }
    }
    var isPickingAppsForNewFolder: Bool = false
    var selectedAppIDs: Set<String> = []
    var isCommandKeyHeld: Bool = false
    var isSettingsWindowOpen: Bool = false
    var scrollResetToken: UUID = UUID()
    var activeDisplayKey: String = "default"

    var undoToastMessage: String?
    var zoomToastText: String?

    var isVisible: Bool = false
    var isScanning: Bool = false
    private(set) var lastScanDurationMs: Double = 0
    private(set) var lastMemoryTrimDate: Date?

    // MARK: - Undo / Redo & Drag Snapshot
    var undoStack: [LayoutUndoSnapshot] = []
    var redoStack: [LayoutUndoSnapshot] = []
    private var preDragEntriesSnapshot: [LauncherEntry]?
    private var toastDismissTask: Task<Void, Never>?
    private var zoomToastTask: Task<Void, Never>?

    // MARK: - Services
    let discoveryService: AppDiscoveryService
    let persistenceService: PersistenceService
    let iconCacheService: IconCacheService
    private let searchEngine = FuzzySearchEngine()

    private var saveTask: Task<Void, Never>?
    var onPreferencesChanged: (@MainActor (GlassPadPreferences) -> Void)?
    var onScanDirectoriesChanged: (@MainActor ([String]) -> Void)?
    var onSpaceSwitched: (@MainActor (LauncherSpace) -> Void)?

    init(
        discoveryService: AppDiscoveryService = AppDiscoveryService(),
        persistenceService: PersistenceService = PersistenceService(),
        iconCacheService: IconCacheService = IconCacheService()
    ) {
        self.discoveryService = discoveryService
        self.persistenceService = persistenceService
        self.iconCacheService = iconCacheService
    }

    // MARK: - Lifecycle & Discovery

    func loadInitialState() async {
        let state = await persistenceService.loadState()
        applyLoadedState(state)
        await refreshApps()
    }

    func refreshApps() async {
        isScanning = true
        defer { isScanning = false }
        let result = await discoveryService.discoverAppsWithMetrics(customDirectories: preferences.customScanDirectories)
        lastScanDurationMs = result.durationMs
        reconcileDiscoveredApps(result.apps)
        scheduleIconPrewarm(force: true)
    }

    private func currentIconRenderOptions() -> IconRenderOptions {
        let appearance = preferences.appearance
        let scale = Double(NSScreen.main?.backingScaleFactor ?? 2.0)
        let isDarkAppearance = NSApplication.shared.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) != .aqua
        let pixelSize = Int(min(256, max(64, ceil(appearance.iconSize * scale))))
        return IconRenderOptions(
            pixelSize: pixelSize,
            backingScale: scale,
            appearanceMode: appearance.iconAppearanceMode,
            uniformSquircle: appearance.uniformSquircleIcons,
            isDarkAppearance: isDarkAppearance,
            accentColor: appearance.accentMode.resolvedCodableColor,
            customOverride: nil
        )
    }

    func prewarmIconsIfNeeded() {
        scheduleIconPrewarm(force: false)
    }

    private func scheduleIconPrewarm(force: Bool) {
        let appsSnapshot = allApps
        guard !appsSnapshot.isEmpty else { return }
        let opts = currentIconRenderOptions()
        let customByID = appCustomizations
        let cacheService = iconCacheService
        Task.detached(priority: .utility) {
            if !force, await cacheService.hasWarmedIcons() {
                return
            }
            await cacheService.prewarmIcons(for: appsSnapshot, baseOptions: opts, customizationsByAppID: customByID)
        }
    }

    /// Reconciles newly discovered apps using 24-hour Bundle ID tombstones & unmounted volume preservation.
    func reconcileDiscoveredApps(_ discovered: [AppItem], now: Date = Date()) {
        syncActiveSpaceBack()

        var mergedApps = discovered
        var lookup: [String: AppItem] = [:]
        for app in discovered {
            lookup[app.id] = app
        }

        // Preserve unmounted external volume apps (/Volumes/...) cleanly with an unmounted badge
        let graceSeconds = TimeInterval(preferences.tombstoneGraceHours * 3600)
        var remainingTombstones: [AppTombstone] = []
        var restoredFromTombstoneIDs: Set<String> = []

        // First, restore any returning app that has an active tombstone within grace window
        for tombstone in tombstones {
            if now.timeIntervalSince(tombstone.removedAt) > graceSeconds {
                continue
            }
            if lookup[tombstone.appID] != nil {
                restoreAppFromTombstone(tombstone)
                restoredFromTombstoneIDs.insert(tombstone.appID)
            } else if AppDiscoveryService.isExternalVolumeUnmounted(path: tombstone.lastKnownApp.bundleURL.path) {
                let unmountedApp = Self.makeUnmountedPlaceholder(from: tombstone.lastKnownApp)
                lookup[unmountedApp.id] = unmountedApp
                mergedApps.append(unmountedApp)
                remainingTombstones.append(tombstone)
            } else {
                remainingTombstones.append(tombstone)
            }
        }

        // Create tombstones for apps that existed in spaces/entries previously and just vanished
        let previousKnownByID = persistedKnownAppsByID.merging(appsByID) { _, current in current }
        for sIdx in spaces.indices {
            let space = spaces[sIdx]
            for (rootIdx, entry) in space.entries.enumerated() {
                switch entry {
                case .app(let appID):
                    if lookup[appID] == nil,
                       !remainingTombstones.contains(where: { $0.spaceID == space.id && $0.appID == appID }),
                       let prevApp = previousKnownByID[appID] {
                        let catIDs = customCategories.filter { $0.appIDs.contains(appID) }.map(\.id)
                        remainingTombstones.append(
                            AppTombstone(
                                appID: appID,
                                removedAt: now,
                                spaceID: space.id,
                                rootIndex: rootIdx,
                                parentFolderID: nil,
                                subfolderID: nil,
                                folderMemberIndex: nil,
                                wasFavorite: space.favoriteAppIDs.contains(appID),
                                customCategoryIDs: catIDs,
                                lastKnownApp: prevApp
                            )
                        )
                        if AppDiscoveryService.isExternalVolumeUnmounted(path: prevApp.bundleURL.path) {
                            let unmountedApp = Self.makeUnmountedPlaceholder(from: prevApp)
                            lookup[unmountedApp.id] = unmountedApp
                            mergedApps.append(unmountedApp)
                        }
                    }
                case .folder(let folder):
                    for (mIdx, appID) in folder.appIDs.enumerated() where lookup[appID] == nil {
                        if !remainingTombstones.contains(where: { $0.spaceID == space.id && $0.appID == appID }),
                           let prevApp = previousKnownByID[appID] {
                            let catIDs = customCategories.filter { $0.appIDs.contains(appID) }.map(\.id)
                            remainingTombstones.append(
                                AppTombstone(
                                    appID: appID,
                                    removedAt: now,
                                    spaceID: space.id,
                                    rootIndex: rootIdx,
                                    parentFolderID: folder.id,
                                    subfolderID: nil,
                                    folderMemberIndex: mIdx,
                                    wasFavorite: space.favoriteAppIDs.contains(appID),
                                    customCategoryIDs: catIDs,
                                    lastKnownApp: prevApp
                                )
                            )
                            if AppDiscoveryService.isExternalVolumeUnmounted(path: prevApp.bundleURL.path) {
                                let unmountedApp = Self.makeUnmountedPlaceholder(from: prevApp)
                                lookup[unmountedApp.id] = unmountedApp
                                mergedApps.append(unmountedApp)
                            }
                        }
                    }
                    for sub in folder.subfolders {
                        for (mIdx, appID) in sub.appIDs.enumerated() where lookup[appID] == nil {
                            if !remainingTombstones.contains(where: { $0.spaceID == space.id && $0.appID == appID }),
                               let prevApp = previousKnownByID[appID] {
                                let catIDs = customCategories.filter { $0.appIDs.contains(appID) }.map(\.id)
                                remainingTombstones.append(
                                    AppTombstone(
                                        appID: appID,
                                        removedAt: now,
                                        spaceID: space.id,
                                        rootIndex: rootIdx,
                                        parentFolderID: folder.id,
                                        subfolderID: sub.id,
                                        folderMemberIndex: mIdx,
                                        wasFavorite: space.favoriteAppIDs.contains(appID),
                                        customCategoryIDs: catIDs,
                                        lastKnownApp: prevApp
                                    )
                                )
                                if AppDiscoveryService.isExternalVolumeUnmounted(path: prevApp.bundleURL.path) {
                                    let unmountedApp = Self.makeUnmountedPlaceholder(from: prevApp)
                                    lookup[unmountedApp.id] = unmountedApp
                                    mergedApps.append(unmountedApp)
                                }
                            }
                        }
                    }
                case .smartFolder, .pinned:
                    break
                }
            }
        }

        tombstones = remainingTombstones
        allApps = mergedApps.sorted {
            displayName(for: $0).localizedCaseInsensitiveCompare(displayName(for: $1)) == .orderedAscending
        }
        appsByID = lookup
        var refreshedKnown = lookup
        for tombstone in remainingTombstones where refreshedKnown[tombstone.appID] == nil {
            refreshedKnown[tombstone.appID] = tombstone.lastKnownApp
        }
        persistedKnownAppsByID = refreshedKnown
        let validIDs = Set(lookup.keys)

        // Reconcile every Space's entries
        for sIdx in spaces.indices {
            var trackedIDs: Set<String> = []
            var updatedEntries: [LauncherEntry] = []

            for entry in spaces[sIdx].entries {
                switch entry {
                case .app(let appID):
                    if validIDs.contains(appID), trackedIDs.insert(appID).inserted {
                        updatedEntries.append(.app(appID))
                    }
                case .folder(var folder):
                    folder.appIDs = folder.appIDs.filter { validIDs.contains($0) && trackedIDs.insert($0).inserted }
                    var cleanSubs: [AppFolder] = []
                    for var sub in folder.subfolders {
                        sub.appIDs = sub.appIDs.filter { validIDs.contains($0) && trackedIDs.insert($0).inserted }
                        if !sub.appIDs.isEmpty {
                            cleanSubs.append(sub)
                        }
                    }
                    folder.subfolders = cleanSubs
                    if !folder.isEffectivelyEmpty {
                        updatedEntries.append(.folder(folder))
                    }
                case .smartFolder(let smart):
                    updatedEntries.append(.smartFolder(smart))
                case .pinned(let pinned):
                    updatedEntries.append(.pinned(pinned))
                }
            }

            let wasEmpty = updatedEntries.isEmpty
            let newApps = allApps.filter { !trackedIDs.contains($0.id) }

            if wasEmpty && !newApps.isEmpty {
                let ordered = Self.intuitivelyOrderedEntries(from: newApps) { displayName(for: $0) }
                updatedEntries = ordered
                for entry in ordered {
                    switch entry {
                    case .app(let appID):
                        trackedIDs.insert(appID)
                    case .folder(let folder):
                        trackedIDs.formUnion(folder.allNestedAppIDs)
                    case .smartFolder, .pinned:
                        break
                    }
                }
            } else {
                let sortedNew = newApps.sorted {
                    displayName(for: $0).localizedCaseInsensitiveCompare(displayName(for: $1)) == .orderedAscending
                }
                for app in sortedNew {
                    updatedEntries.append(.app(app.id))
                    trackedIDs.insert(app.id)
                }
            }

            spaces[sIdx].entries = updatedEntries
            spaces[sIdx].favoriteAppIDs = spaces[sIdx].favoriteAppIDs.intersection(validIDs)
        }

        loadActiveSpaceIntoRoot()

        if let openID = openFolderID, !entries.contains(where: { $0.folder?.id == openID }) {
            openFolderID = nil
            openSubfolderID = nil
        } else if let openSubID = openSubfolderID,
                  let parent = openFolder,
                  !parent.subfolders.contains(where: { $0.id == openSubID }) {
            openSubfolderID = nil
        }
        if let smartID = openSmartFolderID, !entries.contains(where: { $0.smartFolder?.id == smartID }) {
            openSmartFolderID = nil
        }

        for index in customCategories.indices {
            customCategories[index].appIDs = customCategories[index].appIDs.filter { validIDs.contains($0) }
        }
        selectedAppIDs = selectedAppIDs.intersection(validIDs)

        if !restoredFromTombstoneIDs.isEmpty {
            showTransientUndoToast("Restored \(restoredFromTombstoneIDs.count) updated app slot(s)")
        }

        scheduleSave()
    }

    private static func makeUnmountedPlaceholder(from app: AppItem) -> AppItem {
        AppItem(
            id: app.id,
            bundleIdentifier: app.bundleIdentifier,
            name: app.name,
            localizedName: app.localizedName,
            bundleURL: app.bundleURL,
            category: app.category,
            addedDate: app.addedDate,
            version: app.version,
            buildVersion: app.buildVersion,
            architecture: app.architecture,
            kind: app.kind,
            isSystemApp: app.isSystemApp,
            isUnmountedVolume: true,
            lastModified: app.lastModified
        )
    }

    private func restoreAppFromTombstone(_ tombstone: AppTombstone) {
        guard let spaceIdx = spaces.firstIndex(where: { $0.id == tombstone.spaceID }) else { return }

        // Skip if already present in target space
        let alreadyPresent = spaces[spaceIdx].entries.contains { entry in
            switch entry {
            case .app(let id): return id == tombstone.appID
            case .folder(let f): return f.allNestedAppIDs.contains(tombstone.appID)
            case .smartFolder, .pinned: return false
            }
        }
        guard !alreadyPresent else { return }

        if let parentID = tombstone.parentFolderID,
           let fIdx = spaces[spaceIdx].entries.firstIndex(where: { $0.folder?.id == parentID }),
           case .folder(var folder) = spaces[spaceIdx].entries[fIdx] {
            if let subID = tombstone.subfolderID,
               let subIdx = folder.subfolders.firstIndex(where: { $0.id == subID }) {
                let targetIdx = min(tombstone.folderMemberIndex ?? folder.subfolders[subIdx].appIDs.count, folder.subfolders[subIdx].appIDs.count)
                folder.subfolders[subIdx].appIDs.insert(tombstone.appID, at: targetIdx)
            } else {
                let targetIdx = min(tombstone.folderMemberIndex ?? folder.appIDs.count, folder.appIDs.count)
                folder.appIDs.insert(tombstone.appID, at: targetIdx)
            }
            spaces[spaceIdx].entries[fIdx] = .folder(folder)
        } else {
            let targetIdx = min(tombstone.rootIndex, spaces[spaceIdx].entries.count)
            spaces[spaceIdx].entries.insert(.app(tombstone.appID), at: targetIdx)
        }

        if tombstone.wasFavorite {
            spaces[spaceIdx].favoriteAppIDs.insert(tombstone.appID)
        }
        for catID in tombstone.customCategoryIDs {
            if let cIdx = customCategories.firstIndex(where: { $0.id == catID }),
               !customCategories[cIdx].appIDs.contains(tombstone.appID) {
                customCategories[cIdx].appIDs.append(tombstone.appID)
            }
        }
    }

    func purgeExpiredTombstones() {
        let grace = TimeInterval(preferences.tombstoneGraceHours * 3600)
        let now = Date()
        tombstones.removeAll { now.timeIntervalSince($0.removedAt) > grace }
        scheduleSave()
    }

    func clearAllTombstones() {
        tombstones.removeAll()
        scheduleSave()
    }

    // MARK: - Progressive Escape & Transient Reset

    func handleEscape() -> EscapeOutcome {
        if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            searchQuery = ""
            return .clearedSearch
        }

        if inspectingApp != nil || customizingApp != nil || customizingFolderID != nil || customizingSmartFolderID != nil
            || quickActionsApp != nil || pendingTrashApp != nil || showEmptyTrashConfirm
            || showPinItemSheet || showSmartFolderSheet || showWhatsNewSheet {
            inspectingApp = nil
            customizingApp = nil
            customizingFolderID = nil
            customizingSmartFolderID = nil
            quickActionsApp = nil
            pendingTrashApp = nil
            showEmptyTrashConfirm = false
            showPinItemSheet = false
            showSmartFolderSheet = false
            showWhatsNewSheet = false
            return .closedOverlay
        }

        if openSubfolderID != nil {
            openSubfolderID = nil
            return .closedOverlay
        }

        if openFolderID != nil || openSmartFolderID != nil {
            openFolderID = nil
            openSmartFolderID = nil
            return .closedOverlay
        }

        if isEditMode || !selectedAppIDs.isEmpty {
            isEditMode = false
            selectedAppIDs.removeAll()
            return .exitedEditMode
        }

        return .dismissLauncher
    }

    func resetTransientStateOnClose() {
        openFolderID = nil
        openSubfolderID = nil
        openSmartFolderID = nil
        inspectingApp = nil
        customizingApp = nil
        customizingFolderID = nil
        customizingSmartFolderID = nil
        quickActionsApp = nil
        pendingTrashApp = nil
        showEmptyTrashConfirm = false
        showPinItemSheet = false
        showSmartFolderSheet = false
        isEditMode = false
        selectedAppIDs.removeAll()
        isCommandKeyHeld = false

        if !preferences.rememberLastSearchAndCategory {
            searchQuery = ""
            selectedFilter = .smart(.all)
            currentPage = 0
            scrollResetToken = UUID()
        }
    }

    // MARK: - Search History & Live Grid Zoom

    func recordSearchQuery(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var history = preferences.recentSearchQueries
        history.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        history.insert(String(trimmed.prefix(100)), at: 0)
        if history.count > 15 {
            history = Array(history.prefix(15))
        }
        updatePreferences { $0.recentSearchQueries = history }
    }

    func recallPreviousSearchQuery() {
        if let latest = preferences.recentSearchQueries.first, searchQuery.isEmpty {
            searchQuery = latest
        }
    }

    func adjustLiveZoom(delta: Double?, reset: Bool = false) {
        let presetSize = MacOSLauncherPreset.forEra(preferences.appearance.glassEra).iconSize
        let nextSize: Double = reset ? presetSize : min(max(preferences.iconSize + (delta ?? 0), 44.0), 112.0)
        updatePreferences { prefs in
            prefs.appearance.iconSize = nextSize
        }
        zoomToastText = "Icon Size: \(Int(nextSize)) pt"
        zoomToastTask?.cancel()
        zoomToastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.zoomToastText = nil
        }
    }

    func toggleViewDisplayStyle() {
        updatePreferences { prefs in
            prefs.viewDisplayStyle = prefs.viewDisplayStyle == .grid ? .list : .grid
        }
    }

    func presentWhatsNewIfUpgraded() {
        guard preferences.hasCompletedOnboarding,
              let lastSeen = preferences.lastSeenWhatsNewVersion,
              lastSeen != Self.currentAppVersion else {
            return
        }
        showWhatsNewSheet = true
    }

    func markWhatsNewSeen() {
        showWhatsNewSheet = false
        updatePreferences { $0.lastSeenWhatsNewVersion = Self.currentAppVersion }
    }

    func trimIdleIconMemory() async {
        let evicted = await iconCacheService.trimMemoryCache()
        if evicted > 0 || lastMemoryTrimDate == nil {
            lastMemoryTrimDate = Date()
        }
    }

    // MARK: - Drag Rollback Snapshot

    func beginDragSnapshot() {
        if preDragEntriesSnapshot == nil {
            preDragEntriesSnapshot = entries
        }
    }

    func commitDragSnapshot() {
        if let before = preDragEntriesSnapshot, before != entries {
            pushUndoSnapshot(label: "Reorder Grid", entries: before)
        }
        preDragEntriesSnapshot = nil
        syncActiveSpaceBack()
        scheduleSave()
    }

    func rollbackDragSnapshot() {
        if let snapshot = preDragEntriesSnapshot {
            entries = snapshot
            preDragEntriesSnapshot = nil
            syncActiveSpaceBack()
        }
    }

    // MARK: - Folder & Layout Operations

    var openFolder: AppFolder? {
        guard let openFolderID else { return nil }
        for entry in entries {
            if case .folder(let folder) = entry, folder.id == openFolderID {
                return folder
            }
        }
        return nil
    }

    var openSubfolder: AppFolder? {
        guard let openSubfolderID, let parent = openFolder else { return nil }
        return parent.subfolders.first(where: { $0.id == openSubfolderID })
    }

    var openSmartFolder: SmartFolder? {
        guard let openSmartFolderID else { return nil }
        return entries.compactMap(\.smartFolder).first(where: { $0.id == openSmartFolderID })
    }

    func folderBreadcrumb(containingAppID appID: String) -> String? {
        for entry in entries {
            if case .folder(let folder) = entry {
                if folder.appIDs.contains(appID) {
                    return folder.name
                }
                for sub in folder.subfolders where sub.appIDs.contains(appID) {
                    return "\(folder.name) › \(sub.name)"
                }
            }
        }
        return nil
    }

    @discardableResult
    func createFolder(draggingAppID: String, ontoAppID targetAppID: String) -> AppFolder? {
        guard draggingAppID != targetAppID,
              appsByID[draggingAppID] != nil,
              appsByID[targetAppID] != nil,
              entries.contains(where: { $0.appID == targetAppID }) else {
            return nil
        }

        pushUndo(label: "Create Folder")
        removeAppReferenceEverywhere(draggingAppID)

        guard let targetIndex = entries.firstIndex(where: { $0.appID == targetAppID }) else {
            entries.append(.app(draggingAppID))
            syncActiveSpaceBack()
            scheduleSave()
            return nil
        }

        let targetApp = appsByID[targetAppID]
        let folderName = targetApp?.category.displayName ?? "New Folder"
        let folder = AppFolder(name: folderName, appIDs: [targetAppID, draggingAppID])
        entries[targetIndex] = .folder(folder)
        syncActiveSpaceBack()
        scheduleSave()
        return folder
    }

    @discardableResult
    func createNewFolder(name: String = "New Folder", appIDs: [String]) -> AppFolder? {
        let validAppIDs = appIDs.filter { appsByID[$0] != nil }
        guard !validAppIDs.isEmpty else { return nil }

        pushUndo(label: "Create Folder")
        let firstIndex = entries.firstIndex { entry in
            if let id = entry.appID { return validAppIDs.contains(id) }
            return false
        } ?? entries.count

        for id in validAppIDs {
            removeAppReferenceEverywhere(id)
        }

        let cleanName = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(StateValidator.maxTitleLength))
        let folder = AppFolder(name: cleanName.isEmpty ? "New Folder" : cleanName, appIDs: validAppIDs)
        let insertion = min(firstIndex, entries.count)
        entries.insert(.folder(folder), at: insertion)
        syncActiveSpaceBack()
        scheduleSave()
        return folder
    }

    func addApp(_ appID: String, toFolder folderID: UUID) {
        guard appsByID[appID] != nil else { return }

        if let existing = entries.first(where: { $0.folder?.id == folderID })?.folder,
           existing.appIDs.contains(appID) {
            return
        }

        pushUndo(label: "Move to Folder")
        removeAppReferenceEverywhere(appID)

        guard let idx = entries.firstIndex(where: { $0.folder?.id == folderID }),
              case .folder(var folder) = entries[idx] else {
            entries.append(.app(appID))
            syncActiveSpaceBack()
            scheduleSave()
            return
        }

        if !folder.appIDs.contains(appID) {
            folder.appIDs.append(appID)
        }
        entries[idx] = .folder(folder)
        syncActiveSpaceBack()
        scheduleSave()
    }

    func removeApp(_ appID: String, fromFolder folderID: UUID, insertAtRootIndex: Int? = nil) {
        guard let folderIdx = entries.firstIndex(where: { $0.folder?.id == folderID }),
              case .folder(var folder) = entries[folderIdx],
              let memberIdx = folder.appIDs.firstIndex(of: appID) else {
            return
        }

        pushUndo(label: "Remove from Folder")
        folder.appIDs.remove(at: memberIdx)

        let insertionIndex: Int
        if folder.isEffectivelyEmpty {
            entries.remove(at: folderIdx)
            if openFolderID == folderID {
                openFolderID = nil
                openSubfolderID = nil
            }
            insertionIndex = min(insertAtRootIndex ?? folderIdx, entries.count)
        } else {
            entries[folderIdx] = .folder(folder)
            insertionIndex = min(insertAtRootIndex ?? (folderIdx + 1), entries.count)
        }

        if !entries.contains(where: { $0.appID == appID }) {
            entries.insert(.app(appID), at: insertionIndex)
        }
        syncActiveSpaceBack()
        scheduleSave()
    }

    func renameFolder(_ folderID: UUID, to newName: String) {
        let trimmed = String(newName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(StateValidator.maxTitleLength))
        guard !trimmed.isEmpty,
              let idx = entries.firstIndex(where: { $0.folder?.id == folderID }),
              case .folder(var folder) = entries[idx],
              folder.name != trimmed else {
            return
        }
        pushUndo(label: "Rename Folder")
        folder.name = trimmed
        entries[idx] = .folder(folder)
        syncActiveSpaceBack()
        scheduleSave()
    }

    func updateFolderAppearance(
        id folderID: UUID,
        tintColor: CodableColor?,
        previewStyle: FolderPreviewStyle,
        badgeSymbol: String?
    ) {
        guard let idx = entries.firstIndex(where: { $0.folder?.id == folderID }),
              case .folder(var folder) = entries[idx] else {
            return
        }
        folder.tintColor = tintColor?.clamped()
        folder.previewStyle = previewStyle
        folder.badgeSymbol = (badgeSymbol?.isEmpty == false) ? badgeSymbol : nil
        entries[idx] = .folder(folder)
        syncActiveSpaceBack()
        scheduleSave()
    }

    func sortFolderAlphabetically(id folderID: UUID) {
        if let idx = entries.firstIndex(where: { $0.folder?.id == folderID }),
           case .folder(var folder) = entries[idx] {
            pushUndo(label: "Sort Folder A–Z")
            folder.appIDs.sort { lhs, rhs in
                let lName = appsByID[lhs].map { displayName(for: $0) } ?? lhs
                let rName = appsByID[rhs].map { displayName(for: $0) } ?? rhs
                return lName.localizedCaseInsensitiveCompare(rName) == .orderedAscending
            }
            entries[idx] = .folder(folder)
            syncActiveSpaceBack()
            scheduleSave()
            return
        }

        for pIdx in entries.indices {
            guard case .folder(var parent) = entries[pIdx],
                  let sIdx = parent.subfolders.firstIndex(where: { $0.id == folderID }) else {
                continue
            }
            pushUndo(label: "Sort Subfolder A–Z")
            parent.subfolders[sIdx].appIDs.sort { lhs, rhs in
                let lName = appsByID[lhs].map { displayName(for: $0) } ?? lhs
                let rName = appsByID[rhs].map { displayName(for: $0) } ?? rhs
                return lName.localizedCaseInsensitiveCompare(rName) == .orderedAscending
            }
            entries[pIdx] = .folder(parent)
            syncActiveSpaceBack()
            scheduleSave()
            return
        }
    }

    func dissolveFolder(_ folderID: UUID) {
        guard let idx = entries.firstIndex(where: { $0.folder?.id == folderID }),
              case .folder(let folder) = entries[idx] else {
            return
        }
        pushUndo(label: "Dissolve Folder")
        let allAppsToPromote = folder.allNestedAppIDs.map { LauncherEntry.app($0) }
        entries.replaceSubrange(idx...idx, with: allAppsToPromote)
        if openFolderID == folderID {
            openFolderID = nil
            openSubfolderID = nil
        }
        syncActiveSpaceBack()
        scheduleSave()
    }

    func moveEntry(fromID sourceID: String, toID destinationID: String) {
        guard sourceID != destinationID,
              let fromIndex = entries.firstIndex(where: { $0.id == sourceID }),
              let toIndex = entries.firstIndex(where: { $0.id == destinationID }) else {
            return
        }
        let item = entries.remove(at: fromIndex)
        entries.insert(item, at: toIndex)
        syncActiveSpaceBack()
        scheduleSave()
    }

    /// Zero-disk-churn in-memory reorder used during 120Hz active drags; `commitDragSnapshot()` persists once on drop.
    func moveEntryDuringDrag(fromID sourceID: String, toIndex destinationIndex: Int) {
        guard let fromIndex = entries.firstIndex(where: { $0.id == sourceID }) else { return }
        let clampedTarget = min(max(0, destinationIndex), max(0, entries.count - 1))
        guard fromIndex != clampedTarget else { return }
        let item = entries.remove(at: fromIndex)
        entries.insert(item, at: clampedTarget)
    }

    func moveAppInFolder(folderID: UUID, fromAppID: String, toAppID: String) {
        guard fromAppID != toAppID,
              let folderIdx = entries.firstIndex(where: { $0.folder?.id == folderID }),
              case .folder(var folder) = entries[folderIdx],
              let fromIdx = folder.appIDs.firstIndex(of: fromAppID),
              let toIdx = folder.appIDs.firstIndex(of: toAppID) else {
            return
        }
        let moved = folder.appIDs.remove(at: fromIdx)
        folder.appIDs.insert(moved, at: toIdx)
        entries[folderIdx] = .folder(folder)
        syncActiveSpaceBack()
        scheduleSave()
    }

    /// Zero-disk-churn in-folder reorder during drag; `commitDragSnapshot()` persists on drop.
    func moveAppInFolderDuringDrag(folderID: UUID, fromAppID: String, toAppID: String) {
        guard fromAppID != toAppID,
              let folderIdx = entries.firstIndex(where: { $0.folder?.id == folderID }),
              case .folder(var folder) = entries[folderIdx],
              let fromIdx = folder.appIDs.firstIndex(of: fromAppID),
              let toIdx = folder.appIDs.firstIndex(of: toAppID) else {
            return
        }
        let moved = folder.appIDs.remove(at: fromIdx)
        folder.appIDs.insert(moved, at: toIdx)
        entries[folderIdx] = .folder(folder)
    }

    func removeAppReferenceEverywhere(_ appID: String) {
        var newEntries: [LauncherEntry] = []
        newEntries.reserveCapacity(entries.count)

        for entry in entries {
            switch entry {
            case .app(let id):
                if id != appID {
                    newEntries.append(.app(id))
                }
            case .folder(var folder):
                folder.appIDs.removeAll { $0 == appID }
                var updatedSubs: [AppFolder] = []
                for var sub in folder.subfolders {
                    sub.appIDs.removeAll { $0 == appID }
                    if !sub.appIDs.isEmpty {
                        updatedSubs.append(sub)
                    } else if openSubfolderID == sub.id {
                        openSubfolderID = nil
                    }
                }
                folder.subfolders = updatedSubs

                if folder.isEffectivelyEmpty {
                    if openFolderID == folder.id {
                        openFolderID = nil
                        openSubfolderID = nil
                    }
                } else {
                    newEntries.append(.folder(folder))
                }
            case .smartFolder(let smart):
                newEntries.append(.smartFolder(smart))
            case .pinned(let pinned):
                newEntries.append(.pinned(pinned))
            }
        }
        entries = newEntries
    }

    // MARK: - Multi-Select Batch Operations

    func toggleMultiSelect(appID: String) {
        if selectedAppIDs.contains(appID) {
            selectedAppIDs.remove(appID)
        } else {
            selectedAppIDs.insert(appID)
        }
    }

    @discardableResult
    func createFolderFromSelectedApps(name: String = "New Folder") -> AppFolder? {
        let ids = Array(selectedAppIDs).sorted { lhs, rhs in
            let lName = appsByID[lhs].map { displayName(for: $0) } ?? lhs
            let rName = appsByID[rhs].map { displayName(for: $0) } ?? rhs
            return lName.localizedCaseInsensitiveCompare(rName) == .orderedAscending
        }
        guard let folder = createNewFolder(name: name, appIDs: ids) else { return nil }
        isEditMode = false
        selectedAppIDs.removeAll()
        return folder
    }

    func assignSelectedApps(toCustomCategory categoryID: UUID) {
        guard let idx = customCategories.firstIndex(where: { $0.id == categoryID }) else { return }
        pushUndo(label: "Assign Category")
        for appID in selectedAppIDs where !customCategories[idx].appIDs.contains(appID) {
            customCategories[idx].appIDs.append(appID)
        }
        isEditMode = false
        selectedAppIDs.removeAll()
        scheduleSave()
    }

    func favoriteSelectedApps() {
        pushUndo(label: "Pin Favorites")
        favoriteAppIDs.formUnion(selectedAppIDs)
        syncActiveSpaceBack()
        isEditMode = false
        selectedAppIDs.removeAll()
        scheduleSave()
    }

    func hideSelectedApps() {
        pushUndo(label: "Hide Apps")
        hiddenAppIDs.formUnion(selectedAppIDs)
        syncActiveSpaceBack()
        isEditMode = false
        selectedAppIDs.removeAll()
        scheduleSave()
    }

    // MARK: - Non-Destructive Per-App Customizations

    func displayName(for app: AppItem) -> String {
        if let custom = appCustomizations[app.id]?.customDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        return app.displayTitle
    }

    func aliases(for app: AppItem) -> [String] {
        appCustomizations[app.id]?.aliases ?? []
    }

    func customIcon(for app: AppItem) -> CustomIconOverride? {
        appCustomizations[app.id]?.customIcon
    }

    func updateCustomization(for appID: String, displayName: String?, aliases: [String]) {
        var custom = appCustomizations[appID] ?? AppCustomization()
        let cleanName = String((displayName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(StateValidator.maxTitleLength))
        custom.customDisplayName = cleanName.isEmpty ? nil : cleanName
        custom.aliases = Array(
            aliases
                .map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(StateValidator.maxTitleLength)) }
                .filter { !$0.isEmpty }
                .prefix(StateValidator.maxAliasCount)
        )
        if custom.isEmpty {
            appCustomizations.removeValue(forKey: appID)
        } else {
            appCustomizations[appID] = custom
        }
        scheduleSave()
    }

    func setCustomIcon(_ overrideIcon: CustomIconOverride?, for appID: String) {
        var custom = appCustomizations[appID] ?? AppCustomization()
        if case .imageFile(let oldFilename, _) = custom.customIcon {
            let service = iconCacheService
            Task { await service.removeCustomIcon(filename: oldFilename) }
        }
        custom.customIcon = overrideIcon
        if custom.isEmpty {
            appCustomizations.removeValue(forKey: appID)
        } else {
            appCustomizations[appID] = custom
        }
        scheduleSave()
    }

    func resetCustomization(for appID: String) {
        if case .imageFile(let oldFilename, _) = appCustomizations[appID]?.customIcon {
            let service = iconCacheService
            Task { await service.removeCustomIcon(filename: oldFilename) }
        }
        appCustomizations.removeValue(forKey: appID)
        scheduleSave()
    }

    // MARK: - Hide / Favorites / Categories

    func isAppHidden(_ appID: String) -> Bool {
        hiddenAppIDs.contains(appID)
    }

    func toggleHide(appID: String) {
        pushUndo(label: hiddenAppIDs.contains(appID) ? "Unhide App" : "Hide App")
        if hiddenAppIDs.contains(appID) {
            hiddenAppIDs.remove(appID)
        } else {
            hiddenAppIDs.insert(appID)
        }
        syncActiveSpaceBack()
        scheduleSave()
    }

    func hideApps(_ appIDs: [String]) {
        pushUndo(label: "Hide Apps")
        hiddenAppIDs.formUnion(appIDs)
        syncActiveSpaceBack()
        scheduleSave()
    }

    func unhide(appID: String) {
        pushUndo(label: "Unhide App")
        hiddenAppIDs.remove(appID)
        syncActiveSpaceBack()
        scheduleSave()
    }

    func unhideAll() {
        pushUndo(label: "Unhide All")
        hiddenAppIDs.removeAll()
        syncActiveSpaceBack()
        scheduleSave()
    }

    func togglePeekHiddenApps() {
        peekHiddenApps.toggle()
    }

    func isFavorite(_ appID: String) -> Bool {
        favoriteAppIDs.contains(appID)
    }

    func toggleFavorite(appID: String) {
        pushUndo(label: favoriteAppIDs.contains(appID) ? "Unpin Favorite" : "Pin Favorite")
        if favoriteAppIDs.contains(appID) {
            favoriteAppIDs.remove(appID)
        } else {
            favoriteAppIDs.insert(appID)
        }
        syncActiveSpaceBack()
        scheduleSave()
    }

    func favoriteAppsList() -> [AppItem] {
        favoriteAppIDs
            .compactMap { appsByID[$0] }
            .filter { peekHiddenApps || !hiddenAppIDs.contains($0.id) }
            .sorted { displayName(for: $0).localizedCaseInsensitiveCompare(displayName(for: $1)) == .orderedAscending }
    }

    func recentAppsList(limit: Int = 6) -> [AppItem] {
        let visibleApps = allApps.filter { peekHiddenApps || !hiddenAppIDs.contains($0.id) }
        let sorted = visibleApps
            .filter { usageStats[$0.id]?.lastLaunchedAt != nil }
            .sorted { lhs, rhs in
                let d1 = usageStats[lhs.id]?.lastLaunchedAt ?? .distantPast
                let d2 = usageStats[rhs.id]?.lastLaunchedAt ?? .distantPast
                if d1 != d2 { return d1 > d2 }
                return displayName(for: lhs).localizedCaseInsensitiveCompare(displayName(for: rhs)) == .orderedAscending
            }
        return Array(sorted.prefix(max(0, limit)))
    }

    func quickAccessApps(limit: Int = 10) -> [AppItem] {
        guard limit > 0 else { return [] }
        let visibleApps = allApps.filter { peekHiddenApps || !hiddenAppIDs.contains($0.id) }

        switch preferences.appearance.quickAccessMode {
        case .favorites:
            return Array(favoriteAppsList().prefix(limit))

        case .recentlyUsed:
            return recentAppsList(limit: limit)

        case .mostUsed:
            let sorted = visibleApps
                .filter { (usageStats[$0.id]?.launchCount ?? 0) > 0 }
                .sorted { lhs, rhs in
                    let c1 = usageStats[lhs.id]?.launchCount ?? 0
                    let c2 = usageStats[rhs.id]?.launchCount ?? 0
                    if c1 != c2 { return c1 > c2 }
                    return displayName(for: lhs).localizedCaseInsensitiveCompare(displayName(for: rhs)) == .orderedAscending
                }
            return Array(sorted.prefix(limit))

        case .recentlyInstalled:
            let sorted = visibleApps.sorted { lhs, rhs in
                if lhs.addedDate != rhs.addedDate { return lhs.addedDate > rhs.addedDate }
                return displayName(for: lhs).localizedCaseInsensitiveCompare(displayName(for: rhs)) == .orderedAscending
            }
            return Array(sorted.prefix(limit))

        case .smartMix:
            var combined: [AppItem] = []
            var seen: Set<String> = []
            func appendUnique(_ list: [AppItem]) {
                for app in list where combined.count < limit {
                    if seen.insert(app.id).inserted {
                        combined.append(app)
                    }
                }
            }

            appendUnique(favoriteAppsList())
            appendUnique(recentAppsList(limit: limit))

            let mostUsed = visibleApps
                .filter { (usageStats[$0.id]?.launchCount ?? 0) > 0 }
                .sorted { (usageStats[$0.id]?.launchCount ?? 0) > (usageStats[$1.id]?.launchCount ?? 0) }
            appendUnique(mostUsed)

            let recentInstalled = visibleApps.sorted { $0.addedDate > $1.addedDate }
            appendUnique(recentInstalled)
            return combined
        }
    }

    func setDisplayPresentationModeOverride(_ mode: PresentationMode?, forDisplayKey key: String) {
        updatePreferences { prefs in
            var profile = prefs.displayProfiles[key] ?? DisplayLayoutProfile()
            profile.presentationModeOverride = mode
            if profile.floatingRect == nil && profile.gridColumns == nil && profile.presentationModeOverride == nil {
                prefs.displayProfiles.removeValue(forKey: key)
            } else {
                prefs.displayProfiles[key] = profile
            }
        }
    }

    @discardableResult
    func createCustomCategory(name: String, symbolName: String = "tag") -> CustomCategory? {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(StateValidator.maxTitleLength))
        guard !trimmed.isEmpty else { return nil }
        let category = CustomCategory(name: trimmed, symbolName: symbolName)
        customCategories.append(category)
        categoryOrder.append(FilterSelection.custom(category.id).storageKey)
        scheduleSave()
        return category
    }

    func renameCustomCategory(id: UUID, to newName: String) {
        let trimmed = String(newName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(StateValidator.maxTitleLength))
        guard !trimmed.isEmpty,
              let idx = customCategories.firstIndex(where: { $0.id == id }) else {
            return
        }
        customCategories[idx].name = trimmed
        scheduleSave()
    }

    func deleteCustomCategory(id: UUID) {
        customCategories.removeAll { $0.id == id }
        let key = FilterSelection.custom(id).storageKey
        categoryOrder.removeAll { $0 == key }
        if case .custom(let activeID) = selectedFilter, activeID == id {
            selectedFilter = .smart(.all)
        }
        scheduleSave()
    }

    func toggleApp(_ appID: String, inCustomCategory categoryID: UUID) {
        guard let idx = customCategories.firstIndex(where: { $0.id == categoryID }) else { return }
        if let existing = customCategories[idx].appIDs.firstIndex(of: appID) {
            customCategories[idx].appIDs.remove(at: existing)
        } else {
            customCategories[idx].appIDs.append(appID)
        }
        scheduleSave()
    }

    func app(_ appID: String, isInCustomCategory categoryID: UUID) -> Bool {
        customCategories.first(where: { $0.id == categoryID })?.appIDs.contains(appID) ?? false
    }

    // MARK: - Ordered Categories & Empty Auto-Hide

    func orderedFilters(runningBundleIDs: Set<String>) -> [FilterSelection] {
        var nonEmptyBuiltIns: [FilterSelection] = []
        for cat in availableBuiltInCategories() {
            nonEmptyBuiltIns.append(.builtIn(cat))
        }

        let visibleIDs = Set(
            allApps
                .filter { peekHiddenApps || !hiddenAppIDs.contains($0.id) }
                .map(\.id)
        )

        var activeSmart: [FilterSelection] = [.smart(.all)]
        if !favoriteAppIDs.intersection(visibleIDs).isEmpty {
            activeSmart.append(.smart(.favorites))
        }
        if allApps.contains(where: { runningBundleIDs.contains($0.bundleIdentifier) && visibleIDs.contains($0.id) }) {
            activeSmart.append(.smart(.running))
        }
        if usageStats.contains(where: { $0.value.lastLaunchedAt != nil && visibleIDs.contains($0.key) }) {
            activeSmart.append(.smart(.recent))
        }
        if allApps.contains(where: { isRecentlyInstalled($0) && visibleIDs.contains($0.id) }) {
            activeSmart.append(.smart(.recentlyInstalled))
        }

        let nonEmptyCustom: [FilterSelection] = customCategories
            .filter { cat in cat.appIDs.contains(where: { visibleIDs.contains($0) }) }
            .map { .custom($0.id) }

        let allAvailable = activeSmart + nonEmptyBuiltIns + nonEmptyCustom
        guard !categoryOrder.isEmpty else {
            return allAvailable
        }

        let orderIndex = Dictionary(uniqueKeysWithValues: categoryOrder.enumerated().map { ($0.element, $0.offset) })
        let fallbackBase = categoryOrder.count
        return allAvailable.enumerated().sorted { lhs, rhs in
            let lRank = orderIndex[lhs.element.storageKey] ?? (fallbackBase + lhs.offset)
            let rRank = orderIndex[rhs.element.storageKey] ?? (fallbackBase + rhs.offset)
            return lRank < rRank
        }.map(\.element)
    }

    func moveCategoryFilter(fromKey sourceKey: String, toKey destKey: String, runningBundleIDs: Set<String>) {
        guard sourceKey != destKey else { return }
        var current = orderedFilters(runningBundleIDs: runningBundleIDs).map(\.storageKey)
        for existing in categoryOrder where !current.contains(existing) {
            current.append(existing)
        }
        guard let fromIdx = current.firstIndex(of: sourceKey),
              let toIdx = current.firstIndex(of: destKey) else {
            return
        }
        let moved = current.remove(at: fromIdx)
        current.insert(moved, at: toIdx)
        categoryOrder = current
        scheduleSave()
    }

    // MARK: - Theme Profiles

    var allThemeProfiles: [ThemeProfile] {
        ThemeProfile.builtInPresets + themeProfiles
    }

    func applyThemeProfile(_ profile: ThemeProfile) {
        updatePreferences { prefs in
            prefs.appearance = StateValidator.sanitizeAppearance(profile.appearance)
            prefs.activeThemeProfileID = profile.id
        }
    }

    @discardableResult
    func saveCurrentAsThemeProfile(name: String) -> ThemeProfile? {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(StateValidator.maxTitleLength))
        guard !trimmed.isEmpty, themeProfiles.count < StateValidator.maxThemeProfiles else { return nil }
        let profile = ThemeProfile(
            name: trimmed,
            isBuiltIn: false,
            appearance: StateValidator.sanitizeAppearance(preferences.appearance)
        )
        themeProfiles.append(profile)
        updatePreferences { $0.activeThemeProfileID = profile.id }
        scheduleSave()
        return profile
    }

    func renameThemeProfile(id: UUID, to newName: String) {
        let trimmed = String(newName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(StateValidator.maxTitleLength))
        guard !trimmed.isEmpty,
              let idx = themeProfiles.firstIndex(where: { $0.id == id && !$0.isBuiltIn }) else {
            return
        }
        themeProfiles[idx].name = trimmed
        scheduleSave()
    }

    @discardableResult
    func duplicateThemeProfile(_ profile: ThemeProfile) -> ThemeProfile? {
        guard themeProfiles.count < StateValidator.maxThemeProfiles else { return nil }
        let copy = ThemeProfile(
            name: String("\(profile.name) Copy".prefix(StateValidator.maxTitleLength)),
            isBuiltIn: false,
            appearance: profile.appearance
        )
        themeProfiles.append(copy)
        scheduleSave()
        return copy
    }

    func deleteThemeProfile(id: UUID) {
        themeProfiles.removeAll { $0.id == id && !$0.isBuiltIn }
        if preferences.activeThemeProfileID == id {
            updatePreferences { $0.activeThemeProfileID = nil }
        }
        scheduleSave()
    }

    // MARK: - Usage Tracking, Drop History, New App Badges & Filtering

    func recordLaunch(appID: String) {
        var record = usageStats[appID] ?? AppUsageRecord()
        record.launchCount += 1
        record.lastLaunchedAt = Date()
        usageStats[appID] = record
        scheduleSave()
    }

    func recordDroppedFiles(_ urls: [URL], forAppID appID: String) {
        let validPaths = urls.filter(\.isFileURL).map { $0.standardizedFileURL.path }
        guard !validPaths.isEmpty else { return }
        var existing = recentDroppedFiles[appID] ?? []
        for path in validPaths {
            existing.removeAll { $0 == path }
            existing.insert(path, at: 0)
        }
        recentDroppedFiles[appID] = Array(existing.prefix(8))
        scheduleSave()
    }

    func recentFiles(forAppID appID: String) -> [URL] {
        (recentDroppedFiles[appID] ?? [])
            .filter { FileManager.default.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }

    func isRecentlyInstalled(_ app: AppItem, referenceDate: Date = Date()) -> Bool {
        let sevenDays: TimeInterval = 7 * 24 * 60 * 60
        return referenceDate.timeIntervalSince(app.addedDate) <= sevenDays
    }

    func isNewApp(_ app: AppItem, referenceDate: Date = Date()) -> Bool {
        guard preferences.appearance.showNewAppBadges else { return false }
        let launchCount = usageStats[app.id]?.launchCount ?? 0
        return launchCount == 0 && isRecentlyInstalled(app, referenceDate: referenceDate)
    }

    func visibleApps(for folder: AppFolder) -> [AppItem] {
        folder.appIDs.compactMap { appID in
            guard peekHiddenApps || !hiddenAppIDs.contains(appID) else { return nil }
            return appsByID[appID]
        }
    }

    func availableBuiltInCategories() -> [BuiltInCategory] {
        let present = Set(
            allApps
                .filter { peekHiddenApps || !hiddenAppIDs.contains($0.id) }
                .map(\.category)
        )
        return BuiltInCategory.allCases.filter { present.contains($0) }
    }

    func hiddenAppsList() -> [AppItem] {
        hiddenAppIDs
            .compactMap { appsByID[$0] }
            .sorted { displayName(for: $0).localizedCaseInsensitiveCompare(displayName(for: $1)) == .orderedAscending }
    }

    func suggestedClutterApps() -> [AppItem] {
        ClutterSuggestionEngine.suggestClutterApps(from: allApps, alreadyHidden: hiddenAppIDs)
    }

    func unifiedSearchResults(runningBundleIDs: Set<String> = []) -> [FuzzySearchEngine.SearchResultItem] {
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return [] }

        var customNamesByApp: [String: [String]] = [:]
        for category in customCategories {
            for appID in category.appIDs {
                customNamesByApp[appID, default: []].append(category.name)
            }
        }

        var breadcrumbByApp: [String: String] = [:]
        var pinnedList: [PinnedItem] = []
        for entry in entries {
            switch entry {
            case .folder(let folder):
                for appID in folder.appIDs {
                    breadcrumbByApp[appID] = folder.name
                }
                for sub in folder.subfolders {
                    for appID in sub.appIDs {
                        breadcrumbByApp[appID] = "\(folder.name) › \(sub.name)"
                    }
                }
            case .pinned(let pinned):
                pinnedList.append(pinned)
            case .app, .smartFolder:
                break
            }
        }

        return searchEngine.searchAll(
            apps: allApps,
            hiddenAppIDs: hiddenAppIDs,
            runningBundleIDs: runningBundleIDs,
            pinnedItems: pinnedList,
            query: trimmedQuery,
            usageStats: usageStats,
            customCategoryNamesByAppID: customNamesByApp,
            customizationsByAppID: appCustomizations,
            folderBreadcrumbByAppID: breadcrumbByApp,
            peekHidden: peekHiddenApps || preferences.includeHiddenAppsInSearch,
            includeSystemSettings: preferences.includeSystemSettingsInSearch,
            includeQuickCommands: preferences.includeQuickCommandsInSearch
        )
    }

    func filteredEntries(runningBundleIDs: Set<String> = []) -> [LauncherEntry] {
        let isHiddenExcluded = !peekHiddenApps
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        if !trimmedQuery.isEmpty {
            return unifiedSearchResults(runningBundleIDs: runningBundleIDs).compactMap { item in
                switch item {
                case .app(let appID, _, _): return .app(appID)
                case .pinned(let pinned, _): return .pinned(pinned)
                case .settingsPane, .quickCommand: return nil
                }
            }
        }

        if case .smart(.all) = selectedFilter {
            var visible: [LauncherEntry] = []
            visible.reserveCapacity(entries.count)
            for entry in entries {
                switch entry {
                case .app(let appID):
                    guard appsByID[appID] != nil else { continue }
                    if isHiddenExcluded && hiddenAppIDs.contains(appID) { continue }
                    visible.append(.app(appID))
                case .folder(var folder):
                    folder.appIDs = folder.appIDs.filter {
                        appsByID[$0] != nil && (!isHiddenExcluded || !hiddenAppIDs.contains($0))
                    }
                    folder.subfolders = folder.subfolders.compactMap { sub in
                        var copy = sub
                        copy.appIDs = sub.appIDs.filter {
                            appsByID[$0] != nil && (!isHiddenExcluded || !hiddenAppIDs.contains($0))
                        }
                        return copy.appIDs.isEmpty ? nil : copy
                    }
                    if !folder.isEffectivelyEmpty {
                        visible.append(.folder(folder))
                    }
                case .smartFolder(let smart):
                    visible.append(.smartFolder(smart))
                case .pinned(let pinned):
                    visible.append(.pinned(pinned))
                }
            }
            return sortEntries(visible, order: preferences.sortOrder)
        }

        let baseApps: [AppItem]
        switch selectedFilter {
        case .smart(.all):
            baseApps = allApps.filter { !isHiddenExcluded || !hiddenAppIDs.contains($0.id) }
        case .smart(.favorites):
            baseApps = allApps.filter {
                favoriteAppIDs.contains($0.id) && (!isHiddenExcluded || !hiddenAppIDs.contains($0.id))
            }
        case .smart(.running):
            baseApps = allApps.filter {
                runningBundleIDs.contains($0.bundleIdentifier) && (!isHiddenExcluded || !hiddenAppIDs.contains($0.id))
            }
        case .smart(.recent):
            baseApps = allApps
                .filter {
                    usageStats[$0.id]?.lastLaunchedAt != nil
                        && (!isHiddenExcluded || !hiddenAppIDs.contains($0.id))
                }
                .sorted { lhs, rhs in
                    let lDate = usageStats[lhs.id]?.lastLaunchedAt ?? .distantPast
                    let rDate = usageStats[rhs.id]?.lastLaunchedAt ?? .distantPast
                    if lDate != rDate { return lDate > rDate }
                    return displayName(for: lhs).localizedCaseInsensitiveCompare(displayName(for: rhs)) == .orderedAscending
                }
            return baseApps.map { .app($0.id) }
        case .smart(.recentlyInstalled):
            baseApps = allApps
                .filter {
                    isRecentlyInstalled($0) && (!isHiddenExcluded || !hiddenAppIDs.contains($0.id))
                }
                .sorted { lhs, rhs in
                    if lhs.addedDate != rhs.addedDate { return lhs.addedDate > rhs.addedDate }
                    return displayName(for: lhs).localizedCaseInsensitiveCompare(displayName(for: rhs)) == .orderedAscending
                }
            return baseApps.map { .app($0.id) }
        case .builtIn(let category):
            baseApps = allApps.filter {
                $0.category == category && (!isHiddenExcluded || !hiddenAppIDs.contains($0.id))
            }
        case .custom(let customID):
            let ids = Set(customCategories.first(where: { $0.id == customID })?.appIDs ?? [])
            baseApps = allApps.filter {
                ids.contains($0.id) && (!isHiddenExcluded || !hiddenAppIDs.contains($0.id))
            }
        }

        let sortedApps = sortApps(baseApps, order: preferences.sortOrder)
        return sortedApps.map { .app($0.id) }
    }

    private func sortTitle(for entry: LauncherEntry) -> String {
        switch entry {
        case .app(let id):
            if let app = appsByID[id] { return displayName(for: app) }
            return id
        case .folder(let folder):
            return folder.name
        case .smartFolder(let smart):
            return smart.name
        case .pinned(let pinned):
            return pinned.title
        }
    }

    private func entryLaunchCount(for entry: LauncherEntry) -> Int {
        switch entry {
        case .app(let id):
            return usageStats[id]?.launchCount ?? 0
        case .folder(let folder):
            return folder.allNestedAppIDs.reduce(0) { $0 + (usageStats[$1]?.launchCount ?? 0) }
        case .smartFolder, .pinned:
            return 0
        }
    }

    private func entryAddedDate(for entry: LauncherEntry) -> Date {
        switch entry {
        case .app(let id):
            return appsByID[id]?.addedDate ?? .distantPast
        case .folder(let folder):
            return folder.allNestedAppIDs
                .compactMap { appsByID[$0]?.addedDate }
                .max() ?? .distantPast
        case .smartFolder, .pinned:
            return .distantPast
        }
    }

    private func sortEntries(_ list: [LauncherEntry], order: SortOrder) -> [LauncherEntry] {
        switch order {
        case .custom:
            return list
        case .alphabetical:
            return list.sorted {
                sortTitle(for: $0).localizedCaseInsensitiveCompare(sortTitle(for: $1)) == .orderedAscending
            }
        case .mostUsed:
            return list.sorted { lhs, rhs in
                let lCount = entryLaunchCount(for: lhs)
                let rCount = entryLaunchCount(for: rhs)
                if lCount != rCount { return lCount > rCount }
                return sortTitle(for: lhs).localizedCaseInsensitiveCompare(sortTitle(for: rhs)) == .orderedAscending
            }
        case .recentlyAdded:
            return list.sorted { lhs, rhs in
                let lDate = entryAddedDate(for: lhs)
                let rDate = entryAddedDate(for: rhs)
                if lDate != rDate { return lDate > rDate }
                return sortTitle(for: lhs).localizedCaseInsensitiveCompare(sortTitle(for: rhs)) == .orderedAscending
            }
        }
    }

    private func sortApps(_ apps: [AppItem], order: SortOrder) -> [AppItem] {
        switch order {
        case .custom:
            var orderMap: [String: Int] = [:]
            var idx = 0
            for entry in entries {
                switch entry {
                case .app(let id):
                    orderMap[id] = idx
                    idx += 1
                case .folder(let folder):
                    for id in folder.allNestedAppIDs {
                        orderMap[id] = idx
                        idx += 1
                    }
                case .smartFolder, .pinned:
                    break
                }
            }
            return apps.sorted {
                let l = orderMap[$0.id] ?? Int.max
                let r = orderMap[$1.id] ?? Int.max
                if l != r { return l < r }
                return displayName(for: $0).localizedCaseInsensitiveCompare(displayName(for: $1)) == .orderedAscending
            }
        case .alphabetical:
            return apps.sorted {
                displayName(for: $0).localizedCaseInsensitiveCompare(displayName(for: $1)) == .orderedAscending
            }
        case .mostUsed:
            return apps.sorted { lhs, rhs in
                let lCount = usageStats[lhs.id]?.launchCount ?? 0
                let rCount = usageStats[rhs.id]?.launchCount ?? 0
                if lCount != rCount { return lCount > rCount }
                return displayName(for: lhs).localizedCaseInsensitiveCompare(displayName(for: rhs)) == .orderedAscending
            }
        case .recentlyAdded:
            return apps.sorted { lhs, rhs in
                if lhs.addedDate != rhs.addedDate { return lhs.addedDate > rhs.addedDate }
                return displayName(for: lhs).localizedCaseInsensitiveCompare(displayName(for: rhs)) == .orderedAscending
            }
        }
    }

    // MARK: - Preferences & Scan Directories

    func updatePreferences(_ mutate: (inout GlassPadPreferences) -> Void) {
        let oldPrefs = preferences
        mutate(&preferences)
        preferences.appearance = StateValidator.sanitizeAppearance(preferences.appearance)
        if preferences != oldPrefs {
            onPreferencesChanged?(preferences)
            if preferences.customScanDirectories != oldPrefs.customScanDirectories {
                onScanDirectoriesChanged?(preferences.customScanDirectories)
            }
            scheduleSave()
        }
    }

    /// Persists floating window bounds quietly without triggering `onPreferencesChanged` feedback loops during live drags/resizes.
    func saveFloatingFrameQuietly(_ rect: CodableRect, forDisplayKey key: String) {
        let existingProfileRect = preferences.displayProfiles[key]?.floatingRect
        guard preferences.floatingWindowRect != rect
            || preferences.floatingWindowRectsByDisplay[key] != rect
            || existingProfileRect != rect else {
            return
        }
        preferences.floatingWindowRect = rect
        preferences.floatingWindowRectsByDisplay[key] = rect
        var profile = preferences.displayProfiles[key] ?? DisplayLayoutProfile()
        profile.floatingRect = rect
        preferences.displayProfiles[key] = profile
        scheduleSave()
    }

    func addCustomScanDirectory(_ rawPath: String) throws {
        let validPath = try StateValidator.validateDirectoryPath(rawPath)
        guard !preferences.customScanDirectories.contains(validPath) else { return }
        guard preferences.customScanDirectories.count < StateValidator.maxCustomScanDirs else {
            throw BackupValidationError.invalidScanDirectory("Maximum custom directory limit reached.")
        }
        updatePreferences { prefs in
            prefs.customScanDirectories.append(validPath)
        }
        Task { await refreshApps() }
    }

    func removeCustomScanDirectory(_ path: String) {
        updatePreferences { prefs in
            prefs.customScanDirectories.removeAll { $0 == path }
        }
        Task { await refreshApps() }
    }

    // MARK: - Backup, Restore & Persistence

    func currentStateSnapshot() -> GlassPadState {
        syncActiveSpaceBack()
        return GlassPadState(
            schemaVersion: GlassPadState.currentSchemaVersion,
            entries: entries,
            hiddenAppIDs: hiddenAppIDs,
            favoriteAppIDs: favoriteAppIDs,
            customCategories: customCategories,
            usageStats: usageStats,
            appCustomizations: appCustomizations,
            categoryOrder: categoryOrder,
            themeProfiles: themeProfiles,
            spaces: spaces,
            activeSpaceID: activeSpaceID,
            tombstones: tombstones,
            knownAppsByID: persistedKnownAppsByID,
            recentDroppedFiles: recentDroppedFiles,
            preferences: preferences
        )
    }

    func exportBackupData() async throws -> Data {
        try await persistenceService.encodeValidated(currentStateSnapshot())
    }

    func importBackupData(_ data: Data) async throws {
        _ = await persistenceService.createAutoBackupSnapshot(currentStateSnapshot(), reason: "pre-import")
        let decoded = try await persistenceService.decodeValidated(from: data)
        applyLoadedState(decoded)
        onPreferencesChanged?(preferences)
        onScanDirectoriesChanged?(preferences.customScanDirectories)
        await refreshApps()
        try await persistenceService.saveState(currentStateSnapshot())
    }

    func saveSynchronouslyOnTerminate() {
        saveTask?.cancel()
        saveTask = nil
        try? PersistenceService.saveStateSync(currentStateSnapshot(), to: persistenceService.stateFileURL)
    }

    func flushPendingSave() async {
        saveTask?.cancel()
        saveTask = nil
        try? await persistenceService.saveState(currentStateSnapshot())
    }

    func showTransientUndoToast(_ message: String) {
        undoToastMessage = message
        toastDismissTask?.cancel()
        toastDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            self?.undoToastMessage = nil
        }
    }

    func applyLoadedState(_ state: GlassPadState) {
        spaces = state.spaces.isEmpty
            ? [LauncherSpace(id: LauncherSpace.defaultPersonalID, name: "Personal", entries: state.entries, favoriteAppIDs: state.favoriteAppIDs, hiddenAppIDs: state.hiddenAppIDs)]
            : state.spaces
        activeSpaceID = state.activeSpaceID ?? spaces.first?.id ?? LauncherSpace.defaultPersonalID
        loadActiveSpaceIntoRoot()

        customCategories = state.customCategories
        usageStats = state.usageStats
        appCustomizations = state.appCustomizations
        categoryOrder = state.categoryOrder
        themeProfiles = state.themeProfiles
        tombstones = state.tombstones
        persistedKnownAppsByID = state.knownAppsByID
        recentDroppedFiles = state.recentDroppedFiles
        preferences = state.preferences
    }

    func scheduleSave() {
        saveTask?.cancel()
        let snapshot = currentStateSnapshot()
        let service = persistenceService
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            try? await service.saveState(snapshot)
        }
    }
}
