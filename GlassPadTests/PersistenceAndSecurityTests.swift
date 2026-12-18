import XCTest
@testable import GlassPad

final class PersistenceAndSecurityTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("GlassPadPersistenceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testAtomicSaveLoadThemeProfilesCustomizationsAndV1Migration() async throws {
        let fileURL = tempDir.appendingPathComponent("state.json")
        let service = PersistenceService(stateFileURL: fileURL)

        var state = GlassPadState()
        state.entries = [
            .folder(AppFolder(name: "Dev", appIDs: ["com.apple.dt.Xcode", "com.apple.Terminal"], tintColor: .amethyst, previewStyle: .grid2x2, badgeSymbol: "terminal.fill")),
            .app("com.apple.Safari"),
        ]
        state.hiddenAppIDs = ["com.adobe.Helper"]
        state.favoriteAppIDs = ["com.apple.Safari"]
        state.customCategories = [CustomCategory(name: "Daily", symbolName: "star", appIDs: ["com.apple.Safari"])]
        state.appCustomizations = [
            "com.apple.Safari": AppCustomization(
                customDisplayName: "Web",
                aliases: ["browser"],
                customIcon: .sfSymbol(name: "globe", symbolColor: .defaultOcean, backgroundColor: .slateGraphite)
            )
        ]
        state.categoryOrder = ["smart:all", "smart:favorites"]
        state.themeProfiles = [ThemeProfile(name: "Studio", isBuiltIn: false, appearance: AppearanceSettings())]
        state.preferences.presentationMode = .fullscreen
        state.preferences.customScanDirectories = ["/opt/homebrew/Caskroom"]

        try await service.saveState(state)
        let loaded = await service.loadState()
        XCTAssertEqual(loaded.schemaVersion, GlassPadState.currentSchemaVersion)
        XCTAssertEqual(loaded.entries.first?.folder?.previewStyle, .grid2x2)
        XCTAssertEqual(loaded.appCustomizations["com.apple.Safari"]?.customDisplayName, "Web")
        XCTAssertEqual(loaded.themeProfiles.first?.name, "Studio")

        // Verify v1.0 JSON migrates cleanly into v2
        let v1JSON = """
        {
          "schemaVersion": 1,
          "entries": [],
          "hiddenAppIDs": ["com.test.helper"],
          "favoriteAppIDs": [],
          "customCategories": [],
          "usageStats": {},
          "preferences": {
            "presentationMode": "floating",
            "layoutMode": "continuous",
            "sortOrder": "custom",
            "visibilityMode": "dockAndMenuBar",
            "hotKeyEnabled": true,
            "hotKey": { "keyCode": 49, "modifiers": 2048 },
            "autoDismissOnClickOutside": true,
            "autoDismissOnLaunch": true,
            "snapFloatingToCenter": false,
            "glassStyle": "clear",
            "glassTintIntensity": 0.22,
            "glassTintColor": { "red": 0.2, "green": 0.5, "blue": 0.9 },
            "gridColumns": 6,
            "gridRows": 4,
            "iconSize": 80,
            "showLabels": true,
            "labelLineLimit": 1,
            "showRunningIndicators": true,
            "showCategoryBar": true,
            "customScanDirectories": []
          }
        }
        """
        let migrated = try await service.decodeValidated(from: Data(v1JSON.utf8))
        XCTAssertEqual(migrated.schemaVersion, GlassPadState.currentSchemaVersion)
        XCTAssertEqual(migrated.preferences.appearance.glassStyle, .clear)
        XCTAssertEqual(migrated.preferences.appearance.gridColumns, 6)
        XCTAssertEqual(migrated.preferences.appearance.iconSize, 80)
    }

    func testRejectsOversizedMalformedSchemaTraversalAndUnsafeCustomIconNames() async throws {
        let service = PersistenceService(stateFileURL: tempDir.appendingPathComponent("state.json"))

        // 1. Oversized payload (> 5 MB)
        let oversized = Data(repeating: 0x20, count: StateValidator.maxPayloadBytes + 128)
        do {
            _ = try await service.decodeValidated(from: oversized)
            XCTFail("Expected payloadTooLarge error")
        } catch let error as BackupValidationError {
            XCTAssertEqual(error, .payloadTooLarge(maxBytes: StateValidator.maxPayloadBytes))
        }

        // 2. Malformed JSON
        do {
            _ = try await service.decodeValidated(from: Data("{broken json".utf8))
            XCTFail("Expected malformedJSON error")
        } catch let error as BackupValidationError {
            if case .malformedJSON = error {} else { XCTFail("Unexpected error: \(error)") }
        }

        // 3. Unsupported schema version
        var badVersion = GlassPadState()
        badVersion.schemaVersion = 99
        let badVersionData = try JSONEncoder().encode(badVersion)
        do {
            _ = try await service.decodeValidated(from: badVersionData)
            XCTFail("Expected unsupportedSchemaVersion")
        } catch let error as BackupValidationError {
            XCTAssertEqual(error, .unsupportedSchemaVersion(99))
        }

        // 4. Hostile directory traversal
        var traversalState = GlassPadState()
        traversalState.preferences.customScanDirectories = ["/Applications/../../etc"]
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let traversalData = try encoder.encode(traversalState)
        do {
            _ = try await service.decodeValidated(from: traversalData)
            XCTFail("Expected invalidScanDirectory error")
        } catch let error as BackupValidationError {
            if case .invalidScanDirectory = error {} else { XCTFail("Unexpected error: \(error)") }
        }

        // 5. Unsafe custom icon filenames
        XCTAssertThrowsError(try StateValidator.validateSafeCustomIconFilename("../evil.png"))
        XCTAssertThrowsError(try StateValidator.validateSafeCustomIconFilename("/etc/passwd"))
        XCTAssertThrowsError(try StateValidator.validateSafeCustomIconFilename("script.sh"))
        XCTAssertEqual(try StateValidator.validateSafeCustomIconFilename("icon-123.png"), "icon-123.png")
    }

    @MainActor
    func testHardenedValidationResolvesSymlinksContainmentAndUpgradeWhatsNew() throws {
        // 1. validateDirectoryPath canonicalizes symlinks
        let linkParent = tempDir.appendingPathComponent("LinkTarget", isDirectory: true)
        let linkURL = tempDir.appendingPathComponent("AliasDir", isDirectory: true)
        try FileManager.default.createDirectory(at: linkParent, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: linkParent)
        let validatedDir = try StateValidator.validateDirectoryPath(linkURL.path)
        XCTAssertEqual(validatedDir, linkParent.resolvingSymlinksInPath().standardizedFileURL.path)

        // 2. Arbitrary external customBackdropPath is stripped and resets to liveWindowBlur; invalid dockShortcutPath is cleared
        var dirtyState = GlassPadState()
        dirtyState.preferences.appearance.backdropSource = .customImage
        dirtyState.preferences.appearance.customBackdropPath = "/etc/passwd"
        dirtyState.preferences.dockShortcutPath = "/Applications/NotAShortcut.txt"
        let sanitized = try StateValidator.validateAndSanitize(dirtyState)
        XCTAssertNil(sanitized.preferences.appearance.customBackdropPath)
        XCTAssertEqual(sanitized.preferences.appearance.backdropSource, .liveWindowBlur)
        XCTAssertNil(sanitized.preferences.dockShortcutPath)

        // 3. Executable/script extensions in imported pinned files are rejected
        var evilPinState = GlassPadState()
        evilPinState.entries = [.pinned(PinnedItem(kind: .file, title: "Runner", targetPath: "/tmp/evil.sh"))]
        XCTAssertThrowsError(try StateValidator.validateAndSanitize(evilPinState))

        // 4. Upgrade prompt triggers only when upgraded and clears once marked seen
        let store = GlassPadStore(
            discoveryService: AppDiscoveryService(),
            persistenceService: PersistenceService(stateFileURL: tempDir.appendingPathComponent("upgrade.json")),
            iconCacheService: IconCacheService()
        )
        store.updatePreferences {
            $0.hasCompletedOnboarding = true
            $0.lastSeenWhatsNewVersion = "1.3.8"
        }
        store.presentWhatsNewIfUpgraded()
        XCTAssertTrue(store.showWhatsNewSheet)
        store.markWhatsNewSeen()
        XCTAssertFalse(store.showWhatsNewSheet)
        XCTAssertEqual(store.preferences.lastSeenWhatsNewVersion, GlassPadStore.currentAppVersion)
    }
}
