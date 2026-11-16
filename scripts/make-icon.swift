#!/usr/bin/env swift
// Procedurally draws the Aide app icon and writes an .iconset directory.
// Usage: swift scripts/make-icon.swift <output.iconset>
// Then: iconutil -c icns <output.iconset> -o Aide.icns
import AppKit

let canvas: CGFloat = 1024

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// Draws the icon in a 1024×1024 coordinate space (origin bottom-left).
func drawIcon() {
    // Squircle-ish rounded square body following the macOS icon grid (824pt body, 100pt margin).
    let body = NSRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)

    // Drop shadow beneath the body.
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowBlurRadius = 28
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.set()
    color(0x2B2F86).setFill()
    bodyPath.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Background gradient: indigo → teal.
    NSGradient(colors: [color(0x5B5FEF), color(0x3A49C9), color(0x1D8FA6)],
               atLocations: [0, 0.55, 1], colorSpace: .sRGB)!
        .draw(in: bodyPath, angle: -65)

    // Soft top highlight.
    NSGraphicsContext.saveGraphicsState()
    bodyPath.addClip()
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.22), NSColor.white.withAlphaComponent(0)])!
        .draw(in: NSRect(x: 100, y: 560, width: 824, height: 364), angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    // Document sheet with a folded corner.
    let doc = NSRect(x: 292, y: 210, width: 440, height: 590)
    let fold: CGFloat = 112
    let radius: CGFloat = 36
    let sheet = NSBezierPath()
    sheet.move(to: NSPoint(x: doc.minX + radius, y: doc.minY))
    sheet.line(to: NSPoint(x: doc.maxX - radius, y: doc.minY))
    sheet.appendArc(withCenter: NSPoint(x: doc.maxX - radius, y: doc.minY + radius), radius: radius, startAngle: 270, endAngle: 360)
    sheet.line(to: NSPoint(x: doc.maxX, y: doc.maxY - fold))
    sheet.line(to: NSPoint(x: doc.maxX - fold, y: doc.maxY))
    sheet.line(to: NSPoint(x: doc.minX + radius, y: doc.maxY))
    sheet.appendArc(withCenter: NSPoint(x: doc.minX + radius, y: doc.maxY - radius), radius: radius, startAngle: 90, endAngle: 180)
    sheet.line(to: NSPoint(x: doc.minX, y: doc.minY + radius))
    sheet.appendArc(withCenter: NSPoint(x: doc.minX + radius, y: doc.minY + radius), radius: radius, startAngle: 180, endAngle: 270)
    sheet.close()

    NSGraphicsContext.saveGraphicsState()
    let docShadow = NSShadow()
    docShadow.shadowColor = NSColor.black.withAlphaComponent(0.30)
    docShadow.shadowBlurRadius = 30
    docShadow.shadowOffset = NSSize(width: 0, height: -14)
    docShadow.set()
    color(0xFBFCFF).setFill()
    sheet.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Folded corner flap.
    let flap = NSBezierPath()
    flap.move(to: NSPoint(x: doc.maxX - fold, y: doc.maxY))
    flap.line(to: NSPoint(x: doc.maxX - fold, y: doc.maxY - fold + 22))
    flap.appendArc(withCenter: NSPoint(x: doc.maxX - fold + 22, y: doc.maxY - fold + 22), radius: 22, startAngle: 180, endAngle: 270)
    flap.line(to: NSPoint(x: doc.maxX, y: doc.maxY - fold))
    flap.close()
    color(0xD5DBF5).setFill()
    flap.fill()

    // Text lines + diff motif.
    let left = doc.minX + 56
    let full = doc.width - 112
    func bar(_ y: CGFloat, _ width: CGFloat, _ fill: NSColor, x: CGFloat? = nil, height: CGFloat = 26, radius: CGFloat? = nil) {
        fill.setFill()
        let r = radius ?? min(height, width) / 2
        NSBezierPath(roundedRect: NSRect(x: x ?? left, y: y, width: width, height: height),
                     xRadius: r, yRadius: r).fill()
    }
    let gray = color(0xC3C9DE)
    // Heading-like first line.
    bar(686, full * 0.55, color(0x5B5FEF), height: 34)
    bar(626, full * 0.86, gray)
    bar(578, full * 0.70, gray)

    // Removed line (red band with minus).
    let bandX = doc.minX + 24
    let bandW = doc.width - 48
    color(0xFF5A5F, 0.16).setFill()
    NSBezierPath(roundedRect: NSRect(x: bandX, y: 488, width: bandW, height: 66), xRadius: 16, yRadius: 16).fill()
    bar(510, 44, color(0xE5484D), x: left, height: 14, radius: 4)               // "−"
    bar(509, full * 0.62, color(0xF2A3A6), x: left + 64, height: 22)

    // Added line (green band with plus).
    color(0x30C46C, 0.18).setFill()
    NSBezierPath(roundedRect: NSRect(x: bandX, y: 406, width: bandW, height: 66), xRadius: 16, yRadius: 16).fill()
    bar(432, 44, color(0x22A55A), x: left, height: 14, radius: 4)               // "+" horizontal
    bar(417, 14, color(0x22A55A), x: left + 15, height: 44, radius: 4)           // "+" vertical
    bar(428, full * 0.74, color(0x8FD9AE), x: left + 64, height: 22)

    bar(338, full * 0.80, gray)
    bar(290, full * 0.58, gray)
    bar(242, full * 0.38, gray)
}

func renderPNG(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    let scale = CGFloat(pixels) / canvas
    context.cgContext.scaleBy(x: scale, y: scale)
    drawIcon()
    context.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let args = CommandLine.arguments
guard args.count == 2 else {
    FileHandle.standardError.write("usage: make-icon.swift <output.iconset>\n".data(using: .utf8)!)
    exit(2)
}
let outDir = URL(fileURLWithPath: args[1])
try? FileManager.default.removeItem(at: outDir)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let variants: [(name: String, pixels: Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for variant in variants {
    try renderPNG(pixels: variant.pixels).write(to: outDir.appendingPathComponent("\(variant.name).png"))
}
print("Wrote \(variants.count) images to \(outDir.path)")
