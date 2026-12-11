#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// MARK: - Path Resolution

let fileManager = FileManager.default
let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
let projectRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()

let appIconSetURL = projectRoot
    .appendingPathComponent("GlassPad/Resources/Assets.xcassets/AppIcon.appiconset", isDirectory: true)
let scriptsAssetsURL = projectRoot
    .appendingPathComponent("scripts/assets", isDirectory: true)
let volumeIconSetURL = scriptsAssetsURL
    .appendingPathComponent("VolumeIcon.iconset", isDirectory: true)

try fileManager.createDirectory(at: appIconSetURL, withIntermediateDirectories: true)
try fileManager.createDirectory(at: scriptsAssetsURL, withIntermediateDirectories: true)
try fileManager.createDirectory(at: volumeIconSetURL, withIntermediateDirectories: true)

// MARK: - Drawing Helpers

func writePNG(_ image: NSImage, to url: URL, pixelSize: CGSize) throws {
    let width = Int(pixelSize.width)
    let height = Int(pixelSize.height)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "GlassPadAssetGen", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap"])
    }
    rep.size = NSSize(width: width, height: height)

    NSGraphicsContext.saveGraphicsState()
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
        throw NSError(domain: "GlassPadAssetGen", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create graphics context"])
    }
    NSGraphicsContext.current = ctx
    ctx.imageInterpolation = .high
    image.draw(in: NSRect(origin: .zero, size: rep.size), from: .zero, operation: .copy, fraction: 1.0)
    NSGraphicsContext.restoreGraphicsState()

    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "GlassPadAssetGen", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try data.write(to: url, options: .atomic)
}

func renderLiquidGlassAppIcon(canvasPixels: Int) -> NSImage {
    let size = NSSize(width: canvasPixels, height: canvasPixels)
    let image = NSImage(size: size)
    image.lockFocus()

    guard let cg = NSGraphicsContext.current?.cgContext else {
        image.unlockFocus()
        return image
    }

    let s = CGFloat(canvasPixels)
    // Standard macOS icon grid padding (~9.7% inset on 1024px)
    let inset = s * 0.09765625
    let bodyRect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = bodyRect.width * 0.225
    let squirclePath = NSBezierPath(roundedRect: bodyRect, xRadius: cornerRadius, yRadius: cornerRadius)

    // Soft outer drop shadow
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -s * 0.018),
        blur: s * 0.032,
        color: NSColor(calibratedWhite: 0, alpha: 0.34).cgColor
    )
    NSColor(calibratedRed: 0.08, green: 0.14, blue: 0.30, alpha: 1.0).setFill()
    squirclePath.fill()
    cg.restoreGState()

    // Clip to squircle
    cg.saveGState()
    squirclePath.addClip()

    // Rich Liquid Glass prismatic backdrop gradient (deep sapphire -> cobalt -> cyan-indigo)
    let bgGradient = NSGradient(colorsAndLocations:
        (NSColor(calibratedRed: 0.09, green: 0.16, blue: 0.38, alpha: 1.0), 0.0),
        (NSColor(calibratedRed: 0.11, green: 0.36, blue: 0.72, alpha: 1.0), 0.48),
        (NSColor(calibratedRed: 0.20, green: 0.62, blue: 0.90, alpha: 1.0), 1.0)
    )
    bgGradient?.draw(in: bodyRect, angle: 125)

    // Subtle secondary radial cyan-violet glow
    if let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
       let glow = CGGradient(
           colorsSpace: colorSpace,
           colors: [
               NSColor(calibratedRed: 0.42, green: 0.88, blue: 1.0, alpha: 0.55).cgColor,
               NSColor(calibratedRed: 0.48, green: 0.38, blue: 0.95, alpha: 0.0).cgColor
           ] as CFArray,
           locations: [0.0, 1.0]
       ) {
        cg.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: bodyRect.minX + bodyRect.width * 0.24, y: bodyRect.maxY - bodyRect.height * 0.22),
            startRadius: 0,
            endCenter: CGPoint(x: bodyRect.minX + bodyRect.width * 0.24, y: bodyRect.maxY - bodyRect.height * 0.22),
            endRadius: bodyRect.width * 0.72,
            options: []
        )
    }

    // Bottom-right warm amethyst refraction bloom
    if let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
       let bloom = CGGradient(
           colorsSpace: colorSpace,
           colors: [
               NSColor(calibratedRed: 0.56, green: 0.34, blue: 0.96, alpha: 0.42).cgColor,
               NSColor(calibratedRed: 0.15, green: 0.22, blue: 0.55, alpha: 0.0).cgColor
           ] as CFArray,
           locations: [0.0, 1.0]
       ) {
        cg.drawRadialGradient(
            bloom,
            startCenter: CGPoint(x: bodyRect.maxX - bodyRect.width * 0.18, y: bodyRect.minY + bodyRect.height * 0.18),
            startRadius: 0,
            endCenter: CGPoint(x: bodyRect.maxX - bodyRect.width * 0.18, y: bodyRect.minY + bodyRect.height * 0.18),
            endRadius: bodyRect.width * 0.65,
            options: []
        )
    }

    // Inner frosted glass card container
    let innerInset = bodyRect.width * 0.115
    let innerRect = bodyRect.insetBy(dx: innerInset, dy: innerInset)
    let innerPath = NSBezierPath(roundedRect: innerRect, xRadius: cornerRadius * 0.64, yRadius: cornerRadius * 0.64)
    NSColor(calibratedWhite: 1.0, alpha: 0.14).setFill()
    innerPath.fill()

    let innerStroke = NSBezierPath(roundedRect: innerRect.insetBy(dx: s * 0.002, dy: s * 0.002), xRadius: cornerRadius * 0.63, yRadius: cornerRadius * 0.63)
    innerStroke.lineWidth = max(1.0, s * 0.004)
    NSColor(calibratedWhite: 1.0, alpha: 0.34).setStroke()
    innerStroke.stroke()

    // 3x3 Frosted Glass Launcher Tile Grid
    let tileGridInset = innerRect.width * 0.14
    let gridRect = innerRect.insetBy(dx: tileGridInset, dy: tileGridInset)
    let gap = gridRect.width * 0.11
    let tileSize = (gridRect.width - gap * 2) / 3.0
    let tileRadius = tileSize * 0.26

    let tileTints: [[NSColor]] = [
        [
            NSColor(calibratedRed: 0.96, green: 0.98, blue: 1.0, alpha: 0.92),
            NSColor(calibratedRed: 0.52, green: 0.88, blue: 1.0, alpha: 0.90),
            NSColor(calibratedRed: 0.95, green: 0.97, blue: 1.0, alpha: 0.88)
        ],
        [
            NSColor(calibratedRed: 0.68, green: 0.85, blue: 1.0, alpha: 0.88),
            NSColor(calibratedRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.96),
            NSColor(calibratedRed: 0.64, green: 0.93, blue: 0.96, alpha: 0.88)
        ],
        [
            NSColor(calibratedRed: 0.94, green: 0.96, blue: 1.0, alpha: 0.86),
            NSColor(calibratedRed: 0.78, green: 0.74, blue: 1.0, alpha: 0.88),
            NSColor(calibratedRed: 0.96, green: 0.98, blue: 1.0, alpha: 0.90)
        ]
    ]

    for row in 0..<3 {
        for col in 0..<3 {
            let x = gridRect.minX + CGFloat(col) * (tileSize + gap)
            let y = gridRect.maxY - tileSize - CGFloat(row) * (tileSize + gap)
            let tileRect = NSRect(x: x, y: y, width: tileSize, height: tileSize)
            let tilePath = NSBezierPath(roundedRect: tileRect, xRadius: tileRadius, yRadius: tileRadius)

            cg.saveGState()
            cg.setShadow(
                offset: CGSize(width: 0, height: -s * 0.006),
                blur: s * 0.014,
                color: NSColor(calibratedRed: 0.04, green: 0.08, blue: 0.22, alpha: 0.26).cgColor
            )
            tileTints[row][col].setFill()
            tilePath.fill()
            cg.restoreGState()

            // Specular top bevel on each glass tile
            let bevelRect = tileRect.insetBy(dx: max(0.5, s * 0.002), dy: max(0.5, s * 0.002))
            let bevelPath = NSBezierPath(roundedRect: bevelRect, xRadius: tileRadius * 0.92, yRadius: tileRadius * 0.92)
            bevelPath.lineWidth = max(0.75, s * 0.003)
            NSColor(calibratedWhite: 1.0, alpha: 0.65).setStroke()
            bevelPath.stroke()
        }
    }

    // Top specular glass sheen arc across upper half
    let sheenRect = NSRect(
        x: bodyRect.minX - bodyRect.width * 0.1,
        y: bodyRect.midY + bodyRect.height * 0.04,
        width: bodyRect.width * 1.2,
        height: bodyRect.height * 0.7
    )
    let sheenPath = NSBezierPath(ovalIn: sheenRect)
    let sheenGrad = NSGradient(colorsAndLocations:
        (NSColor(calibratedWhite: 1.0, alpha: 0.28), 0.0),
        (NSColor(calibratedWhite: 1.0, alpha: 0.04), 0.7),
        (NSColor(calibratedWhite: 1.0, alpha: 0.0), 1.0)
    )
    cg.saveGState()
    sheenPath.addClip()
    sheenGrad?.draw(in: sheenRect, angle: -90)
    cg.restoreGState()

    // Outer specular glass rim inside squircle
    let rimRect = bodyRect.insetBy(dx: max(0.75, s * 0.004), dy: max(0.75, s * 0.004))
    let rimPath = NSBezierPath(roundedRect: rimRect, xRadius: cornerRadius * 0.98, yRadius: cornerRadius * 0.98)
    rimPath.lineWidth = max(1.0, s * 0.008)
    NSColor(calibratedWhite: 1.0, alpha: 0.42).setStroke()
    rimPath.stroke()

    cg.restoreGState()
    image.unlockFocus()
    return image
}

func renderDMGBitmapRep(scale: CGFloat) throws -> NSBitmapImageRep {
    let ptWidth: CGFloat = 660
    let ptHeight: CGFloat = 400
    let pxWidth = Int(ptWidth * scale)
    let pxHeight = Int(ptHeight * scale)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pxWidth,
        pixelsHigh: pxHeight,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .calibratedRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "GlassPadAssetGen", code: 10, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate DMG bitmap"])
    }
    rep.size = NSSize(width: ptWidth, height: ptHeight)

    NSGraphicsContext.saveGraphicsState()
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
        throw NSError(domain: "GlassPadAssetGen", code: 11, userInfo: [NSLocalizedDescriptionKey: "Failed to create DMG graphics context"])
    }
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    cg.scaleBy(x: scale, y: scale)

    let bounds = NSRect(x: 0, y: 0, width: ptWidth, height: ptHeight)

    // Clean light silver-mist backdrop so Finder's native black icon labels are crystal clear in Dark and Light mode.
    let bgGrad = NSGradient(colorsAndLocations:
        (NSColor(calibratedRed: 0.965, green: 0.974, blue: 0.988, alpha: 1.0), 0.0),
        (NSColor(calibratedRed: 0.922, green: 0.942, blue: 0.968, alpha: 1.0), 0.55),
        (NSColor(calibratedRed: 0.892, green: 0.918, blue: 0.955, alpha: 1.0), 1.0)
    )
    bgGrad?.draw(in: bounds, angle: -90)

    // Soft ambient radial highlights centered behind landing plates (y=205 in AppKit -> y=195 in Finder)
    let plateCenterY: CGFloat = 205
    if let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
       let halo = CGGradient(
           colorsSpace: colorSpace,
           colors: [
               NSColor(calibratedRed: 0.35, green: 0.62, blue: 0.95, alpha: 0.14).cgColor,
               NSColor(calibratedRed: 0.35, green: 0.62, blue: 0.95, alpha: 0.0).cgColor
           ] as CFArray,
           locations: [0.0, 1.0]
       ) {
        for centerX in [175.0, 485.0] {
            let c = CGPoint(x: centerX, y: plateCenterY)
            cg.drawRadialGradient(halo, startCenter: c, startRadius: 0, endCenter: c, endRadius: 120, options: [])
        }
    }

    // Subtle frosted Liquid Glass drop plates
    for centerX in [175.0, 485.0] {
        let plateRect = NSRect(x: centerX - 72, y: plateCenterY - 72, width: 144, height: 144)
        let platePath = NSBezierPath(roundedRect: plateRect, xRadius: 28, yRadius: 28)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(calibratedWhite: 0.0, alpha: 0.08)
        shadow.shadowBlurRadius = 14
        shadow.shadowOffset = NSSize(width: 0, height: -4)

        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        NSColor(calibratedWhite: 1.0, alpha: 0.72).setFill()
        platePath.fill()
        NSGraphicsContext.restoreGraphicsState()

        platePath.lineWidth = 1.0
        NSColor(calibratedRed: 0.78, green: 0.82, blue: 0.89, alpha: 0.9).setStroke()
        platePath.stroke()
    }

    // Clean drag-to-install arrow centered between landing plates
    let arrowPath = NSBezierPath()
    arrowPath.lineWidth = 2.6
    arrowPath.lineCapStyle = .round
    arrowPath.lineJoinStyle = .round
    arrowPath.move(to: NSPoint(x: 292, y: plateCenterY))
    arrowPath.line(to: NSPoint(x: 368, y: plateCenterY))
    arrowPath.move(to: NSPoint(x: 354, y: plateCenterY + 12))
    arrowPath.line(to: NSPoint(x: 370, y: plateCenterY))
    arrowPath.line(to: NSPoint(x: 354, y: plateCenterY - 12))
    NSColor(calibratedRed: 0.36, green: 0.41, blue: 0.49, alpha: 0.85).setStroke()
    arrowPath.stroke()

    let titleStyle = NSMutableParagraphStyle()
    titleStyle.alignment = .center

    let titleAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 26, weight: .semibold),
        .foregroundColor: NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.14, alpha: 1.0),
        .paragraphStyle: titleStyle
    ]
    NSString(string: "GlassPad").draw(in: NSRect(x: 0, y: 340, width: ptWidth, height: 34), withAttributes: titleAttrs)

    let subtitleAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
        .foregroundColor: NSColor(calibratedRed: 0.34, green: 0.37, blue: 0.43, alpha: 1.0),
        .paragraphStyle: titleStyle
    ]
    let appVersion = ProcessInfo.processInfo.environment["GLASSPAD_VERSION"] ?? "1.3.5"
    NSString(string: "Version \(appVersion)  •  Drag GlassPad into Applications to install  •  Made by 151kmh")
        .draw(in: NSRect(x: 0, y: 316, width: ptWidth, height: 20), withAttributes: subtitleAttrs)

    let footerAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 11, weight: .regular),
        .foregroundColor: NSColor(calibratedRed: 0.46, green: 0.49, blue: 0.56, alpha: 1.0),
        .paragraphStyle: titleStyle
    ]
    NSString(string: "Native Liquid Glass Launcher for macOS  •  © 2026 151kmh")
        .draw(in: NSRect(x: 0, y: 20, width: ptWidth, height: 18), withAttributes: footerAttrs)

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

// MARK: - Generate AppIcon.appiconset & VolumeIcon.icns

struct IconSpec {
    let filename: String
    let sizePt: String
    let scale: String
    let pixels: Int
}

let iconSpecs: [IconSpec] = [
    IconSpec(filename: "icon_16x16.png", sizePt: "16x16", scale: "1x", pixels: 16),
    IconSpec(filename: "icon_16x16@2x.png", sizePt: "16x16", scale: "2x", pixels: 32),
    IconSpec(filename: "icon_32x32.png", sizePt: "32x32", scale: "1x", pixels: 32),
    IconSpec(filename: "icon_32x32@2x.png", sizePt: "32x32", scale: "2x", pixels: 64),
    IconSpec(filename: "icon_128x128.png", sizePt: "128x128", scale: "1x", pixels: 128),
    IconSpec(filename: "icon_128x128@2x.png", sizePt: "128x128", scale: "2x", pixels: 256),
    IconSpec(filename: "icon_256x256.png", sizePt: "256x256", scale: "1x", pixels: 256),
    IconSpec(filename: "icon_256x256@2x.png", sizePt: "256x256", scale: "2x", pixels: 512),
    IconSpec(filename: "icon_512x512.png", sizePt: "512x512", scale: "1x", pixels: 512),
    IconSpec(filename: "icon_512x512@2x.png", sizePt: "512x512", scale: "2x", pixels: 1024),
]

let master1024 = renderLiquidGlassAppIcon(canvasPixels: 1024)
var renderedCache: [Int: NSImage] = [1024: master1024]

for spec in iconSpecs {
    let img: NSImage
    if let cached = renderedCache[spec.pixels] {
        img = cached
    } else {
        img = renderLiquidGlassAppIcon(canvasPixels: spec.pixels)
        renderedCache[spec.pixels] = img
    }
    let pxSize = CGSize(width: spec.pixels, height: spec.pixels)
    try writePNG(img, to: appIconSetURL.appendingPathComponent(spec.filename), pixelSize: pxSize)
    try writePNG(img, to: volumeIconSetURL.appendingPathComponent(spec.filename), pixelSize: pxSize)
}

let contentsImages = iconSpecs.map { spec in
    [
        "filename": spec.filename,
        "idiom": "mac",
        "scale": spec.scale,
        "size": spec.sizePt
    ]
}
let contentsPayload: [String: Any] = [
    "images": contentsImages,
    "info": [
        "author": "xcode",
        "version": 1
    ]
]
let contentsJSON = try JSONSerialization.data(withJSONObject: contentsPayload, options: [.prettyPrinted, .sortedKeys])
try contentsJSON.write(to: appIconSetURL.appendingPathComponent("Contents.json"), options: .atomic)

// Generate crisp 660x400 @ 72 DPI PNG (Finder Icon View interprets image pixels as 1:1 points).
let rep1x = try renderDMGBitmapRep(scale: 1.0)
if let pngData = rep1x.representation(using: .png, properties: [:]) {
    try pngData.write(to: scriptsAssetsURL.appendingPathComponent("dmg_background.png"), options: .atomic)
}
try? fileManager.removeItem(at: scriptsAssetsURL.appendingPathComponent("dmg_background.tiff"))

// Compile VolumeIcon.icns using iconutil
let icnsURL = scriptsAssetsURL.appendingPathComponent("VolumeIcon.icns")
let iconutilProc = Process()
iconutilProc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutilProc.arguments = ["-c", "icns", volumeIconSetURL.path, "-o", icnsURL.path]
try iconutilProc.run()
iconutilProc.waitUntilExit()
if iconutilProc.terminationStatus != 0 {
    throw NSError(domain: "GlassPadAssetGen", code: Int(iconutilProc.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "iconutil failed"])
}

try? fileManager.removeItem(at: volumeIconSetURL)
print("Generated AppIcon.appiconset, dmg_background.png (660x400 72DPI), and VolumeIcon.icns successfully.")
