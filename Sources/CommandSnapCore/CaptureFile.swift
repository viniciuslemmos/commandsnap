import CoreGraphics
import Foundation

/// A capture in a single file that can be opened and edited on another Mac.
/// It includes the original image, even the parts that are cropped or blurred.
public struct CaptureFile: Codable, Sendable {
    public static let fileExtension = "commandsnap"
    public static let typeIdentifier = "app.commandsnap.capture"
    private static let currentVersion = 1

    public enum ReadingError: Error {
        case damaged, newerVersion
    }

    private var version = Self.currentVersion
    /// As in the history, which also rules out numbers a property list accepts and JSON doesn't.
    private var document: Data
    private var image: Data
    /// Added images, by name.
    private var images: [String: Data]

    init(document: CaptureDocument, image: Data, images: [String: Data]) throws {
        self.document = try CaptureStore.encoder.encode(document)
        self.image = image
        self.images = images
    }

    func encoded() throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(self)
    }

    /// The file may come from anyone, so nothing in it is trusted.
    static func read(_ data: Data) throws -> (document: CaptureDocument, image: Data, images: [String: Data]) {
        struct Version: Decodable { var version: Int }
        let decoder = PropertyListDecoder()
        guard let version = try? decoder.decode(Version.self, from: data).version else { throw ReadingError.damaged }
        guard version <= currentVersion else { throw ReadingError.newerVersion }
        guard let file = try? decoder.decode(CaptureFile.self, from: data),
              let document = try? CaptureStore.decoder.decode(CaptureDocument.self, from: file.document),
              document.metadata.scale > 0, document.metadata.scale <= 8,
              ImageExport.decode(file.image) != nil
        else { throw ReadingError.damaged }
        guard document.formatVersion <= CaptureDocument.currentFormatVersion else { throw ReadingError.newerVersion }
        let used = Set(document.annotations.compactMap(\.imageName))
        // Names become file names.
        let images = file.images.filter { UUID(uuidString: $0.key) != nil && used.contains($0.key) }
        return (document, file.image, images)
    }
}

extension CaptureStore {
    /// The capture as a single file. The document may have changes not in the history yet.
    public nonisolated func file(for document: CaptureDocument, in folder: URL) throws -> Data {
        let capture = StoredCapture(document: document, folder: folder)
        var images: [String: Data] = [:]
        for name in Set(document.annotations.compactMap(\.imageName)) {
            images[name] = try? imageData(named: name, in: folder)
        }
        return try CaptureFile(document: document, image: Data(contentsOf: capture.imageURL), images: images).encoded()
    }

    /// Adds the capture in a file to the history, as a new one.
    public func importFile(_ data: Data, date: Date = Date()) throws -> StoredCapture {
        let content = try CaptureFile.read(data)
        var document = content.document
        // The same file can be opened more than once, and its date must not send it to the end of the history.
        document.id = UUID()
        document.imageFileName = FileNaming.fileName(for: date)
        document.metadata.capturedAt = date
        let stored = try save(document, imageData: content.image)
        for (name, image) in content.images { try addImage(image, named: name, to: stored.folder) }
        return stored
    }
}
