import AppKit
import SwiftUI

/// Root GlassPad launcher view coordinating the grid/list content, calm chrome, overlays, sheets, and keyboard navigation.
struct LauncherRootView: View {
    @Bindable var store: GlassPadStore
    let runningMonitor: RunningAppsMonitor
    let loginItemManager: LoginItemManager
    let onRequestClose: @MainActor (Bool) -> Void
    let onRequestOpenSettings: @MainActor () -> Void
    let onRequestCenterWindow: @MainActor () -> Void
    var onWindowDragBegan: (@MainActor () -> Void)? = nil
    var onWindowDragMoved: (@MainActor (NSPoint, NSPoint) -> Void)? = nil
    var onWindowDragEnded: (@MainActor (NSPoint, NSPoint) -> Void)? = nil
    let onComputedGridMetrics: @MainActor (Int, Int) -> Void
    let onInstallKeyRouter: @MainActor (
        @escaping (LauncherKeyAction) -> Bool,
        @escaping (Int) -> Void,
        @escaping () -> Bool,
        @escaping () -> NSRect?
    ) -> Void

    @State private var dragCoordinator = DragCoordinator()
    @State private var computedColumns = 7
    @State private var computedPageCapacity = 21
    @State private var isEditingFolderTitle = false
    @State private var categoryBarWindowRect: NSRect?
    @State private var pendingLaunchAllFolder: AppFolder?
    @State private var pendingTrashError: String?
    @State private var accessibility = AccessibilityDisplayObserver.shared
    @State private var powerState = PowerStateMonitor.shared
    @FocusState private var isSearchFocused: Bool

    private var appearance: AppearanceSettings { store.preferences.appearance }
    private var accentColor: Color { appearance.accentMode.resolvedColor }
    private var effectiveReduceMotion: Bool {
        accessibility.reduceMotion || powerState.effectiveProfile.reduceAnimations
    }
    private var effectiveHapticsEnabled: Bool {
        appearance.hapticFeedbackEnabled && !powerState.effectiveProfile.disableHaptics
    }

    private var isSearchActive: Bool {
        !store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var searchResults: [FuzzySearchEngine.SearchResultItem] {
        isSearchActive ? store.unifiedSearchResults(runningBundleIDs: runningMonitor.runningBundleIDs) : []
    }

    private var filteredEntries: [LauncherEntry] {
        store.filteredEntries(runningBundleIDs: runningMonitor.runningBundleIDs)
    }

    private var activeFullscreenTopInset: CGFloat {
        guard store.preferences.presentationMode == .fullscreen else { return 0 }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        return max(26, (screen?.safeAreaInsets.top ?? 0) + 18)
    }

    private var horizontalPadding: CGFloat {
        store.preferences.presentationMode == .fullscreen ? 42 : 24
    }

    var body: some View {
        let currentEntries = filteredEntries
        let currentResults = searchResults

        ZStack {
            if store.preferences.presentationMode == .floating
                && store.openFolder == nil
                && store.openSmartFolder == nil {
                VStack(spacing: 0) {
                    WindowDragHandle(
                        onDoubleClick: onRequestCenterWindow,
                        onDragBegan: onWindowDragBegan,
                        onDragMoved: onWindowDragMoved,
                        onDragEnded: onWindowDragEnded
                    )
                    .frame(height: 68)

                    Spacer(minLength: 0)
                }
            }

            VStack(spacing: 10) {
                LauncherHeaderView(
                    store: store,
                    isSearchFocused: $isSearchFocused,
                    onRequestOpenSettings: onRequestOpenSettings,
                    onNewFolder: createNewFolderAction,
                    onCenterWindow: onRequestCenterWindow
                )
                .padding(.top, store.preferences.presentationMode == .fullscreen ? activeFullscreenTopInset : 18)
                .padding(.horizontal, horizontalPadding)

                if appearance.showCategoryBar && !isSearchActive {
                    LauncherCategoryBarView(
                        store: store,
                        runningBundleIDs: runningMonitor.runningBundleIDs
                    ) { rect in
                        categoryBarWindowRect = rect
                    }
                    .padding(.horizontal, horizontalPadding)
                }

                if appearance.showFavoritesShelf && appearance.favoritesShelfPosition == .top && !isSearchActive {
                    LauncherFavoritesShelfView(store: store, onLaunchApp: launchApp)
                        .padding(.horizontal, horizontalPadding)
                }

                if store.preferences.viewDisplayStyle == .list {
                    ListModeGridView(
                        entries: currentEntries,
                        searchResults: currentResults,
                        isSearchActive: isSearchActive,
                        store: store,
                        runningMonitor: runningMonitor,
                        onLaunchApp: launchApp,
                        onOpenFolder: { folder in
                            store.openSubfolderID = nil
                            store.openFolderID = folder.id
                        },
                        onOpenSmartFolder: { smart in
                            store.openSmartFolderID = smart.id
                        },
                        onOpenPinned: openPinnedItem,
                        onRunSettingsPane: openSettingsPane,
                        onRunQuickCommand: runQuickCommand,
                        onNewFolder: createNewFolderAction,
                        onCenterWindow: onRequestCenterWindow,
                        onRequestOpenSettings: onRequestOpenSettings
                    )
                    .onAppear {
                        computedColumns = 1
                        onComputedGridMetrics(isSearchActive ? currentResults.count : currentEntries.count, 1)
                    }
                    .onChange(of: store.searchQuery) { _, _ in
                        onComputedGridMetrics(isSearchActive ? currentResults.count : currentEntries.count, 1)
                    }
                    .onChange(of: store.selectedFilter) { _, _ in
                        onComputedGridMetrics(isSearchActive ? currentResults.count : currentEntries.count, 1)
                    }
                } else {
                    AppGridView(
                        entries: currentEntries,
                        searchResults: currentResults,
                        isSearchActive: isSearchActive,
                        store: store,
                        runningMonitor: runningMonitor,
                        dragCoordinator: dragCoordinator,
                        onLaunchApp: launchApp,
                        onLaunchFolderAll: requestLaunchAll,
                        onOpenFolder: { folder in
                            store.openSubfolderID = nil
                            store.openFolderID = folder.id
                        },
                        onOpenSmartFolder: { smart in
                            store.openSmartFolderID = smart.id
                        },
                        onOpenPinned: openPinnedItem,
                        onRunSettingsPane: openSettingsPane,
                        onRunQuickCommand: runQuickCommand,
                        onNewFolder: createNewFolderAction,
                        onCenterWindow: onRequestCenterWindow,
                        onRequestOpenSettings: onRequestOpenSettings,
                        onBackgroundTap: {
                            if store.preferences.presentationMode == .fullscreen
                                && store.openFolderID == nil
                                && store.openSmartFolderID == nil
                                && !store.isEditMode {
                                onRequestClose(true)
                            }
                        },
                        onComputedGridMetrics: { itemCount, cols in
                            computedColumns = cols
                            onComputedGridMetrics(itemCount, cols)
                        },
                        onComputedPageCapacity: { pageCap in
                            computedPageCapacity = max(1, pageCap)
                        }
                    )
                }

                if appearance.showFavoritesShelf && appearance.favoritesShelfPosition == .bottom && !isSearchActive {
                    LauncherFavoritesShelfView(store: store, onLaunchApp: launchApp)
                        .padding(.horizontal, horizontalPadding)
                }

                if store.isEditMode {
                    LauncherMultiSelectBarView(store: store)
                        .padding(.horizontal, horizontalPadding)
                }
            }
            .padding(.bottom, store.preferences.presentationMode == .fullscreen ? 16 : 12)
            .overlay {
                if store.preferences.presentationMode == .floating
                    && store.openFolder == nil
                    && store.openSmartFolder == nil
                    && !dragCoordinator.isDragging {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            WindowDragHandle(
                                onDoubleClick: onRequestCenterWindow,
                                onDragBegan: onWindowDragBegan,
                                onDragMoved: onWindowDragMoved,
                                onDragEnded: onWindowDragEnded
                            )
                            .frame(width: 16)

                            Spacer(minLength: 0)

                            WindowDragHandle(
                                onDoubleClick: onRequestCenterWindow,
                                onDragBegan: onWindowDragBegan,
                                onDragMoved: onWindowDragMoved,
                                onDragEnded: onWindowDragEnded
                            )
                            .frame(width: 16)
                        }
                        .padding(.top, 68)

                        WindowDragHandle(
                            onDoubleClick: onRequestCenterWindow,
                            onDragBegan: onWindowDragBegan,
                            onDragMoved: onWindowDragMoved,
                            onDragEnded: onWindowDragEnded
                        )
                        .frame(height: 12)
                    }
                }
            }

            if store.openFolder != nil || store.openSmartFolder != nil {
                Color.black.opacity(0.30)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            if let folder = store.openFolder {
                FolderOverlayView(
                    folder: folder,
                    store: store,
                    runningMonitor: runningMonitor,
                    dragCoordinator: dragCoordinator,
                    isEditingTitle: $isEditingFolderTitle,
                    onLaunchApp: launchApp,
                    onLaunchAll: requestLaunchAll,
                    onClose: {
                        store.openSubfolderID = nil
                        store.openFolderID = nil
                        focusSearchIfAppropriate()
                    }
                )
                .transition(effectiveReduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.97)))
            }

            if let smart = store.openSmartFolder {
                SmartFolderOverlayView(
                    smartFolder: smart,
                    evaluatedApps: store.evaluateSmartFolder(smart, runningBundleIDs: runningMonitor.runningBundleIDs),
                    store: store,
                    runningMonitor: runningMonitor,
                    dragCoordinator: dragCoordinator,
                    onLaunchApp: launchApp,
                    onClose: {
                        store.openSmartFolderID = nil
                        focusSearchIfAppropriate()
                    }
                )
                .transition(effectiveReduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.97)))
            }

            if let toastMessage = store.undoToastMessage ?? store.zoomToastText {
                VStack {
                    Spacer()
                    Text(toastMessage)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .chromeCapsuleSurface(
                            in: Capsule(),
                            appearance: appearance,
                            enableNestedGlass: store.preferences.enableNestedControlGlass,
                            tintMultiplier: 0.6
                        )
                        .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
                        .padding(.bottom, 22)
                }
                .allowsHitTesting(false)
                .transition(effectiveReduceMotion ? .identity : .opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(accentColor)
        .sheet(item: $store.inspectingApp) { app in
            PackageInfoSheet(
                app: app,
                store: store,
                isRunning: runningMonitor.isRunning(bundleID: app.bundleIdentifier),
                onLaunch: launchApp,
                onCustomize: { target in store.customizingApp = target },
                onDismiss: { store.inspectingApp = nil }
            )
        }
        .sheet(item: $store.customizingApp) { app in
            CustomizeAppSheet(app: app, store: store) {
                store.customizingApp = nil
            }
        }
        .sheet(
            isPresented: Binding(
                get: { store.customizingFolderID != nil },
                set: { if !$0 { store.customizingFolderID = nil } }
            )
        ) {
            if let folderID = store.customizingFolderID {
                FolderCustomizationSheet(folderID: folderID, store: store) {
                    store.customizingFolderID = nil
                }
            }
        }
        .sheet(
            isPresented: Binding(
                get: { store.customizingSmartFolderID != nil },
                set: { if !$0 { store.customizingSmartFolderID = nil } }
            )
        ) {
            if let smartID = store.customizingSmartFolderID,
               let smart = store.entries.compactMap(\.smartFolder).first(where: { $0.id == smartID }) {
                SmartFolderEditorSheet(existingFolder: smart, store: store) {
                    store.customizingSmartFolderID = nil
                }
            }
        }
        .sheet(isPresented: $store.showSmartFolderSheet) {
            SmartFolderEditorSheet(store: store) {
                store.showSmartFolderSheet = false
            }
        }
        .sheet(isPresented: $store.showPinItemSheet) {
            PinItemSheet(store: store) {
                store.showPinItemSheet = false
            }
        }
        .sheet(isPresented: $store.showWhatsNewSheet) {
            WhatsNewSheet {
                store.markWhatsNewSeen()
            }
        }
        .sheet(item: $store.quickActionsApp) { app in
            QuickActionsPopover(
                app: app,
                store: store,
                runningMonitor: runningMonitor,
                onLaunch: launchApp,
                onInspect: { target in
                    store.quickActionsApp = nil
                    store.inspectingApp = target
                },
                onDismiss: { store.quickActionsApp = nil }
            )
        }
        .alert("Launch All \(pendingLaunchAllFolder?.appIDs.count ?? 0) Apps?", isPresented: Binding(
            get: { pendingLaunchAllFolder != nil },
            set: { if !$0 { pendingLaunchAllFolder = nil } }
        )) {
            Button("Cancel", role: .cancel) { pendingLaunchAllFolder = nil }
            Button("Launch All") {
                if let folder = pendingLaunchAllFolder {
                    executeLaunchAll(folder)
                }
                pendingLaunchAllFolder = nil
            }
        } message: {
            Text("This folder contains more than 6 apps. Launch them all simultaneously?")
        }
        .sheet(item: $store.pendingTrashApp) { app in
            UninstallAppSheet(
                app: app,
                store: store,
                runningMonitor: runningMonitor,
                onDismiss: {
                    store.pendingTrashApp = nil
                },
                onError: { err in
                    pendingTrashError = err
                }
            )
        }
        .alert("Empty Trash?", isPresented: $store.showEmptyTrashConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Empty Trash", role: .destructive) {
                AppLauncherService.executeQuickCommand(.emptyTrash)
            }
        } message: {
            Text("Permanently remove all items in your Trash? This cannot be undone.")
        }
        .alert("Action Failed", isPresented: Binding(
            get: { pendingTrashError != nil },
            set: { if !$0 { pendingTrashError = nil } }
        )) {
            Button("OK", role: .cancel) { pendingTrashError = nil }
        } message: {
            Text(pendingTrashError ?? "")
        }
        .onAppear {
            installRouters()
            focusSearchIfAppropriate()
        }
        .background(
            LauncherVisibilityBridge(
                store: store,
                onBecameVisible: {
                    focusSearchIfAppropriate()
                    if isSearchActive && store.selectedEntryID == nil {
                        store.selectedEntryID = currentResults.first?.id
                    } else if !isSearchActive {
                        store.selectedEntryID = nil
                    }
                },
                onBecameHidden: {
                    dragCoordinator.clear()
                    isEditingFolderTitle = false
                    store.quickActionsApp = nil
                }
            )
        )
        .onChange(of: store.searchQuery) { _, _ in
            store.selectedEntryID = isSearchActive ? searchResults.first?.id : nil
        }
    }

    // MARK: - Actions & Keyboard Routing

    private func createNewFolderAction() {
        if store.isEditMode && store.selectedAppIDs.count >= 2 {
            _ = store.createFolderFromSelectedApps()
            return
        }
        if let selectedID = store.selectedEntryID, selectedID.hasPrefix("app:") {
            let appID = String(selectedID.dropFirst(4))
            let catName = store.appsByID[appID]?.category.displayName ?? "New Folder"
            _ = store.createNewFolder(name: catName, appIDs: [appID])
        } else {
            store.isPickingAppsForNewFolder = true
            store.isEditMode = true
        }
    }

    private func launchApp(_ app: AppItem, newInstance: Bool) {
        HapticFeedback.perform(.generic, enabled: effectiveHapticsEnabled)
        if isSearchActive {
            store.recordSearchQuery(store.searchQuery)
        }
        store.launchPulseAppID = app.id
        store.recordLaunch(appID: app.id)

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(110))
            if store.launchPulseAppID == app.id {
                store.launchPulseAppID = nil
            }
            if store.preferences.autoDismissOnLaunch {
                store.openSubfolderID = nil
                store.openFolderID = nil
                store.openSmartFolderID = nil
                onRequestClose(false)
            }
            AppLauncherService.launch(app: app, newInstance: newInstance) { _ in }
        }
    }

    private func openPinnedItem(_ item: PinnedItem) {
        HapticFeedback.perform(.generic, enabled: effectiveHapticsEnabled)
        if isSearchActive {
            store.recordSearchQuery(store.searchQuery)
        }
        if store.preferences.autoDismissOnLaunch {
            store.openSubfolderID = nil
            store.openFolderID = nil
            store.openSmartFolderID = nil
            onRequestClose(false)
        }
        AppLauncherService.openPinnedItem(item)
    }

    private func requestLaunchAll(_ folder: AppFolder) {
        let apps = store.visibleApps(for: folder)
        guard !apps.isEmpty else { return }
        if apps.count > 6 {
            pendingLaunchAllFolder = folder
        } else {
            executeLaunchAll(folder)
        }
    }

    private func executeLaunchAll(_ folder: AppFolder) {
        let apps = store.visibleApps(for: folder)
        for app in apps {
            store.recordLaunch(appID: app.id)
        }
        if store.preferences.autoDismissOnLaunch {
            store.openSubfolderID = nil
            store.openFolderID = nil
            onRequestClose(false)
        }
        AppLauncherService.launchAll(apps: apps)
    }

    private func openSettingsPane(_ pane: SystemSettingsPane) {
        HapticFeedback.perform(.generic, enabled: effectiveHapticsEnabled)
        if isSearchActive {
            store.recordSearchQuery(store.searchQuery)
        }
        if store.preferences.autoDismissOnLaunch {
            onRequestClose(false)
        }
        AppLauncherService.openSystemSettingsPane(pane)
    }

    private func runQuickCommand(_ command: QuickSystemCommand) {
        HapticFeedback.perform(.generic, enabled: effectiveHapticsEnabled)
        if isSearchActive {
            store.recordSearchQuery(store.searchQuery)
        }
        if command.requiresConfirmation {
            store.showEmptyTrashConfirm = true
        } else {
            if store.preferences.autoDismissOnLaunch {
                onRequestClose(false)
            }
            AppLauncherService.executeQuickCommand(command)
        }
    }

    private func focusSearchIfAppropriate() {
        if store.openFolderID == nil
            && store.openSmartFolderID == nil
            && !store.showWhatsNewSheet
            && !store.showPinItemSheet
            && !store.showSmartFolderSheet
            && store.quickActionsApp == nil {
            DispatchQueue.main.async {
                isSearchFocused = true
            }
        } else {
            DispatchQueue.main.async {
                isSearchFocused = false
            }
        }
    }

    private func installRouters() {
        onInstallKeyRouter(
            { action in handleKeyAction(action) },
            { direction in handleHorizontalSwipe(direction) },
            { isEditingFolderTitle },
            { categoryBarWindowRect }
        )
    }

    private func handleHorizontalSwipe(_ direction: Int) {
        guard store.preferences.layoutMode == .paged,
              store.openFolderID == nil,
              store.openSmartFolderID == nil else {
            return
        }
        let pageCap = max(1, computedPageCapacity)
        let totalPages = max(1, Int(ceil(Double(filteredEntries.count) / Double(pageCap))))
        let next = min(max(0, store.currentPage + direction), totalPages - 1)
        if next != store.currentPage {
            if effectiveReduceMotion {
                store.currentPage = next
            } else {
                withAnimation(.easeOut(duration: 0.18)) {
                    store.currentPage = next
                }
            }
        }
    }

    private func handleKeyAction(_ action: LauncherKeyAction) -> Bool {
        switch action {
        case .escape:
            if dragCoordinator.isDragging {
                dragCoordinator.cancelAndRollback(store: store)
                return true
            }
            if store.quickActionsApp != nil {
                store.quickActionsApp = nil
                return true
            }
            switch store.handleEscape() {
            case .clearedSearch:
                focusSearchIfAppropriate()
            case .closedOverlay:
                focusSearchIfAppropriate()
            case .exitedEditMode:
                break
            case .dismissLauncher:
                onRequestClose(true)
            }
            return true

        case .focusSearch:
            isSearchFocused = true
            return true

        case .recallPreviousSearch:
            store.recallPreviousSearchQuery()
            isSearchFocused = true
            return true

        case .togglePeekHidden:
            store.togglePeekHiddenApps()
            return true

        case .openSettings:
            onRequestOpenSettings()
            return true

        case .togglePresentationMode:
            store.updatePreferences { prefs in
                prefs.presentationMode = prefs.presentationMode == .floating ? .fullscreen : .floating
            }
            return true

        case .toggleViewDisplayStyle:
            store.toggleViewDisplayStyle()
            return true

        case .centerWindow:
            onRequestCenterWindow()
            return true

        case .createNewFolder:
            createNewFolderAction()
            return true

        case .toggleEditMode:
            store.isEditMode.toggle()
            return true

        case .undo:
            return store.undo()

        case .redo:
            return store.redo()

        case .zoomIn:
            store.adjustLiveZoom(delta: 8)
            return true

        case .zoomOut:
            store.adjustLiveZoom(delta: -8)
            return true

        case .zoomReset:
            store.adjustLiveZoom(delta: nil, reset: true)
            return true

        case .switchSpaceSlot(let slotIndex):
            store.switchToSpace(index: slotIndex)
            return true

        case .cycleSpace(let delta):
            store.cycleSpace(delta: delta)
            return true

        case .cycleCategory(let forward):
            cycleCategory(forward: forward)
            return true

        case .moveLeft:
            moveSelection(delta: -1)
            return true

        case .moveRight:
            moveSelection(delta: 1)
            return true

        case .moveUp:
            let step = store.preferences.viewDisplayStyle == .list ? 1 : max(1, computedColumns)
            moveSelection(delta: -step)
            return true

        case .moveDown:
            let step = store.preferences.viewDisplayStyle == .list ? 1 : max(1, computedColumns)
            moveSelection(delta: step)
            return true

        case .showQuickActionsSelected:
            if let app = selectedAppForInspector() {
                store.quickActionsApp = app
                return true
            }
            return false

        case .toggleSpace:
            if store.openSubfolderID != nil {
                store.openSubfolderID = nil
                return true
            }
            if store.openFolderID != nil {
                store.openFolderID = nil
                focusSearchIfAppropriate()
                return true
            }
            if store.openSmartFolderID != nil {
                store.openSmartFolderID = nil
                focusSearchIfAppropriate()
                return true
            }
            if let entry = currentlySelectedEntry() {
                switch entry {
                case .folder(let folder):
                    store.openSubfolderID = nil
                    store.openFolderID = folder.id
                case .smartFolder(let smart):
                    store.openSmartFolderID = smart.id
                case .pinned(let pinned):
                    openPinnedItem(pinned)
                case .app(let appID):
                    if let app = store.appsByID[appID] {
                        store.quickActionsApp = app
                    }
                }
                return true
            }
            return false

        case .quickLaunchSlot(let slotIndex):
            return triggerQuickLaunch(slotIndex: slotIndex)

        case .launchSelected(let newInstance):
            if let smart = store.openSmartFolder {
                let apps = store.evaluateSmartFolder(smart, runningBundleIDs: runningMonitor.runningBundleIDs)
                if let first = apps.first {
                    launchApp(first, newInstance: newInstance)
                    return true
                }
                return false
            }

            if let folder = store.openFolder {
                let targetFolder = store.openSubfolder ?? folder
                let apps = store.visibleApps(for: targetFolder)
                if let selectedID = store.selectedEntryID,
                   let match = apps.first(where: { "app:\($0.id)" == selectedID }) {
                    launchApp(match, newInstance: newInstance)
                    return true
                }
                if let first = apps.first {
                    launchApp(first, newInstance: newInstance)
                    return true
                }
                return false
            }

            if isSearchActive, let hit = currentlySelectedSearchResult() ?? searchResults.first {
                switch hit {
                case .app(let appID, _, _):
                    if let app = store.appsByID[appID] {
                        launchApp(app, newInstance: newInstance)
                        return true
                    }
                case .pinned(let pinned, _):
                    openPinnedItem(pinned)
                    return true
                case .settingsPane(let pane, _):
                    openSettingsPane(pane)
                    return true
                case .quickCommand(let cmd, _):
                    runQuickCommand(cmd)
                    return true
                }
            }

            if let entry = currentlySelectedEntry() ?? filteredEntries.first {
                switch entry {
                case .app(let appID):
                    if let app = store.appsByID[appID] {
                        launchApp(app, newInstance: newInstance)
                        return true
                    }
                case .folder(let folder):
                    store.openSubfolderID = nil
                    store.openFolderID = folder.id
                    return true
                case .smartFolder(let smart):
                    store.openSmartFolderID = smart.id
                    return true
                case .pinned(let pinned):
                    openPinnedItem(pinned)
                    return true
                }
            }
            return false

        case .revealSelectedInFinder:
            if let app = selectedAppForInspector() {
                AppLauncherService.revealInFinder(app: app)
                return true
            }
            return false

        case .showInfoSelected:
            if let app = selectedAppForInspector() {
                store.inspectingApp = app
                return true
            }
            return false
        }
    }

    private func triggerQuickLaunch(slotIndex: Int) -> Bool {
        if isSearchActive {
            let results = searchResults
            guard slotIndex >= 0, slotIndex < results.count else { return false }
            switch results[slotIndex] {
            case .app(let appID, _, _):
                if let app = store.appsByID[appID] {
                    launchApp(app, newInstance: false)
                    return true
                }
            case .pinned(let pinned, _):
                openPinnedItem(pinned)
                return true
            case .settingsPane(let pane, _):
                openSettingsPane(pane)
                return true
            case .quickCommand(let cmd, _):
                runQuickCommand(cmd)
                return true
            }
            return false
        }

        let currentEntries = filteredEntries
        let startIndex: Int
        if store.preferences.layoutMode == .paged && store.preferences.viewDisplayStyle == .grid {
            let pageCap = max(1, computedPageCapacity)
            startIndex = store.currentPage * pageCap
        } else {
            startIndex = 0
        }
        let targetIdx = startIndex + slotIndex
        guard targetIdx >= 0, targetIdx < currentEntries.count else { return false }
        switch currentEntries[targetIdx] {
        case .app(let appID):
            if let app = store.appsByID[appID] {
                launchApp(app, newInstance: false)
                return true
            }
        case .folder(let folder):
            store.openSubfolderID = nil
            store.openFolderID = folder.id
            return true
        case .smartFolder(let smart):
            store.openSmartFolderID = smart.id
            return true
        case .pinned(let pinned):
            openPinnedItem(pinned)
            return true
        }
        return false
    }

    private func selectedAppForInspector() -> AppItem? {
        if isSearchActive,
           let hit = currentlySelectedSearchResult() ?? searchResults.first,
           case .app(let appID, _, _) = hit {
            return store.appsByID[appID]
        }
        if let entry = currentlySelectedEntry() ?? filteredEntries.first,
           case .app(let appID) = entry {
            return store.appsByID[appID]
        }
        return nil
    }

    private func currentlySelectedSearchResult() -> FuzzySearchEngine.SearchResultItem? {
        if let selectedID = store.selectedEntryID,
           let match = searchResults.first(where: { $0.id == selectedID }) {
            return match
        }
        return searchResults.first
    }

    private func currentlySelectedEntry() -> LauncherEntry? {
        if let selectedID = store.selectedEntryID,
           let match = filteredEntries.first(where: { $0.id == selectedID }) {
            return match
        }
        return filteredEntries.first
    }

    private func moveSelection(delta: Int) {
        if let folder = store.openFolder {
            let targetFolder = store.openSubfolder ?? folder
            let apps = store.visibleApps(for: targetFolder)
            guard !apps.isEmpty else { return }
            let ids = apps.map { "app:\($0.id)" }
            let currentIdx = store.selectedEntryID.flatMap { ids.firstIndex(of: $0) } ?? 0
            let nextIdx = min(max(0, currentIdx + delta), ids.count - 1)
            store.selectedEntryID = ids[nextIdx]
            return
        }

        if isSearchActive {
            let results = searchResults
            guard !results.isEmpty else { return }
            let currentIdx = store.selectedEntryID.flatMap { id in
                results.firstIndex(where: { $0.id == id })
            } ?? 0
            let nextIdx = min(max(0, currentIdx + delta), results.count - 1)
            store.selectedEntryID = results[nextIdx].id
            return
        }

        let currentEntries = filteredEntries
        guard !currentEntries.isEmpty else { return }
        let nextIdx: Int
        if let selected = store.selectedEntryID,
           let currentIdx = currentEntries.firstIndex(where: { $0.id == selected }) {
            nextIdx = min(max(0, currentIdx + delta), currentEntries.count - 1)
        } else {
            nextIdx = delta >= 0 ? 0 : max(0, currentEntries.count - 1)
        }
        store.selectedEntryID = currentEntries[nextIdx].id

        if store.preferences.layoutMode == .paged && store.preferences.viewDisplayStyle == .grid {
            let pageCap = max(1, computedPageCapacity)
            let targetPage = nextIdx / pageCap
            if targetPage != store.currentPage {
                store.currentPage = targetPage
            }
        }
    }

    private func cycleCategory(forward: Bool) {
        let allFilters = store.orderedFilters(runningBundleIDs: runningMonitor.runningBundleIDs)
        guard !allFilters.isEmpty else { return }

        let currentIdx = allFilters.firstIndex(of: store.selectedFilter) ?? 0
        let step = forward ? 1 : -1
        let nextIdx = (currentIdx + step + allFilters.count) % allFilters.count
        store.selectedFilter = allFilters[nextIdx]
    }
}

private struct LauncherVisibilityBridge: View {
    @Bindable var store: GlassPadStore
    let onBecameVisible: () -> Void
    let onBecameHidden: () -> Void

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .onChange(of: store.isVisible) { _, visible in
                if visible {
                    onBecameVisible()
                } else {
                    onBecameHidden()
                }
            }
    }
}
