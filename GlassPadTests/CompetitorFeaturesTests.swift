import XCTest
@testable import GlassPad

final class CompetitorFeaturesTests: XCTestCase {
    func testAppUninstallerGuardsSystemAppsAndRejectsSymlinkEscapes() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("glasspad-uninstaller-test-\(UUID().uuidString)", isDirectory: true)
        let fakeLibrary = tempRoot.appendingPathComponent("Library", isDirectory: true)
        let outsideSecret = tempRoot.appendingPathComponent("OutsideSecret", isDirectory: true)
        try fm.createDirectory(at: fakeLibrary.appendingPathComponent("Application Support/TestUtility", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: fakeLibrary.appendingPathComponent("Caches/com.example.TestUtility", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: fakeLibrary.appendingPathComponent("Preferences", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: outsideSecret, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let payload = Data(repeating: 0xAB, count: 1024)
        try payload.write(to: fakeLibrary.appendingPathComponent("Application Support/TestUtility/data.bin"))
        try payload.write(to: fakeLibrary.appendingPathComponent("Preferences/com.example.TestUtility.plist"))
        // Symlink inside Caches escaping outside Library must be ignored cleanly
        try fm.createSymbolicLink(
            at: fakeLibrary.appendingPathComponent("Caches/TestUtility"),
            withDestinationURL: outsideSecret
        )

        let systemApp = AppItem(
            id: "com.apple.Safari",
            bundleIdentifier: "com.apple.Safari",
            name: "Safari",
            localizedName: "Safari",
            bundleURL: URL(fileURLWithPath: "/System/Cryptexes/App/System/Applications/Safari.app"),
            category: .utilities,
            addedDate: Date(),
            version: "1",
            isSystemApp: true,
            lastModified: Date()
        )
        XCTAssertFalse(AppUninstallerService.canUninstall(app: systemApp))

        let selfApp = AppItem(
            id: Bundle.main.bundleIdentifier ?? "com.151kmh.GlassPad",
            bundleIdentifier: Bundle.main.bundleIdentifier ?? "com.151kmh.GlassPad",
            name: "GlassPad",
            localizedName: "GlassPad",
            bundleURL: URL(fileURLWithPath: "/Applications/GlassPad.app"),
            category: .utilities,
            addedDate: Date(),
            version: "1.1.0",
            isSystemApp: false,
            lastModified: Date()
        )
        XCTAssertFalse(AppUninstallerService.canUninstall(app: selfApp))

        let removableApp = AppItem(
            id: "com.example.TestUtility",
            bundleIdentifier: "com.example.TestUtility",
            name: "TestUtility",
            localizedName: "TestUtility",
            bundleURL: URL(fileURLWithPath: "/Applications/TestUtility.app"),
            category: .utilities,
            addedDate: Date(),
            version: "1.0",
            isSystemApp: false,
            lastModified: Date()
        )
        XCTAssertTrue(AppUninstallerService.canUninstall(app: removableApp))

        let found = AppUninstallerService.discoverRelatedFiles(for: removableApp, homeLibraryURL: fakeLibrary)
        let foundPaths = Set(found.map { $0.url.lastPathComponent })
        XCTAssertTrue(foundPaths.contains("TestUtility"))
        XCTAssertTrue(foundPaths.contains("com.example.TestUtility"))
        XCTAssertTrue(foundPaths.contains("com.example.TestUtility.plist"))
        // Name-only heuristic matches default unselected; exact bundle ID matches stay selected
        XCTAssertEqual(found.first(where: { $0.url.lastPathComponent == "TestUtility" })?.isSelected, false)
        XCTAssertEqual(found.first(where: { $0.url.lastPathComponent == "com.example.TestUtility" })?.isSelected, true)
        // Symlinked Caches/TestUtility must not pull OutsideSecret
        XCTAssertFalse(found.contains { $0.url.resolvingSymlinksInPath().path == outsideSecret.resolvingSymlinksInPath().path })

        // Short (< 5 chars) or generic names must never match unrelated Application Support folders by name
        try fm.createDirectory(at: fakeLibrary.appendingPathComponent("Application Support/Note", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: fakeLibrary.appendingPathComponent("Application Support/Cloud", isDirectory: true), withIntermediateDirectories: true)
        let shortApp = AppItem(id: "com.vendor.note", bundleIdentifier: "com.vendor.note", name: "Note", localizedName: "Note", bundleURL: URL(fileURLWithPath: "/Applications/Note.app"), category: .utilities, addedDate: Date(), version: "1", isSystemApp: false, lastModified: Date())
        let genericApp = AppItem(id: "com.vendor.cloudapp", bundleIdentifier: "com.vendor.cloudapp", name: "Cloud", localizedName: "Cloud", bundleURL: URL(fileURLWithPath: "/Applications/Cloud.app"), category: .utilities, addedDate: Date(), version: "1", isSystemApp: false, lastModified: Date())
        XCTAssertTrue(AppUninstallerService.discoverRelatedFiles(for: shortApp, homeLibraryURL: fakeLibrary).isEmpty)
        XCTAssertTrue(AppUninstallerService.discoverRelatedFiles(for: genericApp, homeLibraryURL: fakeLibrary).isEmpty)
    }

    func testThirdPartyLauncherJSONImportAndSafetyValidation() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("glasspad-import-json-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let installedApps: [String: AppItem] = [
            "com.apple.Safari": AppItem(id: "com.apple.Safari", bundleIdentifier: "com.apple.Safari", name: "Safari", localizedName: "Safari", bundleURL: URL(fileURLWithPath: "/Applications/Safari.app"), category: .utilities, addedDate: Date(), version: "1", isSystemApp: true, lastModified: Date()),
            "com.apple.Terminal": AppItem(id: "com.apple.Terminal", bundleIdentifier: "com.apple.Terminal", name: "Terminal", localizedName: "Terminal", bundleURL: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"), category: .developerTools, addedDate: Date(), version: "1", isSystemApp: true, lastModified: Date()),
            "com.example.Code": AppItem(id: "com.example.Code", bundleIdentifier: "com.example.Code", name: "Visual Studio Code", localizedName: "Visual Studio Code", bundleURL: URL(fileURLWithPath: "/Applications/Visual Studio Code.app"), category: .developerTools, addedDate: Date(), version: "1", isSystemApp: false, lastModified: Date()),
        ]

        // Synthetic Launchie/LaunchOS-style JSON with folders, paths, bundle IDs, and missing apps
        let validJSON = """
        {
          "pages": [
            {
              "items": [
                { "bundleIdentifier": "com.apple.Safari" },
                {
                  "title": "Dev Suite",
                  "apps": [
                    { "bundleId": "com.apple.Terminal" },
                    { "path": "/Applications/Visual Studio Code.app" },
                    { "bundleId": "com.example.MissingApp" }
                  ]
                }
              ]
            }
          ]
        }
        """
        let jsonURL = tempDir.appendingPathComponent("launchie-export.json")
        try validJSON.write(to: jsonURL, atomically: true, encoding: .utf8)

        let preview = try LaunchpadImporterService.previewThirdPartyJSONImport(from: jsonURL, installedAppsByID: installedApps)
        XCTAssertEqual(preview.rootAppIDs, ["com.apple.Safari"])
        XCTAssertEqual(preview.folders.count, 1)
        XCTAssertEqual(preview.folders.first?.name, "Dev Suite")
        XCTAssertEqual(preview.folders.first?.appIDs, ["com.apple.Terminal", "com.example.Code"])
        XCTAssertEqual(preview.unmatchedCount, 1)

        // Malformed / empty JSON must fail cleanly
        let badURL = tempDir.appendingPathComponent("bad.json")
        try "{not-valid".write(to: badURL, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try LaunchpadImporterService.previewThirdPartyJSONImport(from: badURL, installedAppsByID: installedApps))

        let emptyObjURL = tempDir.appendingPathComponent("empty.json")
        try "{}".write(to: emptyObjURL, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try LaunchpadImporterService.previewThirdPartyJSONImport(from: emptyObjURL, installedAppsByID: installedApps))
    }

    func testFuzzySearchTransliterationAndHiddenSearchInclusion() {
        let engine = FuzzySearchEngine()
        let wechat = AppItem(id: "com.tencent.xinWeChat", bundleIdentifier: "com.tencent.xinWeChat", name: "微信", localizedName: "微信", bundleURL: URL(fileURLWithPath: "/Applications/WeChat.app"), category: .social, addedDate: Date(), version: "1", isSystemApp: false, lastModified: Date())
        let cafe = AppItem(id: "com.example.Cafe", bundleIdentifier: "com.example.Cafe", name: "Café", localizedName: "Café", bundleURL: URL(fileURLWithPath: "/Applications/Cafe.app"), category: .productivity, addedDate: Date(), version: "1", isSystemApp: false, lastModified: Date())
        let helper = AppItem(id: "com.example.HiddenHelper", bundleIdentifier: "com.example.HiddenHelper", name: "HiddenHelper", localizedName: "HiddenHelper", bundleURL: URL(fileURLWithPath: "/Applications/HiddenHelper.app"), category: .utilities, addedDate: Date(), version: "1", isSystemApp: false, lastModified: Date())

        let pinyinFull = engine.rank(apps: [wechat, cafe], query: "weixin", usageStats: [:])
        XCTAssertEqual(pinyinFull.first?.appID, "com.tencent.xinWeChat")

        let pinyinInitials = engine.rank(apps: [wechat, cafe], query: "wx", usageStats: [:])
        XCTAssertEqual(pinyinInitials.first?.appID, "com.tencent.xinWeChat")

        let accented = engine.rank(apps: [wechat, cafe], query: "cafe", usageStats: [:])
        XCTAssertEqual(accented.first?.appID, "com.example.Cafe")

        let excluded = engine.searchAll(
            apps: [wechat, helper],
            hiddenAppIDs: ["com.example.HiddenHelper"],
            query: "HiddenHelper",
            usageStats: [:],
            peekHidden: false,
            includeSystemSettings: false,
            includeQuickCommands: false
        )
        XCTAssertTrue(excluded.isEmpty)

        let included = engine.searchAll(
            apps: [wechat, helper],
            hiddenAppIDs: ["com.example.HiddenHelper"],
            query: "HiddenHelper",
            usageStats: [:],
            peekHidden: true,
            includeSystemSettings: false,
            includeQuickCommands: false
        )
        XCTAssertEqual(included.count, 1)
    }

    @MainActor
    func testQuickAccessModesAndBackwardCompatiblePreferencesCodable() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("GlassPadCompetitorTest-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        let store = GlassPadStore(
            discoveryService: AppDiscoveryService(),
            persistenceService: PersistenceService(stateFileURL: tempURL),
            iconCacheService: IconCacheService()
        )
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let favApp = AppItem(id: "app.fav", bundleIdentifier: "app.fav", name: "FavApp", localizedName: "FavApp", bundleURL: URL(fileURLWithPath: "/Applications/FavApp.app"), category: .productivity, addedDate: t0, version: "1", isSystemApp: false, lastModified: t0)
        let recentApp = AppItem(id: "app.recent", bundleIdentifier: "app.recent", name: "RecentApp", localizedName: "RecentApp", bundleURL: URL(fileURLWithPath: "/Applications/RecentApp.app"), category: .utilities, addedDate: t0.addingTimeInterval(100), version: "1", isSystemApp: false, lastModified: t0)
        let mostApp = AppItem(id: "app.most", bundleIdentifier: "app.most", name: "MostApp", localizedName: "MostApp", bundleURL: URL(fileURLWithPath: "/Applications/MostApp.app"), category: .developerTools, addedDate: t0.addingTimeInterval(50), version: "1", isSystemApp: false, lastModified: t0)
        let newestApp = AppItem(id: "app.newest", bundleIdentifier: "app.newest", name: "NewestApp", localizedName: "NewestApp", bundleURL: URL(fileURLWithPath: "/Applications/NewestApp.app"), category: .graphicsAndDesign, addedDate: t0.addingTimeInterval(500), version: "1", isSystemApp: false, lastModified: t0)

        store.reconcileDiscoveredApps([favApp, recentApp, mostApp, newestApp])
        store.toggleFavorite(appID: "app.fav")
        store.usageStats = [
            "app.recent": AppUsageRecord(launchCount: 2, lastLaunchedAt: t0.addingTimeInterval(1000)),
            "app.most": AppUsageRecord(launchCount: 25, lastLaunchedAt: t0.addingTimeInterval(100)),
        ]

        store.preferences.appearance.quickAccessMode = .favorites
        XCTAssertEqual(store.quickAccessApps().map(\.id), ["app.fav"])

        store.preferences.appearance.quickAccessMode = .recentlyUsed
        XCTAssertEqual(store.quickAccessApps().map(\.id), ["app.recent", "app.most"])

        store.preferences.appearance.quickAccessMode = .mostUsed
        XCTAssertEqual(store.quickAccessApps().map(\.id), ["app.most", "app.recent"])

        store.preferences.appearance.quickAccessMode = .recentlyInstalled
        XCTAssertEqual(store.quickAccessApps().first?.id, "app.newest")

        store.preferences.appearance.quickAccessMode = .smartMix
        let mixIDs = store.quickAccessApps(limit: 4).map(\.id)
        XCTAssertEqual(mixIDs.first, "app.fav")
        XCTAssertEqual(Set(mixIDs), Set(["app.fav", "app.recent", "app.most", "app.newest"]))

        // Codable round-trip + legacy decode compatibility
        var prefs = GlassPadPreferences()
        prefs.includeHiddenAppsInSearch = true
        prefs.appearance.quickAccessMode = .mostUsed
        prefs.appearance.backdropSource = .desktopWallpaper
        prefs.appearance.backdropImageBlur = 0.72
        prefs.displayProfiles["display-1"] = DisplayLayoutProfile(floatingRect: nil, gridColumns: 6, presentationModeOverride: .fullscreen)

        let data = try JSONEncoder().encode(prefs)
        let decoded = try JSONDecoder().decode(GlassPadPreferences.self, from: data)
        XCTAssertEqual(decoded.includeHiddenAppsInSearch, true)
        XCTAssertEqual(decoded.appearance.quickAccessMode, .mostUsed)
        XCTAssertEqual(decoded.appearance.backdropSource, .desktopWallpaper)
        XCTAssertEqual(decoded.appearance.backdropImageBlur, 0.72, accuracy: 0.0001)
        XCTAssertEqual(decoded.displayProfiles["display-1"]?.presentationModeOverride, .fullscreen)

        let legacyData = #"{"presentationMode":"floating"}"#.data(using: .utf8)!
        let decodedLegacy = try JSONDecoder().decode(GlassPadPreferences.self, from: legacyData)
        XCTAssertFalse(decodedLegacy.includeHiddenAppsInSearch)
        XCTAssertEqual(decodedLegacy.appearance.backdropSource, .liveWindowBlur)
        XCTAssertEqual(decodedLegacy.appearance.quickAccessMode, .smartMix)
    }
}
