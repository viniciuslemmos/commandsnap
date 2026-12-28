import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import CommandSnapCore

private func solid(_ width: Int, _ height: Int, alpha: Double = 1) throws -> CGImage {
    let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: alpha))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return try #require(context.makeImage())
}

private func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> [UInt8] {
    let context = try #require(CGContext(
        data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let data = try #require(context.data).assumingMemoryBound(to: UInt8.self)
    return (0..<4).map { data[(y * image.width + x) * 4 + $0] }
}

private func text(_ style: Annotation.TextStyle?) -> Annotation {
    Annotation(
        kind: .text, start: Point(x: 20, y: 20), end: Point(x: 20, y: 20), text: "Ação", colorHex: "#FF0000",
        lineWidth: 9, textStyle: style
    )
}

@Test(arguments: Annotation.TextStyle.allCases)
func textStaysInsideItsBounds(_ style: Annotation.TextStyle) throws {
    let base = try solid(300, 120)
    var document = CaptureDocument(imageFileName: "a.png", metadata: CaptureMetadata(
        kind: .area, capturedAt: .now, region: Rect(.zero), scale: 1, source: nil
    ))
    document.annotations = [text(style)]
    let image = try AnnotationRenderer.render(document, base: base)
    let bounds = text(style).bounds.insetBy(dx: -5, dy: -5)
    var changed = 0
    for y in stride(from: 0, to: 120, by: 2) {
        for x in stride(from: 0, to: 300, by: 2) {
            let color = try pixel(image, x, y)
            guard color != [0, 0, 255, 255] else { continue }
            changed += 1
            #expect(bounds.contains(CGPoint(x: x, y: y)))
        }
        if y > 60 { break }
    }
    #expect(changed > 20)
}

@Test func textBoxHasTheChosenColor() throws {
    #expect(text(.filled).bounds.origin == CGPoint(x: 20, y: 20))
    #expect(text(.filled).bounds.width > text(.plain).bounds.width)
    #expect(text(nil).bounds == text(.plain).bounds)
    let filled = AnnotationRenderer.textLook(.filled, colorHex: "#FF0000")
    #expect(filled.box == AnnotationRenderer.color(fromHex: "#FF0000"))
    // Dark letters over a light color.
    let light = AnnotationRenderer.textLook(.filled, colorHex: "#FFFF00")
    #expect((light.text.components?.first ?? 1) < 0.2)
}

@Test func textStyleIsOptionalInSavedCaptures() throws {
    let data = try JSONEncoder().encode(text(nil))
    #expect(!String(decoding: data, as: UTF8.self).contains("textStyle"))
    #expect(try JSONDecoder().decode(Annotation.self, from: data).textStyle == nil)
}

@Test func jpegReplacesTransparencyWithWhite() throws {
    let png = try ImageExport.png(from: solid(40, 30, alpha: 0), scale: 2)
    let data = try ImageExport.jpeg(fromPNG: png, quality: 0.9)
    let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    #expect(CGImageSourceGetType(source) as String? == "public.jpeg")
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    #expect(image.width == 40 && image.height == 30)
    let color = try pixel(image, 20, 15)
    #expect(color == [255, 255, 255, 255])
    let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    // Retina captures keep their size when placed in a document.
    #expect(properties?[kCGImagePropertyDPIWidth] as? Double == 144)
}

@Test func fileNameFollowsTheFormat() {
    #expect(ImageFormat.jpeg.fileName(for: "CommandSnap 2026-12-28 12.30.45.png") == "CommandSnap 2026-12-28 12.30.45.jpg")
    #expect(ImageFormat.png.fileName(for: "a.png") == "a.png")
}

@Test func columnOnTheRightMirrorsTheOneOnTheLeft() {
    let area = CGRect(x: 100, y: 0, width: 400, height: 220), size = CGSize(width: 100, height: 50)
    func column(_ obstacles: [CGRect] = []) -> CGRect {
        Geometry.column(size, in: area, margin: 10, spacing: 5, avoiding: obstacles, trailing: true)
    }
    #expect(column() == CGRect(x: 390, y: 10, width: 100, height: 50))
    #expect(column([CGRect(x: 380, y: 10, width: 100, height: 40)]).minY == 55)
}
