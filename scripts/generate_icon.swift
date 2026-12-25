#!/usr/bin/env swift
import Cocoa
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_icns_path>\n", stderr)
    exit(2)
}

let outputIcns = CommandLine.arguments[1]
let tmpIconset = NSTemporaryDirectory() + "SmartFan-\(ProcessInfo.processInfo.processIdentifier).iconset"
let fm = FileManager.default
try? fm.removeItem(atPath: tmpIconset)
try fm.createDirectory(atPath: tmpIconset, withIntermediateDirectories: true)

func renderIcon(pixelSize: Int) -> Data? {
    let s = CGFloat(pixelSize)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = ctx
    ctx.imageInterpolation = .high

    // macOS Big Sur+ icon inset & rounded squircle proportions
    let inset = s * 0.095
    let rect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = rect.width * 0.225
    let bgPath = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)

    // Soft drop shadow for macOS icon depth
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.32)
    shadow.shadowBlurRadius = s * 0.04
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.015)
    shadow.set()

    // Deep slate-to-navy gradient background
    let bgTop = NSColor(calibratedRed: 0.10, green: 0.16, blue: 0.26, alpha: 1.0)
    let bgBottom = NSColor(calibratedRed: 0.05, green: 0.08, blue: 0.14, alpha: 1.0)
    if let bgGrad = NSGradient(starting: bgBottom, ending: bgTop) {
        bgGrad.draw(in: bgPath, angle: 90)
    }

    // Clear shadow for inner elements
    NSShadow().set()

    // Subtle cyan glow behind the wind symbol
    let glowCenter = NSPoint(x: s * 0.5, y: s * 0.5)
    if let glow = NSGradient(
        starting: NSColor(calibratedRed: 0.22, green: 0.78, blue: 0.98, alpha: 0.26),
        ending: NSColor(calibratedRed: 0.22, green: 0.78, blue: 0.98, alpha: 0.0)
    ) {
        NSGraphicsContext.saveGraphicsState()
        bgPath.addClip()
        glow.draw(fromCenter: glowCenter, radius: 0, toCenter: glowCenter, radius: rect.width * 0.52, options: [])
        NSGraphicsContext.restoreGraphicsState()
    }

    // Crisp inner rim highlight
    NSColor(calibratedRed: 0.38, green: 0.84, blue: 0.98, alpha: 0.35).setStroke()
    bgPath.lineWidth = max(1.0, s * 0.012)
    bgPath.stroke()

    // Draw the macOS menu bar "wind" SF Symbol in vibrant cyan
    if let baseImg = NSImage(systemSymbolName: "wind", accessibilityDescription: "SmartFan") {
        let symColor = NSColor(calibratedRed: 0.24, green: 0.82, blue: 0.98, alpha: 1.0)
        let cfg = NSImage.SymbolConfiguration(pointSize: rect.width * 0.48, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [symColor]))
        let img = baseImg.withSymbolConfiguration(cfg) ?? baseImg
        let imgSize = img.size
        let maxDim = rect.width * 0.62
        let scale = min(maxDim / max(1, imgSize.width), maxDim / max(1, imgSize.height))
        let drawW = imgSize.width * scale
        let drawH = imgSize.height * scale
        let drawRect = NSRect(
            x: (s - drawW) / 2.0,
            y: (s - drawH) / 2.0,
            width: drawW,
            height: drawH
        )
        img.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in specs {
    guard let png = renderIcon(pixelSize: px) else {
        fputs("Failed to render \(filename)\n", stderr)
        exit(1)
    }
    try png.write(to: URL(fileURLWithPath: tmpIconset + "/" + filename))
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", tmpIconset, "-o", outputIcns]
try proc.run()
proc.waitUntilExit()

try? fm.removeItem(atPath: tmpIconset)

if proc.terminationStatus != 0 {
    fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(proc.terminationStatus)
}
