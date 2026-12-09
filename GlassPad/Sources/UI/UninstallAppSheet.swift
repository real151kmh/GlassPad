import AppKit
import SwiftUI

/// Pre-uninstall summary sheet displaying the `.app` bundle and discovered `~/Library` support files before trashing.
struct UninstallAppSheet: View {
    let app: AppItem
    let store: GlassPadStore
    let runningMonitor: RunningAppsMonitor
    let onDismiss: () -> Void
    let onError: (String) -> Void

    @State private var plan: AppUninstallPlan?
    @State private var isLoading = true
    @State private var includeAppBundle = true
    @State private var selectedItemIDs: Set<String> = []
    @State private var isUninstalling = false

    private var displayName: String { store.displayName(for: app) }
    private var canUninstall: Bool { AppUninstallerService.canUninstall(app: app) }

    private var selectedURLs: [URL] {
        var urls: [URL] = []
        if includeAppBundle {
            urls.append(app.bundleURL)
        }
        if let plan {
            for item in plan.relatedItems where selectedItemIDs.contains(item.id) {
                urls.append(item.url)
            }
        }
        return urls
    }

    private var totalSelectedBytes: UInt64 {
        var total: UInt64 = includeAppBundle ? (plan?.appSizeBytes ?? 0) : 0
        if let plan {
            for item in plan.relatedItems where selectedItemIDs.contains(item.id) {
                total &+= item.sizeBytes
            }
        }
        return total
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                AsyncAppIconView(
                    app: app,
                    size: 52,
                    appearanceMode: store.preferences.appearance.iconAppearanceMode,
                    uniformSquircle: store.preferences.appearance.uniformSquircleIcons,
                    accentColor: store.preferences.appearance.accentMode.resolvedCodableColor,
                    customOverride: store.appCustomizations[app.id]?.customIcon,
                    iconCacheService: store.iconCacheService
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text("Uninstall \(displayName)")
                        .font(.headline)
                    Text(app.bundleIdentifier)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Moves selected files to your Mac Trash cleanly.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if !canUninstall {
                Label("macOS system applications and GlassPad itself cannot be uninstalled.", systemImage: "lock.shield")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else if isLoading {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Scanning application bundle & Library support files…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 140, alignment: .center)
            } else if let plan {
                if plan.isRunning {
                    Label("\(displayName) is currently running and will be quit before trashing.", systemImage: "exclamationmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                List {
                    HStack(spacing: 10) {
                        Toggle(isOn: $includeAppBundle) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.bundleURL.lastPathComponent)
                                    .font(.callout.weight(.medium))
                                Text("Application Bundle · \(app.bundleURL.path)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        Spacer()
                        Text(formatBytes(plan.appSizeBytes))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Button {
                            AppLauncherService.revealInFinder(url: app.bundleURL)
                        } label: {
                            Image(systemName: "arrow.right.circle")
                        }
                        .buttonStyle(.plain)
                        .help("Reveal in Finder")
                    }

                    if !plan.relatedItems.isEmpty {
                        Section("Related Library Files (\(plan.relatedItems.count))") {
                            ForEach(plan.relatedItems) { item in
                                HStack(spacing: 10) {
                                    Toggle(
                                        isOn: Binding(
                                            get: { selectedItemIDs.contains(item.id) },
                                            set: { checked in
                                                if checked {
                                                    selectedItemIDs.insert(item.id)
                                                } else {
                                                    selectedItemIDs.remove(item.id)
                                                }
                                            }
                                        )
                                    ) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.url.lastPathComponent)
                                                .font(.callout)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                            Text("\(item.category) · \(item.url.path)")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                        }
                                    }
                                    Spacer()
                                    Text(formatBytes(item.sizeBytes))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Button {
                                        AppLauncherService.revealInFinder(url: item.url)
                                    } label: {
                                        Image(systemName: "arrow.right.circle")
                                    }
                                    .buttonStyle(.plain)
                                    .help("Reveal in Finder")
                                }
                            }
                        }
                    } else {
                        Text("No leftover folders found in ~/Library for this bundle identifier.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .frame(minHeight: 160, maxHeight: 240)
            }

            HStack {
                if canUninstall && !isLoading {
                    Text("Reclaimable: \(formatBytes(totalSelectedBytes))")
                        .font(.callout.weight(.medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)

                if canUninstall {
                    Button(role: .destructive) {
                        performUninstall()
                    } label: {
                        if isUninstalling {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Move Selected to Trash")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .disabled(isLoading || isUninstalling || selectedURLs.isEmpty)
                }
            }
        }
        .padding(20)
        .frame(width: 520)
        .task(id: app.id) {
            isLoading = true
            let isRunning = runningMonitor.isRunning(bundleID: app.bundleIdentifier)
            let built = await AppUninstallerService.buildPlan(for: app, isRunning: isRunning)
            plan = built
            selectedItemIDs = Set(built.relatedItems.filter(\.isSelected).map(\.id))
            isLoading = false
        }
    }

    private func formatBytes(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private func performUninstall() {
        isUninstalling = true
        let isRunning = plan?.isRunning ?? false
        AppUninstallerService.uninstall(
            urls: selectedURLs,
            bundleID: app.bundleIdentifier,
            terminateIfRunning: isRunning
        ) { ok, err in
            isUninstalling = false
            onDismiss()
            if ok {
                Task { await store.refreshApps() }
            } else {
                onError(err ?? "Could not move selected items to Trash.")
            }
        }
    }
}
