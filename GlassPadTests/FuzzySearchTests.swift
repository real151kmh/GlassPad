import XCTest
@testable import GlassPad

final class FuzzySearchTests: XCTestCase {
    private func makeApp(
        id: String,
        name: String,
        category: BuiltInCategory = .utilities,
        architecture: AppArchitecture = .appleSilicon,
        kind: AppBundleKind = .application
    ) -> AppItem {
        AppItem(
            id: id,
            bundleIdentifier: id,
            name: name,
            localizedName: name,
            bundleURL: URL(fileURLWithPath: "/Applications/\(name).app"),
            category: category,
            addedDate: Date(),
            version: "1.0",
            architecture: architecture,
            kind: kind,
            isSystemApp: false,
            lastModified: Date()
        )
    }

    func testFuzzyRankingAcronymsAliasesFolderBadgesAndSettingsOptIn() {
        let engine = FuzzySearchEngine()
        let apps = [
            makeApp(id: "com.apple.ActivityMonitor", name: "Activity Monitor", category: .utilities),
            makeApp(id: "com.adobe.Photoshop", name: "Photoshop", category: .graphicsAndDesign),
            makeApp(id: "com.microsoft.VSCode", name: "Visual Studio Code", category: .developerTools),
            makeApp(id: "com.apple.Terminal", name: "Terminal", category: .utilities),
            makeApp(id: "com.figma.Desktop", name: "Figma", category: .graphicsAndDesign),
        ]

        // Initials / Acronym matching: am -> Activity Monitor, vs -> Visual Studio Code
        XCTAssertEqual(engine.rank(apps: apps, query: "am", usageStats: [:]).first?.appID, "com.apple.ActivityMonitor")
        XCTAssertEqual(engine.rank(apps: apps, query: "vs", usageStats: [:]).first?.appID, "com.microsoft.VSCode")

        // CamelCase / Alias matching
        let customizations = [
            "com.adobe.Photoshop": AppCustomization(customDisplayName: "PhotoShop Pro", aliases: ["ps", "image editor"])
        ]
        XCTAssertEqual(
            engine.rank(apps: apps, query: "ps", usageStats: [:], customizationsByAppID: customizations).first?.appID,
            "com.adobe.Photoshop"
        )
        XCTAssertEqual(
            engine.rank(apps: apps, query: "image editor", usageStats: [:], customizationsByAppID: customizations).first?.appID,
            "com.adobe.Photoshop"
        )

        // Typo tolerance ("Termnal" -> Terminal)
        XCTAssertEqual(engine.rank(apps: apps, query: "Termnal", usageStats: [:]).first?.appID, "com.apple.Terminal")

        // SearchAll includes folder breadcrumb badge, optional System Settings, and strictly opt-in Quick Commands
        let resultsWithoutCmds = engine.searchAll(
            apps: apps,
            query: "bluetooth",
            usageStats: [:],
            folderBreadcrumbByAppID: [:],
            includeSystemSettings: true,
            includeQuickCommands: false
        )
        XCTAssertTrue(resultsWithoutCmds.contains(where: {
            if case .settingsPane(let pane, _) = $0 { return pane.id == "bluetooth" }
            return false
        }))

        let lockDisabled = engine.searchAll(
            apps: apps,
            query: "lock screen",
            usageStats: [:],
            includeSystemSettings: false,
            includeQuickCommands: false
        )
        XCTAssertFalse(lockDisabled.contains(where: {
            if case .quickCommand(.lockScreen, _) = $0 { return true }
            return false
        }))

        let lockEnabled = engine.searchAll(
            apps: apps,
            query: "lock screen",
            usageStats: [:],
            includeSystemSettings: false,
            includeQuickCommands: true
        )
        XCTAssertTrue(lockEnabled.contains(where: {
            if case .quickCommand(.lockScreen, _) = $0 { return true }
            return false
        }))

        // Nested folder breadcrumb preserved on search hit
        let folderHits = engine.searchAll(
            apps: apps,
            query: "Figma",
            usageStats: [:],
            folderBreadcrumbByAppID: ["com.figma.Desktop": "Design Suite › Prototyping"],
            includeSystemSettings: false,
            includeQuickCommands: false
        )
        XCTAssertEqual(
            folderHits.first,
            .app(appID: "com.figma.Desktop", folderBreadcrumb: "Design Suite › Prototyping", score: folderHits.first?.score ?? 0)
        )
    }

    func testPowerSearchFiltersAndPinnedItems() {
        let engine = FuzzySearchEngine()
        let parsed = ParsedSearchQuery.parse("run: cat:dev arch:intel web: hidden: code")
        XCTAssertTrue(parsed.onlyRunning)
        XCTAssertTrue(parsed.onlyWebApps)
        XCTAssertTrue(parsed.includeHidden)
        XCTAssertEqual(parsed.categoryFilter, "dev")
        XCTAssertEqual(parsed.architectureFilter, .intel)
        XCTAssertEqual(parsed.freeText, "code")

        let apps = [
            makeApp(id: "com.running.arm", name: "Xcode", category: .developerTools, architecture: .appleSilicon),
            makeApp(id: "com.legacy.intel", name: "Legacy Tool", category: .utilities, architecture: .intel),
            makeApp(id: "com.hidden.secret", name: "Secret Utility", category: .utilities, architecture: .universal),
            makeApp(id: "com.safari.webapp", name: "YouTube Web", category: .mediaAndMusic, architecture: .universal, kind: .webApp),
        ]
        let hidden: Set<String> = ["com.hidden.secret"]
        let running: Set<String> = ["com.running.arm"]

        // run:
        let runningHits = engine.searchAll(
            apps: apps,
            hiddenAppIDs: hidden,
            runningBundleIDs: running,
            query: "run:",
            usageStats: [:],
            includeSystemSettings: false,
            includeQuickCommands: false
        )
        XCTAssertEqual(runningHits.map(\.id), ["app:com.running.arm"])

        // cat:dev
        let devHits = engine.searchAll(
            apps: apps,
            hiddenAppIDs: hidden,
            query: "cat:dev",
            usageStats: [:],
            includeSystemSettings: false,
            includeQuickCommands: false
        )
        XCTAssertEqual(devHits.map(\.id), ["app:com.running.arm"])

        // arch:intel
        let intelHits = engine.searchAll(
            apps: apps,
            hiddenAppIDs: hidden,
            query: "arch:intel",
            usageStats: [:],
            includeSystemSettings: false,
            includeQuickCommands: false
        )
        XCTAssertEqual(intelHits.map(\.id), ["app:com.legacy.intel"])

        // web:
        let webHits = engine.searchAll(
            apps: apps,
            hiddenAppIDs: hidden,
            query: "web:",
            usageStats: [:],
            includeSystemSettings: false,
            includeQuickCommands: false
        )
        XCTAssertEqual(webHits.map(\.id), ["app:com.safari.webapp"])

        // hidden: reveals hidden apps even without peekHidden
        let hiddenExcluded = engine.searchAll(
            apps: apps,
            hiddenAppIDs: hidden,
            query: "Secret",
            usageStats: [:],
            peekHidden: false,
            includeSystemSettings: false,
            includeQuickCommands: false
        )
        XCTAssertTrue(hiddenExcluded.isEmpty)

        let hiddenIncluded = engine.searchAll(
            apps: apps,
            hiddenAppIDs: hidden,
            query: "hidden: Secret",
            usageStats: [:],
            peekHidden: false,
            includeSystemSettings: false,
            includeQuickCommands: false
        )
        XCTAssertEqual(hiddenIncluded.map(\.id), ["app:com.hidden.secret"])

        // Pinned items included in unified search
        let pinned = PinnedItem(kind: .shortcut, title: "Morning Focus Routine", shortcutName: "Morning Focus")
        let pinnedHits = engine.searchAll(
            apps: apps,
            pinnedItems: [pinned],
            query: "Morning",
            usageStats: [:],
            includeSystemSettings: false,
            includeQuickCommands: false
        )
        XCTAssertEqual(pinnedHits.first?.id, "pinned:\(pinned.id.uuidString)")
    }
}
