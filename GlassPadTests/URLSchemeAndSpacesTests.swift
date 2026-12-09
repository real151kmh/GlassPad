import XCTest
@testable import GlassPad

@MainActor
final class URLSchemeAndSpacesTests: XCTestCase {
    private func makeIsolatedStore() -> GlassPadStore {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("GlassPadSpacesTest-\(UUID().uuidString).json")
        return GlassPadStore(
            discoveryService: AppDiscoveryService(),
            persistenceService: PersistenceService(stateFileURL: tempURL),
            iconCacheService: IconCacheService()
        )
    }

    func testURLSchemeRouterValidAndHostileInputs() throws {
        XCTAssertEqual(try URLSchemeRouter.parse(XCTUnwrap(URL(string: "glasspad://toggle"))), .toggle)
        XCTAssertEqual(try URLSchemeRouter.parse(XCTUnwrap(URL(string: "glasspad://settings"))), .openSettings)
        XCTAssertEqual(
            try URLSchemeRouter.parse(XCTUnwrap(URL(string: "glasspad://open?space=Work&category=Developer%20Tools&folder=IDEs"))),
            .open(space: "Work", category: "Developer Tools", folder: "IDEs")
        )
        XCTAssertEqual(
            try URLSchemeRouter.parse(XCTUnwrap(URL(string: "glasspad://search?q=xcode"))),
            .search(query: "xcode")
        )
        XCTAssertEqual(
            try URLSchemeRouter.parse(XCTUnwrap(URL(string: "glasspad://mode?value=fullscreen"))),
            .setMode(.fullscreen)
        )
        XCTAssertEqual(
            try URLSchemeRouter.parse(XCTUnwrap(URL(string: "glasspad://era?value=tahoe"))),
            .setEra(.tahoe26)
        )

        // Reject hostile / malformed inputs
        XCTAssertThrowsError(try URLSchemeRouter.parse(XCTUnwrap(URL(string: "http://toggle"))))
        XCTAssertThrowsError(try URLSchemeRouter.parse(XCTUnwrap(URL(string: "glasspad://exec?cmd=rm"))))
        XCTAssertThrowsError(try URLSchemeRouter.parse(XCTUnwrap(URL(string: "glasspad://search?q=../etc/passwd"))))
        XCTAssertThrowsError(try URLSchemeRouter.parse(XCTUnwrap(URL(string: "glasspad://search?q="))))
        let oversized = String(repeating: "a", count: 140)
        XCTAssertThrowsError(try URLSchemeRouter.parse(XCTUnwrap(URL(string: "glasspad://search?q=\(oversized)"))))
    }

    func testLauncherSpacesIsolationAndDisplayAutoSwitch() throws {
        let store = makeIsolatedStore()
        let app1 = AppItem(
            id: "com.test.one",
            bundleIdentifier: "com.test.one",
            name: "One",
            localizedName: "One",
            bundleURL: URL(fileURLWithPath: "/Applications/One.app"),
            category: .productivity,
            addedDate: Date(),
            version: "1.0",
            isSystemApp: false,
            lastModified: Date()
        )
        let app2 = AppItem(
            id: "com.test.two",
            bundleIdentifier: "com.test.two",
            name: "Two",
            localizedName: "Two",
            bundleURL: URL(fileURLWithPath: "/Applications/Two.app"),
            category: .developerTools,
            addedDate: Date(),
            version: "1.0",
            isSystemApp: false,
            lastModified: Date()
        )
        store.reconcileDiscoveredApps([app1, app2])
        store.toggleFavorite(appID: app1.id)

        let work = try XCTUnwrap(store.createSpace(name: "Work", symbolName: "briefcase", copyCurrentLayout: false))
        XCTAssertEqual(store.activeSpaceID, work.id)
        XCTAssertFalse(store.isFavorite(app1.id))

        store.hideApps([app2.id])
        XCTAssertTrue(store.isAppHidden(app2.id))

        store.updateSpaceRule(id: work.id, rule: .externalMonitorConnected)
        store.switchToSpace(index: 0)
        XCTAssertFalse(store.isAppHidden(app2.id))
        XCTAssertTrue(store.isFavorite(app1.id))

        // Auto-switch when external display connects
        store.evaluateAutoSwitchSpace(hasExternalDisplay: true, activeDisplayKey: "DELL-U2723QE")
        XCTAssertEqual(store.activeSpaceID, work.id)

        // Delete guard prevents deleting the last Space
        store.deleteSpace(id: work.id)
        XCTAssertEqual(store.spaces.count, 1)
        let lastID = try XCTUnwrap(store.spaces.first?.id)
        store.deleteSpace(id: lastID)
        XCTAssertEqual(store.spaces.count, 1)
    }

    func testDockShortcutManagerInstallValidateRemoveAndExclusions() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("GlassPadShortcutTest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        // Create a synthetic valid embedded GlassPad Launcher template bundle
        let template = root.appendingPathComponent("Template/GlassPad Launcher.app", isDirectory: true)
        try fm.createDirectory(at: template.appendingPathComponent("Contents/MacOS", isDirectory: true), withIntermediateDirectories: true)
        let templatePlist: [String: Any] = [
            "CFBundleIdentifier": DockShortcutManager.shortcutBundleID,
            "CFBundleName": "GlassPad Launcher",
            "LSUIElement": true,
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: templatePlist, format: .xml, options: 0)
        try plistData.write(to: template.appendingPathComponent("Contents/Info.plist"))

        XCTAssertTrue(DockShortcutManager.isValidShortcutBundle(at: template))

        let installDest = root.appendingPathComponent("Applications/GlassPad Launcher.app", isDirectory: true)
        let installed = try DockShortcutManager.installShortcut(to: installDest, templateURL: template)
        XCTAssertTrue(DockShortcutManager.isValidShortcutBundle(at: installed))

        // AppDiscoveryService must exclude com.151kmh.GlassPad.Launcher bundles so the shortcut never shows inside the grid
        let discovery = AppDiscoveryService()
        let result = await discovery.discoverAppsWithMetrics(customDirectories: [installDest.deletingLastPathComponent().path])
        XCTAssertFalse(result.apps.contains(where: { $0.bundleIdentifier == DockShortcutManager.shortcutBundleID }))

        // Non-shortcut bundles must never be deleted by removeShortcut
        let unrelatedBundle = root.appendingPathComponent("Applications/OtherApp.app", isDirectory: true)
        try fm.createDirectory(at: unrelatedBundle.appendingPathComponent("Contents", isDirectory: true), withIntermediateDirectories: true)
        let otherPlist = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": "com.example.OtherApp"],
            format: .xml,
            options: 0
        )
        try otherPlist.write(to: unrelatedBundle.appendingPathComponent("Contents/Info.plist"))
        try DockShortcutManager.removeShortcut(at: unrelatedBundle)
        XCTAssertTrue(fm.fileExists(atPath: unrelatedBundle.path))

        // Valid shortcut bundle is removed cleanly
        try DockShortcutManager.removeShortcut(at: installed)
        XCTAssertFalse(fm.fileExists(atPath: installed.path))

        // Protected /Applications/GlassPad.app destination must throw
        XCTAssertThrowsError(
            try DockShortcutManager.installShortcut(
                to: URL(fileURLWithPath: "/Applications/GlassPad.app", isDirectory: true),
                templateURL: template
            )
        )
    }

    func testBackgroundOnlyAndSeparateSettingsPreferencesRoundTrip() throws {
        var prefs = GlassPadPreferences()
        prefs.visibilityMode = .backgroundOnly
        prefs.showSettingsInDockWhenOpen = true
        prefs.directLaunchOpensSettings = true
        prefs.dockShortcutPath = "/Users/test/Applications/GlassPad Launcher.app"

        XCTAssertFalse(prefs.visibilityMode.showsDockIcon)
        XCTAssertFalse(prefs.visibilityMode.showsMenuBarIcon)

        let data = try JSONEncoder().encode(prefs)
        let decoded = try JSONDecoder().decode(GlassPadPreferences.self, from: data)
        XCTAssertEqual(decoded.visibilityMode, .backgroundOnly)
        XCTAssertTrue(decoded.showSettingsInDockWhenOpen)
        XCTAssertTrue(decoded.directLaunchOpensSettings)
        XCTAssertEqual(decoded.dockShortcutPath, "/Users/test/Applications/GlassPad Launcher.app")
    }
}
