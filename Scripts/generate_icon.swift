#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

struct IconSpec {
    let pixelSize: Int
    let filename: String
}

let specs: [IconSpec] = [
    .init(pixelSize: 16, filename: "icon_16x16.png"),
    .init(pixelSize: 32, filename: "icon_16x16@2x.png"),
    .init(pixelSize: 32, filename: "icon_32x32.png"),
    .init(pixelSize: 64, filename: "icon_32x32@2x.png"),
    .init(pixelSize: 128, filename: "icon_128x128.png"),
    .init(pixelSize: 256, filename: "icon_128x128@2x.png"),
    .init(pixelSize: 256, filename: "icon_256x256.png"),
    .init(pixelSize: 512, filename: "icon_256x256@2x.png"),
    .init(pixelSize: 512, filename: "icon_512x512.png"),
    .init(pixelSize: 1024, filename: "icon_512x512@2x.png"),
]

let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconsetURL = cwd.appendingPathComponent("Resources/Assets.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(srgbRed: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: a)
}

func drawIcon(pixelSize: Int) -> Data? {
    let size = CGFloat(pixelSize)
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

    NSGraphicsContext.saveGraphicsState()
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS Tahoe / Sequoia icon grid padding (~9.7% inset on 1024px canvas)
    let inset = size * 0.095
    let tileRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = tileRect.width * 0.225

    let tilePath = CGPath(roundedRect: tileRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Subtle machined elevation shadow for larger sizes
    ctx.saveGState()
    if pixelSize >= 64 {
        ctx.setShadow(
            offset: CGSize(width: 0, height: -size * 0.015),
            blur: size * 0.032,
            color: color(0, 0, 0, 0.42)
        )
    }
    ctx.addPath(tilePath)
    ctx.setFillColor(color(24, 22, 20, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle plate
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()

    // Matte warm charcoal vertical gradient (#221F1D top -> #131210 bottom)
    let bgColors = [color(19, 18, 16), color(34, 31, 29)] as CFArray
    if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: tileRect.midX, y: tileRect.minY),
            end: CGPoint(x: tileRect.midX, y: tileRect.maxY),
            options: []
        )
    }

    // Subtle precision darkroom grid hairline ticks (only visible >= 64px)
    if pixelSize >= 64 {
        ctx.saveGState()
        ctx.setStrokeColor(color(245, 242, 235, 0.05))
        ctx.setLineWidth(max(1.0, size * 0.0022))
        let midX = tileRect.midX
        let midY = tileRect.midY
        // Subtle optical axis hairlines near edges
        let tickInset = tileRect.width * 0.085
        let tickLen = tileRect.width * 0.055
        ctx.move(to: CGPoint(x: midX, y: tileRect.maxY - tickInset))
        ctx.addLine(to: CGPoint(x: midX, y: tileRect.maxY - tickInset - tickLen))
        ctx.move(to: CGPoint(x: midX, y: tileRect.minY + tickInset))
        ctx.addLine(to: CGPoint(x: midX, y: tileRect.minY + tickInset + tickLen))
        ctx.move(to: CGPoint(x: tileRect.minX + tickInset, y: midY))
        ctx.addLine(to: CGPoint(x: tileRect.minX + tickInset + tickLen, y: midY))
        ctx.move(to: CGPoint(x: tileRect.maxX - tickInset, y: midY))
        ctx.addLine(to: CGPoint(x: tileRect.maxX - tickInset - tickLen, y: midY))
        ctx.strokePath()
        ctx.restoreGState()
    }

    // Precision inner machined rim
    ctx.saveGState()
    let rimInset = max(0.5, size * 0.004)
    let rimRect = tileRect.insetBy(dx: rimInset, dy: rimInset)
    let rimPath = CGPath(roundedRect: rimRect, cornerWidth: max(1, cornerRadius - rimInset), cornerHeight: max(1, cornerRadius - rimInset), transform: nil)
    ctx.addPath(rimPath)
    ctx.setStrokeColor(color(255, 248, 235, 0.14))
    ctx.setLineWidth(max(1.0, size * 0.004))
    ctx.strokePath()
    ctx.restoreGState()

    // Outer optical viewfinder brackets (Ivory #F5F2EB)
    let bracketSpan = tileRect.width * 0.56
    let bracketRect = CGRect(
        x: tileRect.midX - bracketSpan / 2,
        y: tileRect.midY - bracketSpan / 2,
        width: bracketSpan,
        height: bracketSpan
    )
    let leg = bracketSpan * 0.25
    let bracketWidth = max(1.5, size * (pixelSize <= 32 ? 0.058 : 0.036))

    ctx.saveGState()
    ctx.setStrokeColor(color(245, 242, 235, 0.96))
    ctx.setLineWidth(bracketWidth)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    // Bottom-left
    ctx.move(to: CGPoint(x: bracketRect.minX, y: bracketRect.minY + leg))
    ctx.addLine(to: CGPoint(x: bracketRect.minX, y: bracketRect.minY))
    ctx.addLine(to: CGPoint(x: bracketRect.minX + leg, y: bracketRect.minY))

    // Bottom-right
    ctx.move(to: CGPoint(x: bracketRect.maxX - leg, y: bracketRect.minY))
    ctx.addLine(to: CGPoint(x: bracketRect.maxX, y: bracketRect.minY))
    ctx.addLine(to: CGPoint(x: bracketRect.maxX, y: bracketRect.minY + leg))

    // Top-left
    ctx.move(to: CGPoint(x: bracketRect.minX, y: bracketRect.maxY - leg))
    ctx.addLine(to: CGPoint(x: bracketRect.minX, y: bracketRect.maxY))
    ctx.addLine(to: CGPoint(x: bracketRect.minX + leg, y: bracketRect.maxY))

    // Top-right
    ctx.move(to: CGPoint(x: bracketRect.maxX - leg, y: bracketRect.maxY))
    ctx.addLine(to: CGPoint(x: bracketRect.maxX, y: bracketRect.maxY))
    ctx.addLine(to: CGPoint(x: bracketRect.maxX, y: bracketRect.maxY - leg))

    ctx.strokePath()
    ctx.restoreGState()

    // Central Amber-Orange (#F59E0B) Aperture Reticle Frame
    let innerSize = bracketSpan * 0.44
    let innerRect = CGRect(
        x: tileRect.midX - innerSize / 2,
        y: tileRect.midY - innerSize / 2,
        width: innerSize,
        height: innerSize
    )
    let innerStroke = max(1.3, size * (pixelSize <= 32 ? 0.050 : 0.028))

    // Soft amber tonal fill inside viewfinder reticle
    ctx.saveGState()
    let innerRadius = max(1.5, size * 0.020)
    let innerPath = CGPath(roundedRect: innerRect, cornerWidth: innerRadius, cornerHeight: innerRadius, transform: nil)
    ctx.addPath(innerPath)
    ctx.setFillColor(color(245, 158, 11, 0.14))
    ctx.fillPath()

    ctx.addPath(innerPath)
    ctx.setStrokeColor(color(245, 158, 11, 1.0))
    ctx.setLineWidth(innerStroke)
    ctx.strokePath()

    // Precision crosshair ticks inside amber reticle (on >= 32px)
    if pixelSize >= 32 {
        let crossLen = innerSize * 0.21
        let crossWidth = max(1.0, innerStroke * 0.72)
        ctx.setLineWidth(crossWidth)
        ctx.setLineCap(.round)
        ctx.setStrokeColor(color(245, 158, 11, 0.95))
        ctx.move(to: CGPoint(x: tileRect.midX - crossLen, y: tileRect.midY))
        ctx.addLine(to: CGPoint(x: tileRect.midX + crossLen, y: tileRect.midY))
        ctx.move(to: CGPoint(x: tileRect.midX, y: tileRect.midY - crossLen))
        ctx.addLine(to: CGPoint(x: tileRect.midX, y: tileRect.midY + crossLen))
        ctx.strokePath()
    }
    ctx.restoreGState()

    // Coral-Red (#EF4444) precision recording dot inside top-right quadrant cleanly separated from bracket
    let dotRadius = max(1.3, size * (pixelSize <= 32 ? 0.048 : 0.032))
    let dotCenter = CGPoint(
        x: bracketRect.maxX - bracketSpan * 0.19,
        y: bracketRect.maxY - bracketSpan * 0.19
    )
    let dotRect = CGRect(
        x: dotCenter.x - dotRadius,
        y: dotCenter.y - dotRadius,
        width: dotRadius * 2,
        height: dotRadius * 2
    )
    ctx.saveGState()
    ctx.setFillColor(color(239, 68, 68, 1.0))
    ctx.fillEllipse(in: dotRect)
    ctx.restoreGState()

    ctx.restoreGState() // unclip
    NSGraphicsContext.restoreGraphicsState()

    return rep.representation(using: .png, properties: [:])
}

for spec in specs {
    guard let data = drawIcon(pixelSize: spec.pixelSize) else {
        fatalError("Failed to render \(spec.filename)")
    }
    try data.write(to: iconsetURL.appendingPathComponent(spec.filename))
}

let contentsDict: [String: Any] = [
    "images": [
        ["filename": "icon_16x16.png", "idiom": "mac", "scale": "1x", "size": "16x16"],
        ["filename": "icon_16x16@2x.png", "idiom": "mac", "scale": "2x", "size": "16x16"],
        ["filename": "icon_32x32.png", "idiom": "mac", "scale": "1x", "size": "32x32"],
        ["filename": "icon_32x32@2x.png", "idiom": "mac", "scale": "2x", "size": "32x32"],
        ["filename": "icon_128x128.png", "idiom": "mac", "scale": "1x", "size": "128x128"],
        ["filename": "icon_128x128@2x.png", "idiom": "mac", "scale": "2x", "size": "128x128"],
        ["filename": "icon_256x256.png", "idiom": "mac", "scale": "1x", "size": "256x256"],
        ["filename": "icon_256x256@2x.png", "idiom": "mac", "scale": "2x", "size": "256x256"],
        ["filename": "icon_512x512.png", "idiom": "mac", "scale": "1x", "size": "512x512"],
        ["filename": "icon_512x512@2x.png", "idiom": "mac", "scale": "2x", "size": "512x512"],
    ],
    "info": [
        "author": "xcode",
        "version": 1,
    ],
]

let jsonData = try JSONSerialization.data(withJSONObject: contentsDict, options: [.prettyPrinted, .sortedKeys])
try jsonData.write(to: iconsetURL.appendingPathComponent("Contents.json"))
print("Generated \(specs.count) app icon assets at \(iconsetURL.path)")
