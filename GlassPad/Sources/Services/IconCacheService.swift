import AppKit
import CryptoKit
import Foundation
import ImageIO
import os
import UniformTypeIdentifiers

/// Rendering parameters affecting icon cache key and appearance harmonization.
struct IconRenderOptions: Hashable, Sendable {
    var pixelSize: Int
    var backingScale: Double
    var appearanceMode: IconAppearanceMode
    var uniformSquircle: Bool
    var isDarkAppearance: Bool
    var accentColor: CodableColor
    var customOverride: CustomIconOverride?

    init(
        pixelSize: Int = 256,
        backingScale: Double = 2.0,
        appearanceMode: IconAppearanceMode = .system,
        uniformSquircle: Bool = false,
        isDarkAppearance: Bool = true,
        accentColor: CodableColor = .defaultOcean,
        customOverride: CustomIconOverride? = nil
    ) {
        self.pixelSize = pixelSize
        self.backingScale = backingScale
        self.appearanceMode = appearanceMode
        self.uniformSquircle = uniformSquircle
        self.isDarkAppearance = isDarkAppearance
        self.accentColor = accentColor
        self.customOverride = customOverride
    }

    var cacheSignature: String {
        let overrideSig = customOverride?.cacheSignature ?? "none"
        return "\(pixelSize)|\(Int(backingScale * 10))|\(appearanceMode.rawValue)|\(uniformSquircle)|\(isDarkAppearance)|\(accentColor.cacheKey)|\(overrideSig)"
    }
}

/// Asynchronous, two-tier (lock-free fast memory + disk PNG) icon cache rendering exact Retina bitmaps off the main thread.
actor IconCacheService {
    private final class SendableCGImageCache: Sendable {
        private struct Slot: Sendable {
            var key: String
            var image: CGImage?
            var cost: Int
            var prev: Int
            var next: Int
        }

        private struct State: Sendable {
            var slots: [Slot] = []
            var map: [String: Int] = [:]
            var freeList: [Int] = []
            var head: Int = -1
            var tail: Int = -1
            var totalCost: Int = 0
        }

        private let countLimit: Int
        private let totalCostLimit: Int
        private let state = OSAllocatedUnfairLock<State>(initialState: State())

        init(countLimit: Int, totalCostLimit: Int) {
            self.countLimit = max(8, countLimit)
            self.totalCostLimit = max(0, totalCostLimit)
        }

        var count: Int {
            state.withLock { $0.map.count }
        }

        var currentCostBytes: Int {
            state.withLock { $0.totalCost }
        }

        func object(forKey key: String) -> CGImage? {
            state.withLock { st in
                guard let idx = st.map[key], let image = st.slots[idx].image else {
                    return nil
                }
                if st.head != idx {
                    Self.detach(idx, state: &st)
                    Self.pushFront(idx, state: &st)
                }
                return image
            }
        }

        func setObject(_ image: CGImage, forKey key: String) {
            let cost = max(1, image.bytesPerRow * image.height)
            state.withLock { st in
                if let existingIdx = st.map[key] {
                    st.totalCost += cost - st.slots[existingIdx].cost
                    st.slots[existingIdx].image = image
                    st.slots[existingIdx].cost = cost
                    if st.head != existingIdx {
                        Self.detach(existingIdx, state: &st)
                        Self.pushFront(existingIdx, state: &st)
                    }
                } else {
                    let newIdx: Int
                    if let reused = st.freeList.popLast() {
                        newIdx = reused
                        st.slots[newIdx] = Slot(key: key, image: image, cost: cost, prev: -1, next: -1)
                    } else {
                        newIdx = st.slots.count
                        st.slots.append(Slot(key: key, image: image, cost: cost, prev: -1, next: -1))
                    }
                    st.map[key] = newIdx
                    st.totalCost += cost
                    Self.pushFront(newIdx, state: &st)
                }

                while st.tail != -1 && (
                    st.map.count > countLimit || (totalCostLimit > 0 && st.totalCost > totalCostLimit && st.map.count > 1)
                ) {
                    let lruIdx = st.tail
                    let lruKey = st.slots[lruIdx].key
                    st.totalCost -= st.slots[lruIdx].cost
                    Self.detach(lruIdx, state: &st)
                    st.map.removeValue(forKey: lruKey)
                    st.slots[lruIdx].key = ""
                    st.slots[lruIdx].image = nil
                    st.slots[lruIdx].cost = 0
                    st.freeList.append(lruIdx)
                }
            }
        }

        @discardableResult
        func removeAllObjects() -> Int {
            state.withLock { st in
                let evicted = st.map.count
                st.slots.removeAll(keepingCapacity: false)
                st.map.removeAll(keepingCapacity: false)
                st.freeList.removeAll(keepingCapacity: false)
                st.head = -1
                st.tail = -1
                st.totalCost = 0
                return evicted
            }
        }

        private static func detach(_ idx: Int, state st: inout State) {
            let prev = st.slots[idx].prev
            let next = st.slots[idx].next
            if prev != -1 {
                st.slots[prev].next = next
            } else {
                st.head = next
            }
            if next != -1 {
                st.slots[next].prev = prev
            } else {
                st.tail = prev
            }
            st.slots[idx].prev = -1
            st.slots[idx].next = -1
        }

        private static func pushFront(_ idx: Int, state st: inout State) {
            st.slots[idx].prev = -1
            st.slots[idx].next = st.head
            if st.head != -1 {
                st.slots[st.head].prev = idx
            }
            st.head = idx
            if st.tail == -1 {
                st.tail = idx
            }
        }
    }

    private nonisolated static let nativeBitmapInfo: UInt32 = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

    private let maxDiskBytes: UInt64 = 96 * 1024 * 1024
    private let maxCustomIconInputBytes = 10 * 1024 * 1024
    private var writesSinceLastPrune = 0

    private let fastCache: SendableCGImageCache
    private(set) var lastTrimDate: Date?
    private let diskDirectory: URL
    private let customIconsDirectory: URL
    private let fileManager = FileManager.default

    init(
        cacheRootDirectory: URL? = nil,
        customIconsDirectory: URL? = nil,
        memoryCountLimit: Int = 500,
        memoryCostLimitBytes: Int = 128 * 1024 * 1024
    ) {
        self.fastCache = SendableCGImageCache(countLimit: memoryCountLimit, totalCostLimit: memoryCostLimitBytes)
        let fm = FileManager.default
        if let cacheRootDirectory {
            self.diskDirectory = cacheRootDirectory
        } else {
            let cachesBase = fm.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? fm.temporaryDirectory
            self.diskDirectory = cachesBase
                .appendingPathComponent("com.151kmh.GlassPad", isDirectory: true)
                .appendingPathComponent("Icons", isDirectory: true)
        }

        if let customIconsDirectory {
            self.customIconsDirectory = customIconsDirectory
        } else {
            let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
            self.customIconsDirectory = appSupport
                .appendingPathComponent("com.151kmh.GlassPad", isDirectory: true)
                .appendingPathComponent("CustomIcons", isDirectory: true)
        }

        try? fm.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: self.customIconsDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    /// Lock-free synchronous fast-tier hit check for 120Hz grid cell rendering (zero SHA256 overhead).
    nonisolated func cachedIcon(for app: AppItem, options: IconRenderOptions) -> CGImage? {
        fastCache.object(forKey: Self.memoryCacheKey(for: app, options: options))
    }

    nonisolated func cachedPinnedIcon(for item: PinnedItem, pixelSize: Int) -> CGImage? {
        fastCache.object(forKey: Self.pinnedCacheKey(for: item, pixelSize: pixelSize))
    }

    func hasWarmedIcons() -> Bool {
        fastCache.count > 0
    }

    /// Pre-renders visible app icons into `fastCache` and disk PNGs off the main thread.
    func prewarmIcons(
        for apps: [AppItem],
        baseOptions: IconRenderOptions,
        customizationsByAppID: [String: AppCustomization]
    ) async {
        var renderedCount = 0
        for app in apps {
            var opts = baseOptions
            opts.customOverride = customizationsByAppID[app.id]?.customIcon
            if fastCache.object(forKey: Self.memoryCacheKey(for: app, options: opts)) == nil {
                _ = icon(for: app, options: opts)
                renderedCount += 1
                if renderedCount % 4 == 0 {
                    await Task.yield()
                }
            }
        }
        if writesSinceLastPrune > 0 {
            writesSinceLastPrune = 0
            pruneDiskCacheIfNeeded()
        }
    }

    /// Loads or renders an exact-pixel Retina `CGImage` for an application off the main thread.
    func icon(for app: AppItem, options: IconRenderOptions = IconRenderOptions()) -> CGImage? {
        let memKey = Self.memoryCacheKey(for: app, options: options)

        if let fast = fastCache.object(forKey: memKey) {
            return fast
        }

        let diskKey = Self.diskCacheKey(for: app, options: options)
        let diskURL = diskDirectory.appendingPathComponent("\(diskKey).png", isDirectory: false)
        if let diskImage = loadPNGFromDisk(at: diskURL), diskImage.width > 0, diskImage.height > 0 {
            let exact = (diskImage.width == options.pixelSize && diskImage.height == options.pixelSize)
                ? diskImage
                : (normalizeToSRGB(diskImage, size: options.pixelSize) ?? diskImage)
            fastCache.setObject(exact, forKey: memKey)
            return exact
        }

        guard let baseImage = loadBaseCGImage(for: app, options: options),
              baseImage.width > 0,
              baseImage.height > 0 else {
            return nil
        }

        let finalImage = applyAppearanceTreatment(to: baseImage, options: options) ?? baseImage
        fastCache.setObject(finalImage, forKey: memKey)
        savePNGToDisk(finalImage, at: diskURL)
        writesSinceLastPrune += 1
        if writesSinceLastPrune >= 32 {
            writesSinceLastPrune = 0
            pruneDiskCacheIfNeeded()
        }
        return finalImage
    }

    /// Renders an icon for a pinned folder, file, or Apple Shortcut.
    func icon(forPinnedItem item: PinnedItem, pixelSize: Int = 256) -> CGImage? {
        let key = Self.pinnedCacheKey(for: item, pixelSize: pixelSize)
        if let fast = fastCache.object(forKey: key) {
            return fast
        }

        if let path = item.targetPath, fileManager.fileExists(atPath: path) {
            if let img = Self.extractIconCGImage(forFileAt: URL(fileURLWithPath: path), pixelSize: pixelSize, backingScale: 2.0) {
                fastCache.setObject(img, forKey: key)
                return img
            }
        }

        let bg: CodableColor = item.kind == .shortcut ? .amethyst : .defaultOcean
        if let generated = renderSymbolSquircle(
            symbolName: item.symbolName,
            symbolColor: CodableColor(red: 1, green: 1, blue: 1),
            backgroundColor: bg,
            pixelSize: pixelSize
        ) {
            fastCache.setObject(generated, forKey: key)
            return generated
        }
        return nil
    }

    /// Sheds decoded in-memory `CGImage`s when GlassPad is idle while preserving disk PNGs.
    @discardableResult
    func trimMemoryCache() -> Int {
        let evictedCount = fastCache.removeAllObjects()
        lastTrimDate = Date()
        return evictedCount
    }

    func memoryCacheCount() -> Int {
        fastCache.count
    }

    func memoryCacheCostBytes() -> Int {
        fastCache.currentCostBytes
    }

    /// Validates and imports a user-chosen `.png`, `.icns`, `.jpg`, or `.tiff` icon into GlassPad's local store.
    func importCustomIcon(from sourceURL: URL, forAppID appID: String) throws -> CustomIconOverride {
        let canonical = sourceURL.resolvingSymlinksInPath().standardizedFileURL
        guard canonical.isFileURL, fileManager.fileExists(atPath: canonical.path) else {
            throw BackupValidationError.invalidCustomIconPath(sourceURL.lastPathComponent)
        }
        let ext = canonical.pathExtension.lowercased()
        guard ["png", "icns", "jpg", "jpeg", "tiff", "tif"].contains(ext) else {
            throw BackupValidationError.invalidCustomIconPath(sourceURL.lastPathComponent)
        }
        let attrs = try fileManager.attributesOfItem(atPath: canonical.path)
        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        guard size > 0, size <= maxCustomIconInputBytes else {
            throw BackupValidationError.payloadTooLarge(maxBytes: maxCustomIconInputBytes)
        }

        guard let nsImage = NSImage(contentsOf: canonical),
              let rendered = renderNSImageToSRGB(nsImage, pixelSize: 512) else {
            throw BackupValidationError.invalidCustomIconPath(sourceURL.lastPathComponent)
        }

        let digest = SHA256.hash(data: Data(appID.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        let stamp = Int64(Date().timeIntervalSince1970)
        let filename = "icon-\(digest)-\(stamp).png"
        _ = try StateValidator.validateSafeCustomIconFilename(filename)

        let destURL = customIconsDirectory.appendingPathComponent(filename, isDirectory: false)
        savePNGToDisk(rendered, at: destURL)
        return .imageFile(filename: filename, updatedAt: Date())
    }

    func removeCustomIcon(filename: String) {
        guard let safeName = try? StateValidator.validateSafeCustomIconFilename(filename) else { return }
        let url = customIconsDirectory.appendingPathComponent(safeName, isDirectory: false)
        try? fileManager.removeItem(at: url)
    }

    func clearCache() {
        fastCache.removeAllObjects()
        guard let files = try? fileManager.contentsOfDirectory(at: diskDirectory, includingPropertiesForKeys: nil) else {
            return
        }
        for file in files {
            try? fileManager.removeItem(at: file)
        }
    }

    func cacheDiskSizeBytes() -> UInt64 {
        guard let files = try? fileManager.contentsOfDirectory(
            at: diskDirectory,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else {
            return 0
        }
        var total: UInt64 = 0
        for file in files {
            if let values = try? file.resourceValues(forKeys: [.fileSizeKey]),
               let size = values.fileSize {
                total += UInt64(max(0, size))
            }
        }
        return total
    }

    // MARK: - Private Helpers

    private nonisolated static func memoryCacheKey(for app: AppItem, options: IconRenderOptions) -> String {
        let stamp = Int64(app.lastModified.timeIntervalSince1970)
        return "\(app.id)|\(app.bundleURL.path)|\(stamp)|\(options.cacheSignature)"
    }

    private nonisolated static func diskCacheKey(for app: AppItem, options: IconRenderOptions) -> String {
        let stamp = Int64(app.lastModified.timeIntervalSince1970)
        let raw = "\(app.bundleURL.path)|\(stamp)|\(options.cacheSignature)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func pinnedCacheKey(for item: PinnedItem, pixelSize: Int) -> String {
        "pinned-\(item.id.uuidString)-\(item.kind.rawValue)-\(item.symbolName)-\(pixelSize)"
    }

    private func loadBaseCGImage(for app: AppItem, options: IconRenderOptions) -> CGImage? {
        let targetPixels = max(64, options.pixelSize)
        if let override = options.customOverride {
            switch override {
            case .imageFile(let filename, _):
                if let safeName = try? StateValidator.validateSafeCustomIconFilename(filename) {
                    let customURL = customIconsDirectory.appendingPathComponent(safeName, isDirectory: false)
                    if let img = loadPNGFromDisk(at: customURL) {
                        return normalizeToSRGB(img, size: targetPixels) ?? img
                    }
                }
            case .sfSymbol(let symbolName, let symColor, let bgColor):
                if let generated = renderSymbolSquircle(
                    symbolName: symbolName,
                    symbolColor: symColor,
                    backgroundColor: bgColor,
                    pixelSize: targetPixels
                ) {
                    return generated
                }
            }
        }

        if app.isUnmountedVolume || !fileManager.fileExists(atPath: app.bundleURL.path) {
            return renderSymbolSquircle(
                symbolName: "externaldrive.badge.xmark",
                symbolColor: CodableColor(red: 0.9, green: 0.9, blue: 0.95),
                backgroundColor: .slateGraphite,
                pixelSize: targetPixels
            )
        }

        return Self.extractIconCGImage(
            forFileAt: app.bundleURL,
            pixelSize: targetPixels,
            backingScale: options.backingScale,
            isDarkAppearance: options.isDarkAppearance
        )
    }

    nonisolated private static func extractIconCGImage(
        forFileAt url: URL,
        pixelSize: Int,
        backingScale: Double,
        isDarkAppearance: Bool = true
    ) -> CGImage? {
        let appearance = NSAppearance(named: isDarkAppearance ? .darkAqua : .aqua)
        var rawImage: CGImage?
        var fallbackNSImage: NSImage?

        let extract = {
            let nsImage = NSWorkspace.shared.icon(forFile: url.path)
            guard nsImage.size.width > 0, nsImage.size.height > 0 else { return }

            let pointDimension = CGFloat(pixelSize) / max(1.0, backingScale)
            let proposedSize = NSSize(width: pointDimension, height: pointDimension)
            var proposedRect = NSRect(origin: .zero, size: proposedSize)

            if let direct = nsImage.cgImage(forProposedRect: &proposedRect, context: nil, hints: [
                .ctm: NSAffineTransform()
            ]),
               direct.width >= pixelSize / 2 && direct.height >= pixelSize / 2 {
                rawImage = direct
            } else {
                fallbackNSImage = nsImage
            }
        }
        if let appearance {
            appearance.performAsCurrentDrawingAppearance(extract)
        } else {
            extract()
        }

        if let direct = rawImage {
            if direct.width == pixelSize && direct.height == pixelSize {
                return direct
            }
            return normalizeImageToSRGB(direct, size: pixelSize) ?? direct
        }

        if let nsImage = fallbackNSImage {
            var rendered: CGImage?
            let drawWork = {
                rendered = renderImageToSRGB(nsImage, pixelSize: pixelSize)
            }
            if let appearance {
                appearance.performAsCurrentDrawingAppearance(drawWork)
            } else {
                drawWork()
            }
            return rendered
        }

        return nil
    }

    nonisolated private static func normalizeImageToSRGB(_ image: CGImage, size: Int) -> CGImage? {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: size,
                  height: size,
                  bitsPerComponent: 8,
                  bytesPerRow: size * 4,
                  space: colorSpace,
                  bitmapInfo: nativeBitmapInfo
              ) else {
            return nil
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        return ctx.makeImage()
    }

    nonisolated private static func renderImageToSRGB(_ nsImage: NSImage, pixelSize: Int) -> CGImage? {
        guard nsImage.size.width > 0, nsImage.size.height > 0,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: pixelSize,
                  height: pixelSize,
                  bitsPerComponent: 8,
                  bytesPerRow: pixelSize * 4,
                  space: colorSpace,
                  bitmapInfo: nativeBitmapInfo
              ) else {
            return nil
        }

        ctx.interpolationQuality = .high
        let graphicsContext = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphicsContext
        nsImage.draw(
            in: NSRect(origin: .zero, size: NSSize(width: pixelSize, height: pixelSize)),
            from: .zero,
            operation: .copy,
            fraction: 1.0
        )
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    private func renderNSImageToSRGB(_ nsImage: NSImage, pixelSize: Int) -> CGImage? {
        Self.renderImageToSRGB(nsImage, pixelSize: pixelSize)
    }

    private func renderSymbolSquircle(
        symbolName: String,
        symbolColor: CodableColor,
        backgroundColor: CodableColor,
        pixelSize: Int
    ) -> CGImage? {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: pixelSize,
                  height: pixelSize,
                  bitsPerComponent: 8,
                  bytesPerRow: pixelSize * 4,
                  space: colorSpace,
                  bitmapInfo: Self.nativeBitmapInfo
              ) else {
            return nil
        }

        let s = CGFloat(pixelSize)
        let inset = s * 0.08
        let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
        let radius = rect.width * 0.225
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()

        let topColor = backgroundColor.nsColor.blended(withFraction: 0.22, of: .white)?.cgColor ?? backgroundColor.nsColor.cgColor
        let bottomColor = backgroundColor.nsColor.blended(withFraction: 0.22, of: .black)?.cgColor ?? backgroundColor.nsColor.cgColor
        if let grad = CGGradient(colorsSpace: colorSpace, colors: [topColor, bottomColor] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: rect.maxY), end: CGPoint(x: 0, y: rect.minY), options: [])
        }
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(path)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.32).cgColor)
        ctx.setLineWidth(max(1.5, s * 0.012))
        ctx.strokePath()
        ctx.restoreGState()

        if let symImage = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: s * 0.44, weight: .semibold)) {
            let tinted = NSImage(size: symImage.size, flipped: false) { drawRect in
                symImage.draw(in: drawRect)
                symbolColor.nsColor.set()
                drawRect.fill(using: .sourceAtop)
                return true
            }

            let graphicsContext = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphicsContext
            let symDim = s * 0.48
            let symRect = NSRect(
                x: (s - symDim) / 2,
                y: (s - symDim) / 2,
                width: symDim,
                height: symDim
            )
            tinted.draw(in: symRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            NSGraphicsContext.restoreGraphicsState()
        }

        return ctx.makeImage()
    }

    private func applyAppearanceTreatment(to source: CGImage, options: IconRenderOptions) -> CGImage? {
        guard options.uniformSquircle || options.appearanceMode != .system else {
            return source
        }

        let size = source.width
        guard size > 0,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: size,
                  height: size,
                  bitsPerComponent: 8,
                  bytesPerRow: size * 4,
                  space: colorSpace,
                  bitmapInfo: Self.nativeBitmapInfo
              ) else {
            return source
        }

        let s = CGFloat(size)
        let squircleInset = s * 0.095
        let squircleRect = CGRect(x: squircleInset, y: squircleInset, width: s - squircleInset * 2, height: s - squircleInset * 2)
        let squircleRadius = squircleRect.width * 0.225
        let squirclePath = CGPath(roundedRect: squircleRect, cornerWidth: squircleRadius, cornerHeight: squircleRadius, transform: nil)

        if options.uniformSquircle || (options.appearanceMode == .matchDarkLight && options.isDarkAppearance) || options.appearanceMode == .clearGlass {
            ctx.saveGState()
            ctx.addPath(squirclePath)
            ctx.clip()

            switch options.appearanceMode {
            case .clearGlass:
                ctx.setFillColor(NSColor.white.withAlphaComponent(options.isDarkAppearance ? 0.14 : 0.30).cgColor)
                ctx.fill(squircleRect)
            case .matchDarkLight:
                let fill = options.isDarkAppearance
                    ? NSColor(calibratedRed: 0.12, green: 0.14, blue: 0.18, alpha: 0.88).cgColor
                    : NSColor(calibratedWhite: 0.96, alpha: 0.72).cgColor
                ctx.setFillColor(fill)
                ctx.fill(squircleRect)
            case .accentTinted:
                ctx.setFillColor(options.accentColor.nsColor.withAlphaComponent(0.24).cgColor)
                ctx.fill(squircleRect)
            case .system:
                if options.uniformSquircle {
                    ctx.setFillColor(NSColor.white.withAlphaComponent(options.isDarkAppearance ? 0.10 : 0.26).cgColor)
                    ctx.fill(squircleRect)
                }
            }
            ctx.restoreGState()
        }

        ctx.saveGState()
        if options.uniformSquircle {
            ctx.addPath(squirclePath)
            ctx.clip()
        }
        let drawInset = options.uniformSquircle ? s * 0.13 : 0
        let drawRect = CGRect(x: drawInset, y: drawInset, width: s - drawInset * 2, height: s - drawInset * 2)
        ctx.interpolationQuality = .high
        if options.appearanceMode == .clearGlass {
            ctx.setAlpha(0.86)
        }
        ctx.draw(source, in: drawRect)
        ctx.restoreGState()

        if options.appearanceMode == .accentTinted {
            ctx.saveGState()
            ctx.clip(to: drawRect, mask: source)
            ctx.setBlendMode(.sourceAtop)
            ctx.setFillColor(options.accentColor.nsColor.withAlphaComponent(0.42).cgColor)
            ctx.fill(drawRect)
            ctx.restoreGState()
        } else if options.appearanceMode == .clearGlass {
            ctx.saveGState()
            ctx.addPath(squirclePath)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.38).cgColor)
            ctx.setLineWidth(max(1.5, s * 0.012))
            ctx.strokePath()
            ctx.restoreGState()
        }

        return ctx.makeImage()
    }

    private func normalizeToSRGB(_ image: CGImage, size: Int) -> CGImage? {
        guard size > 0,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: size,
                  height: size,
                  bitsPerComponent: 8,
                  bytesPerRow: size * 4,
                  space: colorSpace,
                  bitmapInfo: Self.nativeBitmapInfo
              ) else {
            return nil
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        return ctx.makeImage()
    }

    private func loadPNGFromDisk(at url: URL) -> CGImage? {
        guard let attrs = try? fileManager.attributesOfItem(atPath: url.path),
              let fileSize = (attrs[.size] as? NSNumber)?.intValue,
              fileSize > 0,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        let decodeOptions = [
            kCGImageSourceShouldCache: true,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary
        return CGImageSourceCreateImageAtIndex(source, 0, decodeOptions)
    }

    private func savePNGToDisk(_ image: CGImage, at url: URL) {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return
        }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
    }

    private func pruneDiskCacheIfNeeded() {
        guard let files = try? fileManager.contentsOfDirectory(
            at: diskDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .contentAccessDateKey]
        ) else {
            return
        }

        var entries: [(url: URL, size: UInt64, accessDate: Date)] = []
        var totalSize: UInt64 = 0

        for file in files {
            let vals = try? file.resourceValues(forKeys: [.fileSizeKey, .contentAccessDateKey])
            let size = UInt64(max(0, vals?.fileSize ?? 0))
            let date = vals?.contentAccessDate ?? Date.distantPast
            totalSize += size
            entries.append((file, size, date))
        }

        guard totalSize > maxDiskBytes else { return }

        entries.sort { $0.accessDate < $1.accessDate }
        for entry in entries {
            try? fileManager.removeItem(at: entry.url)
            totalSize = totalSize >= entry.size ? (totalSize - entry.size) : 0
            if totalSize <= (maxDiskBytes * 3) / 4 {
                break
            }
        }
    }
}
