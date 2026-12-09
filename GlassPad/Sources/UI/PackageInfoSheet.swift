import AppKit
import SwiftUI

/// Upgraded App Info Popover (`⌘I`) showing version/build, architecture badge, disk size, and one-click copy actions.
struct PackageInfoSheet: View {
    let app: AppItem
    let store: GlassPadStore
    let isRunning: Bool
    let onLaunch: (AppItem, Bool) -> Void
    let onCustomize: (AppItem) -> Void
    let onDismiss: () -> Void

    @State private var diskSizeBytes: UInt64?
    @State private var copiedField: String?

    private var usage: AppUsageRecord {
        store.usageStats[app.id] ?? AppUsageRecord()
    }

    private var versionString: String {
        let v = app.version ?? "Unknown"
        if let build = app.buildVersion, !build.isEmpty, build != v {
            return "\(v) (\(build))"
        }
        return v
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 16) {
                AsyncAppIconView(app: app, store: store, size: 68)
                VStack(alignment: .leading, spacing: 5) {
                    Text(store.displayName(for: app))
                        .font(.title2.weight(.semibold))

                    HStack(spacing: 8) {
                        Text(app.bundleIdentifier)
                            .font(.callout.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)

                        Button {
                            copyToClipboard(app.bundleIdentifier, label: "Bundle ID")
                        } label: {
                            Image(systemName: copiedField == "Bundle ID" ? "checkmark" : "doc.on.doc")
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                        .help("Copy Bundle ID")
                    }

                    HStack(spacing: 8) {
                        Label(app.category.displayName, systemImage: app.category.symbolName)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Label(app.architecture.displayName, systemImage: app.architecture.badgeSymbol)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.08), in: Capsule())

                        if isRunning {
                            Label("Running", systemImage: "circle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }
                Spacer()
            }

            Divider()

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                GridRow {
                    Text("Version & Build")
                        .foregroundStyle(.secondary)
                    Text(versionString)
                }
                GridRow {
                    Text("Disk Size")
                        .foregroundStyle(.secondary)
                    if let diskSizeBytes {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(diskSizeBytes), countStyle: .file))
                    } else {
                        Text("Calculating…")
                            .foregroundStyle(.secondary)
                    }
                }
                GridRow {
                    Text("Location")
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        Text(app.bundleURL.path)
                            .font(.callout.monospaced())
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Button {
                            copyToClipboard(app.bundleURL.path, label: "Path")
                        } label: {
                            Image(systemName: copiedField == "Path" ? "checkmark" : "doc.on.doc")
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                        .help("Copy Path")
                    }
                }
                GridRow {
                    Text("Local Launches")
                        .foregroundStyle(.secondary)
                    Text("\(usage.launchCount)")
                }
                if let last = usage.lastLaunchedAt {
                    GridRow {
                        Text("Last Opened")
                            .foregroundStyle(.secondary)
                        Text(last.formatted(date: .abbreviated, time: .shortened))
                    }
                }
                GridRow {
                    Text("Installed")
                        .foregroundStyle(.secondary)
                    Text(app.addedDate.formatted(date: .abbreviated, time: .omitted))
                }
            }
            .font(.callout)

            Divider()

            HStack {
                Button {
                    AppLauncherService.revealInFinder(app: app)
                } label: {
                    Label("Reveal in Finder", systemImage: "finder")
                }

                Button {
                    onDismiss()
                    onCustomize(app)
                } label: {
                    Label("Customize…", systemImage: "pencil.and.outline")
                }

                Spacer()

                Button("Close") {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button {
                    onDismiss()
                    onLaunch(app, false)
                } label: {
                    Label("Launch", systemImage: "arrow.up.forward.app")
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 520)
        .task(id: app.id) {
            let url = app.bundleURL
            let size = await Task.detached(priority: .utility) {
                AppDiscoveryService.computeDiskSizeBytes(for: url)
            }.value
            diskSizeBytes = size
        }
    }

    private func copyToClipboard(_ value: String, label: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        copiedField = label
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            if copiedField == label {
                copiedField = nil
            }
        }
    }
}
