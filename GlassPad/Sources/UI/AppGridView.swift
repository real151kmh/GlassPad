import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Renders Continuous Vertical Scroll (default) or Paged Horizontal launcher grids with 120Hz direct-manipulation drag & `Equatable` tiles.
struct AppGridView: View {
    let entries: [LauncherEntry]
    let searchResults: [FuzzySearchEngine.SearchResultItem]
    let isSearchActive: Bool
    let store: GlassPadStore
    let runningMonitor: RunningAppsMonitor
    let dragCoordinator: DragCoordinator
    let onLaunchApp: (AppItem, Bool) -> Void
    let onLaunchFolderAll: (AppFolder) -> Void
    let onOpenFolder: (AppFolder) -> Void
    let onOpenSmartFolder: (SmartFolder) -> Void
    let onOpenPinned: (PinnedItem) -> Void
    let onRunSettingsPane: (SystemSettingsPane) -> Void
    let onRunQuickCommand: (QuickSystemCommand) -> Void
    let onNewFolder: @MainActor () -> Void
    let onCenterWindow: @MainActor () -> Void
    let onRequestOpenSettings: @MainActor () -> Void
    let onBackgroundTap: () -> Void
    let onComputedGridMetrics: (Int, Int) -> Void
    var onComputedPageCapacity: ((Int) -> Void)? = nil

    @State private var accessibility = AccessibilityDisplayObserver.shared
    @State private var powerState = PowerStateMonitor.shared
    @State private var edgeFlipTask: Task<Void, Never>?
    @State private var activeEdgeDirection: Int?
    @State private var continuousEdgeScrollTask: Task<Void, Never>?
    @State private var activeContinuousEdgeDir: Int = 0
    @State private var fileDropTargetAppID: String?

    private var appearance: AppearanceSettings { store.preferences.appearance }
    private var effectiveReduceMotion: Bool {
        accessibility.reduceMotion || powerState.effectiveProfile.reduceAnimations
    }
    private var effectiveHapticsEnabled: Bool {
        appearance.hapticFeedbackEnabled && !powerState.effectiveProfile.disableHaptics
    }

    private var allowDragAndDrop: Bool {
        !isSearchActive
            && store.selectedFilter == .smart(.all)
            && store.preferences.sortOrder == .custom
            && !store.isEditMode
    }

    private static let eagerGridThreshold = 160
    private let gridHorizontalPadding: CGFloat = 20
    private let continuousTopPadding: CGFloat = 8
    private let pagedTopPadding: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            let cols = resolvedColumns(for: geo.size.width)
            let tileWidth = resolvedTileWidth(availableWidth: geo.size.width, columns: cols)
            let tileHeight = resolvedTileHeight()
            let baseStyle = TileStyleProps.from(
                store: store,
                tileWidth: tileWidth,
                tileHeight: tileHeight,
                reduceMotion: effectiveReduceMotion
            )
            let style = TileStyleProps(
                iconSize: baseStyle.iconSize,
                tileWidth: baseStyle.tileWidth,
                tileHeight: baseStyle.tileHeight,
                showLabels: baseStyle.showLabels,
                labelLineLimit: baseStyle.labelLineLimit,
                labelFontSize: baseStyle.labelFontSize,
                labelWeight: baseStyle.labelWeight,
                fontChoice: baseStyle.fontChoice,
                showRunningIndicators: baseStyle.showRunningIndicators,
                showNewAppBadges: baseStyle.showNewAppBadges,
                iconAppearanceMode: baseStyle.iconAppearanceMode,
                uniformSquircleIcons: baseStyle.uniformSquircleIcons,
                accentColor: baseStyle.accentColor,
                isSystemAccent: baseStyle.isSystemAccent,
                hapticFeedbackEnabled: effectiveHapticsEnabled,
                reduceMotion: effectiveReduceMotion,
                isFullscreen: baseStyle.isFullscreen
            )
            let rowSpacing = appearance.gridSpacing + 2
            let itemCount = isSearchActive ? searchResults.count : entries.count
            let estimatedFittingRows = max(
                1,
                Int((max(tileHeight, geo.size.height - 40) + rowSpacing) / max(1, tileHeight + rowSpacing))
            )
            let rowsPerPage = min(max(1, appearance.gridRows), estimatedFittingRows)
            let pageCapacity = max(1, cols * rowsPerPage)
            let totalPages = max(1, Int(ceil(Double(itemCount) / Double(pageCapacity))))
            let clampedPage = min(max(0, store.currentPage), totalPages - 1)

            Group {
                if itemCount == 0 {
                    emptyStateView
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture { onBackgroundTap() }
                        .contextMenu { canvasContextMenu }
                } else if isSearchActive {
                    searchResultsGrid(
                        columns: cols,
                        tileWidth: tileWidth,
                        tileHeight: tileHeight,
                        rowSpacing: rowSpacing,
                        viewportHeight: geo.size.height,
                        style: style
                    )
                } else if store.preferences.layoutMode == .continuous {
                    continuousGrid(
                        columns: cols,
                        tileWidth: tileWidth,
                        tileHeight: tileHeight,
                        rowSpacing: rowSpacing,
                        viewportWidth: geo.size.width,
                        viewportHeight: geo.size.height,
                        style: style
                    )
                } else {
                    pagedGrid(
                        entries: entries,
                        columns: cols,
                        tileWidth: tileWidth,
                        tileHeight: tileHeight,
                        rowSpacing: rowSpacing,
                        viewportWidth: geo.size.width,
                        style: style,
                        pageCapacity: pageCapacity,
                        currentPage: clampedPage,
                        totalPages: totalPages
                    )
                }
            }
            .onAppear {
                onComputedGridMetrics(itemCount, cols)
                onComputedPageCapacity?(pageCapacity)
            }
            .onChange(of: cols) { _, newCols in
                onComputedGridMetrics(itemCount, newCols)
            }
            .onChange(of: pageCapacity) { _, newCap in
                onComputedPageCapacity?(newCap)
            }
            .onChange(of: itemCount) { _, newCount in
                onComputedGridMetrics(newCount, cols)
            }
            .onChange(of: isSearchActive) { _, _ in
                onComputedGridMetrics(itemCount, cols)
            }
            .onChange(of: store.selectedFilter) { _, _ in
                onComputedGridMetrics(itemCount, cols)
            }
            .onChange(of: totalPages) { _, newTotal in
                if store.currentPage >= newTotal {
                    store.currentPage = max(0, newTotal - 1)
                }
            }
            .onChange(of: dragCoordinator.isDragging) { _, dragging in
                if !dragging {
                    stopAllDragEdgeTimers()
                }
            }
        }
    }

    // MARK: - Continuous Vertical Scroll Mode (Default)

    @ViewBuilder
    private func continuousGrid(
        columns: Int,
        tileWidth: CGFloat,
        tileHeight: CGFloat,
        rowSpacing: CGFloat,
        viewportWidth: CGFloat,
        viewportHeight: CGFloat,
        style: TileStyleProps
    ) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                ZStack(alignment: .topLeading) {
                    Color.clear
                        .frame(minHeight: max(0, viewportHeight - 8))
                        .contentShape(Rectangle())
                        .onTapGesture { onBackgroundTap() }
                        .contextMenu { canvasContextMenu }

                    VStack(spacing: 0) {
                        Color.clear
                            .frame(height: 1)
                            .id("grid-top-anchor")

                        Group {
                            if entries.count <= Self.eagerGridThreshold {
                                let rowCount = (entries.count + columns - 1) / columns
                                VStack(alignment: .leading, spacing: rowSpacing) {
                                    ForEach(0..<rowCount, id: \.self) { rowIndex in
                                        let rowStart = rowIndex * columns
                                        let rowEnd = min(entries.count, rowStart + columns)
                                        HStack(alignment: .top, spacing: appearance.gridSpacing) {
                                            ForEach(rowStart..<rowEnd, id: \.self) { index in
                                                let entry = entries[index]
                                                entryView(
                                                    entry,
                                                    slotIndex: index,
                                                    pageOffset: 0,
                                                    visibleSliceCount: entries.count,
                                                    columns: columns,
                                                    tileWidth: tileWidth,
                                                    tileHeight: tileHeight,
                                                    rowSpacing: rowSpacing,
                                                    topPadding: continuousTopPadding,
                                                    viewportWidth: viewportWidth,
                                                    totalPages: 1,
                                                    isPaged: false,
                                                    quickLaunchDigit: (index < 9 && entry.appID != nil) ? (index + 1) : nil,
                                                    folderBadgeName: nil,
                                                    style: style
                                                )
                                                .id(entry.id)
                                            }
                                        }
                                        .frame(height: tileHeight, alignment: .top)
                                    }
                                }
                            } else {
                                LazyVGrid(
                                    columns: Array(repeating: GridItem(.fixed(tileWidth), spacing: appearance.gridSpacing), count: columns),
                                    spacing: rowSpacing
                                ) {
                                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                                        entryView(
                                            entry,
                                            slotIndex: index,
                                            pageOffset: 0,
                                            visibleSliceCount: entries.count,
                                            columns: columns,
                                            tileWidth: tileWidth,
                                            tileHeight: tileHeight,
                                            rowSpacing: rowSpacing,
                                            topPadding: continuousTopPadding,
                                            viewportWidth: viewportWidth,
                                            totalPages: 1,
                                            isPaged: false,
                                            quickLaunchDigit: (index < 9 && entry.appID != nil) ? (index + 1) : nil,
                                            folderBadgeName: nil,
                                            style: style
                                        )
                                        .id(entry.id)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, gridHorizontalPadding)
                        .padding(.top, 10)
                        .padding(.bottom, 28)
                        .onDrop(
                            of: [.fileURL],
                            delegate: GridFileDropDelegate(
                                itemCount: entries.count,
                                columns: columns,
                                tileWidth: tileWidth,
                                tileHeight: tileHeight,
                                columnSpacing: appearance.gridSpacing,
                                rowSpacing: rowSpacing,
                                horizontalPadding: gridHorizontalPadding,
                                topPadding: 10,
                                store: store,
                                fileDropTargetAppID: $fileDropTargetAppID,
                                resolveAppAtIndex: { idx in
                                    guard idx >= 0, idx < entries.count,
                                          case .app(let appID) = entries[idx],
                                          let app = store.appsByID[appID],
                                          !app.isUnmountedVolume else {
                                        return nil
                                    }
                                    return app
                                }
                            )
                        )

                        Color.clear
                            .frame(height: 1)
                            .id("grid-bottom-anchor")
                    }
                    .coordinateSpace(name: "glasspad-grid-content")

                    FloatingDraggedTileOverlay(
                        cursor: dragCoordinator.cursor,
                        store: store,
                        runningMonitor: runningMonitor,
                        style: style
                    )
                    .allowsHitTesting(false)
                    .zIndex(1000)
                }
            }
            .scrollIndicators(.automatic)
            .onChange(of: store.selectedEntryID) { _, selectedID in
                guard let selectedID else { return }
                if effectiveReduceMotion {
                    proxy.scrollTo(selectedID, anchor: .center)
                } else {
                    withAnimation(.easeOut(duration: 0.16)) {
                        proxy.scrollTo(selectedID, anchor: .center)
                    }
                }
            }
            .onChange(of: store.scrollResetToken) { _, _ in
                proxy.scrollTo("grid-top-anchor", anchor: .top)
            }
        }
    }

    // MARK: - Search Results Grid

    @ViewBuilder
    private func searchResultsGrid(
        columns: Int,
        tileWidth: CGFloat,
        tileHeight: CGFloat,
        rowSpacing: CGFloat,
        viewportHeight: CGFloat,
        style: TileStyleProps
    ) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                ZStack(alignment: .topLeading) {
                    Color.clear
                        .frame(minHeight: max(0, viewportHeight - 8))
                        .contentShape(Rectangle())
                        .onTapGesture { onBackgroundTap() }
                        .contextMenu { canvasContextMenu }

                    LazyVGrid(
                        columns: Array(repeating: GridItem(.fixed(tileWidth), spacing: appearance.gridSpacing), count: columns),
                        spacing: rowSpacing
                    ) {
                    ForEach(Array(searchResults.enumerated()), id: \.element.id) { index, result in
                        let digit = index < 9 ? (index + 1) : nil
                        let isSelected = store.selectedEntryID == result.id

                        Group {
                            switch result {
                            case .app(let appID, let folderBreadcrumb, _):
                                if let app = store.appsByID[appID] {
                                    GridTileFactory.appTile(
                                        app: app,
                                        store: store,
                                        runningMonitor: runningMonitor,
                                        style: style,
                                        isSelected: isSelected,
                                        isFileDropTargeted: fileDropTargetAppID == app.id,
                                        quickLaunchDigit: digit,
                                        folderBadgeName: folderBreadcrumb,
                                        onLaunch: onLaunchApp
                                    )
                                    .equatable()
                                }
                            case .pinned(let pinned, _):
                                PinnedItemTileView(
                                    item: pinned,
                                    style: style,
                                    isSelected: isSelected,
                                    iconCacheService: store.iconCacheService,
                                    onOpen: onOpenPinned,
                                    onRemove: { store.removePinnedItem(id: $0) }
                                )
                                .equatable()
                            case .settingsPane(let pane, _):
                                SearchActionTileView(
                                    title: pane.title,
                                    badge: "System Settings",
                                    symbolName: pane.symbolName,
                                    tint: .blue,
                                    style: style,
                                    isSelected: isSelected,
                                    isCommandKeyHeld: store.isCommandKeyHeld,
                                    quickLaunchDigit: digit
                                ) {
                                    onRunSettingsPane(pane)
                                }
                            case .quickCommand(let cmd, _):
                                SearchActionTileView(
                                    title: cmd.title,
                                    badge: "Quick Command",
                                    symbolName: cmd.symbolName,
                                    tint: .orange,
                                    style: style,
                                    isSelected: isSelected,
                                    isCommandKeyHeld: store.isCommandKeyHeld,
                                    quickLaunchDigit: digit
                                ) {
                                    onRunQuickCommand(cmd)
                                }
                            }
                        }
                            .id(result.id)
                        }
                    }
                    .padding(.horizontal, gridHorizontalPadding)
                    .padding(.top, 10)
                    .padding(.bottom, 28)
                    .onDrop(
                        of: [.fileURL],
                        delegate: GridFileDropDelegate(
                            itemCount: searchResults.count,
                            columns: columns,
                            tileWidth: tileWidth,
                            tileHeight: tileHeight,
                            columnSpacing: appearance.gridSpacing,
                            rowSpacing: rowSpacing,
                            horizontalPadding: gridHorizontalPadding,
                            topPadding: 10,
                            store: store,
                            fileDropTargetAppID: $fileDropTargetAppID,
                            resolveAppAtIndex: { idx in
                                guard idx >= 0, idx < searchResults.count,
                                      case .app(let appID, _, _) = searchResults[idx],
                                      let app = store.appsByID[appID],
                                      !app.isUnmountedVolume else {
                                    return nil
                                }
                                return app
                            }
                        )
                    )
                }
            }
            .scrollIndicators(.automatic)
            .onChange(of: store.selectedEntryID) { _, selectedID in
                guard let selectedID else { return }
                proxy.scrollTo(selectedID, anchor: .center)
            }
        }
    }

    // MARK: - Paged Horizontal Mode (Zero Floating Side Arrows, Clean Bottom Page Dots)

    @ViewBuilder
    private func pagedGrid(
        entries: [LauncherEntry],
        columns: Int,
        tileWidth: CGFloat,
        tileHeight: CGFloat,
        rowSpacing: CGFloat,
        viewportWidth: CGFloat,
        style: TileStyleProps,
        pageCapacity: Int,
        currentPage: Int,
        totalPages: Int
    ) -> some View {
        let startIdx = currentPage * pageCapacity
        let endIdx = min(entries.count, startIdx + pageCapacity)
        let pageEntries = startIdx < endIdx ? Array(entries[startIdx..<endIdx]) : []

        VStack(spacing: 6) {
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { onBackgroundTap() }
                    .contextMenu { canvasContextMenu }

                LazyVGrid(
                    columns: Array(repeating: GridItem(.fixed(tileWidth), spacing: appearance.gridSpacing), count: columns),
                    spacing: rowSpacing
                ) {
                    ForEach(Array(pageEntries.enumerated()), id: \.element.id) { index, entry in
                        entryView(
                            entry,
                            slotIndex: index,
                            pageOffset: startIdx,
                            visibleSliceCount: pageEntries.count,
                            columns: columns,
                            tileWidth: tileWidth,
                            tileHeight: tileHeight,
                            rowSpacing: rowSpacing,
                            topPadding: pagedTopPadding,
                            viewportWidth: viewportWidth,
                            totalPages: totalPages,
                            isPaged: true,
                            quickLaunchDigit: (index < 9 && entry.appID != nil) ? (index + 1) : nil,
                            folderBadgeName: nil,
                            style: style
                        )
                    }
                }
                .padding(.horizontal, gridHorizontalPadding)
                .padding(.top, pagedTopPadding)
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .onDrop(
                    of: [.fileURL],
                    delegate: GridFileDropDelegate(
                        itemCount: pageEntries.count,
                        columns: columns,
                        tileWidth: tileWidth,
                        tileHeight: tileHeight,
                        columnSpacing: appearance.gridSpacing,
                        rowSpacing: rowSpacing,
                        horizontalPadding: gridHorizontalPadding,
                        topPadding: pagedTopPadding,
                        store: store,
                        fileDropTargetAppID: $fileDropTargetAppID,
                        resolveAppAtIndex: { idx in
                            guard idx >= 0, idx < pageEntries.count,
                                  case .app(let appID) = pageEntries[idx],
                                  let app = store.appsByID[appID],
                                  !app.isUnmountedVolume else {
                                return nil
                            }
                            return app
                        }
                    )
                )
                .id("page-\(currentPage)")
                .transition(accessibility.reduceMotion ? .identity : .opacity)

                if dragCoordinator.isDragging && totalPages > 1 {
                    HStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(activeEdgeDirection == -1 ? style.resolvedAccentColor.opacity(0.16) : Color.clear)
                            .frame(width: 28)
                        Spacer()
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(activeEdgeDirection == 1 ? style.resolvedAccentColor.opacity(0.16) : Color.clear)
                            .frame(width: 28)
                    }
                    .allowsHitTesting(false)
                }

                FloatingDraggedTileOverlay(
                    cursor: dragCoordinator.cursor,
                    store: store,
                    runningMonitor: runningMonitor,
                    style: style
                )
                .allowsHitTesting(false)
                .zIndex(1000)
            }
            .coordinateSpace(name: "glasspad-grid-content")
            .frame(minHeight: 0, maxHeight: .infinity)
            .clipped()

            if totalPages > 1 {
                pageIndicatorBar(currentPage: currentPage, totalPages: totalPages)
                    .padding(.top, 2)
                    .padding(.bottom, 10)
                    .layoutPriority(1)
            }
        }
    }

    @ViewBuilder
    private func entryView(
        _ entry: LauncherEntry,
        slotIndex: Int,
        pageOffset: Int,
        visibleSliceCount: Int,
        columns: Int,
        tileWidth: CGFloat,
        tileHeight: CGFloat,
        rowSpacing: CGFloat,
        topPadding: CGFloat,
        viewportWidth: CGFloat,
        totalPages: Int,
        isPaged: Bool,
        quickLaunchDigit: Int?,
        folderBadgeName: String?,
        style: TileStyleProps
    ) -> some View {
        let isSelected = store.selectedEntryID == entry.id
        let isBeingDragged = dragCoordinator.draggingEntryID == entry.id

        Group {
            switch entry {
            case .app(let appID):
                if let app = store.appsByID[appID] {
                    let isFolderTarget = dragCoordinator.activeIntent == .createFolder(ontoAppID: appID)
                    let isReorderTarget = dragCoordinator.activeIntent == .reorderBefore(entryID: entry.id)
                    GridTileFactory.appTile(
                        app: app,
                        store: store,
                        runningMonitor: runningMonitor,
                        style: style,
                        isSelected: isSelected,
                        isFolderDropTarget: isFolderTarget,
                        isFolderDwellReady: isFolderTarget && dragCoordinator.isFolderDwellReady,
                        isReorderTarget: isReorderTarget,
                        isFileDropTargeted: fileDropTargetAppID == appID,
                        quickLaunchDigit: quickLaunchDigit,
                        folderBadgeName: folderBadgeName,
                        onLaunch: onLaunchApp
                    )
                    .equatable()
                }
            case .folder(let folder):
                let isDropTarget = dragCoordinator.activeIntent == .addToFolder(folderID: folder.id)
                GridTileFactory.folderTile(
                    folder: folder,
                    store: store,
                    style: style,
                    isSelected: isSelected,
                    isDropTarget: isDropTarget,
                    onOpen: onOpenFolder,
                    onLaunchAll: onLaunchFolderAll
                )
                .equatable()
            case .smartFolder(let smart):
                let evaluated = store.evaluateSmartFolder(smart, runningBundleIDs: runningMonitor.runningBundleIDs)
                SmartFolderTileView(
                    smartFolder: smart,
                    evaluatedApps: evaluated,
                    style: style,
                    isSelected: isSelected,
                    iconCacheService: store.iconCacheService,
                    onOpen: onOpenSmartFolder,
                    onEditRule: { store.customizingSmartFolderID = $0 },
                    onDelete: { store.deleteSmartFolder(id: $0) }
                )
                .equatable()
            case .pinned(let pinned):
                PinnedItemTileView(
                    item: pinned,
                    style: style,
                    isSelected: isSelected,
                    iconCacheService: store.iconCacheService,
                    onOpen: onOpenPinned,
                    onRemove: { store.removePinnedItem(id: $0) }
                )
                .equatable()
            }
        }
        .opacity(isBeingDragged ? 0.0 : 1.0)
        .allowsHitTesting(!isBeingDragged)
        .highPriorityGesture(
            tileDragGesture(
                entry: entry,
                slotIndex: slotIndex,
                pageOffset: pageOffset,
                visibleSliceCount: visibleSliceCount,
                columns: columns,
                tileWidth: tileWidth,
                tileHeight: tileHeight,
                rowSpacing: rowSpacing,
                topPadding: topPadding,
                viewportWidth: viewportWidth,
                totalPages: totalPages,
                isPaged: isPaged
            ),
            including: allowDragAndDrop ? .all : .subviews
        )
    }

    // MARK: - 120Hz Direct-Manipulation DragGesture

    private func tileDragGesture(
        entry: LauncherEntry,
        slotIndex: Int,
        pageOffset: Int,
        visibleSliceCount: Int,
        columns: Int,
        tileWidth: CGFloat,
        tileHeight: CGFloat,
        rowSpacing: CGFloat,
        topPadding: CGFloat,
        viewportWidth: CGFloat,
        totalPages: Int,
        isPaged: Bool
    ) -> some Gesture {
        DragGesture(minimumDistance: 7, coordinateSpace: .named("glasspad-grid-content"))
            .onChanged { value in
                if !dragCoordinator.isDragging || dragCoordinator.draggingEntryID != entry.id {
                    dragCoordinator.beginRootDrag(entry: entry, store: store)
                    let origin = GridSlotMath.slotOrigin(
                        index: slotIndex,
                        columns: columns,
                        tileWidth: tileWidth,
                        tileHeight: tileHeight,
                        columnSpacing: appearance.gridSpacing,
                        rowSpacing: rowSpacing,
                        horizontalPadding: gridHorizontalPadding,
                        topPadding: topPadding
                    )
                    let center = CGPoint(x: origin.x + tileWidth / 2, y: origin.y + tileHeight / 2)
                    dragCoordinator.cursor.grabOffset = CGSize(
                        width: max(-tileWidth * 0.4, min(tileWidth * 0.4, center.x - value.startLocation.x)),
                        height: max(-tileHeight * 0.4, min(tileHeight * 0.4, center.y - value.startLocation.y))
                    )
                    dragCoordinator.cursor.tileSize = CGSize(width: tileWidth, height: tileHeight)
                    dragCoordinator.cursor.draggedEntry = entry
                    dragCoordinator.cursor.position = value.location
                    dragCoordinator.cursor.isActive = true
                    HapticFeedback.perform(.alignment, enabled: effectiveHapticsEnabled)
                } else {
                    dragCoordinator.cursor.position = value.location
                    dragCoordinator.pingActivity(store: store)
                }

                if isPaged {
                    updatePagedEdgeFlip(cursorX: value.location.x, viewportWidth: viewportWidth, totalPages: totalPages)
                } else {
                    updateContinuousEdgeScroll()
                }

                let localCount = isPaged ? visibleSliceCount : entries.count
                guard let hit = GridSlotMath.hitTest(
                    point: value.location,
                    itemCount: localCount,
                    columns: columns,
                    tileWidth: tileWidth,
                    tileHeight: tileHeight,
                    columnSpacing: appearance.gridSpacing,
                    rowSpacing: rowSpacing,
                    horizontalPadding: gridHorizontalPadding,
                    topPadding: topPadding
                ) else {
                    return
                }

                let targetGlobalIndex = min(max(0, pageOffset + hit.index), max(0, entries.count - 1))
                guard targetGlobalIndex < entries.count else { return }
                let targetEntry = entries[targetGlobalIndex]
                guard targetEntry.id != entry.id else {
                    dragCoordinator.clearFolderDwell()
                    dragCoordinator.setActiveIntent(nil)
                    return
                }

                if dragCoordinator.draggingAppID != nil {
                    switch targetEntry {
                    case .folder(let folder) where hit.isFolderDropZone:
                        dragCoordinator.clearFolderDwell()
                        dragCoordinator.setActiveIntent(.addToFolder(folderID: folder.id))
                        return
                    case .app(let targetAppID) where hit.isCenterFolderZone:
                        let hapticEnabled = effectiveHapticsEnabled
                        dragCoordinator.beginFolderDwell(ontoAppID: targetAppID) {
                            HapticFeedback.perform(.levelChange, enabled: hapticEnabled)
                        }
                        return
                    default:
                        dragCoordinator.clearFolderDwell()
                    }
                }

                dragCoordinator.setActiveIntent(nil)
                if let currentIndex = entries.firstIndex(where: { $0.id == entry.id }),
                   dragCoordinator.shouldAllowReorder(fromIndex: currentIndex, toIndex: targetGlobalIndex) {
                    if effectiveReduceMotion {
                        store.moveEntryDuringDrag(fromID: entry.id, toIndex: targetGlobalIndex)
                    } else {
                        withAnimation(.spring(duration: 0.20, bounce: 0.0)) {
                            store.moveEntryDuringDrag(fromID: entry.id, toIndex: targetGlobalIndex)
                        }
                    }
                }
            }
            .onEnded { _ in
                stopAllDragEdgeTimers()
                guard dragCoordinator.isDragging, dragCoordinator.draggingEntryID == entry.id else {
                    dragCoordinator.clear()
                    return
                }

                if let draggedAppID = dragCoordinator.draggingAppID {
                    switch dragCoordinator.activeIntent {
                    case .addToFolder(let folderID):
                        withAnimation(.easeOut(duration: 0.16)) {
                            store.addApp(draggedAppID, toFolder: folderID)
                        }
                    case .createFolder(let targetAppID) where dragCoordinator.isFolderDwellReady:
                        withAnimation(.easeOut(duration: 0.18)) {
                            _ = store.createFolder(draggingAppID: draggedAppID, ontoAppID: targetAppID)
                        }
                        HapticFeedback.perform(.levelChange, enabled: effectiveHapticsEnabled)
                    default:
                        break
                    }
                }

                dragCoordinator.finishSuccessfulDrop(store: store)
            }
    }

    private func updatePagedEdgeFlip(cursorX: CGFloat, viewportWidth: CGFloat, totalPages: Int) {
        guard totalPages > 1 else { return }
        let edgeThreshold: CGFloat = 34
        let dir: Int?
        if cursorX <= edgeThreshold && store.currentPage > 0 {
            dir = -1
        } else if cursorX >= viewportWidth - edgeThreshold && store.currentPage < totalPages - 1 {
            dir = 1
        } else {
            dir = nil
        }

        guard dir != activeEdgeDirection else { return }
        activeEdgeDirection = dir
        edgeFlipTask?.cancel()
        edgeFlipTask = nil

        guard let dir else { return }
        edgeFlipTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(380))
            guard !Task.isCancelled, dragCoordinator.isDragging else { return }
            let next = min(max(0, store.currentPage + dir), totalPages - 1)
            if next != store.currentPage {
                withAnimation(.easeOut(duration: 0.18)) {
                    store.currentPage = next
                }
            }
        }
    }

    private func updateContinuousEdgeScroll() {
        guard let keyWindow = NSApp.keyWindow,
              let scrollView = findMainVerticalScrollView(in: keyWindow.contentView) else {
            return
        }
        let mouseInWindow = keyWindow.mouseLocationOutsideOfEventStream
        let pointInScroll = scrollView.convert(mouseInWindow, from: nil)
        let zone: CGFloat = 44
        let dir: Int
        if pointInScroll.y < zone {
            dir = 1 // AppKit view coords are bottom-up unless flipped; bottom edge scrolls down
        } else if pointInScroll.y > scrollView.bounds.height - zone {
            dir = -1
        } else {
            dir = 0
        }

        let flippedDir = scrollView.isFlipped ? -dir : dir
        guard flippedDir != activeContinuousEdgeDir else { return }
        activeContinuousEdgeDir = flippedDir
        continuousEdgeScrollTask?.cancel()
        continuousEdgeScrollTask = nil

        guard flippedDir != 0 else { return }
        continuousEdgeScrollTask = Task { @MainActor in
            while !Task.isCancelled && dragCoordinator.isDragging {
                guard let currentWindow = NSApp.keyWindow,
                      let sv = findMainVerticalScrollView(in: currentWindow.contentView),
                      let docView = sv.documentView else {
                    break
                }
                let clipBounds = sv.contentView.bounds
                let maxY = max(0, docView.bounds.height - clipBounds.height)
                let delta: CGFloat = CGFloat(flippedDir) * 8.0
                let nextY = min(max(0, clipBounds.origin.y + delta), maxY)
                if abs(nextY - clipBounds.origin.y) > 0.25 {
                    sv.contentView.setBoundsOrigin(NSPoint(x: clipBounds.origin.x, y: nextY))
                    sv.reflectScrolledClipView(sv.contentView)
                }
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }

    private func findMainVerticalScrollView(in root: NSView?) -> NSScrollView? {
        guard let root else { return nil }
        if let sv = root as? NSScrollView, sv.hasVerticalScroller || (sv.documentView?.bounds.height ?? 0) > sv.bounds.height + 4 {
            return sv
        }
        for sub in root.subviews {
            if let found = findMainVerticalScrollView(in: sub) {
                return found
            }
        }
        return nil
    }

    private func stopAllDragEdgeTimers() {
        edgeFlipTask?.cancel()
        edgeFlipTask = nil
        activeEdgeDirection = nil
        continuousEdgeScrollTask?.cancel()
        continuousEdgeScrollTask = nil
        activeContinuousEdgeDir = 0
    }

    private func pageIndicatorBar(currentPage: Int, totalPages: Int) -> some View {
        HStack(spacing: 7) {
            ForEach(0..<totalPages, id: \.self) { index in
                Button {
                    if accessibility.reduceMotion {
                        store.currentPage = index
                    } else {
                        withAnimation(.easeOut(duration: 0.18)) {
                            store.currentPage = index
                        }
                    }
                } label: {
                    Capsule()
                        .fill(index == currentPage ? Color.primary.opacity(0.88) : Color.primary.opacity(0.24))
                        .frame(width: index == currentPage ? 16 : 6, height: 6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Page \(index + 1) of \(totalPages)")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.06), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5))
    }

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Image(systemName: store.searchQuery.isEmpty ? "square.grid.2x2" : "magnifyingglass")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text(store.searchQuery.isEmpty ? "No Apps in This View" : "No Matching Results")
                .font(.title3.weight(.semibold))
            Text(
                store.searchQuery.isEmpty
                    ? "Try selecting another category, Space, or unhiding apps in Settings."
                    : "Check your spelling, adjust filters (run:, cat:, arch:, web:), or press Esc to clear."
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 380)
        }
    }

    private var canvasContextMenu: some View {
        LauncherCanvasContextMenu(
            store: store,
            onNewFolder: onNewFolder,
            onCenterWindow: onCenterWindow,
            onOpenSettings: onRequestOpenSettings
        )
    }

    private func resolvedColumns(for width: CGFloat) -> Int {
        let usableWidth = max(320, width - gridHorizontalPadding * 2)
        let minTileSlot = max(92, appearance.iconSize + 22 + appearance.gridSpacing)
        let autoFit = min(max(Int(usableWidth / minTileSlot), 4), 10)
        let preferredColumns = store.effectiveColumns(forDisplayKey: store.activeDisplayKey)
        if preferredColumns > 0 {
            if store.preferences.presentationMode == .fullscreen && width >= 1200 {
                return min(max(preferredColumns, min(8, autoFit)), 10)
            }
            return min(max(preferredColumns, 4), 10)
        }
        return autoFit
    }

    private func resolvedTileWidth(availableWidth: CGFloat, columns: Int) -> CGFloat {
        let usable = max(320, availableWidth - gridHorizontalPadding * 2 - CGFloat(max(0, columns - 1)) * appearance.gridSpacing)
        return max(84, usable / CGFloat(max(1, columns)))
    }

    private func resolvedTileHeight() -> CGFloat {
        let labelHeight: CGFloat = appearance.showLabels
            ? CGFloat(appearance.labelLineLimit) * (appearance.labelFontSize + 4) + 2
            : 0
        let indicatorHeight: CGFloat = appearance.showRunningIndicators ? 8 : 0
        return appearance.iconSize + 14 + labelHeight + indicatorHeight
    }
}

// MARK: - 120Hz Floating Drag Preview Overlay

/// Observes `DragCursorState` exclusively so moving a dragged icon across the grid renders only this single layer at 120Hz.
private struct FloatingDraggedTileOverlay: View {
    let cursor: DragCursorState
    let store: GlassPadStore
    let runningMonitor: RunningAppsMonitor
    let style: TileStyleProps

    var body: some View {
        if cursor.isActive, let entry = cursor.draggedEntry {
            let x = cursor.position.x + cursor.grabOffset.width - cursor.tileSize.width / 2.0
            let y = cursor.position.y + cursor.grabOffset.height - cursor.tileSize.height / 2.0

            previewContent(for: entry)
                .scaleEffect(1.08)
                .shadow(color: .black.opacity(0.32), radius: 14, y: 8)
                .offset(x: x, y: y)
        }
    }

    @ViewBuilder
    private func previewContent(for entry: LauncherEntry) -> some View {
        switch entry {
        case .app(let appID):
            if let app = store.appsByID[appID] {
                GridTileFactory.appTile(
                    app: app,
                    store: store,
                    runningMonitor: runningMonitor,
                    style: style,
                    isSelected: false,
                    useInternalContextMenu: false,
                    onLaunch: { _, _ in }
                )
            }
        case .folder(let folder):
            GridTileFactory.folderTile(
                folder: folder,
                store: store,
                style: style,
                isSelected: false,
                isDropTarget: false,
                onOpen: { _ in },
                onLaunchAll: { _ in }
            )
        case .smartFolder(let smart):
            SmartFolderTileView(
                smartFolder: smart,
                evaluatedApps: store.evaluateSmartFolder(smart, runningBundleIDs: runningMonitor.runningBundleIDs),
                style: style,
                isSelected: false,
                iconCacheService: store.iconCacheService,
                onOpen: { _ in },
                onEditRule: { _ in },
                onDelete: { _ in }
            )
        case .pinned(let pinned):
            PinnedItemTileView(
                item: pinned,
                style: style,
                isSelected: false,
                iconCacheService: store.iconCacheService,
                onOpen: { _ in },
                onRemove: { _ in }
            )
        }
    }
}

// MARK: - Search Action Tile (System Settings & Quick Commands)

private struct SearchActionTileView: View {
    let title: String
    let badge: String
    let symbolName: String
    let tint: Color
    let style: TileStyleProps
    let isSelected: Bool
    let isCommandKeyHeld: Bool
    let quickLaunchDigit: Int?
    let onTrigger: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    private var iconSize: CGFloat { style.iconSize }
    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        VStack(spacing: 3) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: iconSize * 0.21, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.68), tint.opacity(0.46)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: iconSize * 0.84, height: iconSize * 0.84)
                    .overlay(
                        RoundedRectangle(cornerRadius: iconSize * 0.21, style: .continuous)
                            .strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
                    )
                    .overlay(
                        Image(systemName: symbolName)
                            .font(.system(size: iconSize * 0.34, weight: .semibold))
                            .foregroundStyle(.white)
                    )
                    .frame(width: iconSize, height: iconSize)
                    .scaleEffect(isHovering ? 1.03 : 1.0)

                if isCommandKeyHeld, let digit = quickLaunchDigit {
                    Text("⌘\(digit)")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.75), in: Capsule())
                        .offset(x: 2, y: -2)
                }
            }
            .frame(width: iconSize + 12, height: iconSize + 8)
            .background {
                if isSelected || isHovering {
                    let fill = isSelected
                        ? (isDark ? Color.white.opacity(0.13) : Color.black.opacity(0.09))
                        : (isDark ? Color.white.opacity(0.075) : Color.black.opacity(0.055))
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(fill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(
                                    isSelected ? style.resolvedAccentColor.opacity(0.55) : Color.white.opacity(0.09),
                                    lineWidth: 0.5
                                )
                        )
                }
            }

            if style.showLabels {
                VStack(spacing: 2) {
                    Text(title)
                        .font(style.fontChoice.font(size: style.labelFontSize, weight: style.labelWeight))
                        .lineLimit(style.labelLineLimit)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: max(92, max(style.tileWidth - 8, iconSize + 24)))
                    Text(badge)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(tint.opacity(0.14), in: Capsule())
                }
            }

            if style.showRunningIndicators {
                Color.clear
                    .frame(width: 4, height: 4)
                    .padding(.top, 2)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 4)
        .frame(width: style.tileWidth > 0 ? style.tileWidth : nil, height: style.tileHeight > 0 ? style.tileHeight : nil, alignment: .top)
        .contentShape(Rectangle())
        .onHover { hovering in
            if style.reduceMotion {
                isHovering = hovering
            } else {
                withAnimation(.easeOut(duration: 0.14)) {
                    isHovering = hovering
                }
            }
        }
        .onTapGesture { onTrigger() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(badge)")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Finder File Drop-to-Open Helpers

@MainActor
private func handleDroppedFileProviders(_ providers: [NSItemProvider], targetApp: AppItem, store: GlassPadStore) {
    let typeID = UTType.fileURL.identifier
    for provider in providers where provider.hasItemConformingToTypeIdentifier(typeID) {
        provider.loadItem(forTypeIdentifier: typeID, options: nil) { item, _ in
            let url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else if let directURL = item as? URL {
                url = directURL
            } else if let nsString = item as? NSString {
                url = URL(string: nsString as String)
            } else {
                url = nil
            }
            guard let resolvedURL = url, resolvedURL.isFileURL else { return }
            let cleanURL = resolvedURL.standardizedFileURL
            Task { @MainActor in
                store.recordDroppedFiles([cleanURL], forAppID: targetApp.id)
                AppLauncherService.openFiles([cleanURL], withApp: targetApp) { _ in }
            }
        }
    }
}

@MainActor
private struct GridFileDropDelegate: DropDelegate {
    let itemCount: Int
    let columns: Int
    let tileWidth: CGFloat
    let tileHeight: CGFloat
    let columnSpacing: CGFloat
    let rowSpacing: CGFloat
    let horizontalPadding: CGFloat
    let topPadding: CGFloat
    let store: GlassPadStore
    @Binding var fileDropTargetAppID: String?
    let resolveAppAtIndex: (Int) -> AppItem?

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.fileURL])
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        if let hit = GridSlotMath.hitTest(
            point: info.location,
            itemCount: itemCount,
            columns: columns,
            tileWidth: tileWidth,
            tileHeight: tileHeight,
            columnSpacing: columnSpacing,
            rowSpacing: rowSpacing,
            horizontalPadding: horizontalPadding,
            topPadding: topPadding
        ), let app = resolveAppAtIndex(hit.index) {
            if fileDropTargetAppID != app.id {
                fileDropTargetAppID = app.id
            }
            return DropProposal(operation: .copy)
        }
        if fileDropTargetAppID != nil {
            fileDropTargetAppID = nil
        }
        return DropProposal(operation: .forbidden)
    }

    func dropExited(info: DropInfo) {
        if fileDropTargetAppID != nil {
            fileDropTargetAppID = nil
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        defer { fileDropTargetAppID = nil }
        let providers = info.itemProviders(for: [.fileURL])
        guard !providers.isEmpty,
              let hit = GridSlotMath.hitTest(
                point: info.location,
                itemCount: itemCount,
                columns: columns,
                tileWidth: tileWidth,
                tileHeight: tileHeight,
                columnSpacing: columnSpacing,
                rowSpacing: rowSpacing,
                horizontalPadding: horizontalPadding,
                topPadding: topPadding
              ),
              let app = resolveAppAtIndex(hit.index) else {
            return false
        }
        handleDroppedFileProviders(providers, targetApp: app, store: store)
        return true
    }
}
