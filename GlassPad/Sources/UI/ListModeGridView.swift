import SwiftUI

/// Compact, information-dense Liquid Glass List View (`⌘L`) for keyboard-first navigation.
struct ListModeGridView: View {
    let entries: [LauncherEntry]
    let searchResults: [FuzzySearchEngine.SearchResultItem]
    let isSearchActive: Bool
    let store: GlassPadStore
    let runningMonitor: RunningAppsMonitor
    let onLaunchApp: (AppItem, Bool) -> Void
    let onOpenFolder: (AppFolder) -> Void
    let onOpenSmartFolder: (SmartFolder) -> Void
    let onOpenPinned: (PinnedItem) -> Void
    let onRunSettingsPane: (SystemSettingsPane) -> Void
    let onRunQuickCommand: (QuickSystemCommand) -> Void
    let onNewFolder: @MainActor () -> Void
    let onCenterWindow: @MainActor () -> Void
    let onRequestOpenSettings: @MainActor () -> Void

    private var appearance: AppearanceSettings { store.preferences.appearance }
    private var accentColor: Color { appearance.accentMode.resolvedColor }
    private var isSystemAccent: Bool {
        if case .system = appearance.accentMode { return true }
        return false
    }

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    ZStack(alignment: .topLeading) {
                        Color.clear
                            .frame(minHeight: max(0, geo.size.height - 8))
                            .contentShape(Rectangle())
                            .contextMenu {
                                LauncherCanvasContextMenu(
                                    store: store,
                                    onNewFolder: onNewFolder,
                                    onCenterWindow: onCenterWindow,
                                    onOpenSettings: onRequestOpenSettings
                                )
                            }

                        LazyVStack(spacing: 6) {
                            if isSearchActive {
                                ForEach(Array(searchResults.enumerated()), id: \.element.id) { index, result in
                                    searchRow(result, digit: index < 9 ? index + 1 : nil)
                                        .id(result.id)
                                }
                            } else {
                                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                                    entryRow(entry, digit: (index < 9 && entry.appID != nil) ? index + 1 : nil)
                                        .id(entry.id)
                                }
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.top, 10)
                        .padding(.bottom, 40)
                    }
                }
                .glassScrollEdgeFade(topHeight: 10, bottomHeight: 20)
                .onChange(of: store.selectedEntryID) { _, selectedID in
                    if let selectedID {
                        proxy.scrollTo(selectedID, anchor: .center)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func entryRow(_ entry: LauncherEntry, digit: Int?) -> some View {
        let isSelected = store.selectedEntryID == entry.id
        switch entry {
        case .app(let appID):
            if let app = store.appsByID[appID] {
                appRow(app: app, folderBreadcrumb: nil, digit: digit, isSelected: isSelected)
            }
        case .folder(let folder):
            rowContainer(isSelected: isSelected) {
                Image(systemName: folder.badgeSymbol ?? "folder.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(folder.tintColor?.swiftUIColor ?? accentColor)
                    .frame(width: 28, height: 28)

                Text(folder.name)
                    .font(.body.weight(.medium))
                Spacer()
                Text("\(folder.allNestedAppIDs.count) apps")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .onTapGesture { onOpenFolder(folder) }
        case .smartFolder(let smart):
            let matched = store.evaluateSmartFolder(smart, runningBundleIDs: runningMonitor.runningBundleIDs)
            rowContainer(isSelected: isSelected) {
                Image(systemName: smart.symbolName)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(smart.tintColor?.swiftUIColor ?? .cyan)
                    .frame(width: 28, height: 28)
                Text(smart.name)
                    .font(.body.weight(.medium))
                Text("SMART")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.20), in: Capsule())
                Spacer()
                Text("\(matched.count) apps")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .onTapGesture { onOpenSmartFolder(smart) }
        case .pinned(let pinned):
            rowContainer(isSelected: isSelected) {
                AsyncPinnedIconView(item: pinned, store: store, size: 28)
                Text(pinned.title)
                    .font(.body.weight(.medium))
                Spacer()
                Text(pinned.kind.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .onTapGesture { onOpenPinned(pinned) }
        }
    }

    @ViewBuilder
    private func searchRow(_ item: FuzzySearchEngine.SearchResultItem, digit: Int?) -> some View {
        let isSelected = store.selectedEntryID == item.id
        switch item {
        case .app(let appID, let breadcrumb, _):
            if let app = store.appsByID[appID] {
                appRow(app: app, folderBreadcrumb: breadcrumb, digit: digit, isSelected: isSelected)
            }
        case .pinned(let pinned, _):
            rowContainer(isSelected: isSelected) {
                AsyncPinnedIconView(item: pinned, store: store, size: 28)
                Text(pinned.title)
                    .font(.body.weight(.medium))
                Spacer()
                keycapView(digit: digit)
                Text(pinned.kind.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .onTapGesture { onOpenPinned(pinned) }
        case .settingsPane(let pane, _):
            rowContainer(isSelected: isSelected) {
                Image(systemName: pane.symbolName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.blue)
                    .frame(width: 28, height: 28)
                Text(pane.title)
                    .font(.body.weight(.medium))
                Spacer()
                keycapView(digit: digit)
                Text("System Settings")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .onTapGesture { onRunSettingsPane(pane) }
        case .quickCommand(let cmd, _):
            rowContainer(isSelected: isSelected) {
                Image(systemName: cmd.symbolName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.orange)
                    .frame(width: 28, height: 28)
                Text(cmd.title)
                    .font(.body.weight(.medium))
                Spacer()
                keycapView(digit: digit)
                Text("Quick Command")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .onTapGesture { onRunQuickCommand(cmd) }
        }
    }

    private func appRow(app: AppItem, folderBreadcrumb: String?, digit: Int?, isSelected: Bool) -> some View {
        let isRunning = runningMonitor.isRunning(bundleID: app.bundleIdentifier)
        let launches = store.usageStats[app.id]?.launchCount ?? 0

        return rowContainer(isSelected: isSelected) {
            AsyncAppIconView(app: app, store: store, size: 28)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(store.displayName(for: app))
                        .font(.body.weight(.medium))
                    if isRunning {
                        Circle()
                            .fill(accentColor)
                            .frame(width: 6, height: 6)
                    }
                    if let folderBreadcrumb {
                        Text(folderBreadcrumb)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                }
                Text(app.bundleIdentifier)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }

            Spacer()

            keycapView(digit: digit)

            Text(app.category.displayName)
                .font(.caption)
                .foregroundStyle(.secondary)

            Text(app.architecture.displayName)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .frame(width: 78, alignment: .trailing)

            if launches > 0 {
                Text("\(launches)×")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 30, alignment: .trailing)
            }
        }
        .onTapGesture {
            onLaunchApp(app, NSEvent.modifierFlags.contains(.option))
        }
        .contextMenu {
            Button {
                onLaunchApp(app, false)
            } label: {
                Label("Launch \(store.displayName(for: app))", systemImage: "arrow.up.forward.app")
            }

            Button {
                onLaunchApp(app, true)
            } label: {
                Label("Launch New Instance (⌥↩)", systemImage: "plus.square.on.square")
            }

            Button {
                store.quickActionsApp = app
            } label: {
                Label("Quick Actions (Space)", systemImage: "bolt.circle")
            }

            Button {
                store.toggleFavorite(appID: app.id)
            } label: {
                let isFav = store.isFavorite(app.id)
                Label(isFav ? "Remove from Favorites" : "Pin to Favorites", systemImage: isFav ? "star.slash" : "star")
            }

            Divider()

            Button {
                AppLauncherService.revealInFinder(app: app)
            } label: {
                Label("Reveal in Finder", systemImage: "finder")
            }

            Button {
                store.inspectingApp = app
            } label: {
                Label("Show Info (⌘I)", systemImage: "info.circle")
            }

            Button {
                store.toggleHide(appID: app.id)
            } label: {
                let hidden = store.isAppHidden(app.id)
                Label(hidden ? "Unhide App" : "Hide App", systemImage: hidden ? "eye" : "eye.slash")
            }

            if isRunning {
                Divider()
                Button {
                    _ = runningMonitor.quitApp(bundleID: app.bundleIdentifier)
                } label: {
                    Label("Quit \(store.displayName(for: app))", systemImage: "xmark.circle")
                }

                Button(role: .destructive) {
                    _ = runningMonitor.forceQuitApp(bundleID: app.bundleIdentifier)
                } label: {
                    Label("Force Quit", systemImage: "exclamationmark.octagon")
                }
            }
        }
    }

    @ViewBuilder
    private func keycapView(digit: Int?) -> some View {
        if store.isCommandKeyHeld, let digit {
            Text("⌘\(digit)")
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.black.opacity(0.65), in: Capsule())
                .foregroundStyle(.white)
        }
    }

    private func rowContainer<Content: View>(isSelected: Bool, @ViewBuilder content: () -> Content) -> some View {
        let selectionFill = isSystemAccent
            ? Color.primary.opacity(0.11)
            : accentColor.opacity(0.18)
        return HStack(spacing: 12) {
            content()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selectionFill)
            }
        }
        .contentShape(Rectangle())
    }
}
