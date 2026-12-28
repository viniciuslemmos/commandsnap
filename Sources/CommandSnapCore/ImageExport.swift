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

extension ImageExport {
    /// Converts a PNG from the app. JPEG has no transparency, so what shows through becomes white.
    /// - Parameter quality: from 0 to 1.
    public static func jpeg(fromPNG data: Data, quality: Double) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let context = AnnotationRenderer.makeContext(width: image.width, height: image.height, like: image)
        else { throw ImageExportError.encodingFailed }
        let area = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(area)
        context.draw(image, in: area)

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let result = NSMutableData()
        guard let opaque = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(result, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw ImageExportError.encodingFailed }
        CGImageDestinationAddImage(destination, opaque, [
            kCGImageDestinationLossyCompressionQuality: min(max(quality, 0), 1),
            kCGImagePropertyDPIWidth: properties[kCGImagePropertyDPIWidth] ?? 72,
            kCGImagePropertyDPIHeight: properties[kCGImagePropertyDPIHeight] ?? 72,
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ImageExportError.encodingFailed }
        return result as Data
    }
}

/// Format of the images the user saves. The history always keeps the original quality.
public enum ImageFormat: String, Sendable, CaseIterable {
    case png, jpeg

    var fileExtension: String { self == .png ? "png" : "jpg" }

    /// - Parameter fileName: with any extension.
    public func fileName(for fileName: String) -> String {
        "\((fileName as NSString).deletingPathExtension).\(fileExtension)"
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
