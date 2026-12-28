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
    /// The original of a recording.
    public var movieURL: URL { folder.appendingPathComponent("Recording.mov") }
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
        try Self.writeEdited(imageData, for: capture)
    }

    static func writeEdited(_ imageData: Data, for capture: StoredCapture) throws -> URL {
        let folder = capture.folder.appendingPathComponent("Edited", isDirectory: true)
        if !FileManager.default.fileExists(atPath: folder.path) {
            // Fails if the capture was deleted, instead of recreating its folder.
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        }
        let url = folder.appendingPathComponent(capture.document.imageFileName)
        try imageData.write(to: url, options: .atomic)
        return url
    }

    // MARK: - Recordings

    /// Adds a recording, moving its file to the history.
    /// - Parameter poster: its first image.
    public func save(_ document: CaptureDocument, poster: Data, movie: URL) throws -> StoredCapture {
        let stored = try save(document, imageData: poster)
        do {
            try FileManager.default.moveItem(at: movie, to: stored.movieURL)
        } catch {
            try? FileManager.default.removeItem(at: stored.folder)
            throw error
        }
        return stored
    }

    /// After trimming, which changes the first image too.
    public nonisolated func update(_ recording: StoredCapture, poster: Data) throws {
        try poster.write(to: recording.imageURL, options: .atomic)
        try update(recording.document, in: recording.folder)
    }

    /// Space the history takes up, in bytes.
    @concurrent
    public nonisolated func size() async -> Int64 {
        let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])
        var total: Int64 = 0
        while let file = files?.nextObject() as? URL {
            total += Int64((try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
        }
        return total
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
        for name in document.usedImageNames {
            result[name] = (try? imageData(named: name, in: folder)).flatMap(ImageExport.decode)
        }
        return result
    }

    /// Deletes added images the document no longer uses.
    public nonisolated func removeUnusedImages(for document: CaptureDocument, in folder: URL) {
        let used = document.usedImageNames
        let images = Self.images(in: folder)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: images.path)) ?? []
        where UUID(uuidString: name) != nil && !used.contains(name) {
            try? FileManager.default.removeItem(at: images.appendingPathComponent(name))
        }
    }

    // MARK: - Image of the last background

    /// Not a capture, so deleting the history or old captures leaves it alone.
    private nonisolated var backdropFolder: URL { directory.appendingPathComponent("Background", isDirectory: true) }

    /// Keeps the background image of a capture for the next ones, in place of any other.
    public nonisolated func keepBackdropImage(named name: String, from folder: URL) throws {
        guard UUID(uuidString: name) != nil else { throw CocoaError(.fileReadInvalidFileName) }
        let file = backdropFolder.appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        let data = try imageData(named: name, in: folder)
        removeBackdropImage()
        try FileManager.default.createDirectory(at: backdropFolder, withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }

    public nonisolated func removeBackdropImage() { try? FileManager.default.removeItem(at: backdropFolder) }

    /// Saves a new capture with a backdrop, which gets its own copy of the image.
    public func save(_ document: CaptureDocument, imageData: Data, backdrop: Backdrop?) throws -> StoredCapture {
        var document = document
        document.backdrop = backdrop
        let image = backdrop?.imageName.flatMap { name in
            UUID(uuidString: name).flatMap { _ in try? Data(contentsOf: backdropFolder.appendingPathComponent(name)) }
        }
        // Without its image, the colors are used.
        if image == nil { document.backdrop?.imageName = nil }
        let stored = try save(document, imageData: imageData)
        if let image, let name = document.backdrop?.imageName { try addImage(image, named: name, to: stored.folder) }
        return stored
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

    public func remove(_ capture: StoredCapture) throws {
        // It may have been deleted already, for being too old.
        guard FileManager.default.fileExists(atPath: capture.folder.path) else { return }
        try FileManager.default.removeItem(at: capture.folder)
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
