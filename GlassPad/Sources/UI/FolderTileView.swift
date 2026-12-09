import SwiftUI

/// Dynamic mini-icon grid geometry scaled cleanly from the number of preview apps inside a folder.
struct FolderPreviewMetrics: Equatable, Sendable {
    let columns: Int
    let miniSize: CGFloat
    let gap: CGFloat

    static func resolve(
        appCount: Int,
        preferredStyle: FolderPreviewStyle,
        tileSize: CGFloat
    ) -> FolderPreviewMetrics {
        let clampedCount = min(max(appCount, 1), preferredStyle.maxPreviewCount)
        if clampedCount == 1 {
            return FolderPreviewMetrics(
                columns: 1,
                miniSize: max(16, tileSize * 0.54),
                gap: 0
            )
        }
        if clampedCount == 2 {
            let gap = max(4, tileSize * 0.065)
            return FolderPreviewMetrics(
                columns: 2,
                miniSize: max(14, (tileSize * 0.78 - gap) / 2.0),
                gap: gap
            )
        }
        if clampedCount <= 4 || preferredStyle == .grid2x2 {
            let gap = max(4, tileSize * 0.065)
            return FolderPreviewMetrics(
                columns: 2,
                miniSize: max(13, (tileSize * 0.74 - gap) / 2.0),
                gap: gap
            )
        }
        if clampedCount <= 6 {
            let gap = max(2.5, tileSize * 0.048)
            return FolderPreviewMetrics(
                columns: 3,
                miniSize: max(12, (tileSize * 0.76 - gap * 2.0) / 3.0),
                gap: gap
            )
        }
        let gap = max(2, tileSize * 0.045)
        return FolderPreviewMetrics(
            columns: 3,
            miniSize: max(11, (tileSize * 0.72 - gap * 2.0) / 3.0),
            gap: gap
        )
    }
}

/// Pure `Equatable` manual folder tile with GPU-light translucent squircle and static mini-icon grid.
struct FolderTileView: View, Equatable {
    let folder: AppFolder
    let previewApps: [AppItem]
    let totalAppCount: Int
    let style: TileStyleProps
    let isSelected: Bool
    let isDropTarget: Bool
    let iconCacheService: IconCacheService
    let onOpen: (AppFolder) -> Void
    let onLaunchAll: (AppFolder) -> Void
    let onCustomize: (UUID) -> Void
    let onSortAlphabetically: (UUID) -> Void
    let onDissolve: (UUID) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    nonisolated static func == (lhs: FolderTileView, rhs: FolderTileView) -> Bool {
        lhs.folder == rhs.folder
            && lhs.previewApps == rhs.previewApps
            && lhs.totalAppCount == rhs.totalAppCount
            && lhs.style == rhs.style
            && lhs.isSelected == rhs.isSelected
            && lhs.isDropTarget == rhs.isDropTarget
    }

    private var tileSize: CGFloat { style.iconSize }
    private var accentColor: Color { style.resolvedAccentColor }
    private var isDark: Bool { colorScheme == .dark }

    private var resolvedTint: Color? {
        folder.tintColor?.swiftUIColor
    }

    var body: some View {
        let metrics = FolderPreviewMetrics.resolve(
            appCount: previewApps.count,
            preferredStyle: folder.previewStyle,
            tileSize: tileSize
        )

        VStack(spacing: 3) {
            ZStack {
                RoundedRectangle(cornerRadius: tileSize * 0.25, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.11) : Color.white.opacity(0.38))
                    .overlay {
                        if let tint = resolvedTint {
                            RoundedRectangle(cornerRadius: tileSize * 0.25, style: .continuous)
                                .fill(tint.opacity(isDropTarget ? 0.28 : 0.16))
                        } else if isDropTarget {
                            RoundedRectangle(cornerRadius: tileSize * 0.25, style: .continuous)
                                .fill(accentColor.opacity(0.22))
                        }
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: tileSize * 0.25, style: .continuous)
                            .strokeBorder(
                                isDropTarget
                                    ? accentColor.opacity(0.85)
                                    : (isSelected ? accentColor.opacity(0.60) : (isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.10))),
                                lineWidth: isDropTarget ? 1.8 : 0.5
                            )
                    )
                    .frame(width: tileSize, height: tileSize)

                StaticMiniIconGrid(
                    apps: previewApps,
                    columns: metrics.columns,
                    miniSize: metrics.miniSize,
                    gap: metrics.gap,
                    appearanceMode: style.iconAppearanceMode,
                    uniformSquircle: style.uniformSquircleIcons,
                    accentColor: style.accentColor,
                    iconCacheService: iconCacheService
                )

                if let badge = folder.badgeSymbol, !badge.isEmpty {
                    Image(systemName: badge)
                        .font(.system(size: max(10, tileSize * 0.16), weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(3.5)
                        .background((resolvedTint ?? accentColor).opacity(0.88), in: Circle())
                        .frame(width: tileSize, height: tileSize, alignment: .topTrailing)
                        .offset(x: 3, y: -3)
                } else if !folder.subfolders.isEmpty {
                    Image(systemName: "folder.fill.badge.plus")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(3)
                        .background(Color.black.opacity(0.45), in: Circle())
                        .frame(width: tileSize, height: tileSize, alignment: .bottomTrailing)
                        .offset(x: 2, y: 2)
                }
            }
            .scaleEffect(isDropTarget ? 1.07 : (isHovering ? 1.03 : 1.0))
            .frame(width: tileSize + 12, height: tileSize + 8)

            if style.showLabels {
                Text(folder.name)
                    .font(style.fontChoice.font(size: style.labelFontSize, weight: style.labelWeight))
                    .foregroundStyle(.primary)
                    .lineLimit(style.labelLineLimit)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: max(92, max(style.tileWidth - 8, tileSize + 24)))
                    .tileLabelShadow(isFullscreen: style.isFullscreen, isDark: isDark)
            }

            if style.showRunningIndicators {
                Color.clear
                    .frame(width: 4, height: 4)
                    .padding(.top, 2)
            }
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 2)
        .frame(width: style.tileWidth > 0 ? style.tileWidth : nil, height: style.tileHeight > 0 ? style.tileHeight : nil, alignment: .top)
        .contentShape(Rectangle())
        .help("\(folder.name) (\(totalAppCount) apps)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(folder.name) folder")
        .accessibilityValue("\(totalAppCount) apps")
        .accessibilityHint("Click to open folder")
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
            onOpen(folder)
        }
        .contextMenu {
            Button {
                onOpen(folder)
            } label: {
                Label("Open Folder", systemImage: "folder")
            }

            Button {
                onLaunchAll(folder)
            } label: {
                Label("Launch All Apps (\(totalAppCount))", systemImage: "play.square.stack")
            }

            Divider()

            Button {
                onCustomize(folder.id)
            } label: {
                Label("Customize Color, Grid & Badge…", systemImage: "paintbrush")
            }

            Button {
                onSortAlphabetically(folder.id)
            } label: {
                Label("Sort Folder A–Z", systemImage: "textformat.abc")
            }

            Divider()

            Button(role: .destructive) {
                onDissolve(folder.id)
            } label: {
                Label("Dissolve Folder", systemImage: "folder.badge.minus")
            }
        }
    }
}

/// GPU-cheap Smart Dynamic Folder tile using quiet corner symbol instead of loud capsules.
struct SmartFolderTileView: View, Equatable {
    let smartFolder: SmartFolder
    let evaluatedApps: [AppItem]
    let style: TileStyleProps
    let isSelected: Bool
    let iconCacheService: IconCacheService
    let onOpen: (SmartFolder) -> Void
    let onEditRule: (UUID) -> Void
    let onDelete: (UUID) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    nonisolated static func == (lhs: SmartFolderTileView, rhs: SmartFolderTileView) -> Bool {
        lhs.smartFolder == rhs.smartFolder
            && lhs.evaluatedApps == rhs.evaluatedApps
            && lhs.style == rhs.style
            && lhs.isSelected == rhs.isSelected
    }

    private var tileSize: CGFloat { style.iconSize }
    private var accentColor: Color { style.resolvedAccentColor }
    private var resolvedTint: Color { smartFolder.tintColor?.swiftUIColor ?? .cyan }
    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                RoundedRectangle(cornerRadius: tileSize * 0.25, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.11) : Color.white.opacity(0.38))
                    .overlay(
                        RoundedRectangle(cornerRadius: tileSize * 0.25, style: .continuous)
                            .fill(resolvedTint.opacity(0.15))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: tileSize * 0.25, style: .continuous)
                            .strokeBorder(
                                isSelected ? accentColor.opacity(0.75) : resolvedTint.opacity(0.28),
                                lineWidth: isSelected ? 1.2 : 0.5
                            )
                    )
                    .frame(width: tileSize, height: tileSize)

                let preview = Array(evaluatedApps.prefix(4))
                let metrics = FolderPreviewMetrics.resolve(
                    appCount: preview.count,
                    preferredStyle: .grid2x2,
                    tileSize: tileSize
                )
                StaticMiniIconGrid(
                    apps: preview,
                    columns: metrics.columns,
                    miniSize: metrics.miniSize,
                    gap: metrics.gap,
                    appearanceMode: style.iconAppearanceMode,
                    uniformSquircle: style.uniformSquircleIcons,
                    accentColor: style.accentColor,
                    iconCacheService: iconCacheService
                )

                Image(systemName: smartFolder.symbolName)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(3.5)
                    .background(resolvedTint.opacity(0.82), in: Circle())
                    .frame(width: tileSize, height: tileSize, alignment: .topTrailing)
                    .offset(x: 3, y: -3)
            }
            .scaleEffect(isHovering ? 1.03 : 1.0)
            .frame(width: tileSize + 12, height: tileSize + 8)

            if style.showLabels {
                Text(smartFolder.name)
                    .font(style.fontChoice.font(size: style.labelFontSize, weight: style.labelWeight))
                    .foregroundStyle(.primary)
                    .lineLimit(style.labelLineLimit)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: max(92, max(style.tileWidth - 8, tileSize + 24)))
                    .tileLabelShadow(isFullscreen: style.isFullscreen, isDark: isDark)
            }

            if style.showRunningIndicators {
                Color.clear
                    .frame(width: 4, height: 4)
                    .padding(.top, 2)
            }
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 2)
        .frame(width: style.tileWidth > 0 ? style.tileWidth : nil, height: style.tileHeight > 0 ? style.tileHeight : nil, alignment: .top)
        .contentShape(Rectangle())
        .help("\(smartFolder.name) • \(smartFolder.rule.displaySummary) (\(evaluatedApps.count) apps)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(smartFolder.name) smart folder")
        .accessibilityValue("\(evaluatedApps.count) matching apps")
        .accessibilityHint("Click to open Smart Folder")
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
            onOpen(smartFolder)
        }
        .contextMenu {
            Button {
                onOpen(smartFolder)
            } label: {
                Label("Open Smart Folder", systemImage: "folder")
            }

            Button {
                onEditRule(smartFolder.id)
            } label: {
                Label("Edit Smart Rule…", systemImage: "slider.horizontal.3")
            }

            Divider()

            Button(role: .destructive) {
                onDelete(smartFolder.id)
            } label: {
                Label("Remove Smart Folder", systemImage: "trash")
            }
        }
    }
}

/// Pure `Equatable` pinned folder, file, or Apple Shortcut tile.
struct PinnedItemTileView: View, Equatable {
    let item: PinnedItem
    let style: TileStyleProps
    let isSelected: Bool
    let iconCacheService: IconCacheService
    let onOpen: (PinnedItem) -> Void
    let onRemove: (UUID) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    nonisolated static func == (lhs: PinnedItemTileView, rhs: PinnedItemTileView) -> Bool {
        lhs.item == rhs.item
            && lhs.style == rhs.style
            && lhs.isSelected == rhs.isSelected
    }

    private var iconSize: CGFloat { style.iconSize }
    private var accentColor: Color { style.resolvedAccentColor }
    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        VStack(spacing: 3) {
            ZStack(alignment: .bottomTrailing) {
                AsyncPinnedIconView(item: item, size: iconSize, iconCacheService: iconCacheService)
                    .scaleEffect(isHovering ? 1.03 : 1.0)

                if item.kind == .shortcut {
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(3.5)
                        .background(Color.black.opacity(0.50), in: Circle())
                        .offset(x: -1, y: -1)
                }
            }
            .frame(width: iconSize + 12, height: iconSize + 8)
            .background {
                if isSelected || isHovering {
                    let fill = isSelected
                        ? (isDark ? Color.white.opacity(0.13) : Color.black.opacity(0.09))
                        : (isDark ? Color.white.opacity(0.075) : Color.black.opacity(0.055))
                    let stroke = isSelected
                        ? accentColor.opacity(0.55)
                        : (isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.08))
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(fill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(stroke, lineWidth: 0.5)
                        )
                }
            }

            if style.showLabels {
                Text(item.title)
                    .font(style.fontChoice.font(size: style.labelFontSize, weight: style.labelWeight))
                    .foregroundStyle(.primary)
                    .lineLimit(style.labelLineLimit)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: max(92, max(style.tileWidth - 8, iconSize + 24)))
                    .tileLabelShadow(isFullscreen: style.isFullscreen, isDark: isDark)
            }

            if style.showRunningIndicators {
                Color.clear
                    .frame(width: 4, height: 4)
                    .padding(.top, 2)
            }
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 2)
        .frame(width: style.tileWidth > 0 ? style.tileWidth : nil, height: style.tileHeight > 0 ? style.tileHeight : nil, alignment: .top)
        .contentShape(Rectangle())
        .help("\(item.title) (\(item.kind.displayName))")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.title), \(item.kind.displayName)")
        .accessibilityHint("Click to open pinned item")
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
            onOpen(item)
        }
        .contextMenu {
            Button {
                onOpen(item)
            } label: {
                Label("Open \(item.title)", systemImage: "arrow.up.forward.app")
            }

            if let path = item.targetPath {
                Button {
                    AppLauncherService.revealInFinder(url: URL(fileURLWithPath: path))
                } label: {
                    Label("Reveal in Finder", systemImage: "finder")
                }
            }

            Divider()

            Button(role: .destructive) {
                onRemove(item.id)
            } label: {
                Label("Unpin from GlassPad", systemImage: "pin.slash")
            }
        }
    }
}

/// Static non-scrolling mini-icon layout replacing heavyweight nested `LazyVGrid` inside folder tiles.
private struct StaticMiniIconGrid: View {
    let apps: [AppItem]
    let columns: Int
    let miniSize: CGFloat
    let gap: CGFloat
    let appearanceMode: IconAppearanceMode
    let uniformSquircle: Bool
    let accentColor: CodableColor
    let iconCacheService: IconCacheService

    var body: some View {
        let rows = Int(ceil(Double(apps.count) / Double(max(1, columns))))
        VStack(alignment: .center, spacing: gap) {
            ForEach(0..<rows, id: \.self) { rowIdx in
                let start = rowIdx * columns
                let end = min(start + columns, apps.count)
                HStack(spacing: gap) {
                    ForEach(start..<end, id: \.self) { idx in
                        let app = apps[idx]
                        AsyncAppIconView(
                            app: app,
                            size: miniSize,
                            appearanceMode: appearanceMode,
                            uniformSquircle: uniformSquircle,
                            accentColor: accentColor,
                            customOverride: nil,
                            iconCacheService: iconCacheService
                        )
                        .equatable()
                        .clipShape(RoundedRectangle(cornerRadius: miniSize * 0.22, style: .continuous))
                    }
                }
            }
        }
    }
}
