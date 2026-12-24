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

@Test func roundedRectangleLeavesTheCornersEmpty() throws {
    let base = try makeImage(200, 200) { _, _ in (255, 255, 255) }
    var item = annotation(.rectangle, (20, 20), (80, 80))
    #expect(try Pixels(AnnotationRenderer.render(document([item]), base: base)).at(40, 40) == [255, 0, 0])
    item.cornerStyle = .rounded
    let pixels = try Pixels(AnnotationRenderer.render(document([item]), base: base))
    #expect(pixels.at(40, 40) == [255, 255, 255])
    #expect(pixels.at(100, 40) == [255, 0, 0] && pixels.at(40, 100) == [255, 0, 0])
    // Too small for the full radius: must still draw.
    item.end = Point(x: 22, y: 60)
    #expect(try Pixels(AnnotationRenderer.render(document([item]), base: base)).at(42, 80) == [255, 0, 0])
}

@Test func annotationsSavedBeforeCornerStylesStillOpen() throws {
    let data = try JSONEncoder().encode(annotation(.rectangle, (0, 0), (10, 10)))
    #expect(!String(decoding: data, as: UTF8.self).contains("cornerStyle"))
    #expect(try JSONDecoder().decode(Annotation.self, from: data).cornerStyle == nil)
}

private func addedImage(_ a: (Double, Double), _ b: (Double, Double)) -> Annotation {
    var item = annotation(.image, a, b)
    item.imageName = "photo"
    return item
}

@Test func addedImageIsDrawnUprightBelowOtherAnnotations() throws {
    let base = try makeImage(200, 200) { _, _ in (255, 255, 255) }
    // Green on top, blue at the bottom.
    let photo = try makeImage(10, 10) { _, y in y < 5 ? (0, 255, 0) : (0, 0, 255) }
    let line = annotation(.line, (10, 50), (90, 50))
    var item = addedImage((20, 20), (80, 80))
    let pixels = try Pixels(AnnotationRenderer.render(document([line, item]), base: base, images: ["photo": photo]))
    #expect(pixels.at(100, 60) == [0, 255, 0] && pixels.at(100, 140) == [0, 0, 255])
    #expect(pixels.at(100, 100) == [255, 0, 0] && pixels.at(20, 20) == [255, 255, 255])
    #expect(pixels.at(40, 40) == [0, 255, 0])
    item.cornerStyle = .rounded
    let rounded = try Pixels(AnnotationRenderer.render(document([item]), base: base, images: ["photo": photo]))
    #expect(rounded.at(40, 40) == [255, 255, 255] && rounded.at(100, 60) == [0, 255, 0])
    // A missing file must not prevent opening or exporting the capture.
    #expect(try Pixels(AnnotationRenderer.render(document([item]), base: base)).at(100, 60) == [255, 255, 255])
}

@Test func blurAlsoHidesAddedImages() throws {
    let base = try makeImage(200, 200) { _, _ in (255, 255, 255) }
    let photo = try makeImage(120, 120) { x, _ in x / 2 % 2 == 0 ? (0, 0, 0) : (255, 255, 255) }
    let image = addedImage((20, 20), (80, 80)), blur = annotation(.blur, (20, 20), (80, 80))
    func row(_ items: [Annotation], crop: CGRect? = nil) throws -> [Int] {
        let pixels = try Pixels(AnnotationRenderer.render(document(items, crop: crop), base: base, images: ["photo": photo]))
        return (60..<100).map { pixels.at($0, 60)[0] }
    }
    let hidden = try row([image, blur])
    #expect(hidden.max()! - hidden.min()! < 12)
    #expect(abs(hidden[20] - 128) < 12)
    // Same with only part of the image showing.
    let cropped = try row([image, blur], crop: CGRect(x: 10, y: 10, width: 70, height: 70))
    #expect(cropped.max()! - cropped.min()! < 12)
    // An image added later covers the blur.
    let visible = try row([blur, image])
    #expect(visible.max()! - visible.min()! > 200)
}

@Test func layersKeepPicturesBelowUntilRearranged() {
    let line = annotation(.line, (0, 0), (9, 9)), image = addedImage((0, 0), (9, 9)), blur = annotation(.blur, (0, 0), (9, 9))
    var item = document([line, image, blur])
    #expect(item.layers.map(\.id) == [image.id, blur.id, line.id])
    #expect(!item.canMove(line.id, .forward) && !item.canMove(line.id, .toFront) && item.canMove(line.id, .backward))
    #expect(!item.canMove(image.id, .toBack) && item.canMove(image.id, .forward))
    item.move(image.id, .toFront)
    #expect(item.layers.map(\.id) == [blur.id, line.id, image.id])
    item.move(image.id, .backward)
    #expect(item.layers.map(\.id) == [blur.id, image.id, line.id])
    item.move(line.id, .toBack)
    item.move(line.id, .forward)
    #expect(item.layers.map(\.id) == [blur.id, line.id, image.id])
    // New ones: drawings on top, and blur above every picture, so it hides them.
    let arrow = annotation(.arrow, (0, 0), (9, 9)), second = annotation(.blur, (0, 0), (9, 9))
    item.annotations += [arrow, second]
    #expect(item.layers.map(\.id) == [blur.id, line.id, image.id, second.id, arrow.id])
    item.annotations.removeAll { $0.id == line.id }
    #expect(item.layers.map(\.id) == [blur.id, image.id, second.id, arrow.id])
}

@Test func rearrangingKeepsTheNumbering() {
    let steps = (0..<3).map { annotation(.step, (Double($0) * 30, 20), (0, 0)) }
    var item = document(steps)
    item.move(steps[0].id, .toFront)
    #expect(item.stepNumbers == [steps[0].id: 1, steps[1].id: 2, steps[2].id: 3])
}

@Test func layerOrderDecidesWhatIsVisible() throws {
    let base = try makeImage(200, 200) { _, _ in (255, 255, 255) }
    let photo = try makeImage(10, 10) { _, _ in (0, 0, 255) }
    let line = annotation(.line, (10, 50), (90, 50)), image = addedImage((20, 20), (80, 80))
    var item = document([line, image])
    func center() throws -> [Int] {
        try Pixels(AnnotationRenderer.render(item, base: base, images: ["photo": photo])).at(100, 100)
    }
    #expect(try center() == [255, 0, 0])
    #expect(Annotation.hitTest(item.layers, at: CGPoint(x: 50, y: 50), tolerance: 4)?.id == line.id)
    item.move(image.id, .toFront)
    #expect(try center() == [0, 0, 255])
    // What is hidden can't be clicked, but its visible part can.
    #expect(Annotation.hitTest(item.layers, at: CGPoint(x: 50, y: 50), tolerance: 4)?.id == image.id)
    #expect(Annotation.hitTest(item.layers, at: CGPoint(x: 12, y: 50), tolerance: 4)?.id == line.id)
}

@Test func blurHidesDrawingsMovedBelowIt() throws {
    let base = try makeImage(200, 200) { _, _ in (255, 255, 255) }
    let text = annotation(.text, (30, 30), (30, 30)), blur = annotation(.blur, (0, 0), (100, 100))
    var item = document([text, blur])
    item.move(text.id, .toBack)
    let pixels = try Pixels(AnnotationRenderer.render(item, base: base))
    let greens = (60..<110).flatMap { x in (60..<110).map { pixels.at(x, $0)[1] } }
    #expect(greens.min()! > 100 && greens.min()! < 255)
}

@Test func imageInsideAFrameCanBeClicked() {
    let image = addedImage((20, 20), (80, 80)), frame = annotation(.rectangle, (0, 0), (100, 100))
    let layers = document([image, frame]).layers
    #expect(Annotation.hitTest(layers, at: CGPoint(x: 50, y: 50), tolerance: 4)?.id == image.id)
    #expect(Annotation.hitTest(layers, at: CGPoint(x: 0, y: 50), tolerance: 4)?.id == frame.id)
}

@Test(arguments: [Annotation.Handle.start, .end, .startXEndY, .endXStartY])
func resizingAnImageKeepsItsProportions(handle: Annotation.Handle) {
    let original = addedImage((100, 100), (300, 200))
    for point in [CGPoint(x: 10, y: 20), CGPoint(x: 390, y: 260), CGPoint(x: 200, y: 150), CGPoint(x: 300, y: 100)] {
        var item = original
        item.move(handle, to: point)
        #expect(abs(item.rect.width - item.rect.height * 2) < 0.001)
        #expect(item.rect.height >= 7.999)
    }
    var same = original
    same.move(handle, to: original.position(of: handle))
    #expect(same.rect == original.rect)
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
