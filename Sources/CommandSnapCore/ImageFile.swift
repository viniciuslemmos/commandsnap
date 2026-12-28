import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// An image the user opens to edit. The original file is only read, never changed.
public enum ImageFile {
    /// Formats the app offers to open. `Info.plist` lists the same ones.
    public static let types: [UTType] = [
        .png, .jpeg, .heic, .heif, .tiff, .webP, .gif, .bmp, UTType("public.avif"),
    ].compactMap(\.self)

    public enum ReadingError: Error { case unreadable }

    /// Enough for any camera or screen. Larger images are reduced, to not run out of memory.
    static let maximumPixels = 120_000_000.0

    static func read(_ data: Data, maximumPixels: Double = maximumPixels) throws -> (image: CGImage, scale: Double) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double,
              let height = properties[kCGImagePropertyPixelHeight] as? Double,
              width >= 1, height >= 1
        else { throw ReadingError.unreadable }

        let reduction = min(1, (maximumPixels / (width * height)).squareRoot())
        let longest = max(1, (max(width, height) * reduction).rounded(.down))
        // Photos are stored lying down, with a note on how to turn them.
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longest,
        ] as CFDictionary) else { throw ReadingError.unreadable }
        return (image, scale(dpi: properties[kCGImagePropertyDPIWidth] as? Double, longestSide: longest))
    }

    /// Pixels per point. Screenshots say theirs. For the rest, it keeps annotations from being tiny on a large photo.
    static func scale(dpi: Double?, longestSide: Double) -> Double {
        if let dpi, [144, 216].contains(dpi.rounded()) { return dpi.rounded() / 72 }
        return min(8, max(1, (longestSide / 1600).rounded()))
    }
}

extension CaptureStore {
    /// Adds an image file to the history, as a new item to edit.
    public func importImage(_ data: Data, fileName: String, date: Date = Date()) throws -> StoredCapture {
        let (image, scale) = try ImageFile.read(data)
        let name = (fileName as NSString).deletingPathExtension
        let document = CaptureDocument(
            // Images saved from the editor keep the name of the original.
            imageFileName: name.isEmpty ? FileNaming.fileName(for: date) : "\(name).png",
            metadata: CaptureMetadata(
                kind: .file, capturedAt: date,
                region: Rect(CGRect(x: 0, y: 0, width: Double(image.width) / scale, height: Double(image.height) / scale)),
                scale: scale, source: nil, fileName: fileName
            )
        )
        return try save(document, imageData: ImageExport.png(from: image, scale: scale))
    }
}
