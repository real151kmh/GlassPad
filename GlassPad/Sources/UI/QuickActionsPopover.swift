import AppKit
import SwiftUI

/// Quick App Actions & Recent Dropped Files drawer opened via `Space` or context menu.
struct QuickActionsPopover: View {
    let app: AppItem
    let store: GlassPadStore
    let runningMonitor: RunningAppsMonitor
    let onLaunch: (AppItem, Bool) -> Void
    let onInspect: (AppItem) -> Void
    let onDismiss: () -> Void

    private var isRunning: Bool { runningMonitor.isRunning(bundleID: app.bundleIdentifier) }
    private var isFavorite: Bool { store.isFavorite(app.id) }
    private var recentFiles: [URL] { store.recentFiles(forAppID: app.id) }
    private var launchCount: Int { store.usageStats[app.id]?.launchCount ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                AsyncAppIconView(app: app, store: store, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.displayName(for: app))
                        .font(.headline)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        if let version = app.version {
                            Text("v\(version)")
                        }
                        Text("• \(app.architecture.displayName)")
                        if launchCount > 0 {
                            Text("• \(launchCount)×")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close Quick Actions")
            }

            Divider()

            VStack(spacing: 4) {
                if isRunning {
                    actionRow(title: "Bring to Front", systemImage: "macwindow.on.rectangle") {
                        AppLauncherService.bringAppToFront(bundleID: app.bundleIdentifier)
                        onDismiss()
                    }
                } else {
                    actionRow(title: "Open Application", systemImage: "play.fill") {
                        onLaunch(app, false)
                        onDismiss()
                    }
                }

                actionRow(title: "Open New Instance", systemImage: "plus.square.on.square") {
                    onLaunch(app, true)
                    onDismiss()
                }

                actionRow(
                    title: isFavorite ? "Remove from Favorites" : "Add to Favorites",
                    systemImage: isFavorite ? "star.slash" : "star.fill"
                ) {
                    store.toggleFavorite(appID: app.id)
                }

                actionRow(title: "Show in Finder", systemImage: "folder") {
                    AppLauncherService.revealInFinder(app: app)
                    onDismiss()
                }

                actionRow(title: "App Info & Inspector", systemImage: "info.circle") {
                    onInspect(app)
                    onDismiss()
                }

                if isRunning {
                    Divider()
                        .padding(.vertical, 2)

                    actionRow(title: "Quit Application", systemImage: "power", role: .destructive) {
                        _ = runningMonitor.quitApp(bundleID: app.bundleIdentifier)
                    }
                    actionRow(title: "Force Quit", systemImage: "xmark.octagon.fill", role: .destructive) {
                        _ = runningMonitor.forceQuitApp(bundleID: app.bundleIdentifier)
                    }
                }
            }

            if !recentFiles.isEmpty {
                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("Recent Dropped Files")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ForEach(recentFiles.prefix(5), id: \.path) { fileURL in
                        Button {
                            AppLauncherService.openFiles([fileURL], withApp: app) { _ in }
                            onDismiss()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "doc")
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(fileURL.lastPathComponent)
                                        .font(.caption)
                                        .lineLimit(1)
                                    Text(fileURL.deletingLastPathComponent().path)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 340)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick Actions for \(store.displayName(for: app))")
    }

    @ViewBuilder
    private func actionRow(
        title: String,
        systemImage: String,
        role: ButtonRole? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .frame(width: 18)
                Text(title)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
