import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO

enum BackdropImageError: LocalizedError, Sendable {
    case invalidImageFile
    case fileTooLarge

    var errorDescription: String? {
        switch self {
        case .invalidImageFile:
            return "The selected file could not be read as an image."
        case .fileTooLarge:
            return "Backdrop image exceeds the 25 MB limit."
        }
    }
}

/// Downsamples, blurs, and caches desktop wallpaper or custom backdrop images off the main thread.
actor BackdropImageService {
    static let shared = BackdropImageService()
    private static let maxImportBytes = 25 * 1024 * 1024
    private static let maxCacheEntries = 8

    private struct CacheKey: Equatable {
        let path: String
        let modifiedTime: TimeInterval
        let blurBucket: Int
        let sizeBucket: Int
    }

    private struct CacheEntry {
        let key: CacheKey
        let image: CGImage
        var tick: UInt64
    }

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private var entries: [CacheEntry] = []
    private var accessTick: UInt64 = 0

    func renderBackdrop(
        source: BackdropSource,
        customPath: String?,
        screenWallpaperURL: URL?,
        blurAmount: Double,
        targetSize: CGSize
    ) -> CGImage? {
        let resolvedURL: URL?
        switch source {
        case .liveWindowBlur:
            return nil
        case .desktopWallpaper:
            resolvedURL = screenWallpaperURL?.standardizedFileURL
        case .customImage:
            if let customPath,
               !customPath.isEmpty,
               let backdropsDir = try? Self.backdropsDirectoryURL() {
                let candidate = URL(fileURLWithPath: customPath).resolvingSymlinksInPath().standardizedFileURL
                let basePrefix = backdropsDir.resolvingSymlinksInPath().standardizedFileURL.path
                let normalizedPrefix = basePrefix.hasSuffix("/") ? basePrefix : basePrefix + "/"
                resolvedURL = candidate.path.hasPrefix(normalizedPrefix) ? candidate : nil
            } else {
                resolvedURL = nil
            }
        }

        guard let url = resolvedURL,
              url.isFileURL,
              FileManager.default.isReadableFile(atPath: url.path) else {
            return nil
        }

        let mtime = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)?
            .timeIntervalSince1970 ?? 0
        let blurBucket = Int((min(max(blurAmount, 0), 1) * 100).rounded())
        let maxDim = Int(min(1920, max(640, max(targetSize.width, targetSize.height))))
        let sizeBucket = (maxDim / 64) * 64

        let key = CacheKey(path: url.path, modifiedTime: mtime, blurBucket: blurBucket, sizeBucket: sizeBucket)
        if let idx = entries.firstIndex(where: { $0.key == key }) {
            accessTick &+= 1
            entries[idx].tick = accessTick
            return entries[idx].image
        }

        guard let sourceRef = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }

        let thumbOpts: [CFString: Any] = [
            kCGImageSourceThumbnailMaxPixelSize: maxDim,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let baseImage = CGImageSourceCreateThumbnailAtIndex(sourceRef, 0, thumbOpts as CFDictionary) else {
            return nil
        }

        let finalImage: CGImage
        let sigma = Float(min(max(blurAmount, 0), 1) * 36.0)
        if sigma > 0.25 {
            let ciInput = CIImage(cgImage: baseImage)
            let filter = CIFilter.gaussianBlur()
            filter.inputImage = ciInput.clampedToExtent()
            filter.radius = sigma
            if let output = filter.outputImage?.cropped(to: ciInput.extent),
               let rendered = ciContext.createCGImage(output, from: ciInput.extent) {
                finalImage = rendered
            } else {
                finalImage = baseImage
            }
        } else {
            finalImage = baseImage
        }

        accessTick &+= 1
        if entries.count >= Self.maxCacheEntries,
           let lruIndex = entries.indices.min(by: { entries[$0].tick < entries[$1].tick }) {
            entries.remove(at: lruIndex)
        }
        entries.append(CacheEntry(key: key, image: finalImage, tick: accessTick))
        return finalImage
    }

    static func backdropsDirectoryURL() throws -> URL {
        let appSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let dir = appSupport
            .appendingPathComponent("com.151kmh.GlassPad", isDirectory: true)
            .appendingPathComponent("Backdrops", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func importCustomBackdrop(from sourceURL: URL) throws -> URL {
        let canonical = sourceURL.resolvingSymlinksInPath().standardizedFileURL
        let fm = FileManager.default
        guard canonical.isFileURL, fm.isReadableFile(atPath: canonical.path) else {
            throw BackdropImageError.invalidImageFile
        }

        let attrs = try fm.attributesOfItem(atPath: canonical.path)
        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        guard size > 0, size <= maxImportBytes else {
            throw size > maxImportBytes ? BackdropImageError.fileTooLarge : BackdropImageError.invalidImageFile
        }

        guard let sourceRef = CGImageSourceCreateWithURL(canonical as CFURL, nil),
              CGImageSourceGetCount(sourceRef) > 0 else {
            throw BackdropImageError.invalidImageFile
        }

        let ext = canonical.pathExtension.isEmpty ? "png" : canonical.pathExtension.lowercased()
        let dir = try backdropsDirectoryURL()
        let destURL = dir.appendingPathComponent("backdrop-\(UUID().uuidString).\(ext)", isDirectory: false)
        try fm.copyItem(at: canonical, to: destURL)
        return destURL
    }

    static func clearCustomBackdrop(at path: String?) {
        guard let path, !path.isEmpty,
              let dir = try? backdropsDirectoryURL() else {
            return
        }
        let dirPrefix = dir.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        let target = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
        guard target.path.hasPrefix(dirPrefix) else { return }
        try? FileManager.default.removeItem(at: target)
    }
}
