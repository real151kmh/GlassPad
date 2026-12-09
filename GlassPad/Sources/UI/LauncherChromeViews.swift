import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Minimal header bar with clean centered search capsule, compact leading switcher/badge, and compact trailing utility capsule.
/// Left and right whitespace stays transparent to hit-testing so the window drag surface underneath is large and uniform.
struct LauncherHeaderView: View {
    @Bindable var store: GlassPadStore
    var isSearchFocused: FocusState<Bool>.Binding
    let onRequestOpenSettings: () -> Void
    let onNewFolder: () -> Void
    let onCenterWindow: @MainActor () -> Void

    private var appearance: AppearanceSettings { store.preferences.appearance }
    private var accentColor: Color { appearance.accentMode.resolvedColor }

    var body: some View {
        // Centered Search Field without an underlying full-width Spacer HStack blocking left-side drag hit-testing.
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("Search apps…", text: $store.searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused(isSearchFocused)
                .accessibilityLabel("Search applications and commands")
                .accessibilityHint("Type an app name or filter with run:, cat:, arch:, hidden:, or web:.")

            if !store.searchQuery.isEmpty {
                Button {
                    store.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search query")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: 340)
        .chromeCapsuleSurface(
            in: Capsule(),
            appearance: appearance,
            enableNestedGlass: store.preferences.enableNestedControlGlass,
            tintMultiplier: 0.55,
            interactive: true
        )
        .frame(maxWidth: .infinity)
        .overlay(alignment: .leading) {
            if store.spaces.count > 1 || store.peekHiddenApps {
                HStack(spacing: 8) {
                    if store.spaces.count > 1 {
                        spaceSwitcherMenu
                    }

                    if store.peekHiddenApps {
                        Button {
                            store.togglePeekHiddenApps()
                        } label: {
                            Label("Hidden Visible", systemImage: "eye")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.orange.opacity(0.20), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("Click or press ⌘⇧. to hide hidden apps")
                        .accessibilityLabel("Hidden apps are visible. Click to hide.")
                    }
                }
                .fixedSize()
            }
        }
        .overlay(alignment: .trailing) {
            // Compact 3-button right utility bar: Actions/Sort, Presentation Mode, Settings
            let barContent = HStack(spacing: 2) {
                actionsMenu
                presentationToggleButton
                settingsButton
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .chromeCapsuleSurface(
                in: Capsule(),
                appearance: appearance,
                enableNestedGlass: store.preferences.enableNestedControlGlass,
                tintMultiplier: 0.45,
                interactive: true
            )

            Group {
                if store.preferences.enableNestedControlGlass {
                    LiquidGlassGroup(spacing: 2) { barContent }
                } else {
                    barContent
                }
            }
            .fixedSize()
        }
    }

    private var actionsMenu: some View {
        Menu {
            LauncherMenuParts.sortByMenu(store: store)
            LauncherMenuParts.viewMenu(store: store, onCenterWindow: onCenterWindow)

            Divider()

            LauncherMenuParts.newMenu(store: store, onNewFolder: onNewFolder)
            LauncherMenuParts.editLayoutButton(store: store)
            LauncherMenuParts.organizeMenu(store: store)
            LauncherMenuParts.spacesMenu(store: store)

            Divider()

            LauncherMenuParts.rescanButton(store: store)
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 28, height: 28)
                if store.preferences.sortOrder != .custom {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 5, height: 5)
                        .offset(x: -5, y: 5)
                }
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .tint(.primary)
        .frame(width: 28, height: 28)
        .help("Sort, Folders & Layout Actions")
        .accessibilityLabel("Sort and layout actions")
    }

    private var presentationToggleButton: some View {
        Button {
            store.updatePreferences { prefs in
                prefs.presentationMode = prefs.presentationMode == .floating ? .fullscreen : .floating
            }
        } label: {
            Image(
                systemName: store.preferences.presentationMode == .floating
                    ? "arrow.up.left.and.arrow.down.right"
                    : "arrow.down.right.and.arrow.up.left"
            )
            .font(.system(size: 12, weight: .medium))
            .frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
        .help("Toggle Floating / Fullscreen Mode (⌘M)")
        .accessibilityLabel("Toggle Floating or Fullscreen Mode")
    }

    private var settingsButton: some View {
        Button {
            onRequestOpenSettings()
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 12.5, weight: .medium))
                .frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
        .help("Settings (⌘,)")
        .accessibilityLabel("Open GlassPad Settings")
    }

    private var spaceSwitcherMenu: some View {
        Menu {
            ForEach(Array(store.spaces.enumerated()), id: \.element.id) { idx, space in
                Button {
                    store.switchToSpace(id: space.id)
                } label: {
                    let shortcut = idx < 9 ? " (⌘⌥\(idx + 1))" : ""
                    if space.id == store.activeSpaceID {
                        Label("\(space.name)\(shortcut)", systemImage: "checkmark")
                    } else {
                        Label("\(space.name)\(shortcut)", systemImage: space.symbolName)
                    }
                }
            }
            Divider()
            Button {
                let nextNumber = store.spaces.count + 1
                _ = store.createSpace(name: "Space \(nextNumber)", symbolName: "square.grid.3x3")
            } label: {
                Label("New Blank Space", systemImage: "plus.rectangle.on.rectangle")
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: store.activeSpace.symbolName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accentColor)
                Text(store.activeSpace.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .chromeCapsuleSurface(
                in: Capsule(),
                appearance: appearance,
                enableNestedGlass: store.preferences.enableNestedControlGlass,
                tintMultiplier: 0.45,
                interactive: true
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .help("Switch Launcher Space (⌘⌥1–9)")
        .accessibilityLabel("Current Space: \(store.activeSpace.name)")
    }
}

/// Calm, Finder-style horizontal category bar: quiet text labels with isolated hover pills.
struct LauncherCategoryBarView: View {
    @Bindable var store: GlassPadStore
    let runningBundleIDs: Set<String>
    let onRectChange: @MainActor (NSRect?) -> Void

    @State private var draggingCategoryKey: String?
    @State private var accessibility = AccessibilityDisplayObserver.shared
    @State private var powerState = PowerStateMonitor.shared

    private var isSystemAccent: Bool {
        if case .system = store.preferences.appearance.accentMode { return true }
        return false
    }
    private var accentColor: Color { store.preferences.appearance.accentMode.resolvedColor }

    var body: some View {
        let filters = store.orderedFilters(runningBundleIDs: runningBundleIDs)

        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(filters, id: \.storageKey) { filter in
                    let meta = categoryMetadata(for: filter)
                    let isSelected = store.selectedFilter == filter
                    let key = filter.storageKey

                    CategoryPillButton(
                        title: meta.title,
                        isSelected: isSelected,
                        isSystemAccent: isSystemAccent,
                        accentColor: accentColor
                    ) {
                        if accessibility.reduceMotion || powerState.effectiveProfile.reduceAnimations {
                            store.selectedFilter = filter
                        } else {
                            withAnimation(.easeOut(duration: 0.16)) {
                                store.selectedFilter = filter
                            }
                        }
                    }
                    .onDrag {
                        draggingCategoryKey = key
                        return NSItemProvider(object: "cat:\(key)" as NSString)
                    }
                    .onDrop(
                        of: [.utf8PlainText],
                        delegate: CategoryPillDropDelegate(
                            targetKey: key,
                            draggingKey: $draggingCategoryKey,
                            store: store,
                            runningBundleIDs: runningBundleIDs
                        )
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 2)
        }
        .horizontalEdgeFade(edgeWidth: 26)
        .background(
            CategoryBarWindowRectReader(onRectChange: onRectChange)
        )
    }

    private func categoryMetadata(for filter: FilterSelection) -> (title: String, symbol: String) {
        switch filter {
        case .smart(let view):
            return (view.displayName, view.symbolName)
        case .builtIn(let cat):
            return (cat.displayName, cat.symbolName)
        case .custom(let uuid):
            if let custom = store.customCategories.first(where: { $0.id == uuid }) {
                return (custom.name, custom.symbolName)
            }
            return ("Category", "tag")
        }
    }
}

private struct CategoryPillButton: View {
    let title: String
    let isSelected: Bool
    let isSystemAccent: Bool
    let accentColor: Color
    let onTap: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        Button(action: onTap) {
            Text(title)
                .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected || isHovered ? .primary : .secondary)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background {
                    if isSelected {
                        if isSystemAccent {
                            Capsule()
                                .fill(isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.10))
                        } else {
                            Capsule()
                                .fill(accentColor.opacity(0.20))
                        }
                    } else if isHovered {
                        Capsule()
                            .fill(Color.primary.opacity(0.07))
                    }
                }
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityLabel("\(title) category")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// Optional Quick Access Mini-Dock shelf showing smart mix, favorites, recents, most used, or recently installed apps.
struct LauncherFavoritesShelfView: View {
    let store: GlassPadStore
    let onLaunchApp: (AppItem, Bool) -> Void

    private var appearance: AppearanceSettings { store.preferences.appearance }

    var body: some View {
        let items = store.quickAccessApps(limit: 10)
        if !items.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    Image(systemName: appearance.quickAccessMode.symbolName)
                        .font(.caption)
                        .foregroundStyle(appearance.quickAccessMode == .favorites ? Color.yellow : Color.secondary)
                        .padding(.leading, 4)
                        .help("Quick Access: \(appearance.quickAccessMode.displayName)")
                        .accessibilityHidden(true)

                    ForEach(items) { app in
                        Button {
                            onLaunchApp(app, NSEvent.modifierFlags.contains(.option))
                        } label: {
                            HStack(spacing: 6) {
                                AsyncAppIconView(app: app, store: store, size: 22)
                                Text(store.displayName(for: app))
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(appearance.quickAccessMode.displayName): \(store.displayName(for: app))")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
            }
            .chromeCapsuleSurface(
                in: Capsule(),
                appearance: appearance,
                enableNestedGlass: store.preferences.enableNestedControlGlass,
                tintMultiplier: 0.45
            )
        }
    }
}

/// Compact Multi-Select Edit Mode action strip shown only while editing.
struct LauncherMultiSelectBarView: View {
    @Bindable var store: GlassPadStore

    private var appearance: AppearanceSettings { store.preferences.appearance }

    var body: some View {
        HStack(spacing: 10) {
            if store.isPickingAppsForNewFolder {
                Label {
                    Text(
                        store.selectedAppIDs.count < 2
                            ? "Select 2+ apps for New Folder (\(store.selectedAppIDs.count) selected)"
                            : "New Folder (\(store.selectedAppIDs.count) apps selected)"
                    )
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                } icon: {
                    Image(systemName: "folder.badge.plus")
                        .foregroundStyle(Color.accentColor)
                }

                Spacer()

                Button("Cancel") {
                    store.isEditMode = false
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    _ = store.createFolderFromSelectedApps()
                } label: {
                    Label("Create Folder", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(store.selectedAppIDs.count < 2)
            } else {
                Text("\(store.selectedAppIDs.count) selected")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)

                Divider().frame(height: 16)

                if store.selectedAppIDs.count >= 2 {
                    Button {
                        _ = store.createFolderFromSelectedApps()
                    } label: {
                        Label("Create Folder", systemImage: "folder.badge.plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                } else {
                    Button {
                        _ = store.createFolderFromSelectedApps()
                    } label: {
                        Label("New Folder", systemImage: "folder.badge.plus")
                    }
                    .disabled(true)
                }

                if !store.customCategories.isEmpty {
                    Menu {
                        ForEach(store.customCategories) { cat in
                            Button(cat.name) {
                                store.assignSelectedApps(toCustomCategory: cat.id)
                            }
                        }
                    } label: {
                        Label("Add to Category", systemImage: "tag")
                    }
                    .disabled(store.selectedAppIDs.isEmpty)
                }

                Button {
                    store.favoriteSelectedApps()
                } label: {
                    Label("Pin Favorites", systemImage: "star")
                }
                .disabled(store.selectedAppIDs.isEmpty)

                Button {
                    store.hideSelectedApps()
                } label: {
                    Label("Hide", systemImage: "eye.slash")
                }
                .disabled(store.selectedAppIDs.isEmpty)

                Spacer()

                Button(store.selectedAppIDs.isEmpty ? "Exit Edit" : "Cancel") {
                    store.isEditMode = false
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .chromeCapsuleSurface(
            in: Capsule(),
            appearance: appearance,
            enableNestedGlass: store.preferences.enableNestedControlGlass,
            tintMultiplier: 0.5
        )
    }
}

private struct CategoryBarWindowRectReader: NSViewRepresentable {
    let onRectChange: @MainActor (NSRect?) -> Void

    func makeNSView(context: Context) -> RectObserverView {
        let v = RectObserverView()
        v.onRectChange = onRectChange
        return v
    }

    func updateNSView(_ nsView: RectObserverView, context: Context) {
        nsView.onRectChange = onRectChange
        nsView.reportRect()
    }

    final class RectObserverView: NSView {
        var onRectChange: (@MainActor (NSRect?) -> Void)?
        private var lastReportedRect: NSRect?

        override func layout() {
            super.layout()
            reportRect()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            reportRect()
        }

        func reportRect() {
            let rect = window != nil ? convert(bounds, to: nil).integral : nil
            guard rect != lastReportedRect else { return }
            lastReportedRect = rect
            Task { @MainActor [weak self] in
                self?.onRectChange?(rect)
            }
        }
    }
}

@MainActor
private struct CategoryPillDropDelegate: DropDelegate {
    let targetKey: String
    @Binding var draggingKey: String?
    let store: GlassPadStore
    let runningBundleIDs: Set<String>

    func dropEntered(info: DropInfo) {
        guard let sourceKey = draggingKey, sourceKey != targetKey else { return }
        withAnimation(.easeOut(duration: 0.16)) {
            store.moveCategoryFilter(fromKey: sourceKey, toKey: targetKey, runningBundleIDs: runningBundleIDs)
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingKey = nil
        return true
    }
}

/// Reusable blank-space context menu for the launcher grid, list view, and empty states.
struct LauncherCanvasContextMenu: View {
    @Bindable var store: GlassPadStore
    let onNewFolder: () -> Void
    let onCenterWindow: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        Button {
            onNewFolder()
        } label: {
            Label("New Folder (⇧⌘N)", systemImage: "folder.badge.plus")
        }

        Button {
            store.showSmartFolderSheet = true
        } label: {
            Label("New Smart Folder…", systemImage: "folder.badge.gearshape")
        }

        Button {
            store.showPinItemSheet = true
        } label: {
            Label("Pin Folder, File, or Shortcut…", systemImage: "pin")
        }

        Divider()

        LauncherMenuParts.sortByMenu(store: store)
        LauncherMenuParts.organizeMenu(store: store)
        LauncherMenuParts.editLayoutButton(store: store)

        Divider()

        LauncherMenuParts.viewMenu(store: store, onCenterWindow: onCenterWindow)
        LauncherMenuParts.spacesMenu(store: store)

        Divider()

        LauncherMenuParts.rescanButton(store: store)

        Button {
            onOpenSettings()
        } label: {
            Label("Settings… (⌘,)", systemImage: "gearshape")
        }
    }
}

/// Shared menu submenus used by both the header Actions menu and the blank-space canvas context menu.
@MainActor
enum LauncherMenuParts {
    @ViewBuilder
    static func sortByMenu(store: GlassPadStore) -> some View {
        Menu {
            ForEach(SortOrder.allCases) { order in
                Button {
                    store.updatePreferences { $0.sortOrder = order }
                } label: {
                    if store.preferences.sortOrder == order {
                        Label(order.displayName, systemImage: "checkmark")
                    } else {
                        Text(order.displayName)
                    }
                }
            }
        } label: {
            Label("Sort By", systemImage: "arrow.up.arrow.down")
        }
    }

    @ViewBuilder
    static func viewMenu(store: GlassPadStore, onCenterWindow: @escaping () -> Void) -> some View {
        Menu {
            Button {
                store.toggleViewDisplayStyle()
            } label: {
                Label(
                    store.preferences.viewDisplayStyle == .list ? "Icon Grid View (⌘L)" : "Compact List View (⌘L)",
                    systemImage: store.preferences.viewDisplayStyle == .list ? "square.grid.2x2" : "list.bullet"
                )
            }

            Button {
                store.updatePreferences { prefs in
                    prefs.presentationMode = prefs.presentationMode == .floating ? .fullscreen : .floating
                }
            } label: {
                Label(
                    store.preferences.presentationMode == .floating ? "Fullscreen Overlay (⌘M)" : "Floating Window (⌘M)",
                    systemImage: store.preferences.presentationMode == .floating
                        ? "arrow.up.left.and.arrow.down.right"
                        : "arrow.down.right.and.arrow.up.left"
                )
            }

            if store.preferences.presentationMode == .floating {
                Button {
                    onCenterWindow()
                } label: {
                    Label("Center Window (⌥⌘C)", systemImage: "viewfinder")
                }
            }

            Divider()

            Button {
                store.togglePeekHiddenApps()
            } label: {
                Label(
                    store.peekHiddenApps ? "Hide Hidden Apps (⌘⇧.)" : "Peek Hidden Apps (⌘⇧.)",
                    systemImage: store.peekHiddenApps ? "eye.slash" : "eye"
                )
            }
        } label: {
            Label("View", systemImage: "rectangle.3.group")
        }
    }

    @ViewBuilder
    static func newMenu(store: GlassPadStore, onNewFolder: @escaping () -> Void) -> some View {
        Menu {
            Button {
                onNewFolder()
            } label: {
                Label("New Folder (⇧⌘N)", systemImage: "folder.badge.plus")
            }

            Button {
                store.showSmartFolderSheet = true
            } label: {
                Label("New Smart Folder…", systemImage: "folder.badge.gearshape")
            }

            Button {
                store.showPinItemSheet = true
            } label: {
                Label("Pin Folder, File, or Shortcut…", systemImage: "pin")
            }
        } label: {
            Label("New", systemImage: "plus.circle")
        }
    }

    @ViewBuilder
    static func editLayoutButton(store: GlassPadStore) -> some View {
        Button {
            store.isEditMode.toggle()
        } label: {
            Label(
                store.isEditMode ? "Done Editing Layout (⌘E)" : "Edit Layout (⌘E)",
                systemImage: store.isEditMode ? "checkmark.circle" : "checklist"
            )
        }
    }

    @ViewBuilder
    static func organizeMenu(store: GlassPadStore) -> some View {
        Menu {
            Button {
                store.organizeActiveSpaceIntuitively()
            } label: {
                Label("Organize Apps Intuitively", systemImage: "square.grid.2x2")
            }

            Button {
                store.sortRootAlphabetically()
            } label: {
                Label("Sort Active Space A–Z", systemImage: "textformat.abc")
            }

            Button {
                store.compactLayout()
            } label: {
                Label("Compact Layout", systemImage: "rectangle.compress.vertical")
            }

            Divider()

            Button {
                _ = store.undo()
            } label: {
                Label("Undo (⌘Z)", systemImage: "arrow.uturn.backward")
            }
            .disabled(!store.canUndo)

            Button {
                _ = store.redo()
            } label: {
                Label("Redo (⇧⌘Z)", systemImage: "arrow.uturn.forward")
            }
            .disabled(!store.canRedo)
        } label: {
            Label("Organize", systemImage: "square.grid.3x3")
        }
    }

    @ViewBuilder
    static func spacesMenu(store: GlassPadStore) -> some View {
        Menu {
            ForEach(Array(store.spaces.enumerated()), id: \.element.id) { idx, space in
                Button {
                    store.switchToSpace(id: space.id)
                } label: {
                    let shortcut = idx < 9 ? " (⌘⌥\(idx + 1))" : ""
                    if space.id == store.activeSpaceID {
                        Label("\(space.name)\(shortcut)", systemImage: "checkmark")
                    } else {
                        Label("\(space.name)\(shortcut)", systemImage: space.symbolName)
                    }
                }
            }
            Divider()
            Button {
                let nextNumber = store.spaces.count + 1
                _ = store.createSpace(name: "Space \(nextNumber)", symbolName: "square.grid.3x3")
            } label: {
                Label("New Blank Space", systemImage: "plus.rectangle.on.rectangle")
            }
        } label: {
            Label("Spaces", systemImage: "squares.leading.rectangle")
        }
    }

    @ViewBuilder
    static func rescanButton(store: GlassPadStore) -> some View {
        Button {
            Task { await store.refreshApps() }
        } label: {
            Label("Rescan Applications", systemImage: "arrow.clockwise")
        }
    }
}
