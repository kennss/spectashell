//
//  @file        FileThumbnails.swift
//  @description The icon view's small pictures of a host's files (Docs/design/03-FILES.md §2): asked of the core
//               (MakeThumbnail) for the items shown, kept in memory and on disk, and scaled here when the host could
//               only send the file itself.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-30
//
//  The core makes a thumbnail on the host when the host has a tool for it, else sends a picture or a PDF of at most
//  16 MiB whole (core/internal/files/thumbs.go); a whole file is scaled here (ImageIO for pictures, the first page of
//  a PDF) and only the small picture is kept. A thumbnail is kept under its host, path, size and time, so a file
//  changed in place (ComfyUI writing over an output) gets a new one, in the caches' Thumbnails folder, which the
//  system may empty.
//
//  `image(for:)` is read in a tile's body: the first read asks for the picture, and the tile is drawn again when it
//  comes (the dictionary is observed). At most `atOnce` are asked at a time, the most recently wanted first, so the
//  tiles on screen come before those scrolled past.
//

import CryptoKit
import Foundation
import ImageIO
import Observation
import SDCoreBridge
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class FileThumbnails {
    /// The pictures come, by key; a key with none is a file with no picture.
    private var images: [String: Image] = [:]
    @ObservationIgnored private var none: Set<String> = []
    @ObservationIgnored private var waiting: [(key: String, item: FileItem)] = []
    @ObservationIgnored private var asked: Set<String> = []
    @ObservationIgnored private var running = 0
    @ObservationIgnored private let session: TerminalSession
    @ObservationIgnored var destination: SCDestination?

    /// How many are asked of the core at once (it makes at most three at a time on a host).
    static let atOnce = 4
    /// The longer side asked for, in pixels: a 72-point tile on a 3× screen.
    static let pixels = 256

    init(session: TerminalSession) {
        self.session = session
    }

    /// Whether `item` can have a picture: a picture, a PDF or a film by its name.
    static func wants(_ item: FileItem) -> Bool {
        guard !item.folder, !item.broken else { return false }
        let type = item.type
        return type.conforms(to: .image) || type.conforms(to: .pdf) || type.conforms(to: .movie)
    }

    /// `item`'s picture, asked for on the first read; nil until it comes, and for a file with none. The read changes
    /// nothing observed (it runs in a view's body): what it asks for comes on the next turn of the main loop.
    func image(for item: FileItem) -> Image? {
        guard Self.wants(item), let destination else { return nil }
        let key = Self.key(item, on: destination)
        if let image = images[key] { return image }
        if !asked.contains(key), !none.contains(key) {
            asked.insert(key)
            waiting.append((key, item))
            Task { @MainActor [weak self] in self?.next() }
        }
        return nil
    }

    /// Forgets what is waiting: the folder shown changed.
    func clearWaiting() {
        for w in waiting { asked.remove(w.key) }
        waiting = []
    }

    /// Takes the most recently wanted picture: from the disk when kept there, else asked of the core.
    private func next() {
        while running < Self.atOnce, let destination, let (key, item) = waiting.popLast() {
            if let cached = Self.read(key) {
                images[key] = cached
                continue
            }
            running += 1
            session.makeThumbnail(item.path, pixels: Self.pixels, on: destination) { [weak self] answer in
                guard let self else { return }
                self.running -= 1
                let made: Data? = answer.error.isEmpty
                    ? (answer.wholeFile ? Self.scaled(answer.data, type: item.type) : answer.data) : nil
                if let made, let image = Self.image(made) {
                    self.images[key] = image
                    Self.write(made, key)
                } else {
                    self.none.insert(key)
                }
                self.next()
            }
        }
    }

    // MARK: Pictures

    /// The key of `item`'s picture: its host, path, size and time.
    private static func key(_ item: FileItem, on destination: SCDestination) -> String {
        let text = "\(ConnectModel.key(destination))\n\(destination.jump)\n\(item.path)\n\(item.size)\n" +
            "\(Int64(item.modified.timeIntervalSince1970))"
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func image(_ data: Data) -> Image? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let picture = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return Image(decorative: picture, scale: 1)
    }

    /// A file sent whole, made small here: a picture by ImageIO, a PDF by its first page; a JPEG.
    private static func scaled(_ data: Data, type: UTType) -> Data? {
        let picture: CGImage?
        if type.conforms(to: .pdf) {
            picture = firstPage(data)
        } else if let source = CGImageSourceCreateWithData(data as CFData, nil) {
            picture = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels,
            ] as CFDictionary)
        } else {
            picture = nil
        }
        guard let picture else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, picture, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }

    /// A PDF's first page, at most `pixels` on its longer side, on white.
    private static func firstPage(_ data: Data) -> CGImage? {
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider),
              let page = document.page(at: 1) else { return nil }
        let box = page.getBoxRect(.cropBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let scale = CGFloat(pixels) / max(box.width, box.height)
        let width = Int(box.width * scale), height = Int(box.height * scale)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -box.minX, y: -box.minY)
        context.drawPDFPage(page)
        return context.makeImage()
    }

    // MARK: On disk

    private static let folder: URL = HostFiles.cacheFolder("Thumbnails")

    private static func read(_ key: String) -> Image? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(key)) else { return nil }
        return image(data)
    }

    private static func write(_ data: Data, _ key: String) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appendingPathComponent(key), options: .atomic)
        } catch {
            // Kept in memory only; the next launch asks again.
        }
    }
}
