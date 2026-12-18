# Changelog

All notable changes to **GlassPad** (made by **151kmh**) are documented in this file.

## Version Structure & Release Timeline

GlassPad follows semantic versioning with monotonically increasing `CFBundleVersion` build numbers across beta previews, release candidates, and the stable `1.0.0` production release:

| Version | Build | Channel | Milestone |
| :--- | :---: | :---: | :--- |
| **`1.4.0`** | **25** | **Release** | Comprehensive Audit Remediation — Subfolder Sorting & Picker, True Clear Glass, Unblocked Drag Gutters, Hardened Security, O(1) LRU Icon Cache & Docs Sync |
| **`1.3.8`** | **24** | **Release** | Reliable 4 & 5-Finger Pinch Detection (Thumb-Safe Edge Palm Filter) |
| **`1.3.7`** | **23** | **Release** | Responsive 4 & 5-Finger Gestures with Edge Palm Rejection |
| **`1.3.6`** | **22** | **Release** | Removed 3-Finger Gestures — 4 & 5-Finger Gestures Only |
| **`1.3.5`** | **21** | **Release** | Palm vs. Finger Detection by Contact Area, Shape & Intent |
| **`1.3.4`** | **20** | **Release** | Seamless Trackpad Palm Rejection, 2-Finger Scroll Lockout & Radial Pinch Validation |
| **`1.3.3`** | **19** | **Release** | Clear New Folder Flow, Stuck Edit Wiggle Fix, Folders Kept Across Sort Modes & Dynamic Folder Mini-Icons |
| **`1.3.2`** | **18** | **Release** | Background Trackpad Gesture `CGEventTap` Auto-Recovery & Disabled Zombie-Tap Fix |
| **`1.3.1`** | **17** | **Release** | `NSGlassEffectView` Rounded Corner Rim Fix, Dynamic DMG Version Backdrop & Spotlight Hygiene |
| **`1.3.0`** | **16** | **Release** | Low-GPU Rendering Overhaul, Flicker-Free 60 fps Battery Saver, Dynamic Bidirectional Pinch, Classic Z-Order Fix, Split 3/4/5 Close Toggles & F4 Removal |
| **`1.2.2`** | **15** | **Release** | Persistent Gesture Override Reliability, Outside-Click Dismiss, Switchable Simple/Advanced Settings & Post-Install Bundle Rename |
| **`1.2.1`** | **14** | **Release** | macOS 26/27 Apps Gesture Conflict Sync, Tahoe Blur Legibility, Battery Saver Scrim, Setup Height & Settings Titlebar Width Fix |
| **`1.2.0`** | **13** | **Release** | GPU & Battery Saver Overhaul, Live Gesture Sync, Action-Grouped Gestures, Era Preset MacBook Cards, Simple/Advanced Settings & Setup Wizard |
| **`1.1.0`** | **12** | **Release** | Uninstaller, Blurred Backdrops, Dock Quick-Launch Menu, Third-Party Importer & Gesture Engine Overhaul |
| **`1.0.0`** | **11** | **Release** | Stable Production Release (Dot-less Dock Shortcut, Separate Settings Mode & Apps Menu Fix) |
| **`0.9.1-rc.2`** | **10** | **RC** | Full-Row Disclosures, Expanded Drag Chrome, Windows-Style Center Snap, Sustained 120Hz & Hover Icon Fix |
| **`0.9.0-rc.1`** | **9** | **RC** | DMG Installer Overhaul & In-App Changelog Viewer |
| `0.8.0-beta.8` | 8 | Beta | Live QA Tour & Visual Craft Polish |
| `0.7.0-beta.7` | 7 | Beta | Category Auto-Height Fix, Tighter Grid & Context Menus |
| `0.6.0-beta.6` | 6 | Beta | macOS Version Defaults & 120Hz Direct Drag |
| `0.5.0-beta.5` | 5 | Beta | Window Layering & Center Snap Guides |
| `0.4.0-beta.4` | 4 | Beta | 120Hz ProMotion Architecture & Settings Z-Order |
| `0.3.0-beta.3` | 3 | Beta | Launcher Spaces, Classic Launchpad Importer & Power Workflows |
| `0.2.0-beta.2` | 2 | Beta | Glass Eras, Deep Customizations & Trackpad Gesture Engine |
| `0.1.0-beta.1` | 1 | Beta | Initial Native Swift 6 Launchpad Foundation |

> **Repository History Note:** Prior `0.1.0-beta.1` through `0.9.1-rc.2` milestones before initial repository publication are documented faithfully below and inside Settings → About → **Changelog & Release Notes…**.

---

## [1.4.0] — Build 25

Major quality, security, performance, and documentation release addressing every issue surfaced in a full codebase and live GUI audit.

### Fixed
- **Subfolder Sorting & Multi-App Picker (`GlassPadStore`, `GlassPadStore+SmartAndNested`, `FolderOverlayView`):** Extended `sortFolderAlphabetically(id:)` to search and sort nested subfolders A–Z, added `createSubfolder(in:appIDs:name:)`, and replaced the blind 2-app subfolder alert with an interactive **New Subfolder** picker sheet.
- **True `Clear Glass` Styling (`LiquidGlassModifiers`):** Wired `NSGlassEffectView.style` directly to `.clear` vs `.regular` (instead of hardcoding `.regular`) with calibrated scrim contrast for readability.
- **Unblocked Floating Window Drag Gutters (`LauncherRootView`):** Moved left, right (`16pt`), and bottom (`12pt`) `WindowDragHandle` strips into a conditionally hit-tested overlay above the continuous scroll container (while keeping `7pt` resize edges and `68pt` header chrome intact).
- **Cold-Launch Update & Unmounted Volume Tombstones (`GlassPadState`, `GlassPadStore`):** Added persisted `knownAppsByID` metadata (`StateValidator` sanitized) so apps missing on startup or living on unmounted `/Volumes/...` drives receive tombstones and unmounted badges immediately instead of being pruned.
- **Drag Watchdog & Non-Key Settings Preview Scrolling (`DragCoordinator`, `AppGridView`):** Stopped the 4-second drag watchdog from cancelling active drags while the primary mouse button remains held, and targeted visible `LauncherPanel` windows directly so edge-scrolling works in non-key Settings Preview mode.
- **DisplayLink Ease-In Curve (`WindowLevelCoordinator`):** Fixed `DisplayLinkWindowAlphaAnimator` ease-in progress (`linear²`) and exposed unit-tested `easedProgress(linear:useEaseIn:)`.
- **Settings Width, Setup Frame & Upgrade What's New (`SettingsWindowController`, `SettingsView`, `OnboardingOverlayView`, `AppDelegate`, `GlassPadStore`, `AdvancedAndAboutTabs`, `GesturesSettingsTab`):** Widened default Settings content size to `880 × 660` (`840 × 580` minimum) with `.balanced` split view to prevent unified toolbar title truncation, made Setup Wizard framing flexible (`680 × 644` ideal), auto-presented `WhatsNewSheet` after version upgrades (`presentWhatsNewIfUpgraded()`), marked What's New seen on About dismiss, removed stale 3-finger UI copy, and set `openAppWhenRun = true` with bridge-ready waiting across `GlassPadAppIntents`.

### Security & Hardening
- **Backup & Path Validation (`GlassPadState`, `BackdropImageService`):** Added symlink canonicalization (`resolvingSymlinksInPath`) to `StateValidator.validateDirectoryPath`, restricted `customBackdropPath` to GlassPad's `Backdrops` directory with allowed image extensions, validated `dockShortcutPath`, and rejected script/installer extensions on imported pinned files.
- **Atomic Dock Shortcut & Live Rename Resilience (`DockShortcutManager`, `GestureEngine`):** Upgraded `installShortcut` to stage and swap atomically, and added `currentMainAppBundleURL()` so `relaunchApp()` and `revealAppInFinder()` keep working even after live `GlassPad Settings.app` renames.
- **Quick Commands & Uninstaller Safety (`AppLauncherService`, `AppUninstallerService`):** `Lock Screen` posts immediate `⌃⌘Q` when Accessibility-trusted (falling back to `ScreenSaverEngine.app`), `Empty Trash` safely cleans local and mounted non-hidden volume trashes off the main thread while skipping `.DS_Store`, and uninstaller name-matching now requires `>= 5` characters, excludes common generic words, and leaves heuristic matches unchecked by default.

### Performance & Code Cleanup
- **Unified O(1) LRU Icon Cache (`IconCacheService`):** Consolidated `memoryCache` into an array-backed doubly-linked-list `SendableCGImageCache` enforcing count (`500`) and byte-cost (`128 MB`) bounds in O(1) and aligned memory/disk key paths (`app.bundleURL.path`).
- **Rolling-Row Fuzzy Edit Distance (`FuzzySearchEngine`):** Replaced per-comparison 2D `[[Int]]` heap allocations in `damerauLevenshtein` with three rolling 1D `[Int]` rows, and clarified `onlyHidden` vs `includeHidden` alias.
- **Dead Code Removal (`TouchGestureAnalyzer`, `GestureEngine`, `LiquidGlassModifiers`, `WindowLevelCoordinator`, `ThemeAndAppearance`):** Removed unused `ContactAreaProvider.swift` (`dlopen` private `MultitouchSupport`), `PalmClassifier.swift`, dead 3-finger branches/helpers, and no-op stubs (`AdaptiveContrastProfile`, `tileLabelShadow`, `HorizontalEdgeFadeModifier`, `ProMotionRefreshBooster`, `showBottomStatusBar`).

---

## [1.3.8] — Build 24

Fixed 4- and 5-finger pinch reliability by removing area-based thumb misclassification.

### Fixed
- **Thumb-Safe 4/5-Finger Detection (`TouchGestureAnalyzer`, `GestureEngine`):** Stopped rejecting larger-area contacts (such as a thumb) inside the active gesture area, using clean outer-edge/heel palm filtering (`filterPalmPoints`) so 4- and 5-finger pinches register consistently.

---

## [1.3.7] — Build 23

Restored responsive 4- and 5-finger pinch recognition while keeping outer-edge palm rejection.

### Improved
- **Edge-Only Palm Rejection & Restored Sensitivity (`PalmClassifier`, `TouchGestureAnalyzer`):** Removed strict intent/timing penalties that could drop genuine 4- and 5-finger gestures, leaving clean edge/heel palm filtering and restoring responsive pinch thresholds.

---

## [1.3.6] — Build 22

Removed 3-finger gesture functionality so trackpad recognition focuses cleanly on 4- and 5-finger gestures.

### Changed
- **4 & 5-Finger Gestures Only (`TrackpadGestureType`, `TouchGestureAnalyzer`, `GestureEngine`):** Removed 3-finger pinch-in, 3-finger pinch-out, and 3-finger double-tap triggers and their conflict checks, keeping backward-compatible decoding for existing `state.json` files.

---

## [1.3.5] — Build 21

Palm rejection now distinguishes palms from fingertips by contact surface, shape and intent.

### Improved
- **`PalmClassifier`:** Scores each touch on contact area, elongation, landing time, stillness while other fingers move, and edge isolation against a learned fingertip baseline. A palm verdict is sticky for the touch's lifetime.
- **`ContactAreaProvider`:** Reads per-finger contact size from the trackpad hardware, validates every frame, matches it to touches with orientation auto-detection, and falls back to timing and position rules when data is unavailable. Disable with `defaults write com.151kmh.GlassPad glasspad.disableContactAreaSensing -bool YES`.
- **Intent gate:** A pinch only starts when the accepted fingers form a plausible hand cluster.

---

## [1.3.4] — Build 20

Seamless trackpad palm rejection and 2-finger scroll immunity matching macOS's native Apps gesture feel.

### Fixed & Improved
- **Perimeter Palm Filtering (`TouchGestureAnalyzer`):** Rejects isolated resting edge/heel contacts in `filterPalmPoints` while preserving wide 4/5-finger pinches.
- **2-Finger Scroll + Stationary Palm Immunity (`TouchGestureAnalyzer`, `GestureEngine`):** Detects parallel 2-finger scrolling with a resting palm (`isLikelyTwoFingerScrollWithPalm`), enforces multi-finger radial pinch movement (`hasMultiFingerRadialMotion`), filters strictly to non-resting `.indirect` trackpad touches, and locks out accidental 3-finger pinch triggers during active `.scrollWheel` trackpad scrolling.

---

## [1.3.3] — Build 19

Folder UX, animation cleanup, sort-mode preservation, and dynamic folder preview sizing polish.

### Fixed & Improved
- **Clear New Folder Selection Flow (`GlassPadStore`, `LauncherRootView`, `LauncherChromeViews`):** Tracks `isPickingAppsForNewFolder`, displays `"Select 2+ apps for New Folder"` with a primary **Create Folder** button and secondary **Cancel** / **Exit Edit** actions instead of a confusing **Done** button.
- **Fixed Stuck Edit Mode Icon Wiggle (`AppIconTileView`):** Replaced `withAnimation(.repeatForever)` with explicit `.animation(..., value: editWigglePhase)` and `.animation(..., value: isEditMode)` plus `.onDisappear` cleanup so tiles settle to `0°` and stop shaking when exiting Edit Mode.
- **Preserved Folders Under All Sort Modes (`GlassPadStore`):** Kept manual folders, smart folders, and pinned items visible in **All Apps** when sorting by **Alphabetical**, **Most Used**, or **Recently Added**, sorting them cleanly alongside standalone apps.
- **Dynamic Folder Mini-Icon Sizing (`FolderTileView`):** Added `FolderPreviewMetrics` and centered `StaticMiniIconGrid` so folders containing 1–2 apps render noticeably larger mini-icons than 6–9 app folders.

---

## [1.3.2] — Build 18

Critical reliability fix ensuring global trackpad gestures (`Pinch In/Out`, `4-Finger Tap`, swipes) continue working reliably in the background even when GlassPad Settings is closed.

### Fixed
- **Zombie `CGEventTap` Rejection (`GestureEngine`):** Verified `CGEvent.tapIsEnabled(tap:)` immediately after installing any `CGEventTap` (including `.listenOnly` probes) and discarded/invalidated disabled ports instead of keeping dead taps with misleading active status.
- **Background Auto-Recovery & Wake/Unlock Sync (`GestureEngine`):** Updated `ensureMonitoringAlive()`, `refreshPermissions()`, and `.tapDisabledByTimeout` / `.tapDisabledByUserInput` handling to re-check `AXIsProcessTrusted()` / `CGPreflightListenEventAccess()`, rebuild dead taps automatically while running in the background, upgrade `.listenOnly` → `.activeOverride` cleanly once trusted, and re-verify tap health on macOS wake, display wake, and session unlock.
- **Permission Guidance (`GesturesSettingsTab`):** Added explicit post-update `(−)` / `(+)` re-add instructions on the Input Monitoring permission row matching Device Control & Data Access.

---

## [1.3.1] — Build 17

Maintenance release fixing floating Liquid Glass outer corner rims, parameterizing the DMG installer backdrop with the active release version, and keeping Spotlight focused exclusively on `/Applications/GlassPad.app`.

### Fixed & Polished
- **`NSGlassEffectView` Corner Rim Bleed (`LiquidGlassModifiers`):** Kept the root `WindowGlassContainerView` unclipped and moved backdrop scrim corner rounding onto a leaf sibling `dimOverlayView`, eliminating faint outer square corner artifacts on floating Liquid Glass panels.
- **Dynamic DMG Version Backdrop (`scripts/generate_assets.swift`, `scripts/build_dmg.sh`):** Parameterized `GLASSPAD_VERSION` and regenerated `dmg_background.png` cleanly during every DMG build so the installer window always displays the exact release version (`Version 1.3.1`).
- **Spotlight & LaunchServices Hygiene (`scripts/build_dmg.sh`):** Removed temporary `build/` staging products and unregistered `dist/GlassPad.app` from LaunchServices after packaging so Spotlight and macOS's Apps menu resolve strictly to `/Applications/GlassPad.app`.
- **Contiguous Version & Changelog Documentation (`WhatsNewSheet`, `CHANGELOG.md`, `README.md`):** Separated Builds 15 (`1.2.2`), 16 (`1.3.0` documented during the `v1.2.2` → `v1.3.1` transition rather than tagged separately on GitHub), and 17 (`1.3.1`) into an unbroken `1...17` release history across in-app Release Notes and documentation.

---

## [1.3.0] — Build 16

Major GPU rendering, Battery Saver stability, dynamic pinch physics, and controls overhaul from live macOS 27.2.1 testing.

### Fixed & Improved
- **Major GPU Reduction (`LiquidGlassModifiers`, `AppGridView`, `LauncherWindowController`, `LauncherRootView`):** Removed root-window `cornerRadius`/`masksToBounds` clipping that forced full-window Retina stencil passes on every redraw, always virtualized continuous grids with `LazyVGrid`, lowered thumbnail interpolation cost, dropped per-tile fullscreen text Gaussian shadows, used `.scrollEdgeEffectStyle(.soft)` on the category bar, scaled only `hostingLayer` during zooms, and isolated `store.isVisible` observation via `LauncherVisibilityBridge`.
- **Flicker-Free Battery Saver & True 60 fps Scrolling (`LauncherPanel`, `LauncherWindowController`, `WindowLevelCoordinator`):** Fixed frame-0 alpha jump, animated solid Battery Saver fades via GPU `CABasicAnimation(keyPath: "opacity")` at 60 fps (`panel.isOpaque = true` in fullscreen, `hasShadow = false`), and added `Scroll60HzAccumulator` + `CADisplayLink` throttling so vertical scrolling in Battery Saver caps cleanly at `<= 60 fps`.
- **Dynamic Bidirectional Pinch (`TouchGestureAnalyzer`, `GestureEngine`):** Pinch gestures stay live while fingers remain on the trackpad—pinch in to zoom GlassPad open and immediately spread back out in the same gesture (or vice versa) without lifting, using a clamped sliding `effectiveInitialSpread` anchor with zero reversal dead zone.
- **Classic Launchpad Z-Order, Split 3/4/5 Close Toggles & F4 Removal (`WindowLevelCoordinator`, `GestureConfiguration`):** Kept Settings at `.normal` level when launching fullscreen Classic Launchpad via gesture/hotkey/Dock; added distinct **Pinch 3 Fingers Out**, **Pinch 4 Fingers Out**, and **Pinch 5 Fingers Out** close toggles with backward-compatible migration; and removed redundant F4 hardware Launchpad key capture and conflict rows.

---

## [1.2.2] — Build 15

Focused gesture override reliability, outside-click dismissal, Simple/Advanced Settings separation, and post-install bundle naming polish.

### Fixed & Improved
- **Persistent `CGEventTap` & 60 fps Animator Pacing (`GestureEngine`, `LauncherWindowController`):** Added App Nap opt-out (`ProcessInfo.beginActivity`) and active override probing so global trackpad gesture taps survive idle periods and Battery Saver toggles with companion scroll suppression.
- **Global Outside-Click Dismissal (`LauncherWindowController`):** Dismisses the launcher reliably when clicking on another app window outside GlassPad.
- **Switchable Simple/Advanced Settings & Clean Era Labels (`SettingsView`, `AppearanceSettingsTab`):** Separated Simple and Advanced Settings behind a mutually exclusive `Simple | Advanced` sidebar segmented switcher and removed hardware marketing labels (`ProLED`) from the macOS 27 card.
- **Post-Install `GlassPad Settings.app` Rename (`DockShortcutManager`):** Kept the `.dmg` and initial install named `GlassPad.app`, renaming `/Applications/GlassPad.app` → `GlassPad Settings.app` post-install when Separate Mode is active.

---

## [1.2.1] — Build 14

Targeted polish release from live macOS 27.2.1 inspection fixing gesture conflict detection on macOS 26/27, Tahoe clear-glass legibility, Battery Saver scrim opacity, First-Time Setup sizing, and Settings titlebar width.

### Fixed
- **macOS 26/27 Apps Gesture Conflict Sync (`GestureEngine`):** Added `com.apple.Spotlight` (`trackpadAppBrowseEnabled`) reading and distributed Trackpad/Menu gesture notification listeners so disabling the built-in **Apps** pinch gesture updates conflict status immediately even while Show Desktop keeps `TrackpadFourFingerPinchGesture` enabled.
- **macOS 26 (Tahoe) Clear Glass Legibility (`LiquidGlassModifiers`):** Switched full-window `NSGlassEffectView` to single-pass `.regular` with a cooler, airier translucent scrim and crisper rim so dense background text blurs cleanly without stacking two live blur passes.
- **Battery Saver Legibility & Edge-Fade Skip (`LiquidGlassModifiers`):** Increased simplified flat scrim opacity to `0.96` (`0.97` light) and skipped `.scrollEdgeEffectStyle(.soft)` / gradient masks while Battery Saver is active.
- **First-Time Setup Wizard Sizing & Badges (`OnboardingWindowController`, `OnboardingOverlayView`):** Expanded initial window height (`680 × 644`) so Step 3's *Toggle GlassPad* row sits unclipped, aligned Steps 1–2 cards full width, and displayed neutral info icons for unknown shortcut states in Step 4.
- **Settings Window Initial Width (`SettingsWindowController`):** Applied explicit `820 × 660` content size (`780 × 580` minimum) so toolbar titles (`Gestures & Shortcuts`, `Battery & Performance`, `Backup & Diagnostics`) never truncate.

---

## [1.2.0] — Build 13

Major GPU efficiency, scroll fluidity, live gesture auto-sync, Battery Saver, and UI ergonomics release of **GlassPad** by **151kmh**.

### Added
- **Event-Driven Battery Saver (`PowerStateMonitor`, [`PowerSettingsTab`](GlassPad/Sources/UI/Settings/PowerSettingsTab.swift)):** Automatically activates during macOS Low Power Mode or optionally whenever unplugged (`activateOnBatteryPower`), swapping live glass blur for lightweight translucent surfaces, simplifying animations, capping DisplayLink transitions to 60Hz, disabling haptics, trimming idle icon memory after 1 minute, and optionally pausing Hot Corner monitoring.
- **3 Side-by-Side MacBook Era Preset Cards (`MacOSEraPresetPickerView`):** Interactive cards with handcrafted vector illustrations comparing **macOS Pre-26** (thick bezels, fullscreen paged grid), **macOS 26 Tahoe** (notched Pro, Clear Glass), and **macOS 27** (ProLED edge-to-edge display without notch, Dark Glass).
- **Simple & Advanced Settings Sidebar (`SettingsView`, `SimpleSettingsViews`):** Mirrors everyday controls under **Simple** (*Basics*, *Look*, *Controls*, *Battery*) alongside full granular controls under **Advanced**.
- **Action-Grouped Trackpad Gestures & 3-Finger Pinch (`GestureActionGroup`, `TouchGestureAnalyzer`):** Organized under **Open GlassPad**, **Close GlassPad**, and **Toggle GlassPad**, including 3-finger pinch-in open and 3-finger pinch-out dismiss.
- **Dedicated 5-Step First-Time Setup Wizard Window (`OnboardingWindowController`, `OnboardingWizardView`):** Standard `.normal`-level setup window walking through Style, Triggers, live auto-updating Permissions & Conflicts, and Startup/Battery Saver without fighting System Settings.

### Fixed & Improved
- **Eliminated >50% GPU Usage Spikes & Idle Draw:** Removed stacked redundant `NSVisualEffectView` under `NSGlassEffectView`, deactivated live blur completely when hidden or using static backdrops, switched in-window search/toolbar pills to flat hairline chrome (`enableNestedControlGlass` opt-in), eliminated forced 120Hz `CADisplayLink` locks on scroll, and deduplicated category-bar rect geometry observers.
- **Smooth Fast Down/Up Scrolling:** Materialized continuous grid rows eagerly up to 160 entries, skipped async `.task` work on `IconCacheService` memory hits, rendered icons into Metal-native BGRA bitmaps, eagerly decompressed cached disk PNGs off the main thread, and batched disk pruning.
- **Matched Open/Close Zoom Direction & Latency:** Pinch-in / open zooms out into place (`1.14 → 1.0`) and pinch-out / close zooms in away (`1.0 → 1.14`), scaled on `hostingView.layer` in Floating mode with temporary zoom rasterization, zero-hop `MainActor` callbacks, and coalesced interactive frames.
- **Live Permission & Conflict Auto-Updating (`GestureEngine`):** Replaced stale `UserDefaults` reads with `CFPreferencesSynchronize` + plist inspection (including SymbolicHotKey 160 & 3-finger drag), added `~/Library/Preferences` `DispatchSource` watching + `com.apple.accessibility.api` distributed notifications + Mach port validation, updated macOS 27 `Device Control & Data Access` / `Apps` naming, fixed System Settings URLs, and added `Relaunch GlassPad`.

---

## [1.1.0] — Build 12

Major feature, ergonomics, and gesture overhaul of **GlassPad** by **151kmh**.

### Added
- **App Uninstaller & `~/Library` Leftover Cleanup ([`AppUninstallerService`](GlassPad/Sources/Services/AppUninstallerService.swift), [`UninstallAppSheet`](GlassPad/Sources/UI/UninstallAppSheet.swift)):** Right-clicking any non-system app offers **Uninstall & Clean Up…**, scanning `~/Library` (`Application Support`, `Caches`, `Preferences`, `Saved Application State`, `Containers`, `Logs`, `HTTPStorages`, `WebKit`) with symlink-traversal guards and moving selected items cleanly to macOS Trash via `NSWorkspace.recycle`.
- **Desktop Wallpaper & Custom Image Backdrops ([`BackdropImageService`](GlassPad/Sources/Services/BackdropImageService.swift), [`AppearanceSettingsTab`](GlassPad/Sources/UI/Settings/AppearanceSettingsTab.swift)):** Choose **Live Window Blur**, **Desktop Wallpaper** (automatically mirroring the active screen's wallpaper), or **Custom Image** with adjustable `CoreImage` Gaussian blur inside Settings → Appearance.
- **Native Dock Quick-Launch Menu (`AppDelegate.applicationDockMenu`):** Right-click GlassPad in the Dock to open/hide the launcher, launch from **Recently Used** or **Favorites**, switch **Spaces**, toggle Floating/Fullscreen mode, or open Settings.
- **Configurable Quick Access Bar (`QuickAccessMode`) & Edit-Mode Wiggle:** Choose **Smart Mix**, **Favorites Only**, **Recently Used**, **Most Used**, or **Recently Installed** in Settings → Layout; entering Edit Mode (`⌘E`) adds a subtle Launchpad-style icon wiggle (disabled automatically under Reduce Motion).
- **External Launcher JSON Importer ([`LaunchpadImporterService`](GlassPad/Sources/Services/LaunchpadImporterService.swift)):** Added read-only JSON dry-run import for **Launchie**, **LaunchOS**, and **LaunchNext** backups alongside Classic macOS Launchpad SQLite `.db` files in Settings → Advanced.
- **Latin/Pinyin Search Transliteration & Hidden-App Toggle:** Non-ASCII app names (e.g., CJK / accented titles) match Latin/Pinyin text and initials cleanly in [`FuzzySearchEngine`](GlassPad/Sources/Services/FuzzySearchEngine.swift), plus an opt-in **Include hidden apps in search results** switch in Settings → General.
- **Per-Display Presentation Modes (`DisplayLayoutProfile.presentationModeOverride`):** Assign Floating Window, Fullscreen Overlay, or Follow Global per connected monitor in Settings → General.

### Fixed & Improved
- **Gesture Permissions & System Override ([`GestureEngine`](GlassPad/Sources/Services/GestureEngine.swift), [`GesturesSettingsTab`](GlassPad/Sources/UI/Settings/GesturesSettingsTab.swift)):** Replaced the non-responsive `Grant` button with separate **Accessibility** and **Input Monitoring** `Allow…` actions, `Reveal GlassPad.app`, automatic `didBecomeActive` tap upgrades (`.listenOnly` → `.defaultTap`), prominent **Override macOS system gesture**, and an always-visible **Turn Off Conflicting macOS Gestures** checklist.
- **Interactive Finger-Tracked Pinch & Window Layering ([`TouchGestureAnalyzer`](GlassPad/Sources/Services/TouchGestureAnalyzer.swift), [`LauncherWindowController`](GlassPad/Sources/Windowing/LauncherWindowController.swift)):** 4/5-finger pinch-in and pinch-out continuously drive open/close progress with early-release commit/cancel physics; raised launcher Z-order above regular/floating/status windows (`statusWindow + 1`), excluded the panel from Mission Control/Exposé/`Cmd+``, fixed `.ignoresMouseEvents` reset on reopen, and synchronized single-clock 120Hz close fades.

---

## [1.0.0] — Build 11 (Stable Production Release)

First stable production release of **GlassPad** by **151kmh**.

### Added
- **Dot-Less Dock Launcher Shortcut (`GlassPadLauncher`):** Embedded a native `LSUIElement = true` helper bundle (`GlassPad.app/Contents/Library/GlassPad Launcher.app`, `com.151kmh.GlassPad.Launcher`) built as a Universal Binary (`arm64` + `x86_64`). Pinning it to the Dock behaves like Apple's Apps shortcut—opening or toggling GlassPad via `DistributedNotificationCenter` (or launching `/Applications/GlassPad.app --open-launcher`) and exiting immediately with **no running dot** and **no Quit/Close Dock menu**.
- **Separate Settings App Mode:** Added `AppVisibilityMode.backgroundOnly`, `showSettingsInDockWhenOpen`, `directLaunchOpensSettings`, `glasspad://settings` routing, and [`DockShortcutManager`](GlassPad/Sources/Services/DockShortcutManager.swift) (`~/Applications/GlassPad Launcher.app` installer, `Save As…` via `NSSavePanel`, reveal, and removal). When enabled, Settings promotes `NSApp` to `.regular` so it appears on the Dock as its own standalone app window, then returns cleanly to `.accessory` on close.
- **Settings UI Controls:** Added the **Dock Shortcut & Separate Settings** section and one-click **Use Separate Mode** action in Settings → General.

### Fixed
- **macOS Apps Menu Registration:** Cleared temporary staging volumes and unregistered Xcode `DerivedData`, archive, and `dist/` bundles from LaunchServices (`lsregister -u`) in [`scripts/build_dmg.sh`](scripts/build_dmg.sh) so `/Applications/GlassPad.app` registers uniquely with Spotlight and macOS's Apps menu.
- **Debounced Shortcut Toggle & Self-Exclusion:** Excluded `com.151kmh.GlassPad.Launcher` in [`AppDiscoveryService`](GlassPad/Sources/Services/AppDiscoveryService.swift) and debounced immediate `windowDidResignKey` auto-dismissals (`0.45s`) in `LauncherWindowController.toggleFromExternalShortcut()`.
- **Shortcut Bundle Metadata:** Added `LSApplicationCategoryType` (`public.app-category.utilities`) to [`GlassPadShortcut/Info.plist`](GlassPadShortcut/Info.plist), synced `CURRENT_PROJECT_VERSION = 11` across all targets, and fixed DMG `.DS_Store` background alias timing in `scripts/build_dmg.sh`.

---

## [0.9.1-rc.2] — Build 10 (Release Candidate 2)

Ergonomics, Windows-style snapping, sustained 120Hz scrolling, and icon cache reliability fixes.

### Fixed & Improved
- **Full-Row Clickable Settings Dropdowns:** Added `FullRowDisclosureGroupStyle` in [`SettingsView`](GlassPad/Sources/UI/Settings/SettingsView.swift) so clicking anywhere on a Settings disclosure row (chevron, label text, or trailing empty row) expands or collapses it cleanly with hover feedback.
- **Expanded, Consistent Floating Drag Chrome:** Replaced `performDrag` in [`WindowDragHandle`](GlassPad/Sources/UI/LiquidGlassModifiers.swift) with deterministic `NSWindow.trackEvents` dragging across an unobstructed `68pt` top chrome band and `24pt` vertical side gutters while preserving `7pt` perimeter resize borders.
- **Windows-Style Center Snap:** Added `FloatingWindowSnapper.evaluateSnapZone` with `64pt` arm / `88pt` disarm hysteresis plus a top-center edge trigger (`20pt`–`36pt` inset along the center span), paired with [`CenterSnapGuideOverlay`](GlassPad/Sources/Windowing/WindowLevelCoordinator.swift) rendering a frosted accent-bordered `"Snap to Center"` target preview directly underneath `LauncherPanel` and 120Hz translation via `setFrameOrigin`.
- **Sustained 120Hz ProMotion Engine:** Added `ProMotionRefreshBooster` (`120Hz` `CADisplayLink` burst during active scrolling/dragging), `LiveScrollGate` hover-enter suppression during scroll, decoupled SwiftUI `hostedView` above `NSGlassEffectView`, grid-level `GridFileDropDelegate` replacing per-tile `.onDrop`, zero-crypto `IconCacheService.memoryCacheKey`, and removed per-frame `.glassScrollEdgeFade` blur passes.
- **Hover Icon Placeholder Fix:** Replaced `NSCache` in [`IconCacheService`](GlassPad/Sources/Services/IconCacheService.swift) with an `OSAllocatedUnfairLock`-guarded bounded dictionary (`450`-entry limit) and self-healing `AsyncAppIconView` / `AsyncPinnedIconView` state retention so icons never revert to monochrome placeholders on hover or after idle trims.

---

## [0.9.0-rc.1] — Build 9 (Release Candidate 1)

DMG installer overhaul, documentation, and bundle hygiene release candidate.

### Highlights
- **DMG Installer Overhaul:** Rebuilt the drag-to-install `.dmg` with a high-contrast light frosted silver backdrop (`660 × 400` 72-DPI PNG matching Finder icon-view point geometry) so Finder's native black labels remain razor-sharp in both Dark and Light mode, centered `GlassPad.app` and `Applications` inside frosted landing plates, and moved hidden dotfiles off-canvas with Finder hidden flags.
- **In-App Changelog Viewer:** Added the segmented **Changelog & Release Notes** sheet inside Settings → About covering the full release history.
- **Production Packaging Hygiene:** Stripped stray `.DS_Store` metadata from app resources and validated Universal Binary (`arm64` + `x86_64`) builds with Hardened Runtime and empty entitlements.

---

## [0.8.0-beta.8] — Build 8 (Live QA & Visual Craft Polish)

End-to-end live verification tour and craft refinement across every screen, mode, and control.

### Fixed
- Eliminated behind-window blur ghosting during open/close animations by driving `panel.alphaValue` with a `120Hz` `CADisplayLink` window-alpha animator paired with GPU `CABasicAnimation` scale transforms.
- Wired `Translucency`, `Blur Intensity`, and `Rim Highlight` sliders cleanly into `WindowGlassContainerView` while keeping behind-window `NSVisualEffectView` opaque so background window text never leaks through.
- Calibrated Light Mode glass scrims so macOS 26, macOS 27, and Classic styles remain distinct and legible in Light Appearance.
- Filtered duplicate macOS system assistant bundle (`com.apple.campo` / `Siri AI.app`) so `Siri` appears once cleanly.
- Updated `IconCacheService` off-thread extraction to set `NSAppearance.currentDrawing()` for Dark vs. Light icon variants.
- Adjusted `FolderOverlayView` pagination (`12` per page) and height (`575pt` max) so Row 3 app labels never clip, and collapsed the folder header buttons into a single `•••` menu + `×` close button.
- Presented `QuickActionsPopover` as a centered modal sheet (`Space`) rather than an edge-anchored popover.
- Improved first-run Onboarding contrast scrim (`0.52`), aligned Step 2 switches edge-to-edge, and suppressed background search focus behind Onboarding.
- Fixed grouped Settings `TextField` prompts in Categories and Spaces, rounded Appearance font-size readouts, and updated `⌘0` Live Zoom reset to match the active macOS preset default.

### Removed & Added
- Hid disabled trackpad gesture sub-toggles when global trackpad gestures are turned off.
- Removed repetitive borders/capsules from Compact List View rows and added full right-click app context menus in List View (`⌘L`).
- Restricted short-name hover tooltips to long truncated titles (`> 18` chars) and unmounted external drives.

---

## [0.7.0-beta.7] — Build 7 (Category Sizing, Snap-to-Center & Context Menus)

### Fixed & Improved
- Restricted dynamic floating auto-height to active search queries only so switching or swiping categories never shrinks or locks floating window height; restored the saved base height cleanly on search clear.
- Enlarged default macOS 27 / 26 icon presets (`76pt` / `74pt` in 6-column × 4-row layouts) and tightened tile spacing.
- Eliminated mid-drag magnetic snap fighting with alignment guides + single haptic detent during drag and `120Hz` ease-out glide on release via `DisplayLinkWindowFrameAnimator`.
- Replaced AppKit `NSWindow.animator()` open/close/mode fades with Core Animation transforms tuned for `80–120Hz` ProMotion frame rate ranges.
- Grouped toolbar actions into clean submenus and added a Finder-style blank-space right-click context menu (`LauncherCanvasContextMenu`) across Grid, Paged, List, and Empty states.

---

## [0.6.0-beta.6] — Build 6 (macOS Version Defaults & Direct Drag)

### Changed
- Added `MacOSLauncherPreset` defaults keyed automatically to the host macOS version with neutral obsidian dark glass (zero default blue tint).
- Rewrote root grid drag-and-drop to use `120Hz` direct-manipulation `DragGesture`, `GridSlotMath`, isolated `DragCursorState`, `FloatingDraggedTileOverlay`, and `180ms` swap hysteresis.
- Added intuitive initial app arrangement placing everyday apps first and grouping system utilities cleanly into a `Utilities` folder.
- Reorganized Settings into 7 native grouped tabs (`General`, `Appearance`, `Layout`, `Shortcuts`, `Apps`, `Advanced`, `About`).

---

## [0.5.0-beta.5] — Build 5 (Window Layering & Center Snapping)

### Fixed & Added
- Harmonized window levels via `WindowLevelPolicy` and `AuxiliaryPanelLevelCoordinator` so Settings, `NSColorPanel`, and Open/Save panels layer cleanly without fighting or falsely auto-dismissing the launcher.
- Added center snap guides, floating window double-click centering, `⌥⌘C` center shortcut, and persistent floating bounds per display.

---

## [0.4.0-beta.4] — Build 4 (120Hz Architecture & Scroll Overhaul)

### Fixed & Improved
- Solved behind-window blur transparency on macOS 26 so text from underlying windows is smoothly diffused across all glass styles.
- Eliminated full-grid SwiftUI invalidation storms by making tiles pure `Equatable` value views with tile-local hover state and zero per-tile shadow/blur passes.
- Replaced SwiftUI's `Settings` scene with a dedicated AppKit `SettingsWindowController` that reliably stays above `LauncherPanel`.
- Restored unobstructed native vertical scrolling by default and added strict single-page `ScrollPageGate` momentum isolation in Paged mode (removing floating `<`/`>` arrows and overlapping footers).

---

## [0.3.0-beta.3] — Build 3 (Spaces, Launchpad Importer & Power Features)

### Added
- **Launcher Spaces:** Multiple isolated workspaces (`⌘⌥1`–`⌘⌥9`, `⌃←`/`⌃→`) with Menu Bar switching and display-based auto-switch rules.
- **Classic Launchpad Importer:** Read-only SQLite parser with dry-run preview and automatic backup before importing legacy macOS Dock/Launchpad layouts.
- **Expanded Item Support:** Hardware F4 / Launchpad key capture, Safari/Chrome/Edge/Brave web app discovery, Wine/CrossOver/Steam wrappers, pinned folders/files/Shortcuts, and drop-to-open files onto app icons.
- **Folders, Views & Automation:** Smart Dynamic Folders, 2-level nested subfolders, large-folder pagination, Quick Actions (`Space`), Compact List View (`⌘L`), Undo/Redo stack (`⌘Z`/`⇧⌘Z`), 24-hour update-proof app slot tombstones, live grid zoom (`⌘+`/`⌘-`/`⌘0`), idle icon cache trimming, `AppIntents`, and validated `glasspad://` deep links.

---

## [0.2.0-beta.2] — Build 2 (Deep Customization & Trackpad Gesture Engine)

### Added
- Selectable Glass Eras (`macOS 27`, `macOS 26`, `Classic`), icon harmonization modes, Uniform Squircle toggle, font family picker, accent swatches, and portable Theme Profiles.
- `⌘1`–`⌘9` Quick-Launch keycaps, optional Favorites mini-dock shelf, Edit / Multi-Select batch operations, non-destructive custom app names/aliases/icons, App Info inspector (`⌘I`), and helper clutter cleanup suggestions.
- Opt-in global Trackpad Gesture Engine (`4`/`5`-finger pinch, taps, swipes) and Hot Corners with sensitivity control and an interactive live gesture tester.

---

## [0.1.0-beta.1] — Build 1 (Initial Native Swift 6 Beta)

### Added
- Initial 100% native macOS Launchpad replacement built in Swift 6 (`strict concurrency`), SwiftUI, AppKit, Carbon HotKeys, `SMAppService`, and `FSEvents`.
- Multi-directory app bundle discovery (`/Applications`, `/System/Applications`, `/System/Cryptexes/App/System/Applications`, `~/Applications`), live background monitoring, off-thread icon decoding, Floating Panel & Fullscreen Overlay modes, manual folders, automatic `LSApplicationCategoryType` categorization, typo-tolerant fuzzy search, full keyboard navigation, Menu Bar companion, hidden app manager, and atomic JSON state backup/restore.

---

© 2026 151kmh. All rights reserved.
