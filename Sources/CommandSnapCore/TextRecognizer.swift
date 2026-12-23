import CoreGraphics
import CoreText
import Foundation
import Vision

/// Reads text with Apple's on-device recognition. Nothing leaves the Mac.
public enum TextRecognizer {
    /// Vision misses small text in large images, so they are read in parts of up to this size, enlarged.
    private static let tile = CGSize(width: 1280, height: 720)
    private static let enlargement: CGFloat = 2

    /// - Parameter languages: preferred languages, most important first.
    /// - Returns: one line per line of text; empty if there is none.
    @concurrent
    public static func text(in image: CGImage, languages: [String]) async throws -> String {
        var lines: [String] = []
        for tile in ImageTiler.tiles(of: image, maxWidth: Int(tile.width), maxHeight: Int(tile.height)) {
            try Task.checkCancellation()
            guard let part = image.cropping(to: tile), let canvas = canvas(with: part) else { continue }
            lines += try recognize(canvas, languages: languages)
        }
        return lines.joined(separator: "\n")
    }

    /// Reads a small sample, which makes macOS compile and cache its model for this app.
    @concurrent
    public static func prepare() async {
        guard let sample = sampleImage() else { return }
        _ = try? recognize(sample, languages: ["en-US"])
    }

    /// Preferred languages first, followed by the ones the app is translated into.
    public static func recognitionLanguages(preferred: [String], supported: [String]) -> [String] {
        var result: [String] = []
        for identifier in preferred + ["en-US", "pt-BR", "es-ES"] {
            let match = supported.first { $0 == identifier } ?? supported.first {
                Locale(identifier: $0).language.languageCode == Locale(identifier: identifier).language.languageCode
            }
            if let match, !result.contains(match) { result.append(match) }
        }
        return result
    }

    private static func recognize(_ image: CGImage, languages: [String]) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        request.recognitionLanguages = recognitionLanguages(
            preferred: languages, supported: try request.supportedRecognitionLanguages()
        )
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    }

    /// Every part goes on a canvas of the same size: macOS compiles its model again for each new image size,
    /// which can take minutes. It also flattens transparency, such as the corners of a window.
    private static func canvas(with image: CGImage) -> CGImage? {
        guard let context = makeCanvas() else { return nil }
        let size = CGSize(width: CGFloat(image.width) * enlargement, height: CGFloat(image.height) * enlargement)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: CGPoint(x: 0, y: CGFloat(context.height) - size.height), size: size))
        return context.makeImage()
    }

    /// Lines of several lengths, because the model also depends on them.
    private static func sampleImage() -> CGImage? {
        guard let context = makeCanvas() else { return nil }
        let font = CTFontCreateWithName("Helvetica" as CFString, 26, nil)
        for row in 0..<30 {
            let text = NSAttributedString(
                string: Array(repeating: "CommandSnap", count: 1 + row % 10).joined(separator: " "),
                attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]
            )
            context.textPosition = CGPoint(x: 40, y: 40 + row * 45)
            CTLineDraw(CTLineCreateWithAttributedString(text), context)
        }
        return context.makeImage()
    }

    private static func makeCanvas() -> CGContext? {
        let size = CGSize(width: tile.width * enlargement, height: tile.height * enlargement)
        let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        context?.setFillColor(CGColor(gray: 1, alpha: 1))
        context?.fill(CGRect(origin: .zero, size: size))
        context?.setFillColor(CGColor(gray: 0, alpha: 1))
        return context
    }
}
