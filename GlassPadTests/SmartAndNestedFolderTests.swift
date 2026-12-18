import XCTest
@testable import GlassPad

@MainActor
final class SmartAndNestedFolderTests: XCTestCase {
    private func makeIsolatedStore() -> GlassPadStore {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("GlassPadSmartNestedTest-\(UUID().uuidString).json")
        return GlassPadStore(
            discoveryService: AppDiscoveryService(),
            persistenceService: PersistenceService(stateFileURL: tempURL),
            iconCacheService: IconCacheService()
        )
    }

    func testSmartFolderEvaluatesAllRuleTypes() {
        let store = makeIsolatedStore()
        let now = Date()
        let apps = [
            AppItem(
                id: "com.apple.Xcode",
                bundleIdentifier: "com.apple.Xcode",
                name: "Xcode",
                localizedName: "Xcode",
                bundleURL: URL(fileURLWithPath: "/Applications/Xcode.app"),
                category: .developerTools,
                addedDate: now.addingTimeInterval(-3600),
                version: "16.0",
                architecture: .appleSilicon,
                kind: .application,
                isSystemApp: false,
                lastModified: now
            ),
            AppItem(
                id: "com.intel.Tool",
                bundleIdentifier: "com.intel.Tool",
                name: "Old Utility",
                localizedName: "Old Utility",
                bundleURL: URL(fileURLWithPath: "/Applications/Old Utility.app"),
                category: .utilities,
                addedDate: now.addingTimeInterval(-(60 * 86400)),
                version: "1.0",
                architecture: .intel,
                kind: .application,
                isSystemApp: false,
                lastModified: now
            ),
            AppItem(
                id: "com.safari.webapp.Linear",
                bundleIdentifier: "com.safari.webapp.Linear",
                name: "Linear Web",
                localizedName: "Linear Web",
                bundleURL: URL(fileURLWithPath: "/Applications/Linear.app"),
                category: .productivity,
                addedDate: now.addingTimeInterval(-(20 * 86400)),
                version: "1.0",
                architecture: .universal,
                kind: .webApp,
                isSystemApp: false,
                lastModified: now
            ),
        ]
        store.reconcileDiscoveredApps(apps)
        store.recordLaunch(appID: "com.apple.Xcode")
        store.recordLaunch(appID: "com.apple.Xcode")

        let runningSmart = SmartFolder(name: "Running", rule: .currentlyRunning)
        XCTAssertEqual(store.evaluateSmartFolder(runningSmart, runningBundleIDs: ["com.apple.Xcode"], referenceDate: now).map(\.id), ["com.apple.Xcode"])

        let recentSmart = SmartFolder(name: "New", rule: .installedWithinDays(7))
        XCTAssertEqual(store.evaluateSmartFolder(recentSmart, runningBundleIDs: [], referenceDate: now).map(\.id), ["com.apple.Xcode"])

        let intelSmart = SmartFolder(name: "Intel", rule: .architecture(.intel))
        XCTAssertEqual(store.evaluateSmartFolder(intelSmart, runningBundleIDs: [], referenceDate: now).map(\.id), ["com.intel.Tool"])

        let catSmart = SmartFolder(name: "Dev", rule: .category(.developerTools))
        XCTAssertEqual(store.evaluateSmartFolder(catSmart, runningBundleIDs: [], referenceDate: now).map(\.id), ["com.apple.Xcode"])

        let patternSmart = SmartFolder(name: "Apple", rule: .nameOrBundleContains("com.apple"))
        XCTAssertEqual(store.evaluateSmartFolder(patternSmart, runningBundleIDs: [], referenceDate: now).map(\.id), ["com.apple.Xcode"])

        let topSmart = SmartFolder(name: "Top", rule: .mostUsedTop(5))
        XCTAssertEqual(store.evaluateSmartFolder(topSmart, runningBundleIDs: [], referenceDate: now).map(\.id), ["com.apple.Xcode"])

        let webSmart = SmartFolder(name: "Web", rule: .webApps)
        XCTAssertEqual(store.evaluateSmartFolder(webSmart, runningBundleIDs: [], referenceDate: now).map(\.id), ["com.safari.webapp.Linear"])
    }

    func testNestedSubfoldersLifecycleAndMaxDepthEnforcement() throws {
        let store = makeIsolatedStore()
        let apps = (1...4).map { idx in
            AppItem(
                id: "com.test.app\(idx)",
                bundleIdentifier: "com.test.app\(idx)",
                name: "App \(idx)",
                localizedName: "App \(idx)",
                bundleURL: URL(fileURLWithPath: "/Applications/App\(idx).app"),
                category: .utilities,
                addedDate: Date(),
                version: "1.0",
                isSystemApp: false,
                lastModified: Date()
            )
        }
        store.reconcileDiscoveredApps(apps)

        let parent = try XCTUnwrap(store.createNewFolder(name: "Tools", appIDs: ["com.test.app1", "com.test.app2", "com.test.app3", "com.test.app4"]))
        let sub = try XCTUnwrap(store.createSubfolder(in: parent.id, draggingAppID: "com.test.app2", ontoAppID: "com.test.app1", name: "Compilers"))

        XCTAssertEqual(store.folderBreadcrumb(containingAppID: "com.test.app2"), "Tools › Compilers")
        XCTAssertEqual(store.folderBreadcrumb(containingAppID: "com.test.app3"), "Tools")

        store.addApp("com.test.app3", toSubfolder: sub.id, in: parent.id)
        store.renameSubfolder(sub.id, in: parent.id, to: "Toolchains")
        XCTAssertEqual(store.folderBreadcrumb(containingAppID: "com.test.app3"), "Tools › Toolchains")

        store.removeApp("com.test.app3", fromSubfolder: sub.id, in: parent.id, promoteToRoot: true)
        XCTAssertNil(store.folderBreadcrumb(containingAppID: "com.test.app3"))
        XCTAssertTrue(store.entries.contains(where: { $0.appID == "com.test.app3" }))

        store.dissolveSubfolder(sub.id, in: parent.id)
        XCTAssertEqual(store.folderBreadcrumb(containingAppID: "com.test.app1"), "Tools")

        // StateValidator depth validation: depth 2 passes; depth 3 throws folderDepthExceeded(maxDepth: 2)
        let depth3 = AppFolder(name: "TooDeep", appIDs: ["com.test.app4"])
        let depth2 = AppFolder(name: "Sub", appIDs: ["com.test.app2"], subfolders: [depth3])
        let depth1 = AppFolder(name: "RootFolder", appIDs: ["com.test.app1"], subfolders: [depth2])
        let deepState = GlassPadState(
            schemaVersion: GlassPadState.currentSchemaVersion,
            entries: [.folder(depth1)],
            spaces: [LauncherSpace(name: "Personal", entries: [.folder(depth1)])],
            activeSpaceID: LauncherSpace.defaultPersonalID
        )
        XCTAssertThrowsError(try StateValidator.validateAndSanitize(deepState)) { error in
            XCTAssertEqual(error as? BackupValidationError, .folderDepthExceeded(maxDepth: 2))
        }

        let validDepth2 = AppFolder(
            name: "RootFolder",
            appIDs: ["com.test.app1"],
            subfolders: [AppFolder(name: "Sub", appIDs: ["com.test.app2"])]
        )
        let validState = GlassPadState(
            schemaVersion: GlassPadState.currentSchemaVersion,
            entries: [.folder(validDepth2)],
            spaces: [LauncherSpace(name: "Personal", entries: [.folder(validDepth2)])],
            activeSpaceID: LauncherSpace.defaultPersonalID
        )
        let sanitized = try StateValidator.validateAndSanitize(validState)
        let sanitizedRoot = try XCTUnwrap(sanitized.entries.first?.folder)
        XCTAssertEqual(sanitizedRoot.subfolders.count, 1)
        XCTAssertTrue(sanitizedRoot.subfolders[0].subfolders.isEmpty)
    }

    func testMultiAppSubfolderCreationAndAlphabeticalSubfolderSorting() throws {
        let store = GlassPadStore(
            discoveryService: AppDiscoveryService(),
            persistenceService: PersistenceService(
                stateFileURL: FileManager.default.temporaryDirectory.appendingPathComponent("GlassPadSubfolderSortTest-\(UUID().uuidString).json")
            ),
            iconCacheService: IconCacheService()
        )
        let apps = ["Zebra", "Alpha", "Mango", "Beta"].enumerated().map { idx, name in
            AppItem(
                id: "com.test.\(name.lowercased())",
                bundleIdentifier: "com.test.\(name.lowercased())",
                name: name,
                localizedName: name,
                bundleURL: URL(fileURLWithPath: "/Applications/\(name).app"),
                category: .utilities,
                addedDate: Date(timeIntervalSince1970: Double(idx + 1)),
                version: "1.0",
                isSystemApp: false,
                lastModified: Date()
            )
        }
        store.reconcileDiscoveredApps(apps)
        let parent = try XCTUnwrap(store.createNewFolder(name: "Suite", appIDs: apps.map(\.id)))
        let sub = try XCTUnwrap(
            store.createSubfolder(
                in: parent.id,
                appIDs: ["com.test.zebra", "com.test.mango", "com.test.alpha"],
                name: "Selected"
            )
        )
        XCTAssertEqual(sub.appIDs, ["com.test.zebra", "com.test.mango", "com.test.alpha"])

        store.sortFolderAlphabetically(id: sub.id)
        let updatedParent = try XCTUnwrap(store.entries.first(where: { $0.folder?.id == parent.id })?.folder)
        let sortedSub = try XCTUnwrap(updatedParent.subfolders.first(where: { $0.id == sub.id }))
        XCTAssertEqual(sortedSub.appIDs, ["com.test.alpha", "com.test.mango", "com.test.zebra"])
        XCTAssertEqual(updatedParent.appIDs, ["com.test.beta"])
    }
}
