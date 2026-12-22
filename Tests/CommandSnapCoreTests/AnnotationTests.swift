import CoreGraphics
import Foundation
import Testing
@testable import CommandSnapCore

/// Image generated from a color function (x, y from the top-left corner).
private func makeImage(_ width: Int, _ height: Int, _ color: (Int, Int) -> (UInt8, UInt8, UInt8)) throws -> CGImage {
    var bytes: [UInt8] = []
    for y in 0..<height {
        for x in 0..<width {
            let (r, g, b) = color(x, y)
            bytes += [r, g, b, 255]
        }
    }
    let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
    return try #require(CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
    ))
}

private struct Pixels {
    let width: Int
    let bytes: [UInt8]

    init(_ image: CGImage) throws {
        width = image.width
        var buffer = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try buffer.withUnsafeMutableBytes { pointer in
            let context = try #require(CGContext(
                data: pointer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        bytes = buffer
    }

    func at(_ x: Int, _ y: Int) -> [Int] { (0..<3).map { Int(bytes[(y * width + x) * 4 + $0]) } }
}

private func document(_ annotations: [Annotation] = [], crop: CGRect? = nil, scale: Double = 2) -> CaptureDocument {
    CaptureDocument(
        imageFileName: "a.png",
        metadata: CaptureMetadata(
            kind: .area, capturedAt: Date(timeIntervalSince1970: 0), region: Rect(.zero), scale: scale, source: nil
        ),
        annotations: annotations, crop: crop.map(Rect.init)
    )
}

private func annotation(_ kind: Annotation.Kind, _ a: (Double, Double), _ b: (Double, Double)) -> Annotation {
    Annotation(kind: kind, start: Point(x: a.0, y: a.1), end: Point(x: b.0, y: b.1), text: "Hi", colorHex: "#FF0000")
}

@Test func renderWithoutEditsKeepsEveryPixel() throws {
    let base = try makeImage(40, 30) { x, y in (UInt8(x * 6), UInt8(y * 8), 100) }
    let result = try AnnotationRenderer.render(document(), base: base)
    #expect(try Pixels(result).bytes == Pixels(base).bytes)
}

@Test func cropUsesTopLeftOriginAndRetinaScale() throws {
    let base = try makeImage(40, 30) { x, y in (UInt8(x * 6), UInt8(y * 8), 0) }
    let result = try AnnotationRenderer.render(
        document(crop: CGRect(x: 5, y: 2, width: 10, height: 8)), base: base
    )
    #expect(result.width == 20 && result.height == 16)
    #expect(try Pixels(result).at(0, 0) == [60, 32, 0])
}

@Test func shapeIsDrawnWhereModelSays() throws {
    let base = try makeImage(200, 200) { _, _ in (255, 255, 255) }
    let line = annotation(.line, (10, 20), (90, 20))
    let pixels = try Pixels(AnnotationRenderer.render(document([line]), base: base))
    #expect(pixels.at(100, 40) == [255, 0, 0])
    #expect(pixels.at(100, 160) == [255, 255, 255])
}

@Test func annotationsStayInPlaceAfterCrop() throws {
    let base = try makeImage(200, 200) { _, _ in (255, 255, 255) }
    let line = annotation(.line, (10, 60), (90, 60))
    let pixels = try Pixels(AnnotationRenderer.render(
        document([line], crop: CGRect(x: 0, y: 50, width: 100, height: 50)), base: base
    ))
    #expect(pixels.at(100, 20) == [255, 0, 0])
}

@Test func everyKindDrawsSomething() throws {
    let base = try makeImage(200, 200) { x, y in (x / 3 + y / 3) % 2 == 0 ? (0, 0, 0) : (255, 255, 255) }
    let original = try Pixels(base).bytes
    for kind in [Annotation.Kind.arrow, .line, .rectangle, .ellipse, .text, .step, .blur] {
        let item = annotation(kind, (30, 30), (80, 70))
        let result = try Pixels(AnnotationRenderer.render(document([item]), base: base)).bytes
        #expect(result != original, "\(kind) drew nothing")
    }
}

@Test func blurRemovesDetailOnlyInsideRegion() throws {
    // 2 px stripes simulate small text.
    let base = try makeImage(200, 200) { x, _ in x / 2 % 2 == 0 ? (0, 0, 0) : (255, 255, 255) }
    let blur = annotation(.blur, (20, 20), (80, 40))
    let pixels = try Pixels(AnnotationRenderer.render(document([blur]), base: base))
    let row = (50..<150).map { pixels.at($0, 60)[0] }
    #expect(row.max()! - row.min()! < 12)
    #expect(pixels.at(0, 60) == [0, 0, 0] && pixels.at(2, 60) == [255, 255, 255])
}

@Test func blurHidesLargeText() throws {
    // Black and white stripes about as wide as large letters.
    let base = try makeImage(400, 80) { x, _ in x / 15 % 2 == 0 ? (0, 0, 0) : (255, 255, 255) }
    let pixels = try Pixels(AnnotationRenderer.render(
        document([annotation(.blur, (0, 0), (200, 40))]), base: base
    ))
    let row = (20..<380).map { pixels.at($0, 40)[0] }
    #expect(row.max()! - row.min()! < 75)
}

@Test func blurStaysBelowOtherAnnotations() throws {
    let base = try makeImage(200, 200) { _, _ in (255, 255, 255) }
    let items = [annotation(.line, (10, 50), (90, 50)), annotation(.blur, (0, 0), (100, 100))]
    #expect(try Pixels(AnnotationRenderer.render(document(items), base: base)).at(100, 100) == [255, 0, 0])
}

@Test func hitTestPrefersContentInsideFrame() {
    let arrow = annotation(.arrow, (30, 30), (60, 60))
    let frame = annotation(.rectangle, (0, 0), (100, 100))
    let items = [arrow, frame]
    #expect(Annotation.hitTest(items, at: CGPoint(x: 45, y: 45), tolerance: 4)?.id == arrow.id)
    #expect(Annotation.hitTest(items, at: CGPoint(x: 0, y: 50), tolerance: 4)?.id == frame.id)
    #expect(Annotation.hitTest(items, at: CGPoint(x: 80, y: 20), tolerance: 4)?.id == frame.id)
    #expect(Annotation.hitTest(items, at: CGPoint(x: 150, y: 150), tolerance: 4) == nil)
}

@Test func handlesResizeAndTranslateMoves() {
    var item = annotation(.rectangle, (10, 10), (50, 50))
    item.move(.endXStartY, to: CGPoint(x: 70, y: 5))
    #expect(item.rect == CGRect(x: 10, y: 5, width: 60, height: 45))
    item.translate(by: CGSize(width: 5, height: 5))
    #expect(item.rect == CGRect(x: 15, y: 10, width: 60, height: 45))
}

@Test func shiftConstrainsShapesAndLines() {
    let square = Annotation.constrain(CGPoint(x: -30, y: 10), from: .zero, kind: .rectangle)
    #expect(square == CGPoint(x: -30, y: 30))
    let line = Annotation.constrain(CGPoint(x: 100, y: 5), from: .zero, kind: .line)
    #expect(abs(line.y) < 0.001)
}

@Test func documentsFromFirstVersionStillOpen() throws {
    let json = """
    {"formatVersion":1,"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","imageFileName":"a.png","annotations":[],
     "metadata":{"kind":"area","capturedAt":"2026-12-22T21:00:00Z","scale":2,
                 "region":{"x":0,"y":0,"width":10,"height":10}}}
    """
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    #expect(try decoder.decode(CaptureDocument.self, from: Data(json.utf8)).crop == nil)
}

@Test func updateKeepsOriginalImage() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CommandSnapTests-\(UUID())")
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = CaptureStore(directory: directory)
    let saved = try await store.save(document(), imageData: Data([9, 9]))
    var edited = saved.document
    edited.annotations = [annotation(.step, (1, 1), (1, 1))]
    edited.crop = Rect(CGRect(x: 1, y: 2, width: 3, height: 4))
    try store.update(edited, in: saved.folder)
    #expect(try await store.all().map(\.document) == [edited])
    #expect(try Data(contentsOf: saved.imageURL) == Data([9, 9]))
}

@Test func editedImageIsKeptWithTheCaptureAndDeletedWithIt() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CommandSnapTests-\(UUID())")
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = CaptureStore(directory: directory)
    let saved = try await store.save(document(), imageData: Data([1]))
    _ = try await store.saveEdited(Data([2]), for: saved)
    let edited = try await store.saveEdited(Data([3]), for: saved)
    #expect(try Data(contentsOf: edited) == Data([3]))
    #expect(try Data(contentsOf: saved.imageURL) == Data([1]))
    #expect(try await store.all().count == 1)

    try await store.removeAll()
    #expect(!FileManager.default.fileExists(atPath: edited.path))
    await #expect(throws: (any Error).self) { try await store.saveEdited(Data([4]), for: saved) }
}

@Test(arguments: [Annotation.ArrowStyle.straight, .double, .tapered])
func arrowStylesReachTheirTip(style: Annotation.ArrowStyle) throws {
    let base = try makeImage(200, 200) { _, _ in (255, 255, 255) }
    var arrow = annotation(.arrow, (20, 50), (80, 50))
    arrow.arrowStyle = style
    let pixels = try Pixels(AnnotationRenderer.render(document([arrow]), base: base))
    // Just inside the tip and well past it.
    #expect(pixels.at(154, 100)[1] < 128)
    #expect(pixels.at(176, 100) == [255, 255, 255])
    // Only the double arrow is wide near its tail.
    #expect((pixels.at(56, 108)[1] < 128) == (style == .double))
}

@Test func curvedArrowIsDrawnThroughItsHandle() throws {
    let base = try makeImage(200, 200) { _, _ in (255, 255, 255) }
    var arrow = annotation(.arrow, (20, 50), (80, 50))
    arrow.arrowStyle = .curved
    arrow.move(.bend, to: CGPoint(x: 50, y: 30))
    let pixels = try Pixels(AnnotationRenderer.render(document([arrow]), base: base))
    #expect(pixels.at(100, 60)[1] < 128)
    #expect(pixels.at(100, 100) == [255, 255, 255])
}

@Test func curvedArrowFollowsItsHandle() {
    var arrow = annotation(.arrow, (0, 0), (100, 0))
    arrow.arrowStyle = .curved
    arrow.move(.bend, to: CGPoint(x: 50, y: -40))
    #expect(arrow.position(of: .bend) == CGPoint(x: 50, y: -40))
    #expect(Annotation.hitTest([arrow], at: CGPoint(x: 50, y: -40), tolerance: 2) != nil)
    #expect(Annotation.hitTest([arrow], at: CGPoint(x: 50, y: 0), tolerance: 2) == nil)
    // The bend scales with the arrow.
    arrow.move(.end, to: CGPoint(x: 200, y: 0))
    #expect(arrow.position(of: .bend) == CGPoint(x: 100, y: -80))
}
