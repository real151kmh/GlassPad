import AppKit
import XCTest
@testable import GlassPad

@MainActor
final class WindowZOrderAndPagingTests: XCTestCase {
    func testSettingsWindowLevelAlwaysExceedsVisibleLauncherPanelLevel() {
        // Hidden launcher -> Settings runs at standard .normal level
        XCTAssertEqual(
            SettingsWindowController.resolvedWindowLevel(launcherLevel: WindowLevelPolicy.floatingLauncherLevel, launcherVisible: false, launcherIsFullscreen: false),
            .normal
        )
        XCTAssertEqual(
            SettingsWindowController.resolvedWindowLevel(launcherLevel: nil, launcherVisible: true, launcherIsFullscreen: false),
            .normal
        )

        // Visible floating launcher outside Settings preview -> Settings stays .normal (never blocks other apps/System Settings)
        let normalFloatingLauncher = WindowLevelPolicy.resolvedLauncherLevel(mode: .floating, settingsOpen: false)
        XCTAssertEqual(normalFloatingLauncher.rawValue, Int(CGWindowLevelForKey(.statusWindow)) + 1)
        XCTAssertEqual(
            SettingsWindowController.resolvedWindowLevel(
                launcherLevel: normalFloatingLauncher,
                launcherVisible: true,
                launcherIsFullscreen: false,
                isSettingsPreview: false
            ),
            .normal
        )

        // Floating preview while Settings open -> launcher is .floating and Settings sits strictly above it
        let floatingPreviewLauncher = WindowLevelPolicy.resolvedLauncherLevel(mode: .floating, settingsOpen: true)
        XCTAssertEqual(floatingPreviewLauncher, .floating)
        XCTAssertEqual(
            SettingsWindowController.resolvedWindowLevel(
                launcherLevel: floatingPreviewLauncher,
                launcherVisible: true,
                launcherIsFullscreen: false,
                isSettingsPreview: true
            ).rawValue,
            NSWindow.Level.floating.rawValue + 1
        )

        // Fullscreen preview while Settings open -> launcher is .floating, Settings is .floating + 1
        let fullscreenPreviewLauncher = WindowLevelPolicy.resolvedLauncherLevel(mode: .fullscreen, settingsOpen: true)
        XCTAssertEqual(fullscreenPreviewLauncher, .floating)
        let fullscreenSettingsLevel = SettingsWindowController.resolvedWindowLevel(
            launcherLevel: fullscreenPreviewLauncher,
            launcherVisible: true,
            launcherIsFullscreen: true,
            isSettingsPreview: true
        )
        XCTAssertEqual(fullscreenSettingsLevel.rawValue, NSWindow.Level.floating.rawValue + 1)
        XCTAssertGreaterThan(fullscreenSettingsLevel.rawValue, fullscreenPreviewLauncher.rawValue)

        // Normal fullscreen launcher (Settings closed OR Settings open outside live preview) -> launcher stays statusWindow + 2 and Settings drops to .normal
        let fullscreenLauncherLevel = WindowLevelPolicy.resolvedLauncherLevel(mode: .fullscreen, settingsOpen: false)
        XCTAssertEqual(fullscreenLauncherLevel.rawValue, Int(CGWindowLevelForKey(.statusWindow)) + 2)
        XCTAssertEqual(
            SettingsWindowController.resolvedWindowLevel(
                launcherLevel: fullscreenLauncherLevel,
                launcherVisible: true,
                launcherIsFullscreen: true,
                isSettingsPreview: false
            ),
            .normal
        )
        XCTAssertEqual(
            WindowLevelPolicy.resolvedAuxiliaryPanelLevel(baseLevel: .floating, highestAppWindowLevel: fullscreenSettingsLevel).rawValue,
            fullscreenSettingsLevel.rawValue + 2
        )
        XCTAssertEqual(
            WindowLevelPolicy.resolvedAuxiliaryPanelLevel(baseLevel: .floating, highestAppWindowLevel: fullscreenLauncherLevel).rawValue,
            fullscreenLauncherLevel.rawValue + 2
        )
        XCTAssertEqual(
            WindowLevelPolicy.resolvedAuxiliaryPanelLevel(baseLevel: .modalPanel, highestAppWindowLevel: .normal),
            .modalPanel
        )

        // Collection behavior keeps launcher out of Mission Control, Exposé, and Cmd+` window cycling
        let behavior = LauncherWindowController.launcherCollectionBehavior
        XCTAssertTrue(behavior.contains(.canJoinAllSpaces))
        XCTAssertTrue(behavior.contains(.fullScreenAuxiliary))
        XCTAssertTrue(behavior.contains(.stationary))
        XCTAssertTrue(behavior.contains(.transient))
        XCTAssertTrue(behavior.contains(.ignoresCycle))
    }

    func testFloatingWindowSnapperBehavior() {
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let windowSize = NSSize(width: 800, height: 600)
        let exactCenter = FloatingWindowSnapper.centeredOrigin(for: windowSize, in: visible)
        XCTAssertEqual(exactCenter, NSPoint(x: 320, y: 150))

        // Dead-center magnetic pull within 34pt
        let nearCenter = FloatingWindowSnapper.evaluate(
            frame: NSRect(x: exactCenter.x + 20, y: exactCenter.y + 20, width: 800, height: 600),
            visibleFrame: visible,
            enabled: true,
            bypassModifierHeld: false
        )
        XCTAssertTrue(nearCenter.snappedBoth)
        XCTAssertEqual(nearCenter.origin, exactCenter)

        // Horizontal-only axis snap (within 24pt on X, outside on Y)
        let horizontalOnly = FloatingWindowSnapper.evaluate(
            frame: NSRect(x: exactCenter.x + 18, y: exactCenter.y + 60, width: 800, height: 600),
            visibleFrame: visible,
            enabled: true,
            bypassModifierHeld: false
        )
        XCTAssertTrue(horizontalOnly.snappedX)
        XCTAssertFalse(horizontalOnly.snappedY)
        XCTAssertEqual(horizontalOnly.origin, NSPoint(x: exactCenter.x, y: exactCenter.y + 60))

        // Vertical-only axis snap (within 24pt on Y, outside on X)
        let verticalOnly = FloatingWindowSnapper.evaluate(
            frame: NSRect(x: exactCenter.x - 80, y: exactCenter.y - 18, width: 800, height: 600),
            visibleFrame: visible,
            enabled: true,
            bypassModifierHeld: false
        )
        XCTAssertFalse(verticalOnly.snappedX)
        XCTAssertTrue(verticalOnly.snappedY)
        XCTAssertEqual(verticalOnly.origin, NSPoint(x: exactCenter.x - 80, y: exactCenter.y))

        // Outside thresholds -> unchanged
        let farFrame = NSRect(x: exactCenter.x + 40, y: exactCenter.y + 40, width: 800, height: 600)
        let unsnapped = FloatingWindowSnapper.evaluate(
            frame: farFrame,
            visibleFrame: visible,
            enabled: true,
            bypassModifierHeld: false
        )
        XCTAssertFalse(unsnapped.snappedAny)
        XCTAssertEqual(unsnapped.origin, farFrame.origin)

        // Option bypass & disabled toggle
        let bypassed = FloatingWindowSnapper.evaluate(
            frame: NSRect(x: exactCenter.x + 4, y: exactCenter.y + 4, width: 800, height: 600),
            visibleFrame: visible,
            enabled: true,
            bypassModifierHeld: true
        )
        XCTAssertFalse(bypassed.snappedAny)

        let disabled = FloatingWindowSnapper.evaluate(
            frame: NSRect(x: exactCenter.x + 4, y: exactCenter.y + 4, width: 800, height: 600),
            visibleFrame: visible,
            enabled: false,
            bypassModifierHeld: false
        )
        XCTAssertFalse(disabled.snappedAny)
    }

    func testSaveFloatingFrameQuietlyUpdatesRectsWithoutFiringPreferencesCallback() {
        let store = GlassPadStore()
        var callbackCount = 0
        store.onPreferencesChanged = { _ in
            callbackCount += 1
        }

        let targetRect = CodableRect(NSRect(x: 180, y: 120, width: 1080, height: 700))
        store.saveFloatingFrameQuietly(targetRect, forDisplayKey: "display-1")

        XCTAssertEqual(callbackCount, 0)
        XCTAssertEqual(store.preferences.floatingWindowRect, targetRect)
        XCTAssertEqual(store.preferences.floatingWindowRectsByDisplay["display-1"], targetRect)
        XCTAssertEqual(store.preferences.displayProfiles["display-1"]?.floatingRect, targetRect)
    }

    func testScrollPageGateLocksAxisAndCommitsAtMostOnePagePerSwipe() {
        var gate = ScrollPageGate()

        // Predominantly vertical swipe is ignored when vertical stepping is disabled
        let vertical = gate.process(
            deltaX: 2,
            deltaY: -40,
            phase: .began,
            momentumPhase: [],
            hasPreciseDeltas: true,
            allowVerticalStepping: false,
            timestamp: 1.0
        )
        XCTAssertFalse(vertical.consumed)
        XCTAssertNil(vertical.pageDelta)

        // Reset via .ended
        _ = gate.process(
            deltaX: 0,
            deltaY: 0,
            phase: .ended,
            momentumPhase: [],
            hasPreciseDeltas: true,
            allowVerticalStepping: false,
            timestamp: 1.1
        )

        // Deliberate horizontal swipe across threshold commits exactly 1 page, never 2+
        let began = gate.process(
            deltaX: -20,
            deltaY: 1,
            phase: .began,
            momentumPhase: [],
            hasPreciseDeltas: true,
            allowVerticalStepping: false,
            timestamp: 2.0
        )
        XCTAssertTrue(began.consumed)
        XCTAssertNil(began.pageDelta)

        let subThreshold = gate.process(
            deltaX: -30,
            deltaY: 0,
            phase: .changed,
            momentumPhase: [],
            hasPreciseDeltas: true,
            allowVerticalStepping: false,
            timestamp: 2.01
        )
        XCTAssertTrue(subThreshold.consumed)
        XCTAssertNil(subThreshold.pageDelta)

        let commit = gate.process(
            deltaX: -75,
            deltaY: 0,
            phase: .changed,
            momentumPhase: [],
            hasPreciseDeltas: true,
            allowVerticalStepping: false,
            timestamp: 2.02
        )
        XCTAssertTrue(commit.consumed)
        XCTAssertEqual(commit.pageDelta, 1)

        // Additional finger movement in the same gesture is absorbed
        let postCommit = gate.process(
            deltaX: -140,
            deltaY: 0,
            phase: .changed,
            momentumPhase: [],
            hasPreciseDeltas: true,
            allowVerticalStepping: false,
            timestamp: 2.03
        )
        XCTAssertTrue(postCommit.consumed)
        XCTAssertNil(postCommit.pageDelta)

        // Momentum frames after finger release MUST NOT trigger additional pages
        let momentum = gate.process(
            deltaX: -180,
            deltaY: 0,
            phase: [],
            momentumPhase: .changed,
            hasPreciseDeltas: true,
            allowVerticalStepping: false,
            timestamp: 2.05
        )
        XCTAssertTrue(momentum.consumed)
        XCTAssertNil(momentum.pageDelta)

        _ = gate.process(
            deltaX: 0,
            deltaY: 0,
            phase: [],
            momentumPhase: .ended,
            hasPreciseDeltas: true,
            allowVerticalStepping: false,
            timestamp: 2.2
        )

        // Fresh gesture allows reverse direction
        _ = gate.process(deltaX: 20, deltaY: 0, phase: .began, momentumPhase: [], hasPreciseDeltas: true, allowVerticalStepping: false, timestamp: 3.0)
        let reverseCommit = gate.process(deltaX: 110, deltaY: 0, phase: .changed, momentumPhase: [], hasPreciseDeltas: true, allowVerticalStepping: false, timestamp: 3.02)
        XCTAssertEqual(reverseCommit.pageDelta, -1)
    }

    func testDiscreteMouseWheelAppliesCooldown() {
        var gate = ScrollPageGate()
        let first = gate.process(deltaX: -5, deltaY: 0, phase: [], momentumPhase: [], hasPreciseDeltas: false, allowVerticalStepping: false, timestamp: 10.0)
        XCTAssertEqual(first.pageDelta, 1)

        let tooSoon = gate.process(deltaX: -5, deltaY: 0, phase: [], momentumPhase: [], hasPreciseDeltas: false, allowVerticalStepping: false, timestamp: 10.12)
        XCTAssertNil(tooSoon.pageDelta)

        let afterCooldown = gate.process(deltaX: -5, deltaY: 0, phase: [], momentumPhase: [], hasPreciseDeltas: false, allowVerticalStepping: false, timestamp: 10.35)
        XCTAssertEqual(afterCooldown.pageDelta, 1)
    }

    func testMacOSVersionPresetsAreVersionMatchedAndNeutralDark() {
        let mac27 = MacOSLauncherPreset.forMacOSVersion(27)
        XCTAssertEqual(mac27.era, .refined27)
        XCTAssertEqual(mac27.presentationMode, .floating)
        XCTAssertEqual(mac27.layoutMode, .continuous)
        XCTAssertTrue(mac27.glassTintColor.isAchromatic)
        XCTAssertEqual(mac27.gridColumns, 6)
        XCTAssertEqual(mac27.gridRows, 4)
        XCTAssertEqual(mac27.iconSize, 76)
        XCTAssertEqual(mac27.gridSpacing, 10)
        XCTAssertTrue(mac27.showCategoryBar)

        let mac26 = MacOSLauncherPreset.forMacOSVersion(26)
        XCTAssertEqual(mac26.era, .tahoe26)
        XCTAssertEqual(mac26.glassStyle, .clear)
        XCTAssertEqual(mac26.presentationMode, .floating)
        XCTAssertTrue(mac26.glassTintColor.isAchromatic)
        XCTAssertEqual(mac26.gridColumns, 6)
        XCTAssertEqual(mac26.gridRows, 4)
        XCTAssertEqual(mac26.iconSize, 74)
        XCTAssertEqual(mac26.gridSpacing, 10)

        let legacy = MacOSLauncherPreset.forMacOSVersion(15)
        XCTAssertEqual(legacy.era, .classicFrosted)
        XCTAssertEqual(legacy.presentationMode, .fullscreen)
        XCTAssertEqual(legacy.layoutMode, .paged)
        XCTAssertEqual(legacy.gridColumns, 7)
        XCTAssertEqual(legacy.gridRows, 5)
        XCTAssertEqual(legacy.iconSize, 94)
        XCTAssertEqual(legacy.gridSpacing, 20)
        XCTAssertFalse(legacy.showCategoryBar)
        XCTAssertTrue(legacy.glassTintColor.isAchromatic)

        for preset in ThemeProfile.builtInPresets {
            XCTAssertTrue(preset.appearance.glassTintColor.isAchromatic, "Preset \(preset.name) should have a neutral tint")
        }
    }

    func testDynamicFloatingHeightOnlyActivatesDuringSearch() {
        // Switching categories while search is empty must never shrink the floating window.
        XCTAssertFalse(LauncherWindowController.shouldApplyDynamicSearchHeight(isSearchActive: false, preferenceEnabled: true))
        XCTAssertFalse(LauncherWindowController.shouldApplyDynamicSearchHeight(isSearchActive: false, preferenceEnabled: false))
        XCTAssertFalse(LauncherWindowController.shouldApplyDynamicSearchHeight(isSearchActive: true, preferenceEnabled: false))
        XCTAssertTrue(LauncherWindowController.shouldApplyDynamicSearchHeight(isSearchActive: true, preferenceEnabled: true))
    }

    @MainActor
    func testLiveZoomResetMatchesEraDefaultIconSizeAndAppearanceCacheSeparatesModes() {
        let store = GlassPadStore()
        store.updatePreferences { prefs in
            prefs.applyMacOSPreset(for: .refined27, resetWindowBounds: true)
            prefs.appearance.iconSize = 98
        }
        store.adjustLiveZoom(delta: nil, reset: true)
        XCTAssertEqual(store.preferences.iconSize, MacOSLauncherPreset.forEra(.refined27).iconSize)

        let darkOpts = IconRenderOptions(pixelSize: 128, backingScale: 2.0, isDarkAppearance: true)
        let lightOpts = IconRenderOptions(pixelSize: 128, backingScale: 2.0, isDarkAppearance: false)
        XCTAssertNotEqual(darkOpts.cacheSignature, lightOpts.cacheSignature)
    }

    @MainActor
    func testChangelogCoversFullZeroBetaToOneZeroTimeline() {
        let log = WhatsNewSheet.fullChangelog
        XCTAssertEqual(log.count, 25)
        XCTAssertEqual(log.first?.version, "1.4.0")
        XCTAssertEqual(log.first?.build, 25)
        XCTAssertEqual(log.first?.channel, .stable)
        XCTAssertEqual(log.first?.isBeta, false)
        XCTAssertEqual(log.first?.isPrerelease, false)

        XCTAssertEqual(log[1].version, "1.3.8")
        XCTAssertEqual(log[1].build, 24)
        XCTAssertEqual(log[1].channel, .stable)

        XCTAssertEqual(log[2].version, "1.3.7")
        XCTAssertEqual(log[2].build, 23)
        XCTAssertEqual(log[2].channel, .stable)

        XCTAssertEqual(log[3].version, "1.3.6")
        XCTAssertEqual(log[3].build, 22)
        XCTAssertEqual(log[3].channel, .stable)

        XCTAssertEqual(log[4].version, "1.3.5")
        XCTAssertEqual(log[4].build, 21)
        XCTAssertEqual(log[4].channel, .stable)

        XCTAssertEqual(log[5].version, "1.3.4")
        XCTAssertEqual(log[5].build, 20)
        XCTAssertEqual(log[5].channel, .stable)

        XCTAssertEqual(log[6].version, "1.3.3")
        XCTAssertEqual(log[6].build, 19)
        XCTAssertEqual(log[6].channel, .stable)

        XCTAssertEqual(log[7].version, "1.3.2")
        XCTAssertEqual(log[7].build, 18)
        XCTAssertEqual(log[7].channel, .stable)

        XCTAssertEqual(log[8].version, "1.3.1")
        XCTAssertEqual(log[8].build, 17)
        XCTAssertEqual(log[8].channel, .stable)

        XCTAssertEqual(log[9].version, "1.3.0")
        XCTAssertEqual(log[9].build, 16)
        XCTAssertEqual(log[9].channel, .stable)

        XCTAssertEqual(log[10].version, "1.2.2")
        XCTAssertEqual(log[10].build, 15)
        XCTAssertEqual(log[10].channel, .stable)

        XCTAssertEqual(log[11].version, "1.2.1")
        XCTAssertEqual(log[11].build, 14)
        XCTAssertEqual(log[11].channel, .stable)

        XCTAssertEqual(log[12].version, "1.2.0")
        XCTAssertEqual(log[12].build, 13)
        XCTAssertEqual(log[12].channel, .stable)

        XCTAssertEqual(log[13].version, "1.1.0")
        XCTAssertEqual(log[13].build, 12)
        XCTAssertEqual(log[13].channel, .stable)

        XCTAssertEqual(log[14].version, "1.0.0")
        XCTAssertEqual(log[14].build, 11)
        XCTAssertEqual(log[14].channel, .stable)
        XCTAssertFalse(log[14].isPrerelease)

        XCTAssertEqual(log[15].version, "0.9.1-rc.2")
        XCTAssertEqual(log[15].build, 10)
        XCTAssertEqual(log[15].channel, .releaseCandidate)
        XCTAssertTrue(log[15].isPrerelease)

        XCTAssertEqual(log[16].version, "0.9.0-rc.1")
        XCTAssertEqual(log[16].build, 9)
        XCTAssertEqual(log[16].channel, .releaseCandidate)
        XCTAssertTrue(log[16].isPrerelease)

        XCTAssertEqual(log.last?.version, "0.1.0-beta.1")
        XCTAssertEqual(log.last?.build, 1)
        XCTAssertEqual(log.map(\.build), Array((1...25).reversed()))
        XCTAssertTrue(log.dropFirst(17).allSatisfy { $0.isBeta && $0.channel == .beta && $0.version.hasPrefix("0.") && $0.version.contains("beta.") })
        XCTAssertTrue(log.allSatisfy { !$0.summary.isEmpty && !$0.changes.isEmpty })
    }

    func testGridSlotMathHitTestAndDragHysteresis() {
        let hitCenter = GridSlotMath.hitTest(
            point: CGPoint(x: 28 + 100 + 14 + 50, y: 10 + 120 + 22 + 45),
            itemCount: 12,
            columns: 5,
            tileWidth: 100,
            tileHeight: 120,
            columnSpacing: 14,
            rowSpacing: 22,
            horizontalPadding: 28,
            topPadding: 10
        )
        XCTAssertEqual(hitCenter?.index, 6)
        XCTAssertTrue(hitCenter?.isCenterFolderZone == true)

        let hitOuterEdge = GridSlotMath.hitTest(
            point: CGPoint(x: 28 + 100 + 14 + 6, y: 10 + 120 + 22 + 50),
            itemCount: 12,
            columns: 5,
            tileWidth: 100,
            tileHeight: 120,
            columnSpacing: 14,
            rowSpacing: 22,
            horizontalPadding: 28,
            topPadding: 10
        )
        XCTAssertEqual(hitOuterEdge?.index, 6)
        XCTAssertTrue(hitOuterEdge?.isCenterFolderZone == false)

        let coordinator = DragCoordinator()
        XCTAssertTrue(coordinator.shouldAllowReorder(fromIndex: 2, toIndex: 3, now: 1.0))
        // Immediate reverse bounce inside 180ms cooldown must be rejected
        XCTAssertFalse(coordinator.shouldAllowReorder(fromIndex: 3, toIndex: 2, now: 1.05))
        // After cooldown it is allowed cleanly
        XCTAssertTrue(coordinator.shouldAllowReorder(fromIndex: 3, toIndex: 2, now: 1.25))
    }

    func testIntuitiveDefaultOrderingGroupsUtilitiesAtEnd() {
        let sample: [AppItem] = [
            AppItem(id: "com.apple.Terminal", bundleIdentifier: "com.apple.Terminal", name: "Terminal", localizedName: "Terminal", bundleURL: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"), category: .developerTools, addedDate: Date(), version: "1", isSystemApp: true, lastModified: Date()),
            AppItem(id: "com.apple.ActivityMonitor", bundleIdentifier: "com.apple.ActivityMonitor", name: "Activity Monitor", localizedName: "Activity Monitor", bundleURL: URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"), category: .utilities, addedDate: Date(), version: "1", isSystemApp: true, lastModified: Date()),
            AppItem(id: "com.apple.DiskUtility", bundleIdentifier: "com.apple.DiskUtility", name: "Disk Utility", localizedName: "Disk Utility", bundleURL: URL(fileURLWithPath: "/System/Applications/Utilities/Disk Utility.app"), category: .utilities, addedDate: Date(), version: "1", isSystemApp: true, lastModified: Date()),
            AppItem(id: "com.thirdparty.Alpha", bundleIdentifier: "com.thirdparty.Alpha", name: "Alpha", localizedName: "Alpha", bundleURL: URL(fileURLWithPath: "/Applications/Alpha.app"), category: .productivity, addedDate: Date(), version: "1", isSystemApp: false, lastModified: Date()),
            AppItem(id: "com.apple.Safari", bundleIdentifier: "com.apple.Safari", name: "Safari", localizedName: "Safari", bundleURL: URL(fileURLWithPath: "/Applications/Safari.app"), category: .utilities, addedDate: Date(), version: "1", isSystemApp: true, lastModified: Date()),
        ]

        let entries = GlassPadStore.intuitivelyOrderedEntries(from: sample) { $0.displayTitle }
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries[0].appID, "com.apple.Safari")
        XCTAssertEqual(entries[1].appID, "com.thirdparty.Alpha")
        XCTAssertEqual(entries[2].folder?.name, "Utilities")
        XCTAssertEqual(entries[2].folder?.appIDs.count, 3)
    }

    func testWindowsStyleSnapZoneWithHysteresisAndTopEdgeTrigger() {
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: 900, height: 600)
        let centeredOrigin = FloatingWindowSnapper.centeredOrigin(for: size, in: visible)
        let expectedTarget = NSRect(origin: centeredOrigin, size: size)

        // Arms within 64pt radius of screen center
        let armEval = FloatingWindowSnapper.evaluateSnapZone(
            frame: NSRect(x: centeredOrigin.x + 48, y: centeredOrigin.y + 30, width: size.width, height: size.height),
            cursorLocation: NSPoint(x: 720, y: 450),
            visibleFrame: visible,
            wasArmed: false,
            enabled: true,
            bypassModifierHeld: false
        )
        XCTAssertTrue(armEval.isArmed)
        XCTAssertEqual(armEval.triggerKind, .centerMagnetic)
        XCTAssertEqual(armEval.targetFrame, expectedTarget)

        // Hysteresis retains armed state at 75pt (>64pt, <=88pt) when already armed, but does not arm fresh
        let hysteresisFrame = NSRect(x: centeredOrigin.x + 75, y: centeredOrigin.y, width: size.width, height: size.height)
        let freshAt75 = FloatingWindowSnapper.evaluateSnapZone(
            frame: hysteresisFrame,
            cursorLocation: NSPoint(x: 200, y: 450),
            visibleFrame: visible,
            wasArmed: false,
            enabled: true,
            bypassModifierHeld: false
        )
        XCTAssertFalse(freshAt75.isArmed)

        let keptArmedAt75 = FloatingWindowSnapper.evaluateSnapZone(
            frame: hysteresisFrame,
            cursorLocation: NSPoint(x: 200, y: 450),
            visibleFrame: visible,
            wasArmed: true,
            enabled: true,
            bypassModifierHeld: false
        )
        XCTAssertTrue(keptArmedAt75.isArmed)
        XCTAssertEqual(keptArmedAt75.triggerKind, .centerMagnetic)

        // Past 88pt disarms cleanly
        let pastDisarm = FloatingWindowSnapper.evaluateSnapZone(
            frame: NSRect(x: centeredOrigin.x + 120, y: centeredOrigin.y, width: size.width, height: size.height),
            cursorLocation: NSPoint(x: 200, y: 450),
            visibleFrame: visible,
            wasArmed: true,
            enabled: true,
            bypassModifierHeld: false
        )
        XCTAssertFalse(pastDisarm.isArmed)

        // Windows-style top-center edge trigger arms even when window frame itself is far from center
        let topEdgeEval = FloatingWindowSnapper.evaluateSnapZone(
            frame: NSRect(x: 40, y: 120, width: size.width, height: size.height),
            cursorLocation: NSPoint(x: 720, y: 892),
            visibleFrame: visible,
            wasArmed: false,
            enabled: true,
            bypassModifierHeld: false
        )
        XCTAssertTrue(topEdgeEval.isArmed)
        XCTAssertEqual(topEdgeEval.triggerKind, .topEdgeCenter)
        XCTAssertEqual(topEdgeEval.targetFrame, expectedTarget)

        // Option bypass or disabled setting prevents arming
        let bypassed = FloatingWindowSnapper.evaluateSnapZone(
            frame: expectedTarget,
            cursorLocation: NSPoint(x: 720, y: 892),
            visibleFrame: visible,
            wasArmed: true,
            enabled: true,
            bypassModifierHeld: true
        )
        XCTAssertFalse(bypassed.isArmed)

        let disabled = FloatingWindowSnapper.evaluateSnapZone(
            frame: expectedTarget,
            cursorLocation: NSPoint(x: 720, y: 892),
            visibleFrame: visible,
            wasArmed: true,
            enabled: false,
            bypassModifierHeld: false
        )
        XCTAssertFalse(disabled.isArmed)
    }

    func testFastIconCacheDirectKeyLookup() async {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("glasspad-icon-cache-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cacheService = IconCacheService(cacheRootDirectory: tempDir, customIconsDirectory: tempDir)
        let app = AppItem(
            id: "test.symbol.app",
            bundleIdentifier: "test.symbol.app",
            name: "Symbol App",
            localizedName: "Symbol App",
            bundleURL: URL(fileURLWithPath: "/System/Applications/Calculator.app"),
            category: .utilities,
            addedDate: Date(),
            version: "1.0",
            isSystemApp: true,
            lastModified: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let opts = IconRenderOptions(
            pixelSize: 128,
            backingScale: 2.0,
            customOverride: .sfSymbol(name: "star.fill", symbolColor: .defaultOcean, backgroundColor: .slateGraphite)
        )

        XCTAssertNil(cacheService.cachedIcon(for: app, options: opts))
        let rendered = await cacheService.icon(for: app, options: opts)
        XCTAssertNotNil(rendered)
        // Synchronous zero-crypto lookup must hit fastCache immediately after render.
        let fastHit = cacheService.cachedIcon(for: app, options: opts)
        XCTAssertNotNil(fastHit)
        XCTAssertEqual(fastHit?.width ?? 0, rendered?.width ?? -1)
        XCTAssertEqual(fastHit?.height ?? 0, rendered?.height ?? -1)

        // After idle memory trim, fastCache is cleared and then repopulates cleanly from disk PNG.
        let trimmedCount = await cacheService.trimMemoryCache()
        XCTAssertGreaterThanOrEqual(trimmedCount, 1)
        XCTAssertNil(cacheService.cachedIcon(for: app, options: opts))

        let reloaded = await cacheService.icon(for: app, options: opts)
        XCTAssertNotNil(reloaded)
        XCTAssertNotNil(cacheService.cachedIcon(for: app, options: opts))
    }

    func testPinchZoomScaleMonotonicallyZoomsOutOnOpenAndInOnClose() {
        for mode in [PresentationMode.floating, PresentationMode.fullscreen] {
            let atClosed = LauncherWindowController.openScale(for: 0.0, mode: mode)
            let atMid = LauncherWindowController.openScale(for: 0.5, mode: mode)
            let atOpen = LauncherWindowController.openScale(for: 1.0, mode: mode)
            XCTAssertGreaterThan(atClosed, 1.0)
            XCTAssertGreaterThan(atClosed, atMid)
            XCTAssertGreaterThan(atMid, atOpen)
            XCTAssertEqual(atOpen, 1.0, accuracy: 0.0001)
        }
    }

    func testBatterySaverPolicyAndLegacyPreferencesBackwardCompatibility() throws {
        var settings = BatterySaverSettings()
        settings.mode = .off
        let offProfile = BatterySaverPolicy.resolve(settings: settings, isLowPowerMode: true, isOnBattery: true, defaultIdleTrimMinutes: 5)
        XCTAssertFalse(offProfile.isActive)
        XCTAssertFalse(offProfile.simplifyGlassBackdrop)
        XCTAssertEqual(offProfile.memoryTrimSeconds, 300)

        settings.mode = .automatic
        settings.activateOnBatteryPower = false
        XCTAssertFalse(BatterySaverPolicy.resolve(settings: settings, isLowPowerMode: false, isOnBattery: true, defaultIdleTrimMinutes: 5).isActive)
        let lpmActive = BatterySaverPolicy.resolve(settings: settings, isLowPowerMode: true, isOnBattery: false, defaultIdleTrimMinutes: 5)
        XCTAssertTrue(lpmActive.isActive)
        XCTAssertTrue(lpmActive.simplifyGlassBackdrop)
        XCTAssertTrue(lpmActive.capFrameRateTo60Hz)
        XCTAssertEqual(lpmActive.memoryTrimSeconds, 60)

        settings.activateOnBatteryPower = true
        let battActive = BatterySaverPolicy.resolve(settings: settings, isLowPowerMode: false, isOnBattery: true, defaultIdleTrimMinutes: 5)
        XCTAssertTrue(battActive.isActive)
        XCTAssertEqual(battActive.reasonLabel, "On Battery Power")

        settings.mode = .on
        let alwaysOn = BatterySaverPolicy.resolve(settings: settings, isLowPowerMode: false, isOnBattery: false, defaultIdleTrimMinutes: 5)
        XCTAssertTrue(alwaysOn.isActive)
        XCTAssertEqual(alwaysOn.reasonLabel, "Always On")

        // Legacy JSON missing batterySaver & enableNestedControlGlass decodes cleanly
        let legacyJSON = #"{"presentationMode":"floating","layoutMode":"continuous"}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(GlassPadPreferences.self, from: legacyJSON)
        XCTAssertEqual(decoded.batterySaver, BatterySaverSettings())
        XCTAssertFalse(decoded.enableNestedControlGlass)
    }

    @MainActor
    func testSettingsModeMappingPreservesCounterpart() {
        XCTAssertEqual(SettingsView.mappedDestination(from: .simpleBasics, to: .advanced), .advGeneral)
        XCTAssertEqual(SettingsView.mappedDestination(from: .simpleLook, to: .advanced), .advAppearance)
        XCTAssertEqual(SettingsView.mappedDestination(from: .simpleControls, to: .advanced), .advGestures)
        XCTAssertEqual(SettingsView.mappedDestination(from: .simpleBattery, to: .advanced), .advBattery)
        XCTAssertEqual(SettingsView.mappedDestination(from: .about, to: .advanced), .about)

        XCTAssertEqual(SettingsView.mappedDestination(from: .advGeneral, to: .simple), .simpleBasics)
        XCTAssertEqual(SettingsView.mappedDestination(from: .advAppearance, to: .simple), .simpleLook)
        XCTAssertEqual(SettingsView.mappedDestination(from: .advLayout, to: .simple), .simpleLook)
        XCTAssertEqual(SettingsView.mappedDestination(from: .advGestures, to: .simple), .simpleControls)
        XCTAssertEqual(SettingsView.mappedDestination(from: .advBattery, to: .simple), .simpleBattery)
        XCTAssertEqual(SettingsView.mappedDestination(from: .about, to: .simple), .about)
    }

    @MainActor
    func testMainAppBundleRenameSkipsOutsideApplications() throws {
        let nonAppURL = URL(fileURLWithPath: "/tmp/GlassPad.app", isDirectory: true)
        let result = try DockShortcutManager.syncMainAppBundleName(asSettingsApp: true, currentBundleURL: nonAppURL)
        XCTAssertEqual(result, .skippedNotInApplications)
    }

    func testScroll60HzAccumulatorPreservesTotalDistanceAndCapsCadence() {
        var accumulator = Scroll60HzAccumulator()

        // First 120Hz frame emits immediately
        accumulator.enqueue(deltaY: -12.0)
        let first = accumulator.consumeIfDue(timestamp: 1.000)
        XCTAssertNotNil(first)
        XCTAssertEqual(first ?? 0, -12.0, accuracy: 0.001)

        // Second frame 8ms later (120Hz interval) is held and coalesced instead of emitted
        accumulator.enqueue(deltaY: -10.0)
        XCTAssertNil(accumulator.consumeIfDue(timestamp: 1.008))

        // Third frame at +17ms emits the full coalesced sum with zero lost pixels
        accumulator.enqueue(deltaY: -8.0)
        let second = accumulator.consumeIfDue(timestamp: 1.017)
        XCTAssertNotNil(second)
        XCTAssertEqual(second ?? 0, -18.0, accuracy: 0.001)
        XCTAssertEqual(accumulator.pendingDeltaY, 0, accuracy: 0.001)
    }

    @MainActor
    func testDisplayLinkAlphaEaseInVsEaseOut() {
        XCTAssertEqual(DisplayLinkWindowAlphaAnimator.easedProgress(linear: 0.5, useEaseIn: true), 0.25, accuracy: 0.0001)
        XCTAssertEqual(DisplayLinkWindowAlphaAnimator.easedProgress(linear: 0.5, useEaseIn: false), 0.875, accuracy: 0.0001)
        XCTAssertEqual(DisplayLinkWindowAlphaAnimator.easedProgress(linear: 0.0, useEaseIn: true), 0.0, accuracy: 0.0001)
        XCTAssertEqual(DisplayLinkWindowAlphaAnimator.easedProgress(linear: 1.0, useEaseIn: true), 1.0, accuracy: 0.0001)
    }
}
