import os
import XCTest
@testable import GlassPad

@MainActor
final class StoreLayoutTests: XCTestCase {
    private func makeSampleApps() -> [AppItem] {
        [
            AppItem(
                id: "com.app.one",
                bundleIdentifier: "com.app.one",
                name: "Alpha",
                localizedName: "Alpha",
                bundleURL: URL(fileURLWithPath: "/Applications/Alpha.app"),
                category: .productivity,
                addedDate: Date(timeIntervalSince1970: 100),
                version: "1.0",
                isSystemApp: false,
                lastModified: Date()
            ),
            AppItem(
                id: "com.app.two",
                bundleIdentifier: "com.app.two",
                name: "Beta",
                localizedName: "Beta",
                bundleURL: URL(fileURLWithPath: "/Applications/Beta.app"),
                category: .developerTools,
                addedDate: Date(timeIntervalSince1970: 200),
                version: "1.0",
                isSystemApp: false,
                lastModified: Date()
            ),
            AppItem(
                id: "com.app.three",
                bundleIdentifier: "com.app.three",
                name: "Gamma",
                localizedName: "Gamma",
                bundleURL: URL(fileURLWithPath: "/Applications/Gamma.app"),
                category: .utilities,
                addedDate: Date(),
                version: "1.0",
                isSystemApp: false,
                lastModified: Date()
            ),
        ]
    }

    private func makeIsolatedStore() -> GlassPadStore {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("GlassPadStoreTest-\(UUID().uuidString).json")
        return GlassPadStore(
            discoveryService: AppDiscoveryService(),
            persistenceService: PersistenceService(stateFileURL: tempURL),
            iconCacheService: IconCacheService()
        )
    }

    func testDefaultContinuousScrollAndProgressiveEscapeFlow() {
        let store = makeIsolatedStore()
        let apps = makeSampleApps()
        store.reconcileDiscoveredApps(apps)

        // Default scroll mode must be Continuous Vertical Scroll
        XCTAssertEqual(store.preferences.layoutMode, .continuous)

        let folder = store.createFolder(draggingAppID: "com.app.two", ontoAppID: "com.app.one")
        store.searchQuery = "alp"
        store.openFolderID = folder?.id
        store.isEditMode = true
        store.selectedAppIDs = ["com.app.three"]

        // Strict progressive Esc order:
        // 1) Clear search first
        XCTAssertEqual(store.handleEscape(), .clearedSearch)
        XCTAssertTrue(store.searchQuery.isEmpty)

        // 2) Close open folder/popover next
        XCTAssertEqual(store.handleEscape(), .closedOverlay)
        XCTAssertNil(store.openFolderID)

        // 3) Exit multi-select / edit mode next
        XCTAssertEqual(store.handleEscape(), .exitedEditMode)
        XCTAssertFalse(store.isEditMode)
        XCTAssertTrue(store.selectedAppIDs.isEmpty)

        // 4) Dismiss launcher last
        XCTAssertEqual(store.handleEscape(), .dismissLauncher)
    }

    func testFolderCreationCustomizationSortingAndAutoDissolution() throws {
        let store = makeIsolatedStore()
        store.reconcileDiscoveredApps(makeSampleApps())
        XCTAssertEqual(store.entries.count, 3)

        let folder = try XCTUnwrap(store.createFolder(draggingAppID: "com.app.two", ontoAppID: "com.app.one"))
        XCTAssertEqual(folder.appIDs, ["com.app.one", "com.app.two"])

        // Customize folder appearance & sort
        store.updateFolderAppearance(
            id: folder.id,
            tintColor: .auroraMint,
            previewStyle: .grid2x2,
            badgeSymbol: "hammer.fill"
        )
        store.addApp("com.app.three", toFolder: folder.id)
        store.moveAppInFolder(folderID: folder.id, fromAppID: "com.app.three", toAppID: "com.app.one")
        XCTAssertEqual(store.entries.first?.folder?.appIDs, ["com.app.three", "com.app.one", "com.app.two"])

        store.sortFolderAlphabetically(id: folder.id)
        XCTAssertEqual(store.entries.first?.folder?.appIDs, ["com.app.one", "com.app.two", "com.app.three"])
        XCTAssertEqual(store.entries.first?.folder?.previewStyle, .grid2x2)
        XCTAssertEqual(store.entries.first?.folder?.badgeSymbol, "hammer.fill")

        // Remove apps; folder stays until last app is removed
        store.removeApp("com.app.three", fromFolder: folder.id)
        store.removeApp("com.app.one", fromFolder: folder.id)
        XCTAssertEqual(store.entries.filter(\.isFolder).count, 1)

        store.removeApp("com.app.two", fromFolder: folder.id)
        XCTAssertEqual(store.entries.filter(\.isFolder).count, 0)
        XCTAssertEqual(Set(store.entries.compactMap(\.appID)), ["com.app.one", "com.app.two", "com.app.three"])
    }

    func testDragRollbackMultiSelectBatchAndNewAppBadge() throws {
        let store = makeIsolatedStore()
        let apps = makeSampleApps()
        store.reconcileDiscoveredApps(apps)

        // Gamma was added today -> New App badge true until launched once
        XCTAssertTrue(store.isNewApp(apps[2]))
        XCTAssertFalse(store.isNewApp(apps[0]))
        store.recordLaunch(appID: apps[2].id)
        XCTAssertFalse(store.isNewApp(apps[2]))

        // Drag snapshot rollback restores original order
        let originalOrder = store.entries
        store.beginDragSnapshot()
        store.moveEntry(fromID: "app:com.app.three", toID: "app:com.app.one")
        XCTAssertNotEqual(store.entries, originalOrder)
        store.rollbackDragSnapshot()
        XCTAssertEqual(store.entries, originalOrder)

        // Multi-select batch folder creation
        store.isEditMode = true
        store.toggleMultiSelect(appID: "com.app.one")
        store.toggleMultiSelect(appID: "com.app.two")
        let batchFolder = try XCTUnwrap(store.createFolderFromSelectedApps(name: "Suite"))
        XCTAssertEqual(batchFolder.name, "Suite")
        XCTAssertEqual(Set(batchFolder.appIDs), ["com.app.one", "com.app.two"])
        XCTAssertFalse(store.isEditMode)
    }

    func testCustomizationsCategoryOrderAndThemeProfiles() throws {
        let store = makeIsolatedStore()
        store.reconcileDiscoveredApps(makeSampleApps())

        // Non-destructive display name & alias override
        store.updateCustomization(for: "com.app.one", displayName: "Zebra Custom", aliases: ["workhorse"])
        XCTAssertEqual(store.displayName(for: store.appsByID["com.app.one"]!), "Zebra Custom")
        XCTAssertEqual(store.aliases(for: store.appsByID["com.app.one"]!), ["workhorse"])

        // Category pill reordering
        let initialFilters = store.orderedFilters(runningBundleIDs: [])
        XCTAssertTrue(initialFilters.count >= 3)
        let firstKey = initialFilters[0].storageKey
        let secondKey = initialFilters[1].storageKey
        store.moveCategoryFilter(fromKey: secondKey, toKey: firstKey, runningBundleIDs: [])
        let reordered = store.orderedFilters(runningBundleIDs: [])
        XCTAssertEqual(reordered[0].storageKey, secondKey)

        // Theme profiles create, apply, delete
        store.updatePreferences { $0.appearance.windowCornerRadius = 32 }
        let savedProfile = try XCTUnwrap(store.saveCurrentAsThemeProfile(name: "Rounded Studio"))
        XCTAssertEqual(savedProfile.appearance.windowCornerRadius, 32)
        store.applyThemeProfile(ThemeProfile.builtInPresets[0])
        XCTAssertEqual(store.preferences.appearance.glassEra, .refined27)
        XCTAssertTrue(store.preferences.appearance.glassTintColor.isAchromatic)
        if let mac26 = ThemeProfile.builtInPresets.first(where: { $0.id == ThemeProfile.tahoeClearID }) {
            store.applyThemeProfile(mac26)
            XCTAssertEqual(store.preferences.appearance.glassEra, .tahoe26)
            XCTAssertTrue(store.preferences.appearance.glassTintColor.isAchromatic)
        } else {
            XCTFail("Expected macOS 26 preset")
        }
        store.deleteThemeProfile(id: savedProfile.id)
        XCTAssertFalse(store.themeProfiles.contains(where: { $0.id == savedProfile.id }))
    }

    func testSortingByAllModesPreservesFoldersAndNewFolderSelectionClearsOnExit() throws {
        let store = makeIsolatedStore()
        store.reconcileDiscoveredApps(makeSampleApps())

        let folder = try XCTUnwrap(store.createFolder(draggingAppID: "com.app.one", ontoAppID: "com.app.two"))
        store.renameFolder(folder.id, to: "Beta Folder")
        store.recordLaunch(appID: "com.app.one")
        store.recordLaunch(appID: "com.app.one")

        for order in [SortOrder.custom, .alphabetical, .mostUsed, .recentlyAdded] {
            store.updatePreferences { $0.sortOrder = order }
            let entries = store.filteredEntries()
            XCTAssertTrue(
                entries.contains(where: { $0.folder?.id == folder.id }),
                "Expected folder to remain visible under sort order \(order.rawValue)"
            )
        }

        // Most Used puts Beta Folder (2 launches total) ahead of unlaunched com.app.three
        store.updatePreferences { $0.sortOrder = .mostUsed }
        let mostUsed = store.filteredEntries()
        XCTAssertEqual(mostUsed.first?.folder?.id, folder.id)

        // New Folder selection state clears completely on exit
        store.isPickingAppsForNewFolder = true
        store.isEditMode = true
        store.toggleMultiSelect(appID: "com.app.three")
        XCTAssertTrue(store.isPickingAppsForNewFolder)
        XCTAssertFalse(store.selectedAppIDs.isEmpty)

        store.isEditMode = false
        XCTAssertFalse(store.isPickingAppsForNewFolder)
        XCTAssertTrue(store.selectedAppIDs.isEmpty)

        // Dynamic folder preview mini-icon sizing: fewer apps -> larger icons
        let tileSize: CGFloat = 78
        let m1 = FolderPreviewMetrics.resolve(appCount: 1, preferredStyle: .grid3x3, tileSize: tileSize)
        let m2 = FolderPreviewMetrics.resolve(appCount: 2, preferredStyle: .grid3x3, tileSize: tileSize)
        let m4 = FolderPreviewMetrics.resolve(appCount: 4, preferredStyle: .grid3x3, tileSize: tileSize)
        let m6 = FolderPreviewMetrics.resolve(appCount: 6, preferredStyle: .grid3x3, tileSize: tileSize)
        let m9 = FolderPreviewMetrics.resolve(appCount: 9, preferredStyle: .grid3x3, tileSize: tileSize)

        XCTAssertEqual(m1.columns, 1)
        XCTAssertEqual(m2.columns, 2)
        XCTAssertEqual(m4.columns, 2)
        XCTAssertEqual(m6.columns, 3)
        XCTAssertEqual(m9.columns, 3)
        XCTAssertGreaterThan(m1.miniSize, m2.miniSize)
        XCTAssertGreaterThan(m2.miniSize, m4.miniSize)
        XCTAssertGreaterThan(m4.miniSize, m6.miniSize)
        XCTAssertGreaterThan(m6.miniSize, m9.miniSize)
    }

    func testDragWatchdogWaitsWhileMouseHeldAndIconCacheLRUEviction() async throws {
        // 1. Watchdog preserves active drag while mouse button remains down and rolls back only after release
        let store = makeIsolatedStore()
        store.reconcileDiscoveredApps(makeSampleApps())
        let coordinator = DragCoordinator()
        coordinator.watchdogTimeoutSeconds = 0.05
        let mouseState = OSAllocatedUnfairLock(initialState: true)
        coordinator.isPrimaryMouseButtonDown = { mouseState.withLock { $0 } }

        coordinator.beginRootDrag(entry: .app("com.app.one"), store: store)
        try await Task.sleep(for: .milliseconds(90))
        XCTAssertTrue(coordinator.isDragging)

        mouseState.withLock { $0 = false }
        try await Task.sleep(for: .milliseconds(90))
        XCTAssertFalse(coordinator.isDragging)

        // 2. IconCacheService enforces true LRU eviction (hit promotes item so oldest unaccessed is evicted)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("GlassPadLRUTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cache = IconCacheService(cacheRootDirectory: tempDir, customIconsDirectory: tempDir, memoryCountLimit: 8, memoryCostLimitBytes: 128 * 1024 * 1024)
        let appA = makeSampleApps()[0]
        let optsA = IconRenderOptions(pixelSize: 64, backingScale: 1.0, customOverride: .sfSymbol(name: "star.fill", symbolColor: .defaultOcean, backgroundColor: .slateGraphite))
        var apps: [AppItem] = [appA]
        for idx in 1...8 {
            let item = AppItem(
                id: "com.lru.app\(idx)",
                bundleIdentifier: "com.lru.app\(idx)",
                name: "LRU\(idx)",
                localizedName: "LRU\(idx)",
                bundleURL: URL(fileURLWithPath: "/System/Applications/Calculator.app"),
                category: .utilities,
                addedDate: Date(),
                version: "1.0",
                isSystemApp: true,
                lastModified: Date(timeIntervalSince1970: Double(1_700_000_000 + idx))
            )
            apps.append(item)
        }
        _ = await cache.icon(for: apps[0], options: optsA)
        for idx in 1...7 {
            _ = await cache.icon(for: apps[idx], options: optsA)
        }
        // Touch apps[0] (LRU before hit) so apps[1] becomes the least-recently-used entry
        XCTAssertNotNil(cache.cachedIcon(for: apps[0], options: optsA))
        _ = await cache.icon(for: apps[8], options: optsA)

        let cacheCount = await cache.memoryCacheCount()
        XCTAssertEqual(cacheCount, 8)
        XCTAssertNotNil(cache.cachedIcon(for: apps[0], options: optsA))
        XCTAssertNil(cache.cachedIcon(for: apps[1], options: optsA))
    }
}
