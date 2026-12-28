import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import CommandSnapCore

private func makeFile(
    _ type: UTType, width: Int, height: Int, properties: [CFString: Any] = [:]
) throws -> Data {
    let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ))
    context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = try #require(context.makeImage())
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    try #require(CGImageDestinationFinalize(destination))
    return data as Data
}

private func withStore(_ body: (CaptureStore) async throws -> Void) async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try await body(CaptureStore(directory: folder))
}

@Test func openedImageGoesToTheHistory() async throws {
    try await withStore { store in
        let data = try makeFile(.jpeg, width: 1290, height: 2796)
        let stored = try await store.importImage(data, fileName: "Café da manhã.jpg")
        let metadata = stored.document.metadata
        #expect(metadata.kind == .file)
        #expect(metadata.origin == "Café da manhã.jpg")
        #expect(stored.document.imageFileName == "Café da manhã.png")
        #expect(!stored.document.hasEdits)
        let image = try #require(ImageExport.load(stored.imageURL))
        #expect(image.width == 1290 && image.height == 2796)
        #expect(metadata.region.cgRect.width * metadata.scale == 1290)
        let saved = try await store.all()
        #expect(saved.map(\.document.id) == [stored.document.id])
        #expect(saved.first?.document.metadata.fileName == "Café da manhã.jpg")
    }
}

@Test func openedImageKeepsItsFullSize() async throws {
    // Larger than what added images are reduced to.
    let (image, scale) = try ImageFile.read(makeFile(.png, width: 6000, height: 300))
    #expect(image.width == 6000 && image.height == 300)
    #expect(scale == 4)
}

@Test func hugeImageIsReduced() async throws {
    let image = try ImageFile.read(makeFile(.png, width: 1000, height: 500), maximumPixels: 125_000).image
    #expect(image.width == 500 && image.height == 250)
}

@Test func openedPhotoIsUpright() async throws {
    let data = try makeFile(.jpeg, width: 400, height: 300, properties: [kCGImagePropertyOrientation: 6])
    let image = try ImageFile.read(data).image
    #expect(image.width == 300 && image.height == 400)
}

@Test func openedImageScale() {
    #expect(ImageFile.scale(dpi: 144, longestSide: 800) == 2)
    #expect(ImageFile.scale(dpi: 72, longestSide: 800) == 1)
    #expect(ImageFile.scale(dpi: 300, longestSide: 4032) == 3)
    #expect(ImageFile.scale(dpi: nil, longestSide: 90_000) == 8)
}

@Test func otherFilesAreNotOpenedAsImages() async throws {
    try await withStore { store in
        await #expect(throws: ImageFile.ReadingError.self) {
            try await store.importImage(Data("not an image".utf8), fileName: "a.png")
        }
        let saved = try await store.all()
        #expect(saved.isEmpty)
    }
}

@Test func macOSOffersTheAppForTheSameTypes() throws {
    let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let data = try Data(contentsOf: root.appending(path: "Resources/Info.plist"))
    let info = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    let documents = try #require(info["CFBundleDocumentTypes"] as? [[String: Any]])
    let images = try #require(documents.first { $0["CFBundleTypeName"] as? String == "Image" })
    #expect(images["LSItemContentTypes"] as? [String] == ImageFile.types.map(\.identifier))
    // Never takes the place of the app the user chose for images.
    #expect(images["LSHandlerRank"] as? String == "Alternate")
}
