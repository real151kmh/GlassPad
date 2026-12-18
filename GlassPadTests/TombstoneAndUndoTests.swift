import XCTest
@testable import GlassPad

@MainActor
final class TombstoneAndUndoTests: XCTestCase {
    private func makeApp(id: String, name: String) -> AppItem {
        AppItem(
            id: id,
            bundleIdentifier: id,
            name: name,
            localizedName: name,
            bundleURL: URL(fileURLWithPath: "/Applications/\(name).app"),
            category: .productivity,
            addedDate: Date(),
            version: "1.0",
            isSystemApp: false,
            lastModified: Date()
        )
    }

    private func makeIsolatedStore() -> GlassPadStore {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("GlassPadTombstoneTest-\(UUID().uuidString).json")
        return GlassPadStore(
            discoveryService: AppDiscoveryService(),
            persistenceService: PersistenceService(stateFileURL: tempURL),
            iconCacheService: IconCacheService()
        )
    }

    func testUpdateProofTombstonePreservesFolderAndFavoriteAcrossTemporaryDisappearance() throws {
        let store = makeIsolatedStore()
        let app1 = makeApp(id: "com.example.one", name: "One")
        let app2 = makeApp(id: "com.example.two", name: "Two")
        let app3 = makeApp(id: "com.example.three", name: "Three")

        let t0 = Date(timeIntervalSince1970: 1_000_000)
        store.reconcileDiscoveredApps([app1, app2, app3], now: t0)
        let folder = try XCTUnwrap(store.createFolder(draggingAppID: app2.id, ontoAppID: app1.id))
        store.toggleFavorite(appID: app2.id)
        XCTAssertTrue(store.isFavorite(app2.id))

        // Simulate Sparkle/Homebrew temporarily deleting app2 during upgrade at t1
        let t1 = t0.addingTimeInterval(60)
        store.reconcileDiscoveredApps([app1, app3], now: t1)

        XCTAssertEqual(store.tombstones.count, 1)
        XCTAssertEqual(store.tombstones.first?.appID, app2.id)
        XCTAssertEqual(store.tombstones.first?.parentFolderID, folder.id)
        XCTAssertTrue(store.tombstones.first?.wasFavorite == true)

        // App2 reappears 2 minutes later -> restored back into original folder and favorites
        let t2 = t1.addingTimeInterval(120)
        store.reconcileDiscoveredApps([app1, app2, app3], now: t2)

        XCTAssertTrue(store.tombstones.isEmpty)
        let restoredFolder = try XCTUnwrap(store.entries.compactMap(\.folder).first(where: { $0.id == folder.id }))
        XCTAssertTrue(restoredFolder.appIDs.contains(app2.id))
        XCTAssertTrue(store.isFavorite(app2.id))
    }

    func testExpiredTombstonesArePurgedAfterGraceWindow() {
        let store = makeIsolatedStore()
        let app1 = makeApp(id: "com.example.one", name: "One")
        let app2 = makeApp(id: "com.example.two", name: "Two")

        let t0 = Date().addingTimeInterval(-(30 * 3600))
        store.reconcileDiscoveredApps([app1, app2], now: t0)
        store.reconcileDiscoveredApps([app1], now: t0.addingTimeInterval(10))
        XCTAssertEqual(store.tombstones.count, 1)

        store.purgeExpiredTombstones()
        XCTAssertTrue(store.tombstones.isEmpty)
    }

    func testMultiStepUndoAndRedo() {
        let store = makeIsolatedStore()
        let app1 = makeApp(id: "com.example.one", name: "One")
        let app2 = makeApp(id: "com.example.two", name: "Two")
        let app3 = makeApp(id: "com.example.three", name: "Three")
        store.reconcileDiscoveredApps([app1, app2, app3])

        XCTAssertFalse(store.canUndo)

        let created = store.createFolder(draggingAppID: app2.id, ontoAppID: app1.id)
        XCTAssertNotNil(created)
        XCTAssertTrue(store.canUndo)
        XCTAssertEqual(store.entries.filter(\.isFolder).count, 1)

        _ = store.addSmartFolder(name: "Active", rule: .currentlyRunning)
        XCTAssertEqual(store.entries.filter(\.isSmartFolder).count, 1)

        // Undo smart folder creation
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.entries.filter(\.isSmartFolder).count, 0)
        XCTAssertEqual(store.entries.filter(\.isFolder).count, 1)
        XCTAssertTrue(store.canRedo)

        // Undo folder creation
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.entries.filter(\.isFolder).count, 0)
        XCTAssertEqual(store.entries.count, 3)

        // Redo folder creation
        XCTAssertTrue(store.redo())
        XCTAssertEqual(store.entries.filter(\.isFolder).count, 1)
    }

    func testColdLaunchTombstonePreservesMissingAndUnmountedExternalApps() async throws {
        let stateURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("GlassPadColdTombstone-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: stateURL) }

        let localApp = makeApp(id: "com.example.local", name: "Local")
        let updatingApp = makeApp(id: "com.example.updating", name: "Updating")
        let extApp = AppItem(
            id: "com.example.external",
            bundleIdentifier: "com.example.external",
            name: "ExternalTool",
            localizedName: "ExternalTool",
            bundleURL: URL(fileURLWithPath: "/Volumes/UnmountedSSD-\(UUID().uuidString)/ExternalTool.app"),
            category: .developerTools,
            addedDate: Date(),
            version: "1.0",
            isSystemApp: false,
            lastModified: Date()
        )

        let firstStore = GlassPadStore(
            discoveryService: AppDiscoveryService(),
            persistenceService: PersistenceService(stateFileURL: stateURL),
            iconCacheService: IconCacheService()
        )
        firstStore.reconcileDiscoveredApps([localApp, updatingApp, extApp])
        await firstStore.flushPendingSave()

        // Cold launch into a brand-new GlassPadStore where appsByID begins empty
        let coldStore = GlassPadStore(
            discoveryService: AppDiscoveryService(),
            persistenceService: PersistenceService(stateFileURL: stateURL),
            iconCacheService: IconCacheService()
        )
        let loaded = await PersistenceService(stateFileURL: stateURL).loadState()
        coldStore.applyLoadedState(loaded)
        coldStore.reconcileDiscoveredApps([localApp])

        XCTAssertTrue(coldStore.tombstones.contains(where: { $0.appID == updatingApp.id }))
        XCTAssertTrue(coldStore.tombstones.contains(where: { $0.appID == extApp.id }))
        XCTAssertEqual(coldStore.appsByID[extApp.id]?.isUnmountedVolume, true)
        XCTAssertTrue(coldStore.entries.contains(where: { $0.appID == extApp.id }))
    }
}
