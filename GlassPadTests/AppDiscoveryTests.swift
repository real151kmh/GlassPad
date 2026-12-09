import XCTest
@testable import GlassPad

final class AppDiscoveryTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("GlassPadDiscoveryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    func testDiscoveryExcludesNestedHelpersBrokenSymlinksCorruptPlistsAndDeduplicates() async throws {
        let primaryDir = tempRoot.appendingPathComponent("PrimaryApps", isDirectory: true)
        let secondaryDir = tempRoot.appendingPathComponent("SecondaryApps", isDirectory: true)
        let caskStore = tempRoot.appendingPathComponent("CaskroomStore", isDirectory: true)
        try FileManager.default.createDirectory(at: primaryDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: secondaryDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: caskStore, withIntermediateDirectories: true)

        // 1. Valid app with nested helper inside Contents/Helpers/Helper.app
        let mainApp = try createMockApp(
            in: primaryDir,
            folderName: "AlphaEditor.app",
            plist: [
                "CFBundleIdentifier": "com.example.alpha",
                "CFBundleName": "AlphaEditor",
                "CFBundleDisplayName": "Alpha Editor",
                "CFBundlePackageType": "APPL",
                "CFBundleShortVersionString": "2.1",
                "CFBundleVersion": "210",
                "LSApplicationCategoryType": "public.app-category.developer-tools",
            ]
        )
        let nestedHelpersDir = mainApp.appendingPathComponent("Contents/Helpers", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedHelpersDir, withIntermediateDirectories: true)
        _ = try createMockApp(
            in: nestedHelpersDir,
            folderName: "NestedHelper.app",
            plist: [
                "CFBundleIdentifier": "com.example.alpha.helper",
                "CFBundleName": "NestedHelper",
                "CFBundlePackageType": "APPL",
            ]
        )

        // 2. Duplicate bundle ID in secondary directory (must be deduplicated)
        _ = try createMockApp(
            in: secondaryDir,
            folderName: "AlphaEditorCopy.app",
            plist: [
                "CFBundleIdentifier": "com.example.alpha",
                "CFBundleName": "AlphaDuplicate",
                "CFBundlePackageType": "APPL",
            ]
        )

        // 3. Homebrew-style symlinks pointing to identical canonical .app
        let realCaskApp = try createMockApp(
            in: caskStore,
            folderName: "BrewTool.app",
            plist: [
                "CFBundleIdentifier": "com.example.brewtool",
                "CFBundleName": "BrewTool",
                "CFBundlePackageType": "APPL",
            ]
        )
        try FileManager.default.createSymbolicLink(
            at: primaryDir.appendingPathComponent("BrewTool.app"),
            withDestinationURL: realCaskApp
        )
        try FileManager.default.createSymbolicLink(
            at: secondaryDir.appendingPathComponent("BrewToolAlias.app"),
            withDestinationURL: realCaskApp
        )

        // 4. Background-only app (must be excluded)
        _ = try createMockApp(
            in: primaryDir,
            folderName: "AgentDaemon.app",
            plist: [
                "CFBundleIdentifier": "com.example.daemon",
                "CFBundleName": "AgentDaemon",
                "CFBundlePackageType": "APPL",
                "LSBackgroundOnly": true,
            ]
        )

        // 5. Corrupt Info.plist app (must not crash, must be skipped)
        let corruptApp = primaryDir.appendingPathComponent("Corrupt.app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: corruptApp, withIntermediateDirectories: true)
        try Data("NOT A VALID PLIST".utf8).write(to: corruptApp.appendingPathComponent("Info.plist"))

        // 6. Broken symlink and symlink cycle
        let brokenLink = primaryDir.appendingPathComponent("Broken.app")
        try FileManager.default.createSymbolicLink(at: brokenLink, withDestinationURL: tempRoot.appendingPathComponent("DoesNotExist.app"))

        let cycleDir = primaryDir.appendingPathComponent("CycleSubdir", isDirectory: true)
        try FileManager.default.createDirectory(at: cycleDir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: cycleDir.appendingPathComponent("LoopBack"), withDestinationURL: primaryDir)

        let service = AppDiscoveryService()
        let discovered = await service.discoverApps(in: [primaryDir, secondaryDir])

        XCTAssertEqual(discovered.count, 2)
        let alpha = try XCTUnwrap(discovered.first(where: { $0.bundleIdentifier == "com.example.alpha" }))
        XCTAssertEqual(alpha.localizedName, "Alpha Editor")
        XCTAssertEqual(alpha.category, .developerTools)
        XCTAssertEqual(alpha.version, "2.1")
        XCTAssertEqual(alpha.buildVersion, "210")
        XCTAssertEqual(alpha.bundleURL.standardizedFileURL, mainApp.resolvingSymlinksInPath().standardizedFileURL)
    }

    func testClutterSuggestionEngineIdentifiesHelpersAndExcludesSystemApps() {
        let now = Date()
        let apps = [
            AppItem(id: "com.adobe.Uninstaller", bundleIdentifier: "com.adobe.Uninstaller", name: "Adobe Uninstaller", localizedName: "Adobe Uninstaller", bundleURL: URL(fileURLWithPath: "/Applications/Adobe Uninstaller.app"), category: .utilities, addedDate: now, version: "1.0", isSystemApp: false, lastModified: now),
            AppItem(id: "com.apple.Safari", bundleIdentifier: "com.apple.Safari", name: "Safari", localizedName: "Safari", bundleURL: URL(fileURLWithPath: "/System/Applications/Safari.app"), category: .productivity, addedDate: now, version: "18.0", isSystemApp: true, lastModified: now),
            AppItem(id: "com.figma.Desktop", bundleIdentifier: "com.figma.Desktop", name: "Figma", localizedName: "Figma", bundleURL: URL(fileURLWithPath: "/Applications/Figma.app"), category: .graphicsAndDesign, addedDate: now, version: "1.0", isSystemApp: false, lastModified: now),
        ]

        let suggestions = ClutterSuggestionEngine.suggestClutterApps(from: apps, alreadyHidden: [])
        XCTAssertEqual(suggestions.map(\.id), ["com.adobe.Uninstaller"])
    }

    func testDiscoveryExcludesDuplicateSiriAssistantAgent() async throws {
        let dir = tempRoot.appendingPathComponent("SystemApps", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        _ = try createMockApp(
            in: dir,
            folderName: "Siri.app",
            plist: [
                "CFBundleIdentifier": "com.apple.siri.launcher",
                "CFBundleName": "Siri",
                "CFBundlePackageType": "APPL",
            ]
        )
        _ = try createMockApp(
            in: dir,
            folderName: "Siri AI.app",
            plist: [
                "CFBundleIdentifier": "com.apple.campo",
                "CFBundleName": "Siri",
                "CFBundlePackageType": "APPL",
            ]
        )

        let service = AppDiscoveryService()
        let discovered = await service.discoverApps(in: [dir])
        XCTAssertEqual(discovered.map(\.bundleIdentifier), ["com.apple.siri.launcher"])
    }

    @discardableResult
    private func createMockApp(in parent: URL, folderName: String, plist: [String: Any]) throws -> URL {
        let appURL = parent.appendingPathComponent(folderName, isDirectory: true)
        let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contentsURL, withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contentsURL.appendingPathComponent("Info.plist"))
        return appURL
    }
}
