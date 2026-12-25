#!/usr/bin/env swift
// Writes every size of the app icon that the asset catalog needs, and the logo used inside the app,
// from docs/icon.png (1024 × 1024, with transparency, on the macOS icon grid).
//
// Usage: swift scripts/make-icon.swift   (from the repository root)

import AppKit

let repo = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let assets = repo.appendingPathComponent("WindowRecord/Resources/Assets.xcassets")

guard let source = CGImageSourceCreateWithURL(repo.appendingPathComponent("docs/icon.png") as CFURL, nil),
      let master = CGImageSourceCreateImageAtIndex(source, 0, nil), master.width == 1024, master.height == 1024 else {
    fatalError("docs/icon.png has to be 1024 × 1024")
}

func write(_ side: Int, _ path: String) throws {
    let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    context.draw(master, in: CGRect(x: 0, y: 0, width: side, height: side))
    try NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!.write(to: assets.appendingPathComponent(path))
}

for size in [16, 32, 128, 256, 512] {
    try write(size, "AppIcon.appiconset/icon_\(size)x\(size).png")
    try write(size * 2, "AppIcon.appiconset/icon_\(size)x\(size)@2x.png")
}
try write(256, "Logo.imageset/logo.png")
try write(512, "Logo.imageset/logo@2x.png")
print("Icon written")
