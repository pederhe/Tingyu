#!/usr/bin/env swift
// swift Tools/Icon.swift input.png Resources/Mist.icns
// Package a ready-made, transparent macOS artwork without re-drawing its design.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct IconError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

func bitmap(_ side: Int) throws -> CGContext {
    let flags = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    guard let rgb = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                  bytesPerRow: 4 * side, space: rgb, bitmapInfo: flags)
    else { throw IconError("Unable to allocate the icon bitmap.") }
    context.clear(CGRect(x: 0, y: 0, width: side, height: side))
    context.interpolationQuality = .high
    return context
}

// Ignore shadow and isolated specks when measuring the optical silhouette.
// The image itself is drawn intact, with original proportions, corners and shadow.
func silhouette(_ image: CGImage) throws -> CGRect {
    let n = image.width
    let context = try bitmap(n)
    context.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
    let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
    var rows = [Int](repeating: 0, count: n)
    var columns = rows
    for y in 0..<n {
        let line = bytes.advanced(by: y * context.bytesPerRow)
        for x in 0..<n where line[x * 4 + 3] >= 150 {
            columns[x] += 1
            rows[y] += 1
        }
    }
    let threshold = max(1, n / 25)
    guard let left = columns.firstIndex(where: { $0 >= threshold }),
          let right = columns.lastIndex(where: { $0 >= threshold }),
          let top = rows.firstIndex(where: { $0 >= threshold }),
          let bottom = rows.lastIndex(where: { $0 >= threshold })
    else { throw IconError("The source image has no solid icon silhouette.") }
    return CGRect(x: left, y: n - 1 - bottom, width: right - left + 1, height: bottom - top + 1)
}

func raster(_ image: CGImage, bounds: CGRect, side: Int) throws -> Data {
    let context = try bitmap(side)
    let center = CGFloat(side) / 2
    let scale = CGFloat(side) * (824.0 / 1024.0) / max(bounds.width, bounds.height)
    let rect = CGRect(x: center - bounds.midX * scale, y: center - bounds.midY * scale,
                      width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
    context.draw(image, in: rect)
    let data = NSMutableData()
    guard let bitmap = context.makeImage(),
          let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
    else { throw IconError("Could not create the \(side)-pixel representation.") }
    CGImageDestinationAddImage(destination, bitmap, nil)
    guard CGImageDestinationFinalize(destination) else { throw IconError("PNG encoding failed.") }
    return data as Data
}

func package(input: URL, output: URL) throws {
    guard input.pathExtension.lowercased() == "png", output.pathExtension.lowercased() == "icns",
          let source = CGImageSourceCreateWithURL(input as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          image.width == image.height
    else { throw IconError("Expected a square PNG input and an .icns output path.") }
    let bounds = try silhouette(image)
    let fm = FileManager.default
    let folder = output.deletingLastPathComponent()
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let scratch = folder.appendingPathComponent(".package-icon-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: scratch, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: scratch) }
    let set = scratch.appendingPathComponent("AppIcon.iconset", isDirectory: true)
    try fm.createDirectory(at: set, withIntermediateDirectories: false)
    var cache: [Int: Data] = [:]
    for points in [16, 32, 128, 256, 512] {
        for multiplier in 1...2 {
            let side = points * multiplier
            if cache[side] == nil { cache[side] = try raster(image, bounds: bounds, side: side) }
            let suffix = multiplier == 2 ? "@2x" : ""
            try cache[side]!.write(to: set.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
        }
    }
    let built = scratch.appendingPathComponent("AppIcon.icns")
    let tool = Process()
    tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    tool.arguments = ["-c", "icns", set.path, "-o", built.path]
    try tool.run()
    tool.waitUntilExit()
    guard tool.terminationStatus == 0 else { throw IconError("iconutil failed.") }
    let data = try Data(contentsOf: built)
    guard data.starts(with: "icns".utf8) else { throw IconError("Invalid ICNS signature.") }
    try data.write(to: output, options: .atomic)
    print("\(input.lastPathComponent) — \(image.width) px, solid bounds \(bounds)")
    print("\(output.path) — \(cache.keys.sorted()) px")
}

do {
    let args = CommandLine.arguments
    guard args.count == 3 else { throw IconError("Usage: swift Tools/Icon.swift input.png output.icns") }
    try package(input: URL(fileURLWithPath: args[1]), output: URL(fileURLWithPath: args[2]))
} catch {
    fputs("\(error.localizedDescription)\n", stderr)
    exit(EXIT_FAILURE)
}
