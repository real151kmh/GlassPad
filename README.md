<div align="center">

<img src="docs/images/app-icon.png" alt="GlassPad App Icon" width="128" height="128" />

# GlassPad

**A fast, 100% native macOS Launchpad replacement built with Swift 6, SwiftUI, AppKit, and macOS Liquid Glass.**

Made by **151kmh**

![Version](https://img.shields.io/badge/Version-1.4.0%20(Build%2025)-0A84FF?style=flat-square)
![Platform](https://img.shields.io/badge/macOS-14.0%2B-1C1C1E?style=flat-square)
![Architecture](https://img.shields.io/badge/Universal-arm64%20%2B%20x86__64-30D158?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-6.0%20Strict%20Concurrency-FA7343?style=flat-square)
![Privacy](https://img.shields.io/badge/Network-Zero%20Entitlements%20%E2%80%A2%20Offline-5E5CE6?style=flat-square)

[Download v1.4.0 DMG](https://github.com/real151kmh/GlassPad/releases/tag/v1.4.0) · [Features](#features) · [Screenshots](#screenshots) · [Keyboard Shortcuts](#keyboard-shortcuts) · [Version History](CHANGELOG.md) · [Build from Source](#build-test--package)

</div>

---

## Overview

**GlassPad** restores and modernizes the classic macOS Launchpad workflow as a lightweight, offline-first native app. Built with zero Electron, zero WebViews, and zero outbound network connections, it adapts natively to **macOS 27 (Refined Glass)**, **macOS 26 (Tahoe Liquid Glass)**, and **Classic Frosted** vibrancy (`NSVisualEffectView`) for macOS 14 and later.

<p align="center">
  <img src="docs/images/launcher-dark.png" alt="GlassPad Floating Launcher in Dark Mode" width="49%" />
  <img src="docs/images/launcher-light.png" alt="GlassPad Floating Launcher in Light Mode" width="49%" />
</p>

---

## Screenshots

| Dark Liquid Glass Launcher | Light Appearance Mode |
| :---: | :---: |
| <img src="docs/images/launcher-dark.png" alt="Dark Launcher Grid" width="420" /> | <img src="docs/images/launcher-light.png" alt="Light Launcher Grid" width="420" /> |

| Typo-Tolerant Fuzzy Search | General & Dot-Less Dock Shortcut |
| :---: | :---: |
| <img src="docs/images/search.png" alt="Fuzzy Search Grid" width="420" /> | <img src="docs/images/settings-general.png" alt="General Settings and Dock Shortcut" width="420" /> |

| Appearance & Liquid Glass Eras | Drag-to-Install DMG |
| :---: | :---: |
| <img src="docs/images/settings-appearance.png" alt="Appearance Settings" width="420" /> | <img src="docs/images/dmg-installer.png" alt="DMG Installer Window" width="420" /> |

---

## Features

### Native Liquid Glass, Backdrops & Windowing
- **3 Selectable Glass Eras:** Switch live between **macOS 27 (Refined Glass)**, **macOS 26 (Tahoe Liquid Glass)** (`NSGlassEffectView` / `.glassEffect`), and **Classic Frosted** (`NSVisualEffectView` `.hudWindow`), with Light/Dark calibration and real behind-window backdrop diffusion.
- **Desktop Wallpaper & Custom Image Backdrops:** Choose between **Live Window Blur**, your live macOS **Desktop Wallpaper**, or a **Custom Image** with adjustable `CoreImage` Gaussian blur in Settings → Appearance.
- **Floating Panel, Fullscreen Overlay (`⌘M`) & Per-Display Modes:** Remembered per-display size/position and presentation mode overrides (`Follow Global`, `Floating`, `Fullscreen`), cursor-aware multi-monitor placement, exclusion from Mission Control/Exposé/`Cmd+``, high-priority z-ordering above regular windows, and synchronized `120Hz` GPU open/close animations.
- **Consistent Drag Chrome & Windows-Style Center Snap:** Grab anywhere across the `68pt` top chrome band or `24pt` side gutters (while preserving `7pt` perimeter resize edges). Drag near the screen center (`64pt` arm / `88pt` disarm hysteresis) or flick up to the top-center edge to reveal a frosted **Snap to Center** preview card directly beneath the window; hold `⌥` to bypass snapping, double-click the header, or press `⌥⌘C`.
- **Accessibility Aware:** Automatically adapts to macOS *Reduce Transparency* and *Reduce Motion*.

### Dot-Less Dock Shortcut, Dock Quick Menu & Separate Settings Mode
- **Behaves Like Apple's Built-In Apps Shortcut:** GlassPad embeds a native `LSUIElement = true` helper bundle ([`GlassPad Launcher.app`](GlassPadShortcut/main.swift), `com.151kmh.GlassPad.Launcher`) inside `Contents/Library/`. Pinning it to the Dock gives you a one-click launcher icon with **no running dot** and **no Quit/Close Dock menu**.
- **Native Dock Quick-Launch Menu:** Right-clicking GlassPad in the Dock reveals **Open/Hide GlassPad**, **Recently Used**, **Favorites**, **Spaces**, presentation mode toggle, and **Settings…**.
- **Separate Settings App on the Dock, Simple/Advanced Modes & First-Time Setup:** Enable **Show Settings as a separate app in Dock** and **Open Settings when launching main app directly** (or click **Use Separate Mode** in Settings → General) so `/Applications/GlassPad.app` renames post-install to `/Applications/GlassPad Settings.app` (while the `.dmg` keeps `GlassPad.app`) and opens Settings as its own regular Dock app (`⌘Tab` + Dock dot) while your dot-less `GlassPad Launcher` shortcut controls the app grid. Settings includes a **Simple | Advanced** sidebar switcher alongside a 5-step **First-Time Setup** wizard.

### Low-GPU 120Hz ProMotion & Battery Saver
- **Low-GPU Single-Pass Composition:** Uses an unmasked root `WindowGlassContainerView` above single-pass `NSGlassEffectView` / `NSVisualEffectView`, `hostingLayer`-only zoom transforms, `LazyVGrid` viewport virtualization, and isolated `store.isVisible` observation so idle and animated GPU overhead stay minimal.
- **Zero Main-Thread Scroll Stutter:** Decouples SwiftUI `hostedView` above the glass backdrop, isolates `DragCursorState`, suppresses tile hover-enter animations while scrolling (`LiveScrollGate`), uses grid-level Finder `GridFileDropDelegate` hit-testing, and renders pure `Equatable` tiles with exact-pixel Retina bitmaps.
- **Event-Driven Battery Saver (`PowerStateMonitor`):** Automatically follows macOS Low Power Mode (or battery power) with zero polling—switching to an opaque flat surface with disabled window shadows, `60 fps` `CABasicAnimation` fades, `Scroll60HzAccumulator` `<= 60 fps` vertical scrolling, `60 fps` pinch tracking, disabled haptics, and accelerated idle icon memory trimming.
- **Lock-Free Self-Healing Icon Cache:** `IconCacheService` uses an `OSAllocatedUnfairLock`-bounded memory cache + disk PNG tier keyed with zero-crypto main-thread lookup keys and self-healing `AsyncAppIconView` state so icons never flash monochrome placeholders on hover.

### Organization, Workspaces & Discovery
- **Automatic Live Discovery:** Scans `/Applications`, `/System/Applications`, `/System/Cryptexes/App/System/Applications`, `/System/Applications/Utilities`, `~/Applications` (including Safari/Chrome/Edge/Brave web apps and Wine/CrossOver/Steam wrappers), plus user-configured custom directories via `FSEvents`.
- **Launcher Spaces (`⌘⌥1`–`⌘⌥9` / `⌃←` `⌃→`):** Maintain independent Personal, Work, Creative, or Gaming layouts with per-display auto-switch rules.
- **Manual, 2-Level Nested & Smart Folders:** Separate reorder zones from the `350ms` spring-loaded center folder-creation zone, nest subfolders up to 2 levels, auto-dissolve empty folders, launch all apps in a folder, or build dynamic **Smart Folders** (Running, Recently Installed, Apple Silicon, Rosetta/Intel, Category, or Custom Rules).
- **Quick Access Shelf & Edit-Mode Wiggle:** Toggle a Quick Access bar in Settings → Layout backed by **Smart Mix**, **Favorites Only**, **Recently Used**, **Most Used**, or **Recently Installed**; entering Edit Mode (`⌘E`) adds a lightweight Launchpad-style icon wiggle (auto-disabled under Reduce Motion).
- **App Uninstaller & `~/Library` Cleanup:** Choose **Uninstall & Clean Up…** on any non-system app to inspect and selectively trash the `.app` bundle plus matching `~/Library` caches, preferences, containers, and saved state via `NSWorkspace.recycle`.
- **Classic Launchpad & External Launcher Importer:** Read-only SQLite dry-run preview & importer for migrating legacy macOS Dock/Launchpad folders and page order, plus JSON import support for **Launchie**, **LaunchOS**, and **LaunchNext** backups.
- **Drop-to-Open Files & Pinned Items:** Drag Finder files onto any app icon in GlassPad to open them directly, or pin folders, files, and Apple Shortcuts onto the grid.
- **Full Undo / Redo (`⌘Z` / `⇧⌘Z`) & 24h Update Tombstones:** App updates via App Store, Sparkle, or Homebrew Cask preserve exact grid slots, folder memberships, custom names, aliases, and custom icon overrides across temporary removals.

### Search, Triggers & Automation
- **Typo-Tolerant Instant Fuzzy Search:** Start typing immediately on open—supports acronyms (`am` → *Activity Monitor*), Latin/Pinyin transliteration matching (for CJK & accented titles), bundle IDs, aliases, prefixes (`run:`, `cat:`, `arch:` `arm`/`intel`, `web:`, plus `hidden:` to filter strictly to hidden apps), an optional Setting in General to include hidden apps in normal search, plus optional macOS System Settings panes and guarded quick commands.
- **Global Triggers & Dynamic Finger-Tracked Gestures:** Carbon `HotKeyManager` (`⌥Space`, `⇧⌘Space`, or custom ISO-aware shortcut), Menu Bar status item, Dock presence modes, Hot Corners, and a `CGEventTap` Trackpad Gesture Engine featuring continuous reversible pinch open/close tracking in one motion, separate 4- and 5-finger open and close toggles, Accessibility override, and per-gesture macOS conflict guidance.
- **`AppIntents` & Validated `glasspad://` URLs:** Trigger actions cleanly from Apple Shortcuts or Spotlight:
  - `glasspad://toggle`
  - `glasspad://settings`
  - `glasspad://open?space=Work&category=Developer%20Tools`
  - `glasspad://search?q=xcode`
  - `glasspad://mode?value=floating` or `fullscreen`
  - `glasspad://era?value=tahoe` / `refined` / `classic`

---

## Installation

1. Download **`GlassPad-1.4.0-by-151kmh.dmg`** from [Releases](https://github.com/real151kmh/GlassPad/releases/tag/v1.4.0).
2. Open the `.dmg` and drag **`GlassPad.app`** into **`Applications`**.
3. Launch GlassPad from **`/Applications/GlassPad.app`**.
   > **First-Launch Note (Ad-Hoc Local Signature):** Release builds are signed locally with an ad-hoc identity and Hardened Runtime unless built with an Apple Developer ID (`SIGN_IDENTITY` / `NOTARY_PROFILE`). If macOS Gatekeeper warns on first launch, right-click `GlassPad.app` → **Open**, or allow it in **System Settings → Privacy & Security**.
4. *(Optional)* Open **Settings (`⌘,`) → General → Dock Shortcut & Separate Settings** and click **Create Launcher Shortcut** (or **Use Separate Mode**) to add a dot-free **`GlassPad Launcher.app`** icon to your Dock.

---

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⌥ Space` *(customizable)* | Global show / hide GlassPad |
| Type anywhere | Instant fuzzy search (`⌥ ↑` in empty search recalls last query) |
| Arrow keys / `Return` | Navigate grid and launch selected app |
| `⌥ Return` | Launch new instance of selected app |
| `⌘ Return` | Reveal selected app in Finder |
| `⌘ 1` – `⌘ 9` | Quick-launch first 9 visible items *(hold `⌘` to preview keycaps)* |
| `Space` | Open **Quick Actions** sheet *(or toggle folder)* |
| `⌘ I` | Open **App Info** inspector *(Architecture, Version, Size, Bundle ID, Path)* |
| `Tab` / `⇧ Tab` | Cycle category filters |
| `⌘ L` | Toggle **Icon Grid** / **Compact List View** |
| `⌘ +` / `⌘ -` / `⌘ 0` | Live zoom icons up, down, or reset to era preset |
| `⌘ M` | Toggle Floating Window / Fullscreen Overlay |
| `⌥⌘ C` | Center floating window |
| `⌘⌥ 1`–`9` / `⌃ ←` `⌃ →` | Switch Launcher Space |
| `⌘ E` / `⇧⌘ N` | Toggle Multi-Select Edit Mode / New Folder |
| `⌘ Z` / `⇧⌘ Z` | Undo / Redo layout or metadata changes |
| `⌘⇧ .` | Peek hidden apps |
| `⌘ ,` | Open GlassPad Settings |
| `Esc` | Progressive dismiss *(Clear search → Close folder/popover → Exit edit → Hide)* |

---

## Security & Privacy Architecture

| Safeguard | Implementation |
| :--- | :--- |
| **Zero Network Access** | Empty entitlements (`<dict/>`), zero telemetry, zero outbound HTTP/socket calls |
| **Hardened Runtime** | Enabled across both `GlassPad` and embedded `GlassPadLauncher` targets |
| **Zero Shell Injection** | Launches apps and shortcuts exclusively via `NSWorkspace` APIs (zero `Process` / `NSTask` calls in app code) |
| **Input & Path Validation** | `StateValidator` enforces size caps (`5 MB` backups, `10 MB` custom icons, `10 MB` third-party JSON imports), canonical symlink resolution, `Backdrops` directory containment, and executable-extension guards on imported pinned files |
| **Read-Only Legacy Import** | Opens legacy Launchpad SQLite databases strictly read-only (`SQLITE_OPEN_READONLY`) |
| **Local Atomic Persistence** | Stores state atomically in `~/Library/Application Support/com.151kmh.GlassPad/` with portable JSON export/import |

---

## Project Structure

```text
GlassPad/
├── GlassPad/
│   ├── Resources/               # Assets.xcassets, Info.plist, GlassPad.entitlements
│   └── Sources/
│       ├── App/                 # AppDelegate, StatusBarController, AppIntents
│       ├── Models/              # Preferences, MacOSLauncherPreset, Categories, Spaces, Folders
│       ├── Services/            # AppDiscovery, FSEvents, IconCacheService, DockShortcutManager, Search, Importer, Gestures
│       ├── State/               # GlassPadStore, UndoStack, PersistenceService, LoginItemManager
│       ├── UI/                  # LauncherRootView, AppGridView, Tiles, Overlays, Settings Tabs, WhatsNewSheet
│       └── Windowing/           # LauncherPanel, LauncherWindowController, WindowLevelCoordinator, Snap Preview
├── GlassPadShortcut/            # Native LSUIElement Dock Launcher helper target & Info.plist
├── GlassPadTests/               # 68 XCTest unit tests across 12 suites
├── docs/images/                 # README screenshots & exported app icon
├── scripts/
│   ├── generate_assets.swift    # Procedural Liquid Glass AppIcon, VolumeIcon, and DMG backdrop
│   ├── generate_xcodeproj.py    # Deterministic GlassPad.xcodeproj generator
│   └── build_dmg.sh             # Universal Release archive, Hardened Runtime signing & DMG packaging
├── CHANGELOG.md
└── README.md
```

---

## Build, Test & Package

**Requirements:** macOS 14.0+ runtime, Xcode (macOS SDK 26+ recommended for native Liquid Glass APIs; compiles cleanly across SDKs with `#available(macOS 26.0, *)` guards).

```bash
# 1. Regenerate visual assets (AppIcon, VolumeIcon.icns, dmg_background.png)
swift scripts/generate_assets.swift

# 2. Regenerate GlassPad.xcodeproj
python3 scripts/generate_xcodeproj.py

# 3. Build & run unit tests (Swift 6 strict concurrency)
xcodebuild -project GlassPad.xcodeproj -scheme GlassPad -configuration Debug -destination 'platform=macOS' test CODE_SIGN_IDENTITY="-"

# 4. Package Universal Binary (arm64 + x86_64) Release .app and GlassPad-1.4.0-by-151kmh.dmg
chmod +x scripts/build_dmg.sh
./scripts/build_dmg.sh
```

To sign and notarize for public distribution with an Apple Developer ID:

```bash
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE="your-notarytool-keychain-profile" \
./scripts/build_dmg.sh
```

---

## Version History

See **[CHANGELOG.md](CHANGELOG.md)** for the full **`0.1.0-beta.1` → `0.9.1-rc.2` → `1.0.0` → `1.4.0`** release notes, or view them in-app via **Settings → About → Changelog & Release Notes…**.

---

<div align="center">

**Made by 151kmh** · © 2026 151kmh. All rights reserved.

</div>
