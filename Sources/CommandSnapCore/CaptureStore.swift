import CoreGraphics
import Foundation

public struct StoredCapture: Sendable, Equatable {
    public let document: CaptureDocument
    public let folder: URL

    public init(document: CaptureDocument, folder: URL) {
        self.document = document
        self.folder = folder
    }

    public var imageURL: URL { folder.appendingPathComponent(document.imageFileName) }
}

/// Local history. Each capture is a folder with the original image and a `document.json`.
public actor CaptureStore {
    public nonisolated let directory: URL
    private var limit: Int
    private static let documentName = "document.json"

    public init(directory: URL, limit: Int = 100) {
        self.directory = directory
        self.limit = max(1, limit)
    }

    /// How many captures would be deleted with a new limit.
    public func excess(over newLimit: Int) throws -> Int {
        max(0, try captureFolders().count - max(1, newLimit))
    }

    /// Changes the limit and deletes the oldest captures beyond it.
    public func setLimit(_ newLimit: Int) throws {
        limit = max(1, newLimit)
        try removeOldCaptures()
    }

    public func save(_ document: CaptureDocument, imageData: Data) throws -> StoredCapture {
        let stamp = FileNaming.stamp(
            document.metadata.capturedAt, format: "yyyyMMdd-HHmmss-SSS", timeZone: .gmt
        )
        let folder = directory.appendingPathComponent("\(stamp)-\(document.id.uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let stored = StoredCapture(document: document, folder: folder)
        do {
            try imageData.write(to: stored.imageURL, options: .atomic)
            try update(document, in: folder)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        try? removeOldCaptures()
        return stored
    }

    /// Rewrites only `document.json`; the original image never changes.
    public nonisolated func update(_ document: CaptureDocument, in folder: URL) throws {
        try Self.encoder.encode(document)
            .write(to: folder.appendingPathComponent(Self.documentName), options: .atomic)
    }

    /// Writes the edited image next to the original and returns its URL.
    /// It lives in the capture's folder, so deleting the history deletes it too.
    public func saveEdited(_ imageData: Data, for capture: StoredCapture) throws -> URL {
        let folder = capture.folder.appendingPathComponent("Edited", isDirectory: true)
        if !FileManager.default.fileExists(atPath: folder.path) {
            // Fails if the capture was deleted, instead of recreating its folder.
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        }
        let url = folder.appendingPathComponent(capture.document.imageFileName)
        try imageData.write(to: url, options: .atomic)
        return url
    }

    // MARK: - Added images

    private static func images(in folder: URL) -> URL { folder.appendingPathComponent("Images", isDirectory: true) }

    /// Keeps a copy of an added image, so the capture doesn't depend on the original file. Returns its name.
    public nonisolated func addImage(_ data: Data, to folder: URL) throws -> String {
        let name = UUID().uuidString
        try addImage(data, named: name, to: folder)
        return name
    }

    nonisolated func addImage(_ data: Data, named name: String, to folder: URL) throws {
        let images = Self.images(in: folder)
        if !FileManager.default.fileExists(atPath: images.path) {
            // Fails if the capture was deleted, instead of recreating its folder.
            try FileManager.default.createDirectory(at: images, withIntermediateDirectories: false)
        }
        try data.write(to: images.appendingPathComponent(name), options: .atomic)
    }

    nonisolated func imageData(named name: String, in folder: URL) throws -> Data {
        guard UUID(uuidString: name) != nil else { throw CocoaError(.fileReadInvalidFileName) }
        return try Data(contentsOf: Self.images(in: folder).appendingPathComponent(name))
    }

    /// Added images of a document, by name. Skips the ones that can't be read.
    public nonisolated func images(for document: CaptureDocument, in folder: URL) -> [String: CGImage] {
        var result: [String: CGImage] = [:]
        for name in Set(document.annotations.compactMap(\.imageName)) {
            result[name] = (try? imageData(named: name, in: folder)).flatMap(ImageExport.decode)
        }
        return result
    }

    /// Deletes added images the document no longer uses.
    public nonisolated func removeUnusedImages(for document: CaptureDocument, in folder: URL) {
        let used = Set(document.annotations.compactMap(\.imageName))
        let images = Self.images(in: folder)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: images.path)) ?? []
        where UUID(uuidString: name) != nil && !used.contains(name) {
            try? FileManager.default.removeItem(at: images.appendingPathComponent(name))
        }
    }

    /// Current version of the document on disk, or the given capture if it can't be read.
    public nonisolated func reload(_ capture: StoredCapture) -> StoredCapture {
        Self.load(capture.folder) ?? capture
    }

    /// Captures from newest to oldest. Skips invalid folders.
    public func all() throws -> [StoredCapture] {
        try captureFolders().compactMap(Self.load)
    }

    private static func load(_ folder: URL) -> StoredCapture? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(documentName)),
              let document = try? decoder.decode(CaptureDocument.self, from: data)
        else { return nil }
        return StoredCapture(document: document, folder: folder)
    }

    public func removeAll() throws {
        for folder in try captureFolders() {
            try FileManager.default.removeItem(at: folder)
        }
    }

    private func removeOldCaptures() throws {
        for folder in try captureFolders().dropFirst(limit) {
            try FileManager.default.removeItem(at: folder)
        }
    }

    /// Only considers folders created by the app (with a `document.json`).
    private func captureFolders() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default
            .contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            .filter {
                FileManager.default.fileExists(atPath: $0.appendingPathComponent(Self.documentName).path)
            }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
