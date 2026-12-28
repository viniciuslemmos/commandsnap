import CoreGraphics
import CoreImage
import Foundation
import Testing
@testable import CommandSnapCore

private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

private func context(_ width: Int, _ height: Int) throws -> CGContext {
    try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
}

/// Red all over, or only inside a circle.
private func makeImage(_ width: Int, _ height: Int, circle: Bool = false) throws -> CGImage {
    let context = try context(width, height)
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    let rect = CGRect(x: 0, y: 0, width: width, height: height)
    if circle { context.fillEllipse(in: rect) } else { context.fill(rect) }
    return try #require(context.makeImage())
}

/// Red, green, blue and alpha, from the top-left corner.
private func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> [Int] {
    let context = try context(1, 1)
    context.draw(image, in: CGRect(x: -x, y: y + 1 - image.height, width: image.width, height: image.height))
    let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
    return (0..<4).map { Int(bytes[$0]) }
}

private func document(_ backdrop: Backdrop?, crop: CGRect? = nil, scale: Double = 2) -> CaptureDocument {
    let metadata = CaptureMetadata(
        kind: .window, capturedAt: Date(timeIntervalSince1970: 0), region: Rect(.zero), scale: scale, source: nil
    )
    var document = CaptureDocument(imageFileName: "a.png", metadata: metadata, crop: crop.map(Rect.init))
    document.backdrop = backdrop
    return document
}

@Test func backdropSurroundsTheCapture() throws {
    let base = try makeImage(100, 60)
    let backdrop = Backdrop(colors: ["#0000FF"], padding: 10, cornerRadius: 0, shadow: 0)
    let image = try AnnotationRenderer.render(document(backdrop), base: base)
    #expect(image.width == 140)
    #expect(image.height == 100)
    #expect(try pixel(image, 0, 0) == [0, 0, 255, 255])
    #expect(try pixel(image, 19, 50) == [0, 0, 255, 255])
    #expect(try pixel(image, 20, 20) == [255, 0, 0, 255])
    #expect(try pixel(image, 119, 79) == [255, 0, 0, 255])
    #expect(try pixel(image, 120, 50) == [0, 0, 255, 255])
}

@Test func backdropRoundsCorners() throws {
    let backdrop = Backdrop(colors: ["#0000FF"], padding: 0, cornerRadius: 10, shadow: 0)
    let image = try AnnotationRenderer.render(document(backdrop), base: makeImage(100, 60))
    #expect(try pixel(image, 0, 0) == [0, 0, 255, 255])
    #expect(try pixel(image, 99, 59) == [0, 0, 255, 255])
    #expect(try pixel(image, 50, 0) == [255, 0, 0, 255])
}

/// The size shown in the editor must be the one exported, with every adjustment together.
@Test(arguments: AspectRatio.allCases)
func backdropSizeMatchesTheExport(ratio: AspectRatio) throws {
    let backdrop = Backdrop(colors: ["#FFFFFF", "#000000"], padding: 7, ratio: ratio)
    var document = document(backdrop, crop: CGRect(x: 5, y: 5, width: 33, height: 21))
    document.resizeFactor = 0.5
    document.turn(.right, size: CGSize(width: 50, height: 30))
    let base = try #require(AnnotationRenderer.turned(try makeImage(100, 60), document.orientation))
    let image = try AnnotationRenderer.render(document, base: base)
    let expected = document.outputSize(base: CGSize(width: base.width, height: base.height))
    #expect(CGSize(width: image.width, height: image.height) == expected)
    if let value = ratio.value { #expect(abs(expected.width / expected.height - value) < 0.05) }
}

@Test func backdropFrameMatchesItsLayout() {
    let content = CGRect(x: 10, y: 20, width: 100, height: 50)
    let frame = Backdrop(padding: 30, ratio: .square).frame(around: content, scale: 2)
    #expect(frame == CGRect(x: -20, y: -35, width: 160, height: 160))
}

@Test func shadowFollowsTheShapeOfTheWindow() throws {
    let backdrop = Backdrop(padding: 40, cornerRadius: 0, shadow: 1)
    let image = try AnnotationRenderer.render(document(backdrop, scale: 1), base: makeImage(200, 200, circle: true))
    // Transparent, except for the shadow, which is stronger below.
    let below = try pixel(image, 140, 250), above = try pixel(image, 140, 30)
    #expect(below[0] == 0)
    #expect(below[3] > above[3] + 20)
    #expect(below[3] < 200)
    // The corner of the square is farther from the circle than its sides.
    #expect(try pixel(image, 235, 235)[3] < below[3])
    #expect(try pixel(image, 140, 140) == [255, 0, 0, 255])
}

@Test func backdropWithoutShadowStaysTransparent() throws {
    let backdrop = Backdrop(padding: 10, cornerRadius: 0, shadow: 0)
    let image = try AnnotationRenderer.render(document(backdrop), base: makeImage(100, 60))
    #expect(try pixel(image, 5, 5)[3] == 0)
}

@Test func backdropImageCoversEverything() throws {
    let context = try context(10, 40)
    context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 10, height: 40))
    let green = try #require(context.makeImage())
    let backdrop = Backdrop(colors: ["#0000FF"], imageName: "x", padding: 20, shadow: 0)
    let image = try AnnotationRenderer.render(document(backdrop), base: makeImage(100, 60), images: ["x": green])
    #expect(try pixel(image, 0, 0) == [0, 255, 0, 255])
    #expect(try pixel(image, image.width - 1, image.height - 1) == [0, 255, 0, 255])
}

@Test func hugeBackdropsAreReduced() {
    let layout = Backdrop(ratio: .square).layout(content: CGSize(width: 1600, height: 30_000), scale: 2)
    let width = layout.size.width * layout.reduction, height = layout.size.height * layout.reduction
    #expect(width * height <= Backdrop.Layout.maximumArea * 1.001)
}

/// Files may have been changed by anyone.
@Test func invalidBackdropNumbersAreHarmless() throws {
    let backdrop = Backdrop(colors: ["nope"], padding: .infinity, cornerRadius: -5, shadow: 90)
    let image = try AnnotationRenderer.render(document(backdrop), base: makeImage(20, 20))
    #expect(image.width == 20)
}

@Test func capturesWithoutBackdropStillOpen() throws {
    let data = try CaptureStore.encoder.encode(document(nil))
    #expect(String(decoding: data, as: UTF8.self).contains("backdrop") == false)
    #expect(try CaptureStore.decoder.decode(CaptureDocument.self, from: data).backdrop == nil)
    let withBackdrop = document(Backdrop(colors: ["#112233"], ratio: .wide))
    #expect(try CaptureStore.decoder.decode(CaptureDocument.self, from: CaptureStore.encoder.encode(withBackdrop)) == withBackdrop)
}

// MARK: - History

private func withStore(_ body: (CaptureStore) async throws -> Void) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    try await body(CaptureStore(directory: directory))
}

@Test func historyGivesTheFinalImage() async throws {
    try await withStore { store in
        let original = try ImageExport.png(from: makeImage(100, 60), scale: 2)
        let plain = try await store.save(document(nil), imageData: original)
        #expect(try await store.finalImage(of: plain).data == original)
        #expect(try store.finalFile(of: plain) == plain.imageURL)

        let edited = try await store.save(document(Backdrop(padding: 10)), imageData: original)
        #expect(try await store.finalImage(of: edited).image.width == 140)
        let file = try store.finalFile(of: edited)
        #expect(file != edited.imageURL)
        #expect(ImageExport.load(file)?.width == 140)
    }
}

@Test func previewsAreSmallAndNeverTooThin() async throws {
    try await withStore { store in
        let long = try await store.save(
            document(nil), imageData: ImageExport.png(from: makeImage(200, 4000), scale: 2)
        )
        let preview = try #require(store.preview(of: long, side: 100))
        #expect(preview.width == 50)
        #expect(preview.height == 100)
    }
}

@Test func removingACaptureKeepsTheOthers() async throws {
    try await withStore { store in
        let data = try ImageExport.png(from: makeImage(10, 10), scale: 1)
        let first = try await store.save(document(nil), imageData: data)
        let second = try await store.save(document(nil), imageData: data)
        try await store.remove(first)
        try await store.remove(first)
        #expect(try await store.all().map(\.document.id) == [second.document.id])
    }
}

@Test func backdropImageIsKeptWithTheCapture() async throws {
    try await withStore { store in
        let data = try ImageExport.png(from: makeImage(10, 10), scale: 1)
        var stored = try await store.save(document(nil), imageData: data)
        let name = try store.addImage(data, to: stored.folder)
        let edited = document(Backdrop(imageName: name))
        try store.update(edited, in: stored.folder)
        stored = store.reload(stored)
        store.removeUnusedImages(for: stored.document, in: stored.folder)
        #expect(store.images(for: stored.document, in: stored.folder).keys.sorted() == [name])
        let imported = try await store.importFile(store.file(for: stored.document, in: stored.folder))
        #expect(store.images(for: imported.document, in: imported.folder).count == 1)
    }
}

@Test func newCapturesGetTheLastBackgroundImage() async throws {
    try await withStore { store in
        let data = try ImageExport.png(from: makeImage(10, 10), scale: 1)
        let first = try await store.save(document(nil), imageData: data)
        let name = try store.addImage(data, to: first.folder)
        try store.keepBackdropImage(named: name, from: first.folder)
        // It doesn't depend on the capture it came from.
        try await store.removeAll()
        let next = try await store.save(document(nil), imageData: data, backdrop: Backdrop(imageName: name))
        #expect(next.document.backdrop?.imageName == name)
        #expect(store.images(for: next.document, in: next.folder).count == 1)
        #expect(try await store.all().count == 1)

        store.removeBackdropImage()
        let last = try await store.save(document(nil), imageData: data, backdrop: Backdrop(colors: ["#112233"], imageName: name))
        #expect(last.document.backdrop == Backdrop(colors: ["#112233"]))
        #expect(throws: (any Error).self) { try store.keepBackdropImage(named: "../document.json", from: last.folder) }
    }
}

// MARK: - QR Codes

private func makeScreen(with codes: [String], size: CGSize, side: CGFloat) throws -> CGImage {
    let context = try context(Int(size.width), Int(size.height))
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(origin: .zero, size: size))
    context.interpolationQuality = .none
    for (index, code) in codes.enumerated() {
        let filter = try #require(CIFilter(name: "CIQRCodeGenerator"))
        filter.setValue(Data(code.utf8), forKey: "inputMessage")
        let output = try #require(filter.outputImage)
        let image = try #require(CIContext().createCGImage(output, from: output.extent))
        context.draw(image, in: CGRect(x: 100 + CGFloat(index) * (side + 80), y: 100, width: side, height: side))
    }
    return try #require(context.makeImage())
}

@Test func codesAreRead() async throws {
    let link = "https://example.com/página?a=1"
    let one = try makeScreen(with: [link], size: CGSize(width: 600, height: 400), side: 200)
    #expect(try await CodeReader.codes(in: one) == [link])
    let both = try makeScreen(with: ["um", "dois"], size: CGSize(width: 900, height: 500), side: 200)
    #expect(Set(try await CodeReader.codes(in: both)) == ["um", "dois"])
    let none = try makeScreen(with: [], size: CGSize(width: 600, height: 400), side: 200)
    #expect(try await CodeReader.codes(in: none).isEmpty)
}

@Test func smallCodeInALargeScreenIsRead() async throws {
    let screen = try makeScreen(with: ["pequeno"], size: CGSize(width: 5120, height: 2880), side: 160)
    #expect(try await CodeReader.codes(in: screen) == ["pequeno"])
}

@Test func onlyWebPagesCanBeOpened() {
    #expect(CodeReader.webPage(in: " https://example.com/a ")?.host() == "example.com")
    for code in ["texto", "javascript:alert(1)", "file:///etc/passwd", "tel:123", "https://", "WIFI:S:casa;;"] {
        #expect(CodeReader.webPage(in: code) == nil)
    }
}
