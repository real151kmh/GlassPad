import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AdvancedSettingsTab: View {
    @Bindable var store: GlassPadStore
    @Bindable var gestureEngine: GestureEngine
    let onOpenSetupWizard: @MainActor () -> Void
    let showBanner: (String, Bool) -> Void

    @State private var showResetLayoutConfirm = false
    @State private var showResetPrefsConfirm = false
    @State private var importPreview: LaunchpadImportPreview?
    @State private var importIntoNewSpace = true
    @State private var showLaunchpadImporter = false
    @State private var showDiagnostics = false
    @State private var cacheSizeBytes: UInt64 = 0
    @State private var residentBytes: UInt64 = MemoryDiagnostics.residentMemoryBytes()

    var body: some View {
        Form {
            Section("Backup") {
                Text("Export or restore Spaces, folders, hidden apps, categories, and settings as JSON.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    Button {
                        exportBackup()
                    } label: {
                        Label("Export Backup…", systemImage: "square.and.arrow.up")
                    }

                    Button {
                        importBackup()
                    } label: {
                        Label("Import Backup…", systemImage: "square.and.arrow.down")
                    }
                }

                DisclosureGroup("Import Classic Launchpad / External Layout", isExpanded: $showLaunchpadImporter) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Reads Apple's legacy Launchpad database read-only, or imports JSON layouts from Launchie, LaunchOS, or LaunchNext.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 10) {
                            Button("Auto-Detect Database") {
                                detectDefaultLaunchpadDB()
                            }
                            Button("Choose .db File…") {
                                chooseLaunchpadDB()
                            }
                            Button("Import Launchie / LaunchOS JSON…") {
                                chooseThirdPartyLayoutJSON()
                            }
                        }

                        if let preview = importPreview {
                            VStack(alignment: .leading, spacing: 6) {
                                LabeledContent("Source", value: URL(fileURLWithPath: preview.sourcePath).lastPathComponent)
                                LabeledContent("Folders Found", value: "\(preview.folders.count)")
                                LabeledContent("Matched Apps", value: "\(preview.totalMatchedApps)")
                                LabeledContent("Unmatched", value: "\(preview.unmatchedCount)")

                                Toggle("Import into a new Space", isOn: $importIntoNewSpace)

                                HStack(spacing: 10) {
                                    Button("Apply Import") {
                                        let intoNewSpace = importIntoNewSpace
                                        Task {
                                            await store.applyLaunchpadImport(preview, createNewSpace: intoNewSpace)
                                            importPreview = nil
                                            showBanner("Imported \(preview.folders.count) folders & \(preview.totalMatchedApps) apps.", false)
                                        }
                                    }
                                    .buttonStyle(.borderedProminent)

                                    Button("Discard") {
                                        importPreview = nil
                                    }
                                }
                            }
                            .padding(.top, 4)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            Section("Reset") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Reset Active Space Layout")
                        Text("Restores intuitive default ordering and unhides apps in \(store.activeSpace.name).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Reset Layout…", role: .destructive) {
                        showResetLayoutConfirm = true
                    }
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Reset Appearance & Window Defaults")
                        Text("Restores neutral dark glass and size defaults for macOS \(ProcessInfo.processInfo.operatingSystemVersion.majorVersion).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Reset Settings…") {
                        showResetPrefsConfirm = true
                    }
                }

                Button("Open First-Time Setup…") {
                    onOpenSetupWizard()
                }
            }

            Section {
                DisclosureGroup("Diagnostics & Maintenance", isExpanded: $showDiagnostics) {
                    LabeledContent("Indexed Applications", value: "\(store.allApps.count)")
                    LabeledContent("Spaces", value: "\(store.spaces.count)")
                    LabeledContent("Folders", value: "\(store.entries.filter(\.isFolder).count)")
                    LabeledContent("Last Scan Duration", value: String(format: "%.1f ms", store.lastScanDurationMs))
                    LabeledContent(
                        "Memory",
                        value: ByteCountFormatter.string(fromByteCount: Int64(residentBytes), countStyle: .memory)
                    )
                    LabeledContent(
                        "Icon Cache",
                        value: ByteCountFormatter.string(fromByteCount: Int64(cacheSizeBytes), countStyle: .file)
                    )
                    LabeledContent("Gesture Permissions", value: gestureEngine.permissionStatusLabel)
                    LabeledContent("Gesture Tap Mode", value: gestureEngine.tapAccessMode.rawValue)
                    LabeledContent("Power Profile", value: PowerStateMonitor.shared.effectiveProfile.reasonLabel)

                    HStack(spacing: 8) {
                        Button("Rebuild Index") {
                            Task {
                                await store.refreshApps()
                                residentBytes = MemoryDiagnostics.residentMemoryBytes()
                                showBanner("Indexed \(store.allApps.count) apps.", false)
                            }
                        }
                        Button("Trim Memory") {
                            Task {
                                await store.trimIdleIconMemory()
                                residentBytes = MemoryDiagnostics.residentMemoryBytes()
                                showBanner("Trimmed icon cache in memory.", false)
                            }
                        }
                        Button("Clear Icon Cache") {
                            Task {
                                await store.iconCacheService.clearCache()
                                cacheSizeBytes = await store.iconCacheService.cacheDiskSizeBytes()
                                residentBytes = MemoryDiagnostics.residentMemoryBytes()
                                showBanner("Cleared icon disk cache.", false)
                            }
                        }
                        Button("Purge Tombstones") {
                            store.purgeExpiredTombstones()
                            showBanner("Purged expired tombstones.", false)
                        }
                    }
                    .font(.caption)
                }
            }
        }
        .formStyle(.grouped)
        .task {
            cacheSizeBytes = await store.iconCacheService.cacheDiskSizeBytes()
            residentBytes = MemoryDiagnostics.residentMemoryBytes()
        }
        .alert("Reset Active Space Layout?", isPresented: $showResetLayoutConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Reset", role: .destructive) {
                store.resetLayoutToDefault()
                showBanner("Reset active Space to intuitive default layout.", false)
            }
        } message: {
            Text("Folders in the active Space will be reorganized and hidden apps restored. You can undo with ⌘Z.")
        }
        .alert("Reset Settings to macOS Defaults?", isPresented: $showResetPrefsConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Reset Settings") {
                let era = GlassEra.currentSystemDefault
                store.updatePreferences { prefs in
                    prefs.applyMacOSPreset(for: era, resetWindowBounds: true)
                }
                showBanner("Restored \(era.displayName) defaults.", false)
            }
        } message: {
            Text("Resets glass style, tint, window dimensions, columns, icon size, and spacing to defaults for your macOS version.")
        }
    }

    private func detectDefaultLaunchpadDB() {
        guard let url = LaunchpadImporterService.defaultLaunchpadDBURL() else {
            showBanner("No legacy Launchpad database found on this Mac.", true)
            return
        }
        loadLaunchpadPreview(from: url)
    }

    private func chooseLaunchpadDB() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Preview Import"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadLaunchpadPreview(from: url)
    }

    private func chooseThirdPartyLayoutJSON() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]
        panel.prompt = "Preview Import"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let preview = try LaunchpadImporterService.previewThirdPartyJSONImport(
                from: url,
                installedAppsByID: store.appsByID
            )
            importPreview = preview
            showBanner("Preview ready: \(preview.folders.count) folders, \(preview.totalMatchedApps) apps matched.", false)
        } catch {
            showBanner(error.localizedDescription, true)
        }
    }

    private func loadLaunchpadPreview(from url: URL) {
        do {
            let preview = try LaunchpadImporterService.previewImport(from: url, installedAppsByID: store.appsByID)
            importPreview = preview
            showBanner("Preview ready: \(preview.folders.count) folders, \(preview.totalMatchedApps) apps matched.", false)
        } catch {
            importPreview = nil
            showBanner("Launchpad preview failed: \(error.localizedDescription)", true)
        }
    }

    private func exportBackup() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "GlassPad-Backup.json"
        panel.prompt = "Export"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                let data = try await store.exportBackupData()
                try data.write(to: url, options: .atomic)
                showBanner("Exported backup to \(url.lastPathComponent).", false)
            } catch {
                showBanner("Export failed: \(error.localizedDescription)", true)
            }
        }
    }

    private func importBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Import"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
                if let fileSize = attrs[.size] as? NSNumber, fileSize.intValue > StateValidator.maxPayloadBytes {
                    throw BackupValidationError.payloadTooLarge(maxBytes: StateValidator.maxPayloadBytes)
                }
                let data = try Data(contentsOf: url, options: [.mappedIfSafe])
                try await store.importBackupData(data)
                showBanner("Imported backup from \(url.lastPathComponent).", false)
            } catch {
                showBanner("Import rejected: \(error.localizedDescription)", true)
            }
        }
    }
}

struct AboutSettingsTab: View {
    let store: GlassPadStore
    @State private var showWhatsNew = false

    var body: some View {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.4.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "25"
        let copyright = Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String ?? "© 2026 151kmh. All rights reserved."

        return VStack(spacing: 14) {
            Spacer()

            if let appIcon = NSApp.applicationIconImage {
                Image(nsImage: appIcon)
                    .resizable()
                    .frame(width: 92, height: 92)
                    .shadow(color: .black.opacity(0.22), radius: 10, y: 5)
            }

            VStack(spacing: 5) {
                Text("GlassPad")
                    .font(.system(size: 26, weight: .semibold))

                Text("Version \(version) (Build \(build))")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                Text("Made by 151kmh")
                    .font(.callout.weight(.medium))
                    .padding(.top, 2)
            }

            Text("Native, offline macOS app launcher.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button("Changelog & Release Notes…") {
                showWhatsNew = true
            }
            .padding(.top, 4)

            Text(copyright)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.top, 6)

            Spacer()
        }
        .padding(24)
        .sheet(isPresented: $showWhatsNew) {
            WhatsNewSheet {
                showWhatsNew = false
                store.markWhatsNewSeen()
            }
        }
    }
}
