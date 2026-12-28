import CoreGraphics
import Foundation
import Testing
@testable import CommandSnapCore

private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

/// A plain capture with rectangles, given from the top-left corner.
private func makeImage(_ width: Int, _ height: Int, edges: CGColor, _ blocks: [(CGRect, CGColor)]) throws -> CGImage {
    let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.setFillColor(edges)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    for (rect, color) in blocks {
        context.setFillColor(color)
        context.fill(CGRect(x: rect.minX, y: CGFloat(height) - rect.maxY, width: rect.width, height: rect.height))
    }
    return try #require(context.makeImage())
}

private func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> [Int] {
    let context = try #require(CGContext(
        data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.draw(image, in: CGRect(x: -x, y: y + 1 - image.height, width: image.width, height: image.height))
    let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
    return (0..<4).map { Int(bytes[$0]) }
}

private let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
private let red = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
private let green = CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)

private func document(crop: CGRect? = nil, balanced: Bool = true) -> CaptureDocument {
    var document = CaptureDocument(imageFileName: "a.png", metadata: CaptureMetadata(
        kind: .area, capturedAt: Date(timeIntervalSince1970: 0), region: Rect(.zero), scale: 2, source: nil
    ), crop: crop.map(Rect.init))
    var backdrop = Backdrop(colors: ["#0000FF"], padding: 10, cornerRadius: 0, shadow: 0)
    backdrop.isBalanced = balanced ? true : nil
    document.backdrop = backdrop
    return document
}

@Test func balancingCentersTheContent() throws {
    let base = try makeImage(200, 100, edges: white, [(CGRect(x: 20, y: 10, width: 60, height: 40), red)])
    let margins = try #require(AnnotationRenderer.margins(of: document(), base: base))
    #expect(margins == CaptureMargins(left: 20, top: 10, right: 120, bottom: 50))
    let image = try AnnotationRenderer.render(document(), base: base)
    // The same size as before: only the content moves.
    #expect(image.width == 240 && image.height == 140)
    // Now 70 on both sides and 30 above and below, plus the 20 pixels of the backdrop.
    #expect(try pixel(image, 89, 70) == [255, 255, 255, 255])
    #expect(try pixel(image, 90, 50) == [255, 0, 0, 255])
    #expect(try pixel(image, 149, 89) == [255, 0, 0, 255])
    #expect(try pixel(image, 150, 70) == [255, 255, 255, 255])
    #expect(try pixel(image, 100, 49) == [255, 255, 255, 255])
    #expect(try pixel(image, 20, 20) == [255, 255, 255, 255])
    #expect(try pixel(image, 19, 70) == [0, 0, 255, 255])
}

/// What was cropped out may be private.
@Test func balancingNeverShowsWhatWasCropped() throws {
    let base = try makeImage(400, 100, edges: white, [
        (CGRect(x: 20, y: 0, width: 100, height: 100), green), (CGRect(x: 210, y: 30, width: 40, height: 40), red),
    ])
    let cropped = document(crop: CGRect(x: 100, y: 0, width: 100, height: 50))
    let margins = try #require(AnnotationRenderer.margins(of: cropped, base: base))
    #expect(margins == CaptureMargins(left: 10, top: 30, right: 150, bottom: 30))
    let image = try AnnotationRenderer.render(cropped, base: base)
    #expect(image.width == 240)
    for x in stride(from: 20, to: 220, by: 5) {
        let color = try pixel(image, x, 25)
        #expect(color == [255, 255, 255, 255])
    }
    #expect(try pixel(image, 101, 70) == [255, 0, 0, 255])
}

@Test func balancingNeedsEdgesOfOneColor() throws {
    let twoColors = try makeImage(200, 100, edges: white, [(CGRect(x: 0, y: 0, width: 200, height: 20), red)])
    #expect(AnnotationRenderer.margins(of: document(), base: twoColors) == nil)
    let empty = try makeImage(200, 100, edges: white, [])
    #expect(AnnotationRenderer.margins(of: document(), base: empty) == nil)
    #expect(try AnnotationRenderer.render(document(), base: empty).width == 240)
}

@Test func balancingKeepsAnnotationsWhole() throws {
    let base = try makeImage(200, 100, edges: white, [(CGRect(x: 20, y: 40, width: 60, height: 20), red)])
    var document = document()
    // Reaches the right edge of the capture, so there is no space left there.
    document.annotations = [Annotation(
        kind: .rectangle, start: Point(x: 60, y: 22), end: Point(x: 98, y: 28), colorHex: "#00FF00", lineWidth: 4
    )]
    let margins = try #require(AnnotationRenderer.margins(of: document, base: base))
    let area = try #require(document.balancedArea(margins, base: CGSize(width: 200, height: 100)))
    #expect(area == CGRect(x: 5, y: 0, width: 100, height: 50))
    // It keeps its place over the content.
    let moved = document.balanced(in: area)
    #expect(moved.annotations[0].start == Point(x: 55, y: 22))
    // Something out of sight doesn't count.
    document.annotations[0].translate(by: CGSize(width: 500, height: 0))
    #expect(document.balancedArea(margins, base: CGSize(width: 200, height: 100))?.minX == -25)
}

@Test func largeCapturesAreMeasuredOnASmallerCopy() throws {
    let base = try makeImage(2400, 6000, edges: white, [(CGRect(x: 240, y: 600, width: 1200, height: 3000), red)])
    let margins = try #require(AnnotationRenderer.margins(of: document(), base: base))
    #expect(abs(margins.left - 240) < 5 && abs(margins.top - 600) < 5)
    #expect(abs(margins.right - 960) < 5 && abs(margins.bottom - 2400) < 5)
}

@Test func balanceIsOptionalInSavedCaptures() throws {
    let json = Data(#"{"colors":[],"padding":1,"cornerRadius":2,"shadow":0}"#.utf8)
    #expect(try JSONDecoder().decode(Backdrop.self, from: json).isBalanced == nil)
}

// MARK: - Crop

@Test func cropSticksToTheEdges() {
    let bounds = CGRect(x: 0, y: 0, width: 200, height: 100)
    #expect(Geometry.snap(CGPoint(x: 5, y: 60), to: bounds, within: 8) == CGPoint(x: 0, y: 60))
    #expect(Geometry.snap(CGPoint(x: 193, y: 95), to: bounds, within: 8) == CGPoint(x: 200, y: 100))
    #expect(Geometry.snap(CGPoint(x: 5, y: 95), to: bounds, within: 0) == CGPoint(x: 5, y: 95))
    let rect = CGRect(x: 72, y: 90, width: 50, height: 20)
    // The middle across, and the bottom.
    #expect(Geometry.snap(rect, to: bounds, within: 8) == CGRect(x: 75, y: 90, width: 50, height: 20))
    #expect(Geometry.snap(rect.offsetBy(dx: 40, dy: -4), to: bounds, within: 8).minY == 80)
}

@Test func lockedCropKeepsItsProportionsAtTheEdges() {
    let bounds = CGRect(x: 0, y: 0, width: 200, height: 100)
    let point = Geometry.snap(CGPoint(x: 196, y: 97), to: bounds, within: 8)
    let rect = Geometry.resize(
        CGRect(x: 20, y: 20, width: 0, height: 0), handle: SelectionHandle(x: 1, y: 1), to: point, ratio: 16 / 9, in: bounds
    )
    #expect(abs(rect.width / rect.height - 16 / 9) < 0.001)
    #expect(rect.minX == 20 && rect.minY == 20 && abs(rect.maxY - 100) < 0.001 && rect.maxX <= 200)
}

// MARK: - Highlighter

@Test func highlighterFitsTheLine() throws {
    let lines = [CGRect(x: 10, y: 10, width: 100, height: 20), CGRect(x: 10, y: 34, width: 100, height: 20)]
    #expect(Annotation.line(at: CGPoint(x: 50, y: 18), in: lines, tolerance: 3) == lines[0])
    // Between both, the closest one.
    #expect(Annotation.line(at: CGPoint(x: 50, y: 33), in: lines, tolerance: 6) == lines[1])
    // A bit before the first letter is where people start.
    #expect(Annotation.line(at: CGPoint(x: 0, y: 20), in: lines, tolerance: 3) == lines[0])
    #expect(Annotation.line(at: CGPoint(x: 50, y: 80), in: lines, tolerance: 3) == nil)
    var marker = Annotation(kind: .highlighter, start: Point(x: 30, y: 13), end: Point(x: 30, y: 13), lineWidth: 12)
    marker.fit(toLine: lines[0])
    #expect(marker.start == Point(x: 30, y: 20) && marker.end == marker.start)
    #expect(abs(marker.strokeWidth - 23) < 0.001)
    marker.fit(toLine: CGRect(x: 0, y: 0, width: 10, height: 1000))
    #expect(marker.lineWidth == 30)
}
