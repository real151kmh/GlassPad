import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Value-type visual configuration shared across grid tiles so unchanged tiles skip SwiftUI diffing cleanly.
struct TileStyleProps: Equatable, Sendable {
    let iconSize: CGFloat
    let tileWidth: CGFloat
    let tileHeight: CGFloat
    let showLabels: Bool
    let labelLineLimit: Int
    let labelFontSize: CGFloat
    let labelWeight: LabelFontWeight
    let fontChoice: FontChoice
    let showRunningIndicators: Bool
    let showNewAppBadges: Bool
    let iconAppearanceMode: IconAppearanceMode
    let uniformSquircleIcons: Bool
    let accentColor: CodableColor
    let isSystemAccent: Bool
    let hapticFeedbackEnabled: Bool
    let reduceMotion: Bool
    let isFullscreen: Bool

    var resolvedAccentColor: Color {
        isSystemAccent ? Color.accentColor : accentColor.swiftUIColor
    }

    @MainActor
    static func from(
        store: GlassPadStore,
        tileWidth: CGFloat = 112,
        tileHeight: CGFloat = 132,
        reduceMotion: Bool = false
    ) -> TileStyleProps {
        let a = store.preferences.appearance
        let accent: CodableColor
        let isSys: Bool
        switch a.accentMode {
        case .system:
            accent = .defaultOcean
            isSys = true
        case .custom(let c):
            accent = c
            isSys = false
        }
        return TileStyleProps(
            iconSize: a.iconSize,
            tileWidth: tileWidth,
            tileHeight: tileHeight,
            showLabels: a.showLabels,
            labelLineLimit: a.labelLineLimit,
            labelFontSize: a.labelFontSize,
            labelWeight: a.labelWeight,
            fontChoice: a.fontChoice,
            showRunningIndicators: a.showRunningIndicators,
            showNewAppBadges: a.showNewAppBadges,
            iconAppearanceMode: a.iconAppearanceMode,
            uniformSquircleIcons: a.uniformSquircleIcons,
            accentColor: accent,
            isSystemAccent: isSys,
            hapticFeedbackEnabled: a.hapticFeedbackEnabled,
            reduceMotion: reduceMotion,
            isFullscreen: store.preferences.presentationMode == .fullscreen
        )
    }
}

/// Renders an exact-pixel cached Retina `CGImage` app icon with synchronous `NSCache` fast-path hit.
struct AsyncAppIconView: View, Equatable {
    let app: AppItem
    let size: CGFloat
    let appearanceMode: IconAppearanceMode
    let uniformSquircle: Bool
    let accentColor: CodableColor
    let customOverride: CustomIconOverride?
    let iconCacheService: IconCacheService

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @State private var asyncImage: CGImage?
    @State private var loadedKey: String = ""

    init(
        app: AppItem,
        size: CGFloat,
        appearanceMode: IconAppearanceMode,
        uniformSquircle: Bool,
        accentColor: CodableColor,
        customOverride: CustomIconOverride?,
        iconCacheService: IconCacheService
    ) {
        self.app = app
        self.size = size
        self.appearanceMode = appearanceMode
        self.uniformSquircle = uniformSquircle
        self.accentColor = accentColor
        self.customOverride = customOverride
        self.iconCacheService = iconCacheService
    }

    @MainActor
    init(app: AppItem, store: GlassPadStore, size: CGFloat) {
        let a = store.preferences.appearance
        self.init(
            app: app,
            size: size,
            appearanceMode: a.iconAppearanceMode,
            uniformSquircle: a.uniformSquircleIcons,
            accentColor: a.accentMode.resolvedCodableColor,
            customOverride: store.customIcon(for: app),
            iconCacheService: store.iconCacheService
        )
    }

    nonisolated static func == (lhs: AsyncAppIconView, rhs: AsyncAppIconView) -> Bool {
        lhs.app == rhs.app
            && lhs.size == rhs.size
            && lhs.appearanceMode == rhs.appearanceMode
            && lhs.uniformSquircle == rhs.uniformSquircle
            && lhs.accentColor == rhs.accentColor
            && lhs.customOverride == rhs.customOverride
    }

    private var renderOptions: IconRenderOptions {
        let scale = max(1.0, displayScale)
        let pixelDim = Int(min(256, max(64, ceil(size * scale))))
        return IconRenderOptions(
            pixelSize: pixelDim,
            backingScale: scale,
            appearanceMode: appearanceMode,
            uniformSquircle: uniformSquircle,
            isDarkAppearance: colorScheme == .dark,
            accentColor: accentColor,
            customOverride: customOverride
        )
    }

    var body: some View {
        let opts = renderOptions
        let cached = iconCacheService.cachedIcon(for: app, options: opts)
        let resolvedImage = cached ?? asyncImage
        let taskKey = "\(app.id)-\(Int(app.lastModified.timeIntervalSince1970))-\(app.isUnmountedVolume)-\(opts.cacheSignature)"
        let loadIdentity = cached == nil ? taskKey : "__hit__"

        Group {
            if let cgImage = resolvedImage {
                Image(decorative: cgImage, scale: max(1.0, displayScale))
                    .resizable()
                    .interpolation(.low)
                    .aspectRatio(contentMode: .fit)
            } else {
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                    .overlay(
                        Image(systemName: app.category.symbolName)
                            .font(.system(size: size * 0.34))
                            .foregroundStyle(.secondary)
                    )
            }
        }
        .frame(width: size, height: size)
        .task(id: loadIdentity) {
            guard cached == nil, loadedKey != taskKey else { return }
            if let loaded = await iconCacheService.icon(for: app, options: opts) {
                asyncImage = loaded
                loadedKey = taskKey
            }
        }
    }
}

/// Renders an icon for a pinned folder, file, or Apple Shortcut with self-healing fast-path hit.
struct AsyncPinnedIconView: View, Equatable {
    let item: PinnedItem
    let size: CGFloat
    let iconCacheService: IconCacheService

    @Environment(\.displayScale) private var displayScale
    @State private var asyncImage: CGImage?
    @State private var loadedKey: String = ""

    init(item: PinnedItem, size: CGFloat, iconCacheService: IconCacheService) {
        self.item = item
        self.size = size
        self.iconCacheService = iconCacheService
    }

    @MainActor
    init(item: PinnedItem, store: GlassPadStore, size: CGFloat) {
        self.init(item: item, size: size, iconCacheService: store.iconCacheService)
    }

    nonisolated static func == (lhs: AsyncPinnedIconView, rhs: AsyncPinnedIconView) -> Bool {
        lhs.item == rhs.item && lhs.size == rhs.size
    }

    var body: some View {
        let pixelDim = Int(min(256, max(64, ceil(size * max(1.0, displayScale)))))
        let cached = iconCacheService.cachedPinnedIcon(for: item, pixelSize: pixelDim)
        let resolvedImage = cached ?? asyncImage
        let taskKey = "\(item.id.uuidString)-\(item.symbolName)-\(pixelDim)"
        let loadIdentity = cached == nil ? taskKey : "__hit__"

        Group {
            if let cgImage = resolvedImage {
                Image(decorative: cgImage, scale: max(1.0, displayScale))
                    .resizable()
                    .interpolation(.low)
                    .aspectRatio(contentMode: .fit)
            } else {
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(Color.accentColor.opacity(0.18))
                    .overlay(
                        Image(systemName: item.symbolName)
                            .font(.system(size: size * 0.38, weight: .semibold))
                            .foregroundStyle(.white)
                    )
            }
        }
        .frame(width: size, height: size)
        .task(id: loadIdentity) {
            guard cached == nil, loadedKey != taskKey else { return }
            if let loaded = await iconCacheService.icon(forPinnedItem: item, pixelSize: pixelDim) {
                asyncImage = loaded
                loadedKey = taskKey
            }
        }
    }
}

/// Pure `Equatable` application tile built for 120Hz scrolling and hover with zero parent re-renders.
struct AppIconTileView: View, Equatable {
    let app: AppItem
    let titleText: String
    let customOverride: CustomIconOverride?
    let style: TileStyleProps
    let isRunning: Bool
    let isHidden: Bool
    let isFavorite: Bool
    let isNew: Bool
    let isEditMode: Bool
    let isMultiSelected: Bool
    let isCommandKeyHeld: Bool
    let isLaunchPulsing: Bool
    let isSelected: Bool
    let isFolderDropTarget: Bool
    let isFolderDwellReady: Bool
    let isReorderTarget: Bool
    let isFileDropTargeted: Bool
    let quickLaunchDigit: Int?
    let folderBadgeName: String?
    let useInternalContextMenu: Bool
    let iconCacheService: IconCacheService

    let onLaunch: (AppItem, Bool) -> Void
    let onMultiSelectToggle: (String) -> Void
    let onShowQuickActions: (AppItem) -> Void
    let onToggleFavorite: (String) -> Void
    let onCustomize: (AppItem) -> Void
    let onCreateFolderWithApp: (AppItem) -> Void
    let onAddToFolder: (String, UUID) -> Void
    let onToggleCustomCategory: (String, UUID) -> Void
    let onToggleHide: (String) -> Void
    let onShowInfo: (AppItem) -> Void
    let onMoveToTrash: (AppItem) -> Void
    let onQuitApp: (String) -> Void
    let onForceQuitApp: (String) -> Void
    let availableFoldersProvider: () -> [AppFolder]
    let customCategoriesProvider: () -> [(id: UUID, name: String, symbolName: String, isMember: Bool)]

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false
    @State private var editWigglePhase = false

    nonisolated static func == (lhs: AppIconTileView, rhs: AppIconTileView) -> Bool {
        lhs.app == rhs.app
            && lhs.titleText == rhs.titleText
            && lhs.customOverride == rhs.customOverride
            && lhs.style == rhs.style
            && lhs.isRunning == rhs.isRunning
            && lhs.isHidden == rhs.isHidden
            && lhs.isFavorite == rhs.isFavorite
            && lhs.isNew == rhs.isNew
            && lhs.isEditMode == rhs.isEditMode
            && lhs.isMultiSelected == rhs.isMultiSelected
            && lhs.isCommandKeyHeld == rhs.isCommandKeyHeld
            && lhs.isLaunchPulsing == rhs.isLaunchPulsing
            && lhs.isSelected == rhs.isSelected
            && lhs.isFolderDropTarget == rhs.isFolderDropTarget
            && lhs.isFolderDwellReady == rhs.isFolderDwellReady
            && lhs.isReorderTarget == rhs.isReorderTarget
            && lhs.isFileDropTargeted == rhs.isFileDropTargeted
            && lhs.quickLaunchDigit == rhs.quickLaunchDigit
            && lhs.folderBadgeName == rhs.folderBadgeName
            && lhs.useInternalContextMenu == rhs.useInternalContextMenu
    }

    private var iconSize: CGFloat { style.iconSize }
    private var accentColor: Color { style.resolvedAccentColor }
    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                if isFolderDropTarget || isFileDropTargeted {
                    RoundedRectangle(cornerRadius: iconSize * 0.28, style: .continuous)
                        .fill(accentColor.opacity((isFolderDwellReady || isFileDropTargeted) ? 0.24 : 0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: iconSize * 0.28, style: .continuous)
                                .strokeBorder(
                                    accentColor.opacity((isFolderDwellReady || isFileDropTargeted) ? 0.85 : 0.45),
                                    style: StrokeStyle(
                                        lineWidth: (isFolderDwellReady || isFileDropTargeted) ? 1.8 : 1.2,
                                        dash: (isFolderDwellReady || isFileDropTargeted) ? [] : [5, 4]
                                    )
                                )
                        )
                        .frame(width: iconSize + 14, height: iconSize + 14)
                }

                AsyncAppIconView(
                    app: app,
                    size: iconSize,
                    appearanceMode: style.iconAppearanceMode,
                    uniformSquircle: style.uniformSquircleIcons,
                    accentColor: style.accentColor,
                    customOverride: customOverride,
                    iconCacheService: iconCacheService
                )
                .equatable()
                .scaleEffect(tileScale)
                .rotationEffect(.degrees(editWiggleDegrees))
                .animation(
                    (isEditMode && !style.reduceMotion && editWigglePhase)
                        ? .easeInOut(duration: editWiggleDuration).repeatForever(autoreverses: true)
                        : .easeOut(duration: 0.10),
                    value: editWigglePhase
                )
                .animation(.easeOut(duration: 0.10), value: isEditMode)
                .opacity((isHidden || app.isUnmountedVolume) ? 0.48 : 1.0)
                .overlay(alignment: .topTrailing) {
                    topRightBadge
                }
                .overlay(alignment: .bottomLeading) {
                    if isCommandKeyHeld, let digit = quickLaunchDigit {
                        Text("⌘\(digit)")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.75), in: Capsule())
                            .offset(x: 2, y: -2)
                    } else if let kindSymbol = app.kind.badgeSymbol, isHovering {
                        Image(systemName: kindSymbol)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(3.5)
                            .background(Color.black.opacity(0.55), in: Circle())
                            .offset(x: 2, y: -2)
                    }
                }
            }
            .frame(width: iconSize + 12, height: iconSize + 8)
            .background {
                if isSelected || isHovering || isReorderTarget || isMultiSelected {
                    let fillColor: Color = {
                        if isReorderTarget || isMultiSelected {
                            return accentColor.opacity(0.18)
                        }
                        if isSelected {
                            return isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.08)
                        }
                        return isDark ? Color.white.opacity(0.065) : Color.black.opacity(0.045)
                    }()
                    let borderColor: Color = (isMultiSelected || isReorderTarget)
                        ? accentColor.opacity(0.55)
                        : (isSelected ? (isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.12)) : Color.clear)

                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(fillColor)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(borderColor, lineWidth: 0.5)
                        )
                }
            }

            if style.showLabels {
                VStack(spacing: 2) {
                    Text(titleText)
                        .font(style.fontChoice.font(size: style.labelFontSize, weight: style.labelWeight))
                        .foregroundStyle((isHidden || app.isUnmountedVolume) ? .secondary : .primary)
                        .lineLimit(style.labelLineLimit)
                        .truncationMode(.tail)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: max(92, max(style.tileWidth - 8, iconSize + 24)))
                        .tileLabelShadow(isFullscreen: style.isFullscreen, isDark: isDark)

                    if let folderBadgeName {
                        Text(folderBadgeName)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                    }
                }
            }

            if style.showRunningIndicators {
                let dotColor: Color = style.isSystemAccent
                    ? (isDark ? Color.white.opacity(0.72) : Color.black.opacity(0.48))
                    : accentColor.opacity(0.92)
                Circle()
                    .fill(isRunning ? dotColor : Color.clear)
                    .frame(width: 4, height: 4)
                    .padding(.top, 2)
            }
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 2)
        .frame(width: style.tileWidth > 0 ? style.tileWidth : nil, height: style.tileHeight > 0 ? style.tileHeight : nil, alignment: .top)
        .contentShape(Rectangle())
        .help(app.isUnmountedVolume ? "\(titleText) (External Drive Unmounted)" : (titleText.count > 18 ? titleText : ""))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(titleText)
        .accessibilityValue(accessibilityValueText)
        .accessibilityHint("Click to launch, or open Quick Actions with Space.")
        .accessibilityAddTraits(.isButton)
        .onHover { hovering in
            if hovering && LiveScrollGate.isScrolling {
                return
            }
            if style.reduceMotion || (!hovering && LiveScrollGate.isScrolling) {
                isHovering = hovering
            } else {
                withAnimation(.easeOut(duration: 0.14)) {
                    isHovering = hovering
                }
            }
        }
        .onTapGesture {
            if isEditMode || NSEvent.modifierFlags.contains(.command) {
                onMultiSelectToggle(app.id)
                HapticFeedback.perform(.generic, enabled: style.hapticFeedbackEnabled)
            } else {
                let newInstance = NSEvent.modifierFlags.contains(.option)
                onLaunch(app, newInstance)
            }
        }
        .modifier(ConditionalContextMenuModifier(enabled: useInternalContextMenu) {
            appContextMenu
        })
        .onAppear {
            syncEditWiggleAnimation(active: isEditMode)
        }
        .onChange(of: isEditMode) { _, active in
            syncEditWiggleAnimation(active: active)
        }
        .onDisappear {
            editWigglePhase = false
        }
    }

    private var editWiggleDuration: Double {
        0.135 + Double(abs(app.id.hashValue) % 5) * 0.008
    }

    private var editWiggleDegrees: Double {
        guard isEditMode && !style.reduceMotion else { return 0 }
        let sign: Double = (abs(app.id.hashValue) % 2 == 0) ? 1.0 : -1.0
        return editWigglePhase ? (1.1 * sign) : (-1.1 * sign)
    }

    private func syncEditWiggleAnimation(active: Bool) {
        editWigglePhase = active && !style.reduceMotion
    }

    private var accessibilityValueText: String {
        var parts: [String] = [app.category.displayName]
        if isRunning { parts.append("Running") }
        if isFavorite { parts.append("Favorite") }
        if isHidden { parts.append("Hidden") }
        if app.isUnmountedVolume { parts.append("External drive unmounted") }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private var topRightBadge: some View {
        if isEditMode {
            Image(systemName: isMultiSelected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 16, weight: .semibold))
                .symbolRenderingMode(.palette)
                .foregroundStyle(isMultiSelected ? .white : .white.opacity(0.75), isMultiSelected ? accentColor : Color.black.opacity(0.35))
                .offset(x: -1, y: 1)
        } else if app.isUnmountedVolume {
            Image(systemName: "externaldrive.badge.xmark")
                .font(.system(size: 13))
                .foregroundStyle(.orange)
                .padding(3)
                .background(Color.black.opacity(0.65), in: Circle())
                .offset(x: -1, y: 1)
        } else if isHidden {
            Image(systemName: "eye.slash.circle.fill")
                .font(.system(size: 14))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .orange)
                .offset(x: -1, y: 1)
        } else if isNew && style.showNewAppBadges {
            Circle()
                .fill(accentColor)
                .frame(width: 6, height: 6)
                .offset(x: -iconSize * 0.11, y: iconSize * 0.11)
        } else if isFavorite && isHovering {
            Image(systemName: "star.circle.fill")
                .font(.system(size: 13))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .yellow)
                .offset(x: -1, y: 1)
        }
    }

    @ViewBuilder
    private var appContextMenu: some View {
        Button {
            onLaunch(app, false)
        } label: {
            Label("Launch \(titleText)", systemImage: "arrow.up.forward.app")
        }

        Button {
            onLaunch(app, true)
        } label: {
            Label("Launch New Instance (⌥↩)", systemImage: "plus.square.on.square")
        }

        Button {
            onShowQuickActions(app)
        } label: {
            Label("Quick Actions (Space)", systemImage: "bolt.circle")
        }

        Button {
            onToggleFavorite(app.id)
        } label: {
            Label(
                isFavorite ? "Remove from Favorites" : "Pin to Favorites",
                systemImage: isFavorite ? "star.slash" : "star"
            )
        }

        Divider()

        Button {
            onCustomize(app)
        } label: {
            Label("Edit Name / Aliases & Icon…", systemImage: "pencil.and.outline")
        }

        Menu {
            Button {
                onCreateFolderWithApp(app)
            } label: {
                Label("New Folder with \(titleText)", systemImage: "folder.badge.plus")
            }

            let folders = availableFoldersProvider()
            if !folders.isEmpty {
                Divider()
                ForEach(folders) { folder in
                    Button {
                        onAddToFolder(app.id, folder.id)
                    } label: {
                        Label(folder.name, systemImage: "folder")
                    }
                }
            }
        } label: {
            Label("Add to Folder", systemImage: "folder.badge.plus")
        }

        Menu {
            let categories = customCategoriesProvider()
            ForEach(categories, id: \.id) { cat in
                Button {
                    onToggleCustomCategory(app.id, cat.id)
                } label: {
                    Label(
                        cat.name,
                        systemImage: cat.isMember ? "checkmark.circle.fill" : cat.symbolName
                    )
                }
            }
            if categories.isEmpty {
                Text("Create Categories in Settings")
            }
        } label: {
            Label("Add to Category", systemImage: "tag")
        }

        Button {
            onToggleHide(app.id)
        } label: {
            Label(isHidden ? "Unhide App" : "Hide App", systemImage: isHidden ? "eye" : "eye.slash")
        }

        Divider()

        Button {
            AppLauncherService.revealInFinder(app: app)
        } label: {
            Label("Reveal in Finder", systemImage: "finder")
        }

        Button {
            onShowInfo(app)
        } label: {
            Label("Show Info (⌘I)", systemImage: "info.circle")
        }

        if AppUninstallerService.canUninstall(app: app) {
            Button(role: .destructive) {
                onMoveToTrash(app)
            } label: {
                Label("Uninstall & Clean Up…", systemImage: "trash")
            }
        }

        if isRunning {
            Divider()
            Button {
                onQuitApp(app.bundleIdentifier)
            } label: {
                Label("Quit \(titleText)", systemImage: "xmark.circle")
            }

            Button(role: .destructive) {
                onForceQuitApp(app.bundleIdentifier)
            } label: {
                Label("Force Quit", systemImage: "exclamationmark.octagon")
            }
        }
    }

    private var tileScale: CGFloat {
        if isLaunchPulsing { return 1.10 }
        if isFileDropTargeted { return 1.06 }
        if isFolderDropTarget { return isFolderDwellReady ? 0.88 : 0.94 }
        if isHovering { return 1.03 }
        return 1.0
    }
}

private struct ConditionalContextMenuModifier<MenuContent: View>: ViewModifier {
    let enabled: Bool
    @ViewBuilder let menuContent: () -> MenuContent

    func body(content: Content) -> some View {
        if enabled {
            content.contextMenu(menuItems: menuContent)
        } else {
            content
        }
    }
}

/// Shared factory constructing `Equatable` value-driven tiles without duplicating store closure wiring.
@MainActor
enum GridTileFactory {
    static func appTile(
        app: AppItem,
        store: GlassPadStore,
        runningMonitor: RunningAppsMonitor,
        style: TileStyleProps,
        isSelected: Bool,
        isFolderDropTarget: Bool = false,
        isFolderDwellReady: Bool = false,
        isReorderTarget: Bool = false,
        isFileDropTargeted: Bool = false,
        quickLaunchDigit: Int? = nil,
        folderBadgeName: String? = nil,
        useInternalContextMenu: Bool = true,
        onLaunch: @escaping (AppItem, Bool) -> Void
    ) -> AppIconTileView {
        AppIconTileView(
            app: app,
            titleText: store.displayName(for: app),
            customOverride: store.customIcon(for: app),
            style: style,
            isRunning: runningMonitor.isRunning(bundleID: app.bundleIdentifier),
            isHidden: store.isAppHidden(app.id),
            isFavorite: store.isFavorite(app.id),
            isNew: store.isNewApp(app),
            isEditMode: store.isEditMode,
            isMultiSelected: store.selectedAppIDs.contains(app.id),
            isCommandKeyHeld: store.isCommandKeyHeld,
            isLaunchPulsing: store.launchPulseAppID == app.id,
            isSelected: isSelected,
            isFolderDropTarget: isFolderDropTarget,
            isFolderDwellReady: isFolderDwellReady,
            isReorderTarget: isReorderTarget,
            isFileDropTargeted: isFileDropTargeted,
            quickLaunchDigit: quickLaunchDigit,
            folderBadgeName: folderBadgeName,
            useInternalContextMenu: useInternalContextMenu,
            iconCacheService: store.iconCacheService,
            onLaunch: onLaunch,
            onMultiSelectToggle: { id in
                if !store.isEditMode {
                    store.isEditMode = true
                }
                store.toggleMultiSelect(appID: id)
            },
            onShowQuickActions: { target in
                store.quickActionsApp = target
            },
            onToggleFavorite: { id in
                store.toggleFavorite(appID: id)
            },
            onCustomize: { target in
                store.customizingApp = target
            },
            onCreateFolderWithApp: { target in
                _ = store.createNewFolder(name: target.category.displayName, appIDs: [target.id])
            },
            onAddToFolder: { id, folderID in
                store.addApp(id, toFolder: folderID)
            },
            onToggleCustomCategory: { id, catID in
                store.toggleApp(id, inCustomCategory: catID)
            },
            onToggleHide: { id in
                store.toggleHide(appID: id)
            },
            onShowInfo: { target in
                store.inspectingApp = target
            },
            onMoveToTrash: { target in
                store.pendingTrashApp = target
            },
            onQuitApp: { bundleID in
                _ = runningMonitor.quitApp(bundleID: bundleID)
            },
            onForceQuitApp: { bundleID in
                _ = runningMonitor.forceQuitApp(bundleID: bundleID)
            },
            availableFoldersProvider: {
                store.entries.compactMap(\.folder)
            },
            customCategoriesProvider: {
                store.customCategories.map { ($0.id, $0.name, $0.symbolName, store.app(app.id, isInCustomCategory: $0.id)) }
            }
        )
    }

    static func folderTile(
        folder: AppFolder,
        store: GlassPadStore,
        style: TileStyleProps,
        isSelected: Bool,
        isDropTarget: Bool,
        onOpen: @escaping (AppFolder) -> Void,
        onLaunchAll: @escaping (AppFolder) -> Void
    ) -> FolderTileView {
        let maxPreview = folder.previewStyle.maxPreviewCount
        let direct = store.visibleApps(for: folder)
        let preview: [AppItem]
        if direct.count >= maxPreview {
            preview = Array(direct.prefix(maxPreview))
        } else {
            let nested = folder.subfolders.flatMap { store.visibleApps(for: $0) }
            preview = Array((direct + nested).prefix(maxPreview))
        }

        return FolderTileView(
            folder: folder,
            previewApps: preview,
            totalAppCount: folder.allNestedAppIDs.count,
            style: style,
            isSelected: isSelected,
            isDropTarget: isDropTarget,
            iconCacheService: store.iconCacheService,
            onOpen: onOpen,
            onLaunchAll: onLaunchAll,
            onCustomize: { id in store.customizingFolderID = id },
            onSortAlphabetically: { id in store.sortFolderAlphabetically(id: id) },
            onDissolve: { id in store.dissolveFolder(id) }
        )
    }
}
