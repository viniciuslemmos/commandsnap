import CoreGraphics
import Testing
@testable import CommandSnapCore

/// White image with black vertical stripes, like letters, in the given rectangles (top-left origin).
private func image(width: Int, height: Int, blocks: [CGRect]) -> CGImage {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(CGColor(gray: 0, alpha: 1))
    for block in blocks {
        for x in stride(from: block.minX, to: block.maxX, by: 4) {
            context.fill(CGRect(x: x, y: CGFloat(height) - block.maxY, width: 2, height: block.height))
        }
    }
    return context.makeImage()!
}

@Test func smallImagesAreNotSplit() {
    let tiles = ImageTiler.tiles(of: image(width: 100, height: 50, blocks: []), maxWidth: 100, maxHeight: 50)
    #expect(tiles == [CGRect(x: 0, y: 0, width: 100, height: 50)])
}

@Test func cutsAvoidText() {
    // Lines 12 px tall every 20 px, in two columns separated by a gutter.
    let lines = stride(from: 5, to: 395, by: 20).flatMap { y in
        [CGRect(x: 10, y: y, width: 170, height: 12), CGRect(x: 220, y: y, width: 170, height: 12)]
    }
    let tiles = ImageTiler.tiles(of: image(width: 400, height: 400, blocks: lines), maxWidth: 250, maxHeight: 150)
    #expect(tiles.count > 4)
    #expect(tiles.allSatisfy { $0.width <= 250 && $0.height <= 150 })
    let area = tiles.reduce(CGFloat(0)) { $0 + $1.width * $1.height }
    #expect(area == CGFloat(400 * 400))
    for line in lines {
        #expect(tiles.contains { $0.contains(line) }, "\(line) was cut")
    }
}

@Test func recognitionLanguagesFollowThePreferredOnes() {
    let supported = ["en-US", "fr-FR", "es-ES", "pt-BR"]
    func languages(_ preferred: [String]) -> [String] {
        TextRecognizer.recognitionLanguages(preferred: preferred, supported: supported)
    }
    #expect(languages(["pt-BR", "en-BR"]) == ["pt-BR", "en-US", "es-ES"])
    #expect(languages(["fr-CA"]) == ["fr-FR", "en-US", "pt-BR", "es-ES"])
    #expect(languages(["xx"]) == ["en-US", "pt-BR", "es-ES"])
}

@Test func placesLinesInTheWholeImage() {
    // In the top-left quarter of the second part of an image, which is read from a canvas of 1280 × 720.
    let line = TextRecognizer.place(
        CGRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25), in: CGRect(x: 1000, y: 700, width: 900, height: 500)
    )
    #expect(line == CGRect(x: 1320, y: 880, width: 640, height: 180))
}
