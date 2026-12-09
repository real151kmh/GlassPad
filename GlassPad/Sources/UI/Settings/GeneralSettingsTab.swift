import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct GeneralSettingsTab: View {
    @Bindable var store: GlassPadStore
    @Bindable var loginItemManager: LoginItemManager
    let onCenterFloatingWindow: @MainActor () -> Void
    let showBanner: (String, Bool) -> Void

    @State private var installedShortcutURL: URL?

    var body: some View {
        Form {
            if !loginItemManager.isInstalledInApplications {
                Section("Installation Notice") {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Move GlassPad.app to /Applications", systemImage: "exclamationmark.triangle.fill")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.orange)
                        Text("Start at Login and system permissions require GlassPad to live in /Applications.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            Button("Open /Applications") {
                                loginItemManager.openApplicationsFolder()
                            }
                            Button("Reveal in Finder") {
                                loginItemManager.revealSelfInFinder()
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            Section("Startup & Presence") {
                Toggle(
                    "Start GlassPad at Login",
                    isOn: Binding(
                        get: { loginItemManager.isEnabled },
                        set: { loginItemManager.setEnabled($0) }
                    )
                )
                if loginItemManager.requiresApproval || loginItemManager.lastError != nil || !loginItemManager.isInstalledInApplications {
                    HStack {
                        Text(loginItemManager.lastError ?? loginItemManager.statusDescription)
                            .font(.caption)
                            .foregroundStyle(loginItemManager.lastError != nil ? Color.red : Color.secondary)
                        Spacer()
                        if loginItemManager.requiresApproval {
                            Button("Open Login Items…") {
                                loginItemManager.openLoginItemsSettings()
                            }
                            .font(.caption)
                        }
                    }
                }

                Picker(
                    "App Presence",
                    selection: Binding(
                        get: { store.preferences.visibilityMode },
                        set: { mode in store.updatePreferences { $0.visibilityMode = mode } }
                    )
                ) {
                    ForEach(AppVisibilityMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
            }

            Section("Dock Shortcut & Separate Settings") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Create a dot-free Launcher shortcut for your Dock (just like macOS Apps), while keeping GlassPad Settings as a separate app on the Dock.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let shortcutURL = installedShortcutURL {
                        LabeledContent("Installed Shortcut") {
                            Text(shortcutURL.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    HStack(spacing: 8) {
                        Button(installedShortcutURL == nil ? "Create Launcher Shortcut" : "Reinstall Shortcut") {
                            installShortcutToDefaultLocation()
                        }
                        Button("Save As…") {
                            installShortcutViaSavePanel()
                        }
                        if let shortcutURL = installedShortcutURL {
                            Button("Reveal in Finder") {
                                DockShortcutManager.revealInFinder(shortcutURL)
                            }
                            Button("Remove", role: .destructive) {
                                removeInstalledShortcut(at: shortcutURL)
                            }
                        }
                    }
                }
                .padding(.vertical, 2)

                Toggle(
                    "Show Settings as a separate app in Dock",
                    isOn: Binding(
                        get: { store.preferences.showSettingsInDockWhenOpen },
                        set: { val in store.updatePreferences { $0.showSettingsInDockWhenOpen = val } }
                    )
                )

                Toggle(
                    "Open Settings when launching main app directly",
                    isOn: Binding(
                        get: { store.preferences.directLaunchOpensSettings },
                        set: { val in store.updatePreferences { $0.directLaunchOpensSettings = val } }
                    )
                )

                if Bundle.main.bundleURL.deletingLastPathComponent().standardizedFileURL.path == "/Applications"
                    || Bundle.main.bundleURL.deletingLastPathComponent().standardizedFileURL.path == FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true).standardizedFileURL.path {
                    let isCurrentlySettingsName = Bundle.main.bundleURL.lastPathComponent == DockShortcutManager.settingsAppFilename
                    HStack {
                        LabeledContent("Installed App Name") {
                            Text(Bundle.main.bundleURL.lastPathComponent)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Button(isCurrentlySettingsName ? "Rename to GlassPad.app" : "Rename to GlassPad Settings.app") {
                            toggleMainAppBundleName(asSettingsApp: !isCurrentlySettingsName)
                        }
                        .controlSize(.small)
                    }
                }

                HStack {
                    Text("Hides GlassPad's permanent Dock dot and renames the installed app to GlassPad Settings.app.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Use Separate Mode") {
                        enableSeparateDockShortcutMode()
                    }
                }
            }

            Section("Window") {
                Picker(
                    "Presentation Mode",
                    selection: Binding(
                        get: { store.preferences.presentationMode },
                        set: { mode in store.updatePreferences { $0.presentationMode = mode } }
                    )
                ) {
                    ForEach(PresentationMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Toggle(
                    "Auto-dismiss when clicking outside",
                    isOn: Binding(
                        get: { store.preferences.autoDismissOnClickOutside },
                        set: { val in store.updatePreferences { $0.autoDismissOnClickOutside = val } }
                    )
                )

                Toggle(
                    "Auto-dismiss after launching an app",
                    isOn: Binding(
                        get: { store.preferences.autoDismissOnLaunch },
                        set: { val in store.updatePreferences { $0.autoDismissOnLaunch = val } }
                    )
                )

                Toggle(
                    "Remember last search & category on reopen",
                    isOn: Binding(
                        get: { store.preferences.rememberLastSearchAndCategory },
                        set: { val in store.updatePreferences { $0.rememberLastSearchAndCategory = val } }
                    )
                )

                if store.preferences.presentationMode == .floating {
                    Toggle(
                        "Dynamic auto-height for search results",
                        isOn: Binding(
                            get: { store.preferences.floatingDynamicAutoHeight },
                            set: { val in store.updatePreferences { $0.floatingDynamicAutoHeight = val } }
                        )
                    )

                    Toggle(
                        "Snap window to screen center",
                        isOn: Binding(
                            get: { store.preferences.snapFloatingToCenter },
                            set: { val in store.updatePreferences { $0.snapFloatingToCenter = val } }
                        )
                    )

                    HStack(spacing: 12) {
                        Text("Hold ⌥ while dragging to bypass, double-click header bar, or press ⌥⌘C.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Center Window") {
                            onCenterFloatingWindow()
                            showBanner("Floating window centered.", false)
                        }
                    }
                }

                DisclosureGroup("Per-Display Mode Overrides") {
                    ForEach(Array(NSScreen.screens.enumerated()), id: \.offset) { index, screen in
                        let key = displayKey(for: screen)
                        let currentOverride = store.preferences.displayProfiles[key]?.presentationModeOverride
                        Picker(
                            "\(screen.localizedName) (\(index == 0 ? "Primary" : "Display \(index + 1)"))",
                            selection: Binding<PresentationMode?>(
                                get: { currentOverride },
                                set: { next in
                                    store.setDisplayPresentationModeOverride(next, forDisplayKey: key)
                                }
                            )
                        ) {
                            Text("Follow Global").tag(PresentationMode?.none)
                            ForEach(PresentationMode.allCases) { mode in
                                Text(mode.displayName).tag(PresentationMode?.some(mode))
                            }
                        }
                    }
                }
            }

            Section("Search") {
                Toggle(
                    "Include hidden apps in search results",
                    isOn: Binding(
                        get: { store.preferences.includeHiddenAppsInSearch },
                        set: { val in store.updatePreferences { $0.includeHiddenAppsInSearch = val } }
                    )
                )

                Toggle(
                    "Include macOS System Settings panes",
                    isOn: Binding(
                        get: { store.preferences.includeSystemSettingsInSearch },
                        set: { val in store.updatePreferences { $0.includeSystemSettingsInSearch = val } }
                    )
                )

                Toggle(
                    "Include quick system actions (Lock, Sleep, Empty Trash)",
                    isOn: Binding(
                        get: { store.preferences.includeQuickCommandsInSearch },
                        set: { val in store.updatePreferences { $0.includeQuickCommandsInSearch = val } }
                    )
                )
            }
        }
        .formStyle(.grouped)
        .onAppear {
            refreshInstalledShortcut()
        }
    }

    private func refreshInstalledShortcut() {
        installedShortcutURL = DockShortcutManager.resolvedInstalledURL(customPath: store.preferences.dockShortcutPath)
    }

    private func installShortcutToDefaultLocation() {
        do {
            let installed = try DockShortcutManager.installShortcut()
            store.updatePreferences { $0.dockShortcutPath = installed.path }
            installedShortcutURL = installed
            DockShortcutManager.revealInFinder(installed)
            showBanner("Created GlassPad Launcher shortcut. Drag it to your Dock.", false)
        } catch {
            showBanner(error.localizedDescription, true)
        }
    }

    private func installShortcutViaSavePanel() {
        let panel = NSSavePanel()
        panel.title = "Save GlassPad Launcher Shortcut"
        panel.nameFieldStringValue = DockShortcutManager.defaultShortcutFilename
        panel.allowedContentTypes = [.applicationBundle]
        panel.canCreateDirectories = true
        panel.directoryURL = DockShortcutManager.defaultInstallURL.deletingLastPathComponent()

        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            let installed = try DockShortcutManager.installShortcut(to: dest)
            store.updatePreferences { $0.dockShortcutPath = installed.path }
            installedShortcutURL = installed
            DockShortcutManager.revealInFinder(installed)
            showBanner("Saved shortcut to \(installed.lastPathComponent).", false)
        } catch {
            showBanner(error.localizedDescription, true)
        }
    }

    private func removeInstalledShortcut(at url: URL) {
        do {
            try DockShortcutManager.removeShortcut(at: url)
            _ = try? DockShortcutManager.syncMainAppBundleName(asSettingsApp: false)
            store.updatePreferences { $0.dockShortcutPath = nil }
            installedShortcutURL = DockShortcutManager.resolvedInstalledURL(customPath: nil)
            showBanner("Removed GlassPad Launcher shortcut.", false)
        } catch {
            showBanner(error.localizedDescription, true)
        }
    }

    private func toggleMainAppBundleName(asSettingsApp: Bool) {
        do {
            switch try DockShortcutManager.syncMainAppBundleName(asSettingsApp: asSettingsApp) {
            case .renamed(let url):
                showBanner("Renamed installed app to \(url.lastPathComponent).", false)
            case .alreadyNamed(let url):
                showBanner("Already named \(url.lastPathComponent).", false)
            case .skippedNotInApplications:
                showBanner("Move the app to /Applications to rename it.", true)
            case .skippedDestinationExists(let existing):
                showBanner("\(existing.lastPathComponent) already exists in that folder.", true)
            }
        } catch {
            showBanner("Could not rename app: \(error.localizedDescription)", true)
        }
    }

    private func enableSeparateDockShortcutMode() {
        do {
            let url: URL
            if let existing = DockShortcutManager.resolvedInstalledURL(customPath: store.preferences.dockShortcutPath) {
                url = existing
            } else {
                url = try DockShortcutManager.installShortcut()
            }
            store.updatePreferences { prefs in
                if prefs.visibilityMode.showsDockIcon {
                    prefs.visibilityMode = .menuBarOnly
                }
                prefs.showSettingsInDockWhenOpen = true
                prefs.directLaunchOpensSettings = true
                prefs.dockShortcutPath = url.path
            }
            var statusMsg = "Separate Settings & dot-free Dock Shortcut mode enabled."
            if case .renamed(let renamedURL)? = try? DockShortcutManager.syncMainAppBundleName(asSettingsApp: true) {
                statusMsg = "Separate Mode enabled & main app renamed to \(renamedURL.lastPathComponent)."
            }
            installedShortcutURL = url
            DockShortcutManager.revealInFinder(url)
            showBanner(statusMsg, false)
        } catch {
            showBanner(error.localizedDescription, true)
        }
    }

    private func displayKey(for screen: NSScreen) -> String {
        guard let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return "default"
        }
        return "display-\(screenNumber.uint32Value)"
    }
}
