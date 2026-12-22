import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import CommandSnapCore

private func makeDocument(at seconds: TimeInterval = 0, annotations: [Annotation] = []) -> CaptureDocument {
    CaptureDocument(
        imageFileName: "print.png",
        metadata: CaptureMetadata(
            kind: .window,
            capturedAt: Date(timeIntervalSince1970: 1_700_000_000 + seconds),
            region: Rect(CGRect(x: 10, y: 20, width: 300, height: 200)),
            scale: 2,
            source: CaptureSource(appName: "Safari", bundleIdentifier: "com.apple.Safari", windowTitle: "Home")
        ),
        annotations: annotations
    )
}

private func withTemporaryDirectory(_ body: (URL) async throws -> Void) async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("CommandSnapTests-\(UUID())")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: url) }
    try await body(url)
}

@Test func flipConvertsBothWays() {
    let cocoa = CGRect(x: 100, y: 50, width: 200, height: 100)
    let cg = Geometry.flip(cocoa, primaryScreenHeight: 1000)
    #expect(cg == CGRect(x: 100, y: 850, width: 200, height: 100))
    #expect(Geometry.flip(cg, primaryScreenHeight: 1000) == cocoa)
}

@Test func flipHandlesScreenAbovePrimary() {
    let cocoa = CGRect(x: 0, y: 1000, width: 500, height: 400)
    #expect(Geometry.flip(cocoa, primaryScreenHeight: 1000).minY == -400)
}

@Test func rectWorksInAnyDragDirection() {
    let expected = CGRect(x: 10, y: 20, width: 30, height: 40)
    #expect(Geometry.rect(from: CGPoint(x: 40, y: 60), to: CGPoint(x: 10, y: 20)) == expected)
    #expect(Geometry.rect(from: CGPoint(x: 10, y: 60), to: CGPoint(x: 40, y: 20)) == expected)
}

@Test func alignSnapsToPhysicalPixels() {
    let aligned = Geometry.alignToPixels(CGRect(x: 10.3, y: 10.1, width: 50.4, height: 50.2), scale: 2)
    #expect(aligned == CGRect(x: 10.5, y: 10, width: 50, height: 50.5))
}

@Test func storeRoundTripsDocumentAndAnnotations() async throws {
    try await withTemporaryDirectory { directory in
        let arrow = Annotation(kind: .arrow, start: Point(x: 1, y: 2), end: Point(x: 3, y: 4), text: "Click here")
        let document = makeDocument(annotations: [arrow])
        let store = CaptureStore(directory: directory)
        let saved = try await store.save(document, imageData: Data([1, 2, 3]))

        #expect(try Data(contentsOf: saved.imageURL) == Data([1, 2, 3]))
        #expect(try await store.all().map(\.document) == [document])
    }
}

@Test func storeKeepsOnlyMostRecent() async throws {
    try await withTemporaryDirectory { directory in
        let store = CaptureStore(directory: directory, limit: 2)
        let documents = (0..<4).map { makeDocument(at: Double($0)) }
        for document in documents { _ = try await store.save(document, imageData: Data()) }
        #expect(try await store.all().map(\.document.id) == [documents[3].id, documents[2].id])
    }
}

@Test func removeAllPreservesForeignFiles() async throws {
    try await withTemporaryDirectory { directory in
        let foreign = directory.appendingPathComponent("other-folder")
        try FileManager.default.createDirectory(at: foreign, withIntermediateDirectories: true)
        let store = CaptureStore(directory: directory)
        _ = try await store.save(makeDocument(), imageData: Data())
        try await store.removeAll()
        #expect(try await store.all().isEmpty)
        #expect(FileManager.default.fileExists(atPath: foreign.path))
    }
}

@Test func fileNamesNeverOverwrite() async throws {
    try await withTemporaryDirectory { directory in
        let name = FileNaming.fileName(for: Date(timeIntervalSince1970: 0), timeZone: .gmt)
        #expect(name == "CommandSnap 1970-01-01 00.00.00.png")
        try Data().write(to: directory.appendingPathComponent(name))
        let next = FileNaming.availableURL(for: name, in: directory)
        #expect(next.lastPathComponent == "CommandSnap 1970-01-01 00.00.00 (2).png")
    }
}

@Test func pngKeepsPixelsAndRetinaDPI() throws {
    let context = try #require(CGContext(
        data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    let data = try ImageExport.png(from: try #require(context.makeImage()), scale: 2)
    let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    #expect(properties[kCGImagePropertyPixelWidth] as? Int == 40)
    #expect(properties[kCGImagePropertyPixelHeight] as? Int == 20)
    let dpi = try #require(properties[kCGImagePropertyDPIWidth] as? Double)
    #expect(abs(dpi - 144) < 0.1)
}

@Test func loweringTheLimitDeletesTheOldest() async throws {
    try await withTemporaryDirectory { directory in
        let store = CaptureStore(directory: directory, limit: 10)
        let documents = (0..<5).map { makeDocument(at: Double($0)) }
        for document in documents { _ = try await store.save(document, imageData: Data()) }
        #expect(try await store.excess(over: 2) == 3)
        #expect(try await store.excess(over: 50) == 0)
        #expect(try await store.all().count == 5)
        try await store.setLimit(2)
        #expect(try await store.all().map(\.document.id) == [documents[4].id, documents[3].id])
    }
}

@Test func shortcutsNeedAModifierUnlessFunctionKeys() {
    #expect(!Shortcut(keyCode: 0, modifiers: []).isSafe(isFunctionKey: false))
    #expect(!Shortcut(keyCode: 0, modifiers: .shift).isSafe(isFunctionKey: false))
    #expect(Shortcut(keyCode: 0, modifiers: [.shift, .option]).isSafe(isFunctionKey: false))
    #expect(Shortcut(keyCode: 96, modifiers: []).isSafe(isFunctionKey: true))
    #expect(Shortcut.Modifiers([.command, .shift, .control, .option]).symbols == "⌃⌥⇧⌘")
}
