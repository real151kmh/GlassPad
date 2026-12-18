import SwiftUI
import UniformTypeIdentifiers

/// Expanded Liquid Glass folder modal supporting nested subfolders (depth 2), breadcrumbs, and pagination for 16+ apps.
struct FolderOverlayView: View {
    let folder: AppFolder
    let store: GlassPadStore
    let runningMonitor: RunningAppsMonitor
    let dragCoordinator: DragCoordinator
    @Binding var isEditingTitle: Bool
    let onLaunchApp: (AppItem, Bool) -> Void
    let onLaunchAll: (AppFolder) -> Void
    let onClose: () -> Void

    @State private var editedTitle: String = ""
    @State private var isDropOutsideActive = false
    @State private var currentFolderPage = 0
    @State private var showNewSubfolderSheet = false
    @State private var newSubfolderName = "Subfolder"
    @State private var selectedSubfolderAppIDs: Set<String> = []
    @FocusState private var titleFieldFocused: Bool

    private var activeSubfolder: AppFolder? {
        store.openSubfolder
    }

    private var displayedFolder: AppFolder {
        activeSubfolder ?? folder
    }

    private var folderApps: [AppItem] {
        store.visibleApps(for: displayedFolder)
    }

    private var visibleSubfolders: [AppFolder] {
        activeSubfolder == nil ? folder.subfolders : []
    }

    private var appearance: AppearanceSettings { store.preferences.appearance }
    private var totalItemCount: Int { visibleSubfolders.count + folderApps.count }
    private var shouldPaginate: Bool { totalItemCount > 12 }
    private let pageCapacity = 12

    var body: some View {
        let totalPages = max(1, Int(ceil(Double(max(1, totalItemCount)) / Double(pageCapacity))))
        let clampedPage = min(max(0, currentFolderPage), totalPages - 1)

        ZStack {
            Color.black.opacity(isDropOutsideActive ? 0.38 : 0.24)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    commitTitle()
                    onClose()
                }
                .onDrop(
                    of: [.utf8PlainText],
                    delegate: FolderPerimeterDropDelegate(
                        parentFolderID: folder.id,
                        activeSubfolderID: activeSubfolder?.id,
                        store: store,
                        dragCoordinator: dragCoordinator,
                        isTargeted: $isDropOutsideActive
                    )
                )

            VStack(spacing: 14) {
                // Breadcrumb & Title Header
                HStack(spacing: 10) {
                    if activeSubfolder != nil {
                        Button {
                            store.openSubfolderID = nil
                            currentFolderPage = 0
                        } label: {
                            Label(folder.name, systemImage: "chevron.left")
                                .font(.callout.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()

                    if isEditingTitle {
                        TextField("Folder Name", text: $editedTitle)
                            .textFieldStyle(.plain)
                            .font(.system(size: 21, weight: .semibold))
                            .multilineTextAlignment(.center)
                            .focused($titleFieldFocused)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.primary.opacity(0.08))
                            )
                            .frame(maxWidth: 280)
                            .onSubmit {
                                commitTitle()
                            }
                            .onExitCommand {
                                editedTitle = displayedFolder.name
                                isEditingTitle = false
                            }
                    } else {
                        Button {
                            editedTitle = displayedFolder.name
                            isEditingTitle = true
                            titleFieldFocused = true
                        } label: {
                            HStack(spacing: 8) {
                                if activeSubfolder != nil {
                                    Text("\(folder.name) ›")
                                        .font(.system(size: 16, weight: .medium))
                                        .foregroundStyle(.secondary)
                                } else if let badge = folder.badgeSymbol {
                                    Image(systemName: badge)
                                        .foregroundStyle(folder.tintColor?.swiftUIColor ?? appearance.accentMode.resolvedColor)
                                }
                                Text(displayedFolder.name)
                                    .font(.system(size: 21, weight: .semibold))
                                Image(systemName: "pencil")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .help("Click to rename")
                    }

                    Spacer()
                }
                .overlay(alignment: .trailing) {
                    HStack(spacing: 4) {
                        Menu {
                            Button {
                                onLaunchAll(displayedFolder)
                            } label: {
                                Label("Launch All Apps (\(folderApps.count))", systemImage: "play.square.stack")
                            }

                            if activeSubfolder == nil && folderApps.count >= 2 {
                                Button {
                                    newSubfolderName = "Subfolder"
                                    selectedSubfolderAppIDs.removeAll()
                                    showNewSubfolderSheet = true
                                } label: {
                                    Label("New Subfolder…", systemImage: "folder.badge.plus")
                                }
                            }

                            if activeSubfolder == nil {
                                Button {
                                    store.customizingFolderID = folder.id
                                } label: {
                                    Label("Customize Folder…", systemImage: "paintbrush")
                                }
                            }

                            Button {
                                store.sortFolderAlphabetically(id: displayedFolder.id)
                            } label: {
                                Label("Sort Folder A–Z", systemImage: "textformat.abc")
                            }

                            Divider()

                            Button(role: .destructive) {
                                if let sub = activeSubfolder {
                                    store.dissolveSubfolder(sub.id, in: folder.id)
                                } else {
                                    store.dissolveFolder(folder.id)
                                    onClose()
                                }
                            } label: {
                                Label(
                                    activeSubfolder != nil ? "Dissolve Subfolder" : "Dissolve Folder",
                                    systemImage: "folder.badge.minus"
                                )
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.system(size: 14, weight: .medium))
                                .padding(6)
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .help("Folder Actions")

                        Button {
                            commitTitle()
                            onClose()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 13, weight: .semibold))
                                .padding(6)
                        }
                        .buttonStyle(.plain)
                        .help("Close folder (Esc)")
                    }
                }

                // Grid of Subfolders + Apps (paginated when 13+ items, scrollable otherwise)
                let combinedItems = buildDisplaySlice(page: clampedPage, paginate: shouldPaginate)
                let labelHeight: CGFloat = appearance.showLabels
                    ? CGFloat(appearance.labelLineLimit) * (appearance.labelFontSize + 4) + 2
                    : 0
                let dotHeight: CGFloat = appearance.showRunningIndicators ? 8 : 0
                let style = TileStyleProps.from(
                    store: store,
                    tileWidth: max(92, appearance.iconSize + 22),
                    tileHeight: appearance.iconSize + 14 + labelHeight + dotHeight,
                    reduceMotion: AccessibilityDisplayObserver.shared.reduceMotion
                )

                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: max(92, appearance.iconSize + 22)), spacing: 10)],
                        spacing: 12
                    ) {
                        ForEach(combinedItems, id: \.id) { item in
                            switch item {
                            case .subfolder(let sub):
                                GridTileFactory.folderTile(
                                    folder: sub,
                                    store: store,
                                    style: style,
                                    isSelected: false,
                                    isDropTarget: false,
                                    onOpen: { target in
                                        store.openSubfolderID = target.id
                                        currentFolderPage = 0
                                    },
                                    onLaunchAll: onLaunchAll
                                )
                                .equatable()
                                .onDrop(
                                    of: [.utf8PlainText],
                                    delegate: SubfolderDropTargetDelegate(
                                        parentFolderID: folder.id,
                                        subfolderID: sub.id,
                                        store: store,
                                        dragCoordinator: dragCoordinator
                                    )
                                )
                            case .app(let app):
                                GridTileFactory.appTile(
                                    app: app,
                                    store: store,
                                    runningMonitor: runningMonitor,
                                    style: style,
                                    isSelected: store.selectedEntryID == "app:\(app.id)",
                                    useInternalContextMenu: false,
                                    onLaunch: onLaunchApp
                                )
                                .equatable()
                                .contextMenu {
                                    appInsideFolderMenu(app: app)
                                }
                                .onDrag {
                                    dragCoordinator.beginFolderItemDrag(appID: app.id, folderID: displayedFolder.id, store: store)
                                    return NSItemProvider(object: "glasspad:app:\(app.id)" as NSString)
                                }
                                .onDrop(
                                    of: [.utf8PlainText],
                                    delegate: FolderInnerReorderDropDelegate(
                                        targetAppID: app.id,
                                        parentFolderID: folder.id,
                                        activeSubfolderID: activeSubfolder?.id,
                                        store: store,
                                        dragCoordinator: dragCoordinator
                                    )
                                )
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }

                if shouldPaginate && totalPages > 1 {
                    HStack(spacing: 10) {
                        Button {
                            currentFolderPage = max(0, clampedPage - 1)
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                        .buttonStyle(.plain)
                        .disabled(clampedPage == 0)

                        ForEach(0..<totalPages, id: \.self) { idx in
                            Button {
                                currentFolderPage = idx
                            } label: {
                                Circle()
                                    .fill(idx == clampedPage ? Color.primary : Color.primary.opacity(0.28))
                                    .frame(width: 7, height: 7)
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            currentFolderPage = min(totalPages - 1, clampedPage + 1)
                        } label: {
                            Image(systemName: "chevron.right")
                        }
                        .buttonStyle(.plain)
                        .disabled(clampedPage >= totalPages - 1)
                    }
                    .padding(.top, 2)
                }

                if isDropOutsideActive {
                    Label(
                        activeSubfolder != nil ? "Drop outside to move app to \(folder.name)" : "Drop outside to move app back to main grid",
                        systemImage: "arrow.up.left.square"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(24)
            .frame(minWidth: 480, maxWidth: 660, minHeight: 340, maxHeight: 575)
            .liquidGlass(
                in: RoundedRectangle(cornerRadius: 24, style: .continuous),
                appearance: appearance,
                tintOverride: folder.tintColor?.swiftUIColor,
                tintMultiplier: folder.tintColor != nil ? 1.3 : 1.0
            )
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.28), radius: 22, y: 10)
            .padding(24)
        }
        .sheet(isPresented: $showNewSubfolderSheet) {
            NewSubfolderSheet(
                parentFolderName: folder.name,
                apps: folderApps,
                store: store,
                subfolderName: $newSubfolderName,
                selectedAppIDs: $selectedSubfolderAppIDs,
                onCancel: {
                    showNewSubfolderSheet = false
                    selectedSubfolderAppIDs.removeAll()
                },
                onCreate: {
                    let orderedIDs = folderApps
                        .map(\.id)
                        .filter { selectedSubfolderAppIDs.contains($0) }
                    _ = store.createSubfolder(
                        in: folder.id,
                        appIDs: orderedIDs,
                        name: newSubfolderName
                    )
                    showNewSubfolderSheet = false
                    selectedSubfolderAppIDs.removeAll()
                }
            )
        }
        .onAppear {
            editedTitle = displayedFolder.name
        }
        .onChange(of: store.openSubfolderID) { _, _ in
            editedTitle = displayedFolder.name
            isEditingTitle = false
        }
        .onDisappear {
            isEditingTitle = false
        }
    }

    private enum FolderDisplayItem {
        case subfolder(AppFolder)
        case app(AppItem)

        var id: String {
            switch self {
            case .subfolder(let s): return "sub:\(s.id.uuidString)"
            case .app(let a): return "app:\(a.id)"
            }
        }
    }

    private func buildDisplaySlice(page: Int, paginate: Bool) -> [FolderDisplayItem] {
        let all = visibleSubfolders.map { FolderDisplayItem.subfolder($0) }
            + folderApps.map { FolderDisplayItem.app($0) }
        guard paginate else { return all }
        let start = page * pageCapacity
        let end = min(all.count, start + pageCapacity)
        guard start < end else { return [] }
        return Array(all[start..<end])
    }

    @ViewBuilder
    private func appInsideFolderMenu(app: AppItem) -> some View {
        Button {
            onLaunchApp(app, false)
        } label: {
            Label("Launch \(store.displayName(for: app))", systemImage: "arrow.up.forward.app")
        }

        if let sub = activeSubfolder {
            Button {
                store.removeApp(app.id, fromSubfolder: sub.id, in: folder.id, promoteToRoot: false)
            } label: {
                Label("Move to \(folder.name)", systemImage: "arrow.up.left.square")
            }

            Button {
                store.removeApp(app.id, fromSubfolder: sub.id, in: folder.id, promoteToRoot: true)
            } label: {
                Label("Move Out to Main Grid", systemImage: "rectangle.portrait.and.arrow.right")
            }
        } else {
            Button {
                store.removeApp(app.id, fromFolder: folder.id)
            } label: {
                Label("Move Out of Folder", systemImage: "arrow.up.left.square")
            }

            if !visibleSubfolders.isEmpty {
                Menu("Move to Subfolder") {
                    ForEach(visibleSubfolders) { sub in
                        Button(sub.name) {
                            store.addApp(app.id, toSubfolder: sub.id, in: folder.id)
                        }
                    }
                }
            }
        }

        Divider()

        Button {
            store.toggleFavorite(appID: app.id)
        } label: {
            Label(
                store.isFavorite(app.id) ? "Remove from Favorites" : "Pin to Favorites",
                systemImage: store.isFavorite(app.id) ? "star.slash" : "star"
            )
        }

        Button {
            store.customizingApp = app
        } label: {
            Label("Edit Name / Aliases & Icon…", systemImage: "pencil.and.outline")
        }

        Button {
            store.toggleHide(appID: app.id)
        } label: {
            Label(
                store.isAppHidden(app.id) ? "Unhide App" : "Hide App",
                systemImage: store.isAppHidden(app.id) ? "eye" : "eye.slash"
            )
        }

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
    }

    private func commitTitle() {
        if let sub = activeSubfolder {
            store.renameSubfolder(sub.id, in: folder.id, to: editedTitle)
        } else {
            store.renameFolder(folder.id, to: editedTitle)
        }
        isEditingTitle = false
    }
}

/// Modal overlay presenting a live-evaluated Smart Dynamic Folder's apps.
struct SmartFolderOverlayView: View {
    let smartFolder: SmartFolder
    let evaluatedApps: [AppItem]
    let store: GlassPadStore
    let runningMonitor: RunningAppsMonitor
    let dragCoordinator: DragCoordinator
    let onLaunchApp: (AppItem, Bool) -> Void
    let onClose: () -> Void

    private var appearance: AppearanceSettings { store.preferences.appearance }

    var body: some View {
        ZStack {
            Color.black.opacity(0.24)
                .ignoresSafeArea()
                .onTapGesture { onClose() }

            VStack(spacing: 16) {
                HStack {
                    Label(smartFolder.name, systemImage: smartFolder.symbolName)
                        .font(.system(size: 21, weight: .semibold))
                    Text("SMART")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Color.accentColor.opacity(0.22), in: Capsule())
                    Spacer()
                    Button {
                        store.customizingSmartFolderID = smartFolder.id
                    } label: {
                        Label("Edit Rule", systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        onClose()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(6)
                    }
                    .buttonStyle(.plain)
                }

                Text("\(smartFolder.rule.displaySummary) • \(evaluatedApps.count) matching app(s)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if evaluatedApps.isEmpty {
                    ContentUnavailableView("No Matching Apps", systemImage: smartFolder.symbolName)
                } else {
                    let labelHeight: CGFloat = appearance.showLabels
                        ? CGFloat(appearance.labelLineLimit) * (appearance.labelFontSize + 5) + 4
                        : 0
                    let dotHeight: CGFloat = appearance.showRunningIndicators ? 10 : 0
                    let style = TileStyleProps.from(
                        store: store,
                        tileWidth: max(96, appearance.iconSize + 24),
                        tileHeight: appearance.iconSize + 24 + labelHeight + dotHeight,
                        reduceMotion: AccessibilityDisplayObserver.shared.reduceMotion
                    )
                    ScrollView {
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: max(96, appearance.iconSize + 24)), spacing: 14)],
                            spacing: 16
                        ) {
                            ForEach(evaluatedApps) { app in
                                GridTileFactory.appTile(
                                    app: app,
                                    store: store,
                                    runningMonitor: runningMonitor,
                                    style: style,
                                    isSelected: false,
                                    onLaunch: onLaunchApp
                                )
                                .equatable()
                            }
                        }
                        .padding(.vertical, 8)
                    }
                }
            }
            .padding(24)
            .frame(minWidth: 480, maxWidth: 680, minHeight: 300, maxHeight: 500)
            .liquidGlass(
                in: RoundedRectangle(cornerRadius: 24, style: .continuous),
                appearance: appearance,
                tintOverride: smartFolder.tintColor?.swiftUIColor,
                tintMultiplier: 1.3
            )
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.28), radius: 22, y: 10)
            .padding(24)
        }
    }
}

/// Customization sheet for a folder's tint color, 2x2 / 3x3 icon preview, and SF Symbol badge.
struct FolderCustomizationSheet: View {
    let folderID: UUID
    let store: GlassPadStore
    let onDismiss: () -> Void

    @State private var name: String = ""
    @State private var useCustomTint = false
    @State private var tintColor: Color = CodableColor.neutralGraphite.swiftUIColor
    @State private var previewStyle: FolderPreviewStyle = .grid3x3
    @State private var badgeSymbol: String = ""

    private let badgeChoices = ["", "hammer.fill", "paintbrush.fill", "terminal.fill", "gamecontroller.fill", "briefcase.fill", "music.note", "tag.fill", "star.fill"]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Customize Folder")
                .font(.title3.weight(.semibold))

            TextField("Folder Name", text: $name)
                .textFieldStyle(.roundedBorder)

            Picker("Mini-Icon Preview", selection: $previewStyle) {
                ForEach(FolderPreviewStyle.allCases) { style in
                    Text(style.displayName).tag(style)
                }
            }
            .pickerStyle(.segmented)

            Toggle("Custom Folder Tint Color", isOn: $useCustomTint)
            if useCustomTint {
                HStack(spacing: 10) {
                    ForEach(CodableColor.curatedSwatches, id: \.name) { swatch in
                        Button {
                            tintColor = swatch.color.swiftUIColor
                        } label: {
                            Circle()
                                .fill(swatch.color.swiftUIColor)
                                .frame(width: 22, height: 22)
                                .overlay(Circle().strokeBorder(.white.opacity(0.6), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    ColorPicker("Tint", selection: $tintColor, supportsOpacity: false)
                        .labelsHidden()
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Corner Badge Icon")
                    .font(.callout.weight(.medium))
                HStack(spacing: 8) {
                    ForEach(badgeChoices, id: \.self) { sym in
                        Button {
                            badgeSymbol = sym
                        } label: {
                            Group {
                                if sym.isEmpty {
                                    Text("None")
                                        .font(.caption)
                                } else {
                                    Image(systemName: sym)
                                        .font(.system(size: 14))
                                }
                            }
                            .frame(minWidth: 32, minHeight: 30)
                            .padding(.horizontal, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(badgeSymbol == sym ? Color.accentColor.opacity(0.24) : Color.primary.opacity(0.08))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack {
                Spacer()
                Button("Cancel", action: onDismiss)
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        store.renameFolder(folderID, to: name)
                    }
                    let codableTint: CodableColor? = useCustomTint ? {
                        let ns = NSColor(tintColor).usingColorSpace(.sRGB) ?? .systemBlue
                        return CodableColor(red: Double(ns.redComponent), green: Double(ns.greenComponent), blue: Double(ns.blueComponent))
                    }() : nil
                    store.updateFolderAppearance(
                        id: folderID,
                        tintColor: codableTint,
                        previewStyle: previewStyle,
                        badgeSymbol: badgeSymbol.isEmpty ? nil : badgeSymbol
                    )
                    onDismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 440)
        .onAppear {
            if let folder = store.entries.first(where: { $0.folder?.id == folderID })?.folder {
                name = folder.name
                useCustomTint = folder.tintColor != nil
                if let c = folder.tintColor {
                    tintColor = c.swiftUIColor
                }
                previewStyle = folder.previewStyle
                badgeSymbol = folder.badgeSymbol ?? ""
            }
        }
    }
}

@MainActor
private struct FolderInnerReorderDropDelegate: DropDelegate {
    let targetAppID: String
    let parentFolderID: UUID
    let activeSubfolderID: UUID?
    let store: GlassPadStore
    let dragCoordinator: DragCoordinator

    func dropEntered(info: DropInfo) {
        dragCoordinator.pingActivity(store: store)
        guard activeSubfolderID == nil,
              let draggedApp = dragCoordinator.draggingAppID,
              dragCoordinator.draggingFromFolderID == parentFolderID,
              draggedApp != targetAppID,
              let folder = store.entries.first(where: { $0.folder?.id == parentFolderID })?.folder,
              let fromIdx = folder.appIDs.firstIndex(of: draggedApp),
              let toIdx = folder.appIDs.firstIndex(of: targetAppID),
              dragCoordinator.shouldAllowReorder(fromIndex: fromIdx, toIndex: toIdx) else {
            return
        }
        withAnimation(.spring(duration: 0.22, bounce: 0.05)) {
            store.moveAppInFolderDuringDrag(folderID: parentFolderID, fromAppID: draggedApp, toAppID: targetAppID)
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        dragCoordinator.finishSuccessfulDrop(store: store)
        return true
    }
}

@MainActor
private struct SubfolderDropTargetDelegate: DropDelegate {
    let parentFolderID: UUID
    let subfolderID: UUID
    let store: GlassPadStore
    let dragCoordinator: DragCoordinator

    func performDrop(info: DropInfo) -> Bool {
        guard let draggedApp = dragCoordinator.draggingAppID else {
            dragCoordinator.cancelAndRollback(store: store)
            return false
        }
        store.addApp(draggedApp, toSubfolder: subfolderID, in: parentFolderID)
        dragCoordinator.finishSuccessfulDrop(store: store)
        return true
    }
}

@MainActor
private struct FolderPerimeterDropDelegate: DropDelegate {
    let parentFolderID: UUID
    let activeSubfolderID: UUID?
    let store: GlassPadStore
    let dragCoordinator: DragCoordinator
    @Binding var isTargeted: Bool

    func dropEntered(info: DropInfo) {
        dragCoordinator.pingActivity(store: store)
        isTargeted = true
    }

    func dropExited(info: DropInfo) {
        isTargeted = false
    }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted = false
        guard let draggedAppID = dragCoordinator.draggingAppID else {
            dragCoordinator.cancelAndRollback(store: store)
            return false
        }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            if let subID = activeSubfolderID {
                store.removeApp(draggedAppID, fromSubfolder: subID, in: parentFolderID, promoteToRoot: false)
            } else {
                store.removeApp(draggedAppID, fromFolder: parentFolderID)
            }
        }
        dragCoordinator.finishSuccessfulDrop(store: store)
        return true
    }
}

private struct NewSubfolderSheet: View {
    let parentFolderName: String
    let apps: [AppItem]
    let store: GlassPadStore
    @Binding var subfolderName: String
    @Binding var selectedAppIDs: Set<String>
    let onCancel: () -> Void
    let onCreate: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("New Subfolder in \"\(parentFolderName)\"")
                    .font(.headline)
                Text("Choose at least 2 apps (max 2 nesting levels).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                TextField("Subfolder Name", text: $subfolderName)
                    .textFieldStyle(.roundedBorder)
                Text(selectedAppIDs.count >= 2 ? "\(selectedAppIDs.count) selected" : "Select 2+ apps")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(selectedAppIDs.count >= 2 ? Color.accentColor : Color.secondary)
            }

            List(apps) { app in
                Toggle(
                    isOn: Binding(
                        get: { selectedAppIDs.contains(app.id) },
                        set: { checked in
                            if checked {
                                selectedAppIDs.insert(app.id)
                            } else {
                                selectedAppIDs.remove(app.id)
                            }
                        }
                    )
                ) {
                    HStack(spacing: 10) {
                        AsyncAppIconView(app: app, store: store, size: 24)
                        Text(store.displayName(for: app))
                            .lineLimit(1)
                    }
                }
            }
            .frame(height: 260)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Create Subfolder", action: onCreate)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(selectedAppIDs.count < 2)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
