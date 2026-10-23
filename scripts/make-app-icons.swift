//
//  @file        make-app-icons.swift
//  @description Makes the apps' icon sets from the designer's three 1024-pixel pictures in client/Icon (default, dark,
//               tinted): the iPad and iPhone's one-size icon with its dark and tinted appearances, and the Mac's icon
//               at every size, drawn on macOS's icon grid.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  Usage: xcrun swift scripts/make-app-icons.swift   (from the repository's root; the asset catalogs are written over)
//
//  The pictures are full squares. iOS masks an icon itself, and refuses one with an alpha channel for the App Store,
//  so the iOS pictures are written opaque, without one. macOS draws an icon as it is: there the square becomes the
//  rounded body of Apple's grid — 824 of 1024 pixels, continuous corners of radius 185.4, centred, with a soft shadow
//  below it — on a transparent canvas, at 16 to 1024 pixels. The Mac takes the default picture only: its asset
//  catalog has no dark or tinted icon.
//

import AppKit
import SwiftUI

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let sources = root.appendingPathComponent("client/Icon")
let iosSet = root.appendingPathComponent("client/sdTerm/iOS/Assets.xcassets/AppIcon.appiconset")
let macSet = root.appendingPathComponent("client/sdTerm/macOS/Assets.xcassets/AppIcon.appiconset")

func load(_ name: String) -> CGImage {
    let url = sources.appendingPathComponent(name)
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.width == 1024, image.height == 1024
    else { fatalError("\(url.path) is not a 1024-pixel picture") }
    return image
}

func write(_ image: CGImage, to url: URL) {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
        fatalError("cannot write \(url.path)")
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("cannot write \(url.path)") }
}

func context(_ size: Int, opaque: Bool) -> CGContext {
    let info = opaque ? CGImageAlphaInfo.noneSkipLast.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: info) else { fatalError("no context") }
    context.interpolationQuality = .high
    return context
}

/// The picture as an opaque square, without an alpha channel.
func opaque(_ image: CGImage) -> CGImage {
    let c = context(1024, opaque: true)
    c.draw(image, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
    return c.makeImage()!
}

/// The picture on macOS's icon grid, at `size` pixels.
func macIcon(_ image: CGImage, size: Int) -> CGImage {
    let scale = CGFloat(size) / 1024
    let c = context(size, opaque: false)
    c.scaleBy(x: scale, y: scale)
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = RoundedRectangle(cornerRadius: 185.4, style: .continuous).path(in: body).cgPath
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: CGColor(gray: 0, alpha: 0.3))
    c.addPath(shape)
    c.setFillColor(CGColor(gray: 0, alpha: 1))
    c.fillPath()
    c.restoreGState()
    c.addPath(shape)
    c.clip()
    c.draw(image, in: body)
    return c.makeImage()!
}

func json(_ object: Any, to url: URL) {
    let data = try! JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    try! data.write(to: url)
}

let info = ["author": "xcode", "version": 1] as [String: Any]

// iOS: one size, three appearances.
try! FileManager.default.createDirectory(at: iosSet, withIntermediateDirectories: true)
let appearances: [(file: String, source: String, luminosity: String?)] = [
    ("AppIcon.png", "AppIcon-1024.png", nil),
    ("AppIcon-Dark.png", "AppIcon-Dark-1024.png", "dark"),
    ("AppIcon-Tinted.png", "AppIcon-Tinted-1024.png", "tinted"),
]
var iosImages: [[String: Any]] = []
for item in appearances {
    write(opaque(load(item.source)), to: iosSet.appendingPathComponent(item.file))
    var entry: [String: Any] = ["filename": item.file, "idiom": "universal", "platform": "ios", "size": "1024x1024"]
    if let luminosity = item.luminosity {
        entry["appearances"] = [["appearance": "luminosity", "value": luminosity]]
    }
    iosImages.append(entry)
}
json(["images": iosImages, "info": info], to: iosSet.appendingPathComponent("Contents.json"))
json(["info": info], to: iosSet.deletingLastPathComponent().appendingPathComponent("Contents.json"))

// macOS: every size, the default picture.
try! FileManager.default.createDirectory(at: macSet, withIntermediateDirectories: true)
let picture = load("AppIcon-1024.png")
var macImages: [[String: Any]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let file = "AppIcon-\(points)@\(scale)x.png"
        write(macIcon(picture, size: pixels), to: macSet.appendingPathComponent(file))
        macImages.append(["filename": file, "idiom": "mac", "scale": "\(scale)x", "size": "\(points)x\(points)"])
    }
}
json(["images": macImages, "info": info], to: macSet.appendingPathComponent("Contents.json"))
json(["info": info], to: macSet.deletingLastPathComponent().appendingPathComponent("Contents.json"))
print("icons written: \(iosSet.path), \(macSet.path)")
