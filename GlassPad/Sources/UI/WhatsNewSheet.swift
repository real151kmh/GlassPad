import AppKit
import SwiftUI

/// Structured release entry displayed in About → Changelog & Release Notes.
struct ChangelogRelease: Identifiable, Equatable, Sendable {
    enum ReleaseChannel: String, Equatable, Sendable {
        case beta = "Beta"
        case releaseCandidate = "RC"
        case stable = "Release"
    }

    let version: String
    let build: Int
    let title: String
    let channel: ReleaseChannel
    let summary: String
    let changes: [String]

    var id: String { "\(version)-\(build)" }
    var isBeta: Bool { channel == .beta }
    var isPrerelease: Bool { channel != .stable }
}

/// Complete GlassPad release & 0.x beta/RC changelog viewer accessible from About.
struct WhatsNewSheet: View {
    let onDismiss: () -> Void

    @State private var selectedScope: Scope = .highlights

    private enum Scope: String, CaseIterable, Identifiable {
        case highlights = "1.4.0 Highlights"
        case fullHistory = "Full History (0.1 → 1.4)"
        var id: String { rawValue }
    }

    static let fullChangelog: [ChangelogRelease] = [
        ChangelogRelease(
            version: "1.4.0",
            build: 25,
            title: "Audit Hardening, Bug Fixes, True LRU Cache & UI Polish",
            channel: .stable,
            summary: "Major quality, security, and performance release fixing subfolder sorting, Clear Glass styling, drag gutters, cold-launch tombstones, and Settings titlebar layout while removing legacy dead code.",
            changes: [
                "Fixed nested subfolder Sort Folder A–Z, added interactive multi-app New Subfolder picker sheet, enabled side/bottom window drag gutters above the scroll grid, honored true Clear Glass NSGlassEffectView styling, fixed DisplayLink ease-in math, preserved cold-launch tombstones via knownAppsByID, fixed drag watchdog/edge-scroll behavior in Settings Preview, and auto-prompted What's New on upgrades.",
                "Hardened backup import validation (symlink canonicalization, Backdrops directory containment, blocked script extensions on pinned files, Dock shortcut validation), made Dock shortcut install atomic, resolved live bundle renames in relaunch/reveal, upgraded Lock Screen & Empty Trash quick commands, and tightened Uninstaller name-match heuristics.",
                "Removed unused private MultitouchSupport/PalmClassifier files and dead 3-finger/no-op stubs, upgraded IconCacheService to a unified O(1) cost-aware LRU cache, replaced 2D DP arrays in FuzzySearchEngine with rolling 1D rows, and expanded Settings width to prevent titlebar truncation."
            ]
        ),
        ChangelogRelease(
            version: "1.3.8",
            build: 24,
            title: "Reliable 4 & 5-Finger Pinch Detection (Thumb-Safe Edge Palm Filter)",
            channel: .stable,
            summary: "Fixed 4- and 5-finger gestures misfiring when a thumb's larger contact area was misclassified as a palm, using clean outer-edge palm filtering instead.",
            changes: [
                "Removed uncalibrated contact-area thumb rejection from `TouchGestureAnalyzer` and stopped `ContactAreaProvider` hardware polling.",
                "Retained clean outer-edge/heel palm filtering (`filterPalmPoints`) so genuine 4- and 5-finger pinches trigger reliably every time."
            ]
        ),
        ChangelogRelease(
            version: "1.3.7",
            build: 23,
            title: "Responsive 4 & 5-Finger Gestures with Edge Palm Rejection",
            channel: .stable,
            summary: "Removed strict intent/timing penalties that could drop genuine 4- and 5-finger pinches, leaving clean outer-edge palm rejection and restoring responsive pinch sensitivity.",
            changes: [
                "Removed timing/intent penalties from `PalmClassifier` and `TouchGestureAnalyzer` while keeping outer-edge/heel palm filtering and contact-area/shape checks.",
                "Restored responsive 4- and 5-finger pinch initiation thresholds (`0.018` log-ratio, `0.32` dominance) so intentional gestures never miss."
            ]
        ),
        ChangelogRelease(
            version: "1.3.6",
            build: 22,
            title: "4 & 5-Finger Gestures Only (Removed 3-Finger Gestures)",
            channel: .stable,
            summary: "Removed 3-finger gesture triggers so trackpad recognition focuses cleanly on reliable 4- and 5-finger pinches, swipes, and taps.",
            changes: [
                "Removed 3-finger pinch-in, 3-finger pinch-out, and 3-finger double-tap triggers from `TrackpadGestureType`, `TouchGestureAnalyzer`, and Settings.",
                "Kept backward-compatible JSON decoding in `GestureConfiguration` so existing preferences with 3-finger entries migrate cleanly."
            ]
        ),
        ChangelogRelease(
            version: "1.3.5",
            build: 21,
            title: "Palm vs. Finger Detection by Contact Area, Shape & Intent",
            channel: .stable,
            summary: "Palm rejection now judges each touch by how much surface it covers, its shape, and whether it behaves like part of the gesture, instead of position alone.",
            changes: [
                "Added `PalmClassifier`, which scores every contact on surface area, elongation, landing time, stillness while other fingers move, and edge isolation relative to a learned fingertip baseline, and keeps a palm verdict for the life of that touch.",
                "Added `ContactAreaProvider`, which reads per-finger contact size from the trackpad hardware and validates every frame. If the data is missing or does not line up with the touch positions, GlassPad falls back to timing and position rules.",
                "Pinch gestures now start only when the accepted fingers form a plausible hand cluster."
            ]
        ),
        ChangelogRelease(
            version: "1.3.4",
            build: 20,
            title: "Seamless Trackpad Palm & 2-Finger Scroll Rejection",
            channel: .stable,
            summary: "Adds multi-layer palm rejection and active 2-finger scroll lockout so brushing a palm while scrolling or resting on the trackpad never triggers GlassPad prematurely.",
            changes: [
                "Added spatial edge/heel palm filtering (`TouchGestureAnalyzer.filterPalmPoints`) to ignore isolated outer-edge palm contacts without interfering with genuine 4/5-finger pinches.",
                "Added parallel 2-finger scroll + stationary palm kinematics rejection (`isLikelyTwoFingerScrollWithPalm`) and multi-finger radial pinch validation (`hasMultiFingerRadialMotion`).",
                "Wired live continuous trackpad `.scrollWheel` lockout (`lastActiveScrollUptime`) in `GestureEngine` and restricted touch input strictly to non-resting `.indirect` trackpad touches."
            ]
        ),
        ChangelogRelease(
            version: "1.3.3",
            build: 19,
            title: "Folders Across Sort Modes, Clear New Folder Flow, Wiggle Fix & Dynamic Folder Icons",
            channel: .stable,
            summary: "Fixes New Folder selection ergonomics, stops lingering Edit Mode icon shaking on exit, preserves folders when sorting alphabetically or by usage/recency, and dynamically scales mini-icons inside folders.",
            changes: [
                "Made New Folder selection explicit (`isPickingAppsForNewFolder`): shows \"Select 2+ apps for New Folder\" with a primary **Create Folder** button and secondary **Cancel** / **Exit Edit** buttons instead of an ambiguous **Done** button.",
                "Fixed Edit Mode wiggle animations getting stuck after exiting (`AppIconTileView`): bound `.repeatForever` to explicit value-scoped `.animation` modifiers and `.onDisappear` cleanup so icons settle cleanly to `0°`.",
                "Preserved manual folders, smart folders, and pinned items across all sort orders (`Custom Order`, `Alphabetical`, `Most Used`, and `Recently Added`) in `GlassPadStore.filteredEntries`.",
                "Added dynamic `FolderPreviewMetrics` sizing in `FolderTileView` and centered `StaticMiniIconGrid` so folders with 1–2 apps display noticeably larger centered mini-icons than 6–9 app folders."
            ]
        ),
        ChangelogRelease(
            version: "1.3.2",
            build: 18,
            title: "Background Trackpad Gesture Recovery & Zombie Tap Fix",
            channel: .stable,
            summary: "Fixes global trackpad gestures failing in the background when GlassPad Settings is closed by rejecting disabled listen-only CGEventTap zombie ports and auto-rebuilding or upgrading event taps on app activation, wake, and unlock.",
            changes: [
                "Rejected disabled `CGEventTap` `.listenOnly` zombie ports in `GestureEngine.startTrackpadAndKeyMonitoring()` (`CGEvent.tapIsEnabled` check + immediate Mach port/run-loop cleanup) so `effectiveInputAccessGranted` never reports false positives and Settings shows accurate permission state.",
                "Upgraded `ensureMonitoringAlive()` and `refreshPermissions()` to refresh `AXIsProcessTrusted()` / `CGPreflightListenEventAccess()`, detect disabled taps, tear down and rebuild dead ports automatically in the background, and promote `.listenOnly` taps to `.activeOverride` when permissions are granted.",
                "Added self-healing `onTapNeedsRecovery` callback recovery for `.tapDisabledByTimeout` / `.tapDisabledByUserInput` events plus `NSWorkspace` wake, screen-wake, and session-unlock observers.",
                "Added clear Input Monitoring post-update re-add guidance in `GesturePermissionsCard` alongside Device Control & Data Access."
            ]
        ),
        ChangelogRelease(
            version: "1.3.1",
            build: 17,
            title: "Glass Rim Corner Polish, Dynamic DMG Backdrop & Spotlight Hygiene",
            channel: .stable,
            summary: "Maintenance release eliminating floating NSGlassEffectView outer corner/rim bleed, parameterizing the DMG installer backdrop with the release version, and cleaning build/LaunchServices metadata so Spotlight launches /Applications/GlassPad.app cleanly.",
            changes: [
                "Fixed floating `NSGlassEffectView` outer corner and rim bleed by keeping the root container unclipped and rendering the backdrop scrim in a rounded leaf sibling `dimOverlayView`.",
                "Parameterized `scripts/generate_assets.swift` via `GLASSPAD_VERSION` and updated `scripts/build_dmg.sh` to regenerate `dmg_background.png` dynamically (`Version 1.3.1`).",
                "Automatically cleaned temporary `build/` archives and unregistered staging bundles from LaunchServices during DMG packaging so Spotlight and macOS's Apps menu resolve exclusively to `/Applications/GlassPad.app`.",
                "Aligned version numbers, build numbers (contiguous `1...17`), release notes, and documentation across the app, DMG installer, and GitHub Releases."
            ]
        ),
        ChangelogRelease(
            version: "1.3.0",
            build: 16,
            title: "Low-GPU Rendering, True 60 fps Battery Saver, Dynamic Pinch & Controls Polish",
            channel: .stable,
            summary: "Major performance and gesture physics release cutting active Metal/WindowServer GPU draw across normal and Battery Saver modes, eliminating Battery Saver fade flicker, enforcing true 60 fps scrolling/pinch/fade pacing, enabling seamless reversible open-and-close pinching in one motion, fixing Classic Launchpad z-ordering, separating 3/4/5-finger close toggles, and removing redundant F4 key capture.",
            changes: [
                "Cut active Metal/WindowServer GPU load: removed full-window root `cornerRadius`/`masksToBounds` stencil compositing, scaled only `hostingLayer` during zooms, always virtualized grid tiles with `LazyVGrid`, dropped per-tile label Gaussian shadows, used `.scrollEdgeEffectStyle(.soft)` on the category bar, and isolated `store.isVisible` observation via `LauncherVisibilityBridge`.",
                "Eliminated Battery Saver fade flicker and enabled true 60 fps scrolling (`Scroll60HzAccumulator` + 60 fps `CABasicAnimation` layer fades, opaque WindowServer backing in fullscreen, disabled window shadows, and fixed DisplayLink tick-0 alpha jump).",
                "Made pinch-in and pinch-out continuously dynamic and reversible within a single finger-down gesture using a clamped sliding `effectiveInitialSpread` anchor with zero reversal dead zone.",
                "Fixed Classic Launchpad fullscreen gesture launches pulling Settings above the launcher (`WindowLevelPolicy`), separated **Pinch 3 Fingers Out**, **Pinch 4 Fingers Out**, and **Pinch 5 Fingers Out** close toggles with migration, and completely removed redundant F4 hardware key capture and conflict rows."
            ]
        ),
        ChangelogRelease(
            version: "1.2.2",
            build: 15,
            title: "Gesture Override Reliability, Outside-Click Dismiss, Simple/Advanced Switcher & Post-Install Rename",
            channel: .stable,
            summary: "Reliability and Settings ergonomics release keeping CGEventTap overrides active across App Nap and Battery Saver, adding global click-outside dismissal, separating Simple and Advanced Settings, removing hardware marketing labels, and renaming installed Separate Mode bundles cleanly post-install.",
            changes: [
                "Kept persistent `CGEventTap` trackpad gesture overrides active across App Nap and Battery Saver switches with companion scroll suppression and 60 fps DisplayLink pacing.",
                "Added global outside-click dismissal so clicking another app window reliably closes GlassPad.",
                "Separated Simple and Advanced Settings behind a mutually exclusive sidebar switcher and removed hardware marketing labels (`ProLED`) from the macOS 27 preset card.",
                "Kept the DMG and initial install bundle named `GlassPad.app`, renaming `/Applications/GlassPad.app` to `GlassPad Settings.app` post-install when Separate Mode is enabled."
            ]
        ),
        ChangelogRelease(
            version: "1.2.1",
            build: 14,
            title: "macOS 27 Conflict Sync, Tahoe Blur Legibility & Setup Polish",
            channel: .stable,
            summary: "Follow-up polish release from live macOS 27.2.1 inspection fixing macOS 26/27 Apps gesture conflict detection, Tahoe clear-glass text bleed, Battery Saver scrim legibility, Setup card/height clipping, and Settings titlebar truncation.",
            changes: [
                "Added `com.apple.Spotlight` (`trackpadAppBrowseEnabled`) and distributed Trackpad/Menu gesture notifications to `GestureEngine` so turning off the macOS 26/27 Apps trackpad pinch updates conflict badges accurately in real time.",
                "Switched `macOS 26 (Tahoe)` full-window `NSGlassEffectView` to single-pass `.regular` with a lighter, cooler translucent scrim and crisper rim so background text blurs cleanly without stacking a second live blur.",
                "Raised the Battery Saver flat scrim opacity (`0.96`) and skipped scroll-edge fade effects during Battery Saver to eliminate faint text bleed and extra compositing.",
                "Enlarged First-Time Setup (`680 × 644`) so Step 3's Toggle GlassPad controls stay completely unclipped, stretched Steps 1–2 cards to full width, and used neutral info badges for unknown shortcut states in Step 4.",
                "Enforced `820 × 660` default Settings content sizing (`780 × 580` minimum) so unified titlebar labels (`Gestures & Shortcuts`, `Battery & Performance`, `Backup & Diagnostics`) never truncate."
            ]
        ),
        ChangelogRelease(
            version: "1.2.0",
            build: 13,
            title: "GPU & Battery Saver Overhaul, Live Gesture Sync & Simple/Advanced Settings",
            channel: .stable,
            summary: "Major efficiency, animation, and ergonomics release cutting idle/active GPU draw, fixing live gesture permission & System Settings detection, aligning pinch zoom physics, adding 3 MacBook era preset illustrations, Simple & Advanced Settings, and a dedicated First-Time Setup wizard.",
            changes: [
                "Eliminated >50% GPU spikes by replacing stacked live blurs with single-pass behind-window glass that deactivates when hidden, switching toolbar/search pills to flat hairline chrome (`enableNestedControlGlass` opt-in), and removing forced 120Hz idle display links.",
                "Smoothed fast down-and-up scrolling via eager grid row materialization (<= 160 items), cache-hit task skipping, zero-copy BGRA icon bitmaps, and eager background PNG decoding.",
                "Fixed live permission & conflict auto-updating via `CFPreferencesSynchronize`, macOS 27 `Device Control & Data Access` naming, accurate Privacy/Trackpad/Keyboard deep links, 120Hz zero-hop touch callbacks, and 3-finger pinch support.",
                "Aligned pinch-in / open (`1.14 → 1.0`) and pinch-out / close (`1.0 → 1.14`) zoom physics across interactive finger-tracking and default transitions.",
                "Added 3 side-by-side MacBook era preset cards (`Pre-26`, `macOS 26`, `macOS 27`), Simple vs. Advanced Settings categories, action-grouped gestures, a dedicated 5-step First-Time Setup window, and event-driven Battery Saver (`PowerStateMonitor`)."
            ]
        ),
        ChangelogRelease(
            version: "1.1.0",
            build: 12,
            title: "Uninstaller, Wallpaper Backdrops, Dock Menu & Gesture Overhaul",
            channel: .stable,
            summary: "Major 1.1.0 release adding clean `~/Library` app uninstallation, blurred desktop/custom backdrops, Dock right-click quick launch, Quick Access shelf modes, third-party JSON layout import, Latin/Pinyin search transliteration, per-display presentation modes, and an overhauled trackpad gesture engine.",
            changes: [
                "Added Uninstall & Clean Up sheet (`AppUninstallerService`) scanning `~/Library` leftovers with canonical path safety and moving selected items cleanly to Trash.",
                "Added Desktop Wallpaper and Custom Image backdrop options with `CoreImage` Gaussian blur (`BackdropImageService`) in Appearance settings.",
                "Added native `applicationDockMenu` with Recently Used, Favorites, Spaces, presentation toggle, and Settings shortcuts.",
                "Added Quick Access bar sources (`Smart Mix`, `Favorites`, `Recently Used`, `Most Used`, `Recently Installed`) and subtle Edit Mode icon wiggle.",
                "Added JSON layout import support for Launchie, LaunchOS, and LaunchNext backups alongside Classic Launchpad `.db` import.",
                "Added non-ASCII Latin/Pinyin transliteration matching and optional hidden-app inclusion in search, plus Per-Display Presentation Mode overrides.",
                "Fixed Permission `Allow…` prompts, upgraded global `.defaultTap` override & per-gesture macOS conflict instructions, added finger-tracking interactive pinch open/close progress, raised launcher Z-order (`statusWindow + 1`), excluded launcher from Mission Control/Exposé, and synchronized single-clock 120Hz close fades."
            ]
        ),
        ChangelogRelease(
            version: "1.0.0",
            build: 11,
            title: "Stable Production Release",
            channel: .stable,
            summary: "First stable 1.0.0 release of GlassPad by 151kmh, adding the dot-less Dock Launcher shortcut, Separate Settings Dock app mode, and clean LaunchServices macOS Apps menu registration.",
            changes: [
                "Added the embedded GlassPadLauncher target (`GlassPad Launcher.app`, `LSUIElement = true`) so a Dock shortcut opens GlassPad like Apple's Apps icon with zero running dot and zero Quit/Close menu.",
                "Added Separate Settings App Mode (`showSettingsInDockWhenOpen`, `directLaunchOpensSettings`, `Background Only` visibility, and `glasspad://settings`) so GlassPad Settings runs as its own Dock app when opened.",
                "Added the Dock Shortcut & Separate Settings controls and one-click `Use Separate Mode` workflow inside Settings → General.",
                "Cleaned build/staging LaunchServices registration (`lsregister -u`) in `build_dmg.sh` so `/Applications/GlassPad.app` registers uniquely in macOS's Apps menu.",
                "Set `LSApplicationCategoryType` on the nested shortcut target, aligned all targets at version `1.0.0` (Build 11), and shipped complete README + visual documentation."
            ]
        ),
        ChangelogRelease(
            version: "0.9.1-rc.2",
            build: 10,
            title: "Ergonomics, Windows-Style Snap & Sustained 120Hz",
            channel: .releaseCandidate,
            summary: "Release Candidate 2 fixing disclosure hit areas, window drag coverage, Windows-style center snapping, sustained 120Hz scrolling, and icon hover stability.",
            changes: [
                "Added FullRowDisclosureGroupStyle across Settings so clicking anywhere on a row (chevron, label text, or trailing space) toggles expansion.",
                "Replaced `performDrag` with deterministic `NSWindow.trackEvents` dragging across an unobstructed 68pt top chrome band and 24pt side gutters while keeping 7pt perimeter resize edges intact.",
                "Upgraded center snap into a Windows-Snap-style frosted preview card rendered directly below the dragged window with 64pt/88pt hysteresis and a top-center edge trigger.",
                "Added ProMotionRefreshBooster, LiveScrollGate hover suppression, decoupled `hostedView` above `NSGlassEffectView`, grid-level `GridFileDropDelegate`, and zero-crypto main-thread icon cache keys.",
                "Replaced `NSCache` in `IconCacheService` with an `OSAllocatedUnfairLock`-guarded bounded dictionary and self-healing `AsyncAppIconView`/`AsyncPinnedIconView` state so icons never flash monochrome placeholders on hover."
            ]
        ),
        ChangelogRelease(
            version: "0.9.0-rc.1",
            build: 9,
            title: "DMG Installer Overhaul & In-App Changelog",
            channel: .releaseCandidate,
            summary: "Release Candidate 1 rebuilding the DMG installer geometry/contrast and adding the unified changelog viewer.",
            changes: [
                "Rebuilt `GlassPad-1.0.0-by-151kmh.dmg` with a high-contrast light frosted backdrop (`660 × 400` 72-DPI PNG), centered landing plates, and off-canvas hidden dotfiles.",
                "Added the segmented `Changelog & Release Notes` sheet inside Settings → About and stripped stray `.DS_Store` metadata from bundle resources."
            ]
        ),
        ChangelogRelease(
            version: "0.8.0-beta.8",
            build: 8,
            title: "Live QA & Visual Craft Polish",
            channel: .beta,
            summary: "End-to-end live audit pass refining Liquid Glass diffusion, Light/Dark fidelity, folder ergonomics, and Settings clarity.",
            changes: [
                "Replaced layer-opacity open/close fades with a 120Hz `CADisplayLink` window-alpha animator paired with GPU scale transforms to eliminate behind-window blur ghosting.",
                "Wired Translucency, Blur Intensity, and Rim Highlight sliders directly to `WindowGlassContainerView` while keeping behind-window blur opaque so sharp text never leaks through.",
                "Filtered duplicate Siri system agent bundle (`com.apple.campo`) and matched icon extraction to Light/Dark drawing appearances.",
                "Collapsed the Folder Overlay header to a clean ellipsis menu + close button and tuned folder pagination (12 per page, 575pt max) so Row 3 labels never clip.",
                "Presented Quick Actions as a centered sheet, aligned Onboarding Step 2 toggles full-width, added right-click app menus to Compact List View, and hid disabled trackpad sub-toggles."
            ]
        ),
        ChangelogRelease(
            version: "0.7.0-beta.7",
            build: 7,
            title: "Category Height Fix, Tighter Grid & Context Menus",
            channel: .beta,
            summary: "Solved dynamic height persistence bugs, increased default icon visibility, removed magnetic snap jitter, and added blank-space menus.",
            changes: [
                "Restricted floating dynamic auto-height to active search queries only so switching or swiping categories never shrinks or locks the window height.",
                "Updated macOS 27/26 defaults to 6-column grids with larger icons (76pt / 74pt) and tighter padding so more apps fit comfortably.",
                "Rebuilt drag-to-center snapping with alignment guides and smooth 120Hz ease-out glide on mouse release—zero cursor fighting.",
                "Grouped the toolbar menu into structured submenus and added a Finder-style blank-space right-click context menu."
            ]
        ),
        ChangelogRelease(
            version: "0.6.0-beta.6",
            build: 6,
            title: "macOS Version Defaults & 120Hz Direct Drag",
            channel: .beta,
            summary: "Aligned fresh presets with the host macOS era, eliminated grid drag stutter, and reorganized Settings into 7 native tabs.",
            changes: [
                "Adopted neutral obsidian glass defaults with zero blue tint, automatically matching macOS 27, macOS 26, or Classic Launchpad geometry.",
                "Replaced legacy AppKit drop sessions on the root grid with 120Hz direct-manipulation DragGesture, slot math, swap hysteresis, and an isolated cursor overlay.",
                "Added intuitive initial app ordering grouping Apple utilities into a dedicated Utilities folder.",
                "Consolidated Settings into General, Appearance, Layout, Shortcuts, Apps, Advanced, and About."
            ]
        ),
        ChangelogRelease(
            version: "0.5.0-beta.5",
            build: 5,
            title: "Window Layering & Center Snap Guides",
            channel: .beta,
            summary: "Harmonized z-order between the launcher, Settings, and system panels alongside center-snapping tools.",
            changes: [
                "Coordinated window levels so Settings, NSColorPanel, and Open/Save sheets never fight or drop behind GlassPad.",
                "Added persistent floating window position/size memory per display, double-click header centering, ⌥⌘C shortcut, and crosshair snap guides."
            ]
        ),
        ChangelogRelease(
            version: "0.4.0-beta.4",
            build: 4,
            title: "120Hz ProMotion Architecture & Settings Z-Order",
            channel: .beta,
            summary: "Eliminated sub-60Hz SwiftUI invalidation storms, fixed behind-window blur, and rebuilt scrolling physics.",
            changes: [
                "Moved tile hover state locally into pure Equatable grid cells and stripped offscreen per-tile blur/shadow passes.",
                "Paired AppKit behind-window NSVisualEffectView blurring with macOS 26+ NSGlassEffectView.",
                "Replaced SwiftUI Settings scene with SettingsWindowController so Settings opens reliably above the launcher panel.",
                "Restored unobstructed vertical scrolling by default and added strict single-page momentum gating in Paged mode."
            ]
        ),
        ChangelogRelease(
            version: "0.3.0-beta.3",
            build: 3,
            title: "Spaces, Launchpad Importer & Power Workflows",
            channel: .beta,
            summary: "Major expansion adding workspaces, legacy Launchpad migration, Smart/Nested folders, List View, Undo/Redo, and automation.",
            changes: [
                "Added multi-layout Launcher Spaces (⌘⌥1–9, ⌃←/⌃→) with per-display auto-switch rules.",
                "Added read-only Classic macOS Launchpad SQLite database dry-run preview and importer.",
                "Added hardware F4 Launchpad key capture, Safari/Chrome/Edge/CrossOver/Steam discovery, and pinned files/folders/Shortcuts.",
                "Added Smart Dynamic Folders, 2-level nested folders, drag-to-open files on app icons, Quick Actions (Space), Compact List View (⌘L), Undo/Redo (⌘Z), 24h bundle tombstones, AppIntents, and glasspad:// URLs."
            ]
        ),
        ChangelogRelease(
            version: "0.2.0-beta.2",
            build: 2,
            title: "Glass Eras, Customizations & Trackpad Gestures",
            channel: .beta,
            summary: "Introduced customizable glass presets, visual appearance controls, app renaming, and global multi-finger gestures.",
            changes: [
                "Added selectable Glass Eras (macOS 27, macOS 26, Classic), accent swatches, typography/font pickers, icon styles, and portable Theme Profiles.",
                "Added ⌘1–⌘9 quick-launch keycaps, optional Favorites mini-dock, multi-select batch edit mode, non-destructive custom names/aliases/icons, and clutter helper cleanup.",
                "Added opt-in Trackpad Gesture Engine (4/5-finger pinch, taps, swipes) and Hot Corners with sensitivity tuning and a live tester."
            ]
        ),
        ChangelogRelease(
            version: "0.1.0-beta.1",
            build: 1,
            title: "Initial Swift 6 Launchpad Foundation",
            channel: .beta,
            summary: "First end-to-end native beta of GlassPad engineered cleanly with Swift 6 strict concurrency, SwiftUI, AppKit, and Hardened Runtime.",
            changes: [
                "Built multi-directory .app bundle discovery (/Applications, /System/Applications, Cryptexes, ~/Applications), FSEvents live monitoring, and off-thread icon caching.",
                "Implemented Floating Panel and Fullscreen Overlay modes with multi-monitor cursor placement.",
                "Implemented manual folders, category bar, typo-tolerant fuzzy search, full keyboard navigation, Menu Bar status item, Start at Login (SMAppService), hidden apps, and atomic JSON backup/restore."
            ]
        ),
    ]

    private let highlights: [(symbol: String, title: String, detail: String)] = [
        ("sparkles.rectangle.stack", "True Clear Glass & Unblocked Drag Gutters", "Applies genuine `.clear` vs `.regular` `NSGlassEffectView` styling with tuned contrast and lets you drag floating windows cleanly from the side and bottom chrome."),
        ("folder.badge.plus", "Nested Subfolder Picker & Reliable Sorting", "Choose exact apps when creating nested subfolders, sort both top-level folders and subfolders A–Z, and keep cold-launch tombstones intact for unmounted drives."),
        ("hand.draw", "Streamlined 4- & 5-Finger Trackpad Gestures", "Zero private frameworks—clean outer-edge palm filtering and direct touch analysis without dead contact-area overhead."),
        ("lock.shield", "Hardened Validation & Quick Commands", "Canonical symlink checks, Backdrops containment, script-safe pinned item guards, atomic Dock shortcut installs, immediate `⌃⌘Q` lock, and multi-volume Trash cleanup."),
        ("memorychip", "Unified O(1) LRU Cache & Rolling Search", "Consolidated `SendableCGImageCache` enforces count and byte-cost budgets in O(1), paired with allocation-light rolling-row fuzzy matching."),
        ("gearshape.2", "Wider Settings Chrome & Automatic What's New", "Unclipped unified Settings toolbar titles (`Gestures & Shortcuts`), flexible Setup Wizard sizing, and automatic release notes on version upgrades."),
    ]

    var body: some View {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.4.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "25"

        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                if let appIcon = NSApp.applicationIconImage {
                    Image(nsImage: appIcon)
                        .resizable()
                        .frame(width: 48, height: 48)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("GlassPad Changelog & Release Notes")
                        .font(.title3.weight(.semibold))
                    Text("Version \(version) (Build \(build)) • Made by 151kmh")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            Picker("View", selection: $selectedScope) {
                ForEach(Scope.allCases) { scope in
                    Text(scope.rawValue).tag(scope)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Divider()

            ScrollView(.vertical) {
                if selectedScope == .highlights {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(highlights, id: \.title) { item in
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: item.symbol)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28, height: 28)
                                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.subheadline.weight(.medium))
                                    Text(item.detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                } else {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(Self.fullChangelog) { release in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    Text("v\(release.version)")
                                        .font(.subheadline.weight(.semibold))
                                    Text("Build \(release.build)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Text(release.channel.rawValue)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(release.isPrerelease ? .secondary : .primary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(
                                            (release.isPrerelease ? Color.primary.opacity(0.07) : Color.accentColor.opacity(0.22)),
                                            in: Capsule()
                                        )
                                    Spacer()
                                }

                                Text(release.title)
                                    .font(.callout.weight(.medium))

                                Text(release.summary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)

                                VStack(alignment: .leading, spacing: 4) {
                                    ForEach(release.changes, id: \.self) { change in
                                        HStack(alignment: .top, spacing: 6) {
                                            Text("•")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.secondary)
                                            Text(change)
                                                .font(.caption)
                                                .foregroundStyle(.primary.opacity(0.88))
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                }
                                .padding(.top, 2)
                            }
                            .padding(12)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .frame(height: 330)

            HStack {
                Text("© 2026 151kmh. All rights reserved.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
                Button("Close") {
                    onDismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 560)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("GlassPad Changelog and Release Notes")
    }
}
