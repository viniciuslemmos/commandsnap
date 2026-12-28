import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Writes an animated GIF to disk one image at a time.
///
/// ImageIO can write them too, but it keeps every image in memory until the end: gigabytes for a few minutes.
/// Here it only encodes each image, as a GIF of its own, and the pieces are put together.
/// After the first one, only the part of the screen that changed is written.
final class GIFWriter {
    private let handle: FileHandle
    /// What the GIF shows after the last image, as 32-bit pixels.
    private var canvas: [UInt8] = []
    /// Differences the eye can't see, left by video compression.
    private static let tolerance = 6

    init(file: URL) throws {
        try Data().write(to: file)
        handle = try FileHandle(forWritingTo: file)
    }

    /// - Parameters:
    ///   - image: 32 bits per pixel, and always the same size.
    ///   - delay: how long the image stays, in hundredths of a second.
    func add(_ image: CGImage, delay: Int) throws {
        guard image.bitsPerPixel == 32, let pixels = image.dataProvider?.data as Data? else { throw RecordingError.failed }
        let isFirst = canvas.isEmpty
        if isFirst { canvas = [UInt8](repeating: 0, count: image.width * image.height * 4) }
        let area = update(from: pixels, of: image, isFirst: isFirst)
        guard let changed = image.cropping(to: area) else { throw RecordingError.failed }
        let part = try Self.encode(changed)
        var data = Data()
        if isFirst {
            data += Array("GIF89a".utf8)
            // Size, and no colors in common: each image brings its own.
            data += part.size + [0x70, 0, 0]
            // Repeats forever.
            data += [0x21, 0xFF, 11] + Array("NETSCAPE2.0".utf8) + [3, 1, 0, 0, 0]
        }
        let delay = UInt16(clamping: delay)
        data += [0x21, 0xF9, 4, 0x04, UInt8(delay & 0xFF), UInt8(delay >> 8), 0, 0]
        // The place of the image comes right after its first byte.
        let x = UInt16(area.minX), y = UInt16(area.minY)
        data += [0x2C, UInt8(x & 0xFF), UInt8(x >> 8), UInt8(y & 0xFF), UInt8(y >> 8)] + part.image.dropFirst(5)
        try handle.write(contentsOf: data)
    }

    /// Finds what changed and copies it to the canvas.
    private func update(from pixels: Data, of image: CGImage, isFirst: Bool) -> CGRect {
        let width = image.width, height = image.height, row = image.bytesPerRow, tolerance = Self.tolerance
        return pixels.withUnsafeBytes { new in
            canvas.withUnsafeMutableBytes { old in
                var left = width, right = -1, top = height, bottom = -1
                for y in 0..<height {
                    let from = y * row, to = y * width * 4
                    // Most rows are the same: compared at once.
                    if !isFirst, memcmp(new.baseAddress! + from, old.baseAddress! + to, width * 4) == 0 { continue }
                    func differs(_ x: Int) -> Bool {
                        isFirst || (0..<3).contains { abs(Int(new[from + x * 4 + $0]) - Int(old[to + x * 4 + $0])) > tolerance }
                    }
                    guard let first = (0..<width).first(where: differs), let last = (0..<width).last(where: differs) else { continue }
                    left = min(left, first)
                    right = max(right, last)
                    top = min(top, y)
                    bottom = y
                }
                // Nothing changed: a single pixel keeps the time.
                guard right >= left else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
                for y in top...bottom {
                    memcpy(old.baseAddress! + (y * width + left) * 4, new.baseAddress! + y * row + left * 4, (right - left + 1) * 4)
                }
                return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
            }
        }
    }

    func finish() throws {
        try handle.write(contentsOf: [0x3B])
        try handle.close()
    }

    /// The parts of a still GIF that are needed: its size, and the image with its own colors.
    private static func encode(_ image: CGImage) throws -> (size: [UInt8], image: [UInt8]) {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, 1, nil) else {
            throw RecordingError.failed
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination), let part = parse([UInt8](data as Data)) else {
            throw RecordingError.failed
        }
        return part
    }

    static func parse(_ bytes: [UInt8]) -> (size: [UInt8], image: [UInt8])? {
        /// Length in bytes of the color table described by a packed field, if there is one.
        func tableLength(_ packed: UInt8) -> Int { packed & 0x80 == 0 ? 0 : 3 << (Int(packed & 7) + 1) }
        /// Position after a chain of blocks, each one starting with its length.
        func skipBlocks(from start: Int) -> Int? {
            var position = start
            while position < bytes.count, bytes[position] != 0 { position += Int(bytes[position]) + 1 }
            return position < bytes.count ? position + 1 : nil
        }
        guard bytes.count > 13 else { return nil }
        let shared = 13..<(13 + tableLength(bytes[10]))
        var position = shared.upperBound
        while position < bytes.count {
            switch bytes[position] {
            case 0x21:
                guard let next = skipBlocks(from: position + 2) else { return nil }
                position = next
            case 0x2C:
                guard position + 10 < bytes.count else { return nil }
                let packed = bytes[position + 9], pixels = position + 10 + tableLength(packed)
                // One byte before the blocks: the initial code size.
                guard let end = skipBlocks(from: pixels + 1), end <= bytes.count, shared.upperBound <= bytes.count else { return nil }
                // Without colors of its own, it takes the shared ones, keeping whether it is interlaced.
                let descriptor = packed & 0x80 != 0
                    ? Array(bytes[position..<pixels])
                    : Array(bytes[position..<(position + 9)]) + [packed & 0x40 | bytes[10] & 0x87] + Array(bytes[shared])
                return (Array(bytes[6..<10]), descriptor + Array(bytes[pixels..<end]))
            default:
                return nil
            }
        }
        return nil
    }
}
