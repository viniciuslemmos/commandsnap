import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageExportError: Error {
    case encodingFailed
}

public enum ImageExport {
    public static func load(_ url: URL) -> CGImage? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    /// Decodes an image from any source, upright and no larger than the editor needs.
    public static func decode(_ data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap {
            CGImageSourceCreateThumbnailAtIndex($0, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 4096,
            ] as CFDictionary)
        }
    }

    /// Encodes a PNG with the right DPI, so Retina captures paste at their actual size.
    public static func png(from image: CGImage, scale: Double) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.png.identifier as CFString, 1, nil
        ) else { throw ImageExportError.encodingFailed }

        let properties = [
            kCGImagePropertyDPIWidth: 72 * scale,
            kCGImagePropertyDPIHeight: 72 * scale,
        ] as CFDictionary
        CGImageDestinationAddImage(destination, image, properties)
        guard CGImageDestinationFinalize(destination) else { throw ImageExportError.encodingFailed }
        return data as Data
    }
}

public enum FileNaming {
    public static func fileName(for date: Date, timeZone: TimeZone = .current) -> String {
        "CommandSnap \(stamp(date, format: "yyyy-MM-dd HH.mm.ss", timeZone: timeZone)).png"
    }

    static func stamp(_ date: Date, format: String, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }

    /// Never overwrites: appends " (2)", " (3)"… if the file already exists.
    public static func availableURL(for fileName: String, in directory: URL) -> URL {
        let original = directory.appendingPathComponent(fileName)
        let base = original.deletingPathExtension().lastPathComponent
        let ext = original.pathExtension
        var candidate = original
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(base) (\(counter)).\(ext)")
            counter += 1
        }
        return candidate
    }
}
