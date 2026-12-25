#!/usr/bin/env swift
// Draws the app icon from scratch: a rounded window seen through a lens, with the recording point in focus.
// Writes every size the asset catalog needs, the logo used inside the app, and docs/icon.png.
//
// Usage: swift scripts/make-icon.swift   (from the repository root)

import AppKit

let repo = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let assets = repo.appendingPathComponent("WindowRecord/Resources/Assets.xcassets")
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func gradient(_ colors: [CGColor], _ stops: [CGFloat]? = nil) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors as CFArray, locations: stops)!
}

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func icon(_ side: Int) -> CGImage {
    let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let k = CGFloat(side) / 1024
    context.scaleBy(x: k, y: k)
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12 * k), blur: 26 * k, color: color(0x000000, 0.35))
    context.addPath(rounded(body, 186))
    context.setFillColor(color(0x17151C))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(rounded(body, 186))
    context.clip()
    context.drawLinearGradient(gradient([color(0x3A2036), color(0x1B1720), color(0x100E14)], [0, 0.55, 1]), start: CGPoint(x: 200, y: 924), end: CGPoint(x: 760, y: 100), options: [])
    context.drawRadialGradient(gradient([color(0xFF5A47, 0.55), color(0xFF5A47, 0)]), startCenter: CGPoint(x: 512, y: 500), startRadius: 0, endCenter: CGPoint(x: 512, y: 500), endRadius: 430, options: [])
    context.drawRadialGradient(gradient([color(0xFFB04A, 0.34), color(0xFFB04A, 0)]), startCenter: CGPoint(x: 800, y: 860), startRadius: 0, endCenter: CGPoint(x: 800, y: 860), endRadius: 420, options: [])
    context.restoreGState()

    // The four corners of the selection, closing in on the window.
    context.setStrokeColor(color(0xF5F3F0, 0.92))
    context.setLineWidth(26)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    let outer = CGRect(x: 226, y: 252, width: 572, height: 520), arm: CGFloat = 92, bend: CGFloat = 58
    for (x, y, sx, sy) in [(outer.minX, outer.minY, 1.0, 1.0), (outer.maxX, outer.minY, -1.0, 1.0), (outer.minX, outer.maxY, 1.0, -1.0), (outer.maxX, outer.maxY, -1.0, -1.0)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
        context.move(to: CGPoint(x: x, y: y + sy * (bend + arm)))
        context.addLine(to: CGPoint(x: x, y: y + sy * bend))
        context.addQuadCurve(to: CGPoint(x: x + sx * bend, y: y), control: CGPoint(x: x, y: y))
        context.addLine(to: CGPoint(x: x + sx * (bend + arm), y: y))
    }
    context.strokePath()

    // The window.
    let window = CGRect(x: 312, y: 338, width: 400, height: 348)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -14 * k), blur: 40 * k, color: color(0x000000, 0.5))
    context.addPath(rounded(window, 66))
    context.setFillColor(color(0xF6F1EA))
    context.fillPath()
    context.restoreGState()
    context.saveGState()
    context.addPath(rounded(window, 66))
    context.clip()
    context.drawLinearGradient(gradient([color(0xFFFFFF), color(0xEADFD2)]), start: CGPoint(x: 512, y: 686), end: CGPoint(x: 512, y: 338), options: [])
    context.restoreGState()

    // The point in focus.
    let centre = CGPoint(x: 512, y: 512)
    context.setStrokeColor(color(0xD93A2B, 0.24))
    context.setLineWidth(20)
    context.strokeEllipse(in: CGRect(x: centre.x - 124, y: centre.y - 124, width: 248, height: 248))
    context.saveGState()
    context.addEllipse(in: CGRect(x: centre.x - 84, y: centre.y - 84, width: 168, height: 168))
    context.clip()
    context.drawRadialGradient(gradient([color(0xFF7A5E), color(0xE2402F), color(0xBE2A1E)], [0, 0.6, 1]), startCenter: CGPoint(x: 486, y: 544), startRadius: 0, endCenter: centre, endRadius: 100, options: [.drawsAfterEndLocation])
    context.restoreGState()
    context.setFillColor(color(0xFFFFFF, 0.6))
    context.fillEllipse(in: CGRect(x: 468, y: 536, width: 36, height: 26))
    return context.makeImage()!
}

func write(_ image: CGImage, _ url: URL) throws {
    try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: url)
}

for size in [16, 32, 128, 256, 512] {
    let folder = assets.appendingPathComponent("AppIcon.appiconset")
    try write(icon(size), folder.appendingPathComponent("icon_\(size)x\(size).png"))
    try write(icon(size * 2), folder.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
try write(icon(256), assets.appendingPathComponent("Logo.imageset/logo.png"))
try write(icon(512), assets.appendingPathComponent("Logo.imageset/logo@2x.png"))
try write(icon(512), repo.appendingPathComponent("docs/icon.png"))
print("Icon written")
