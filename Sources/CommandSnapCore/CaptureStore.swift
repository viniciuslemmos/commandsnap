import Foundation

public struct StoredCapture: Sendable, Equatable {
    public let document: CaptureDocument
    public let folder: URL

    public var imageURL: URL { folder.appendingPathComponent(document.imageFileName) }
}

/// Histórico local. Cada captura é uma pasta com a imagem original e um `document.json`.
public actor CaptureStore {
    public nonisolated let directory: URL
    private let limit: Int
    private static let documentName = "document.json"

    public init(directory: URL, limit: Int = 100) {
        self.directory = directory
        self.limit = max(1, limit)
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

    /// Regrava só o `document.json`; a imagem original nunca muda.
    public nonisolated func update(_ document: CaptureDocument, in folder: URL) throws {
        try Self.encoder.encode(document)
            .write(to: folder.appendingPathComponent(Self.documentName), options: .atomic)
    }

    /// Versão atual do documento em disco, ou a própria captura se não puder ser lida.
    public nonisolated func reload(_ capture: StoredCapture) -> StoredCapture {
        Self.load(capture.folder) ?? capture
    }

    /// Capturas da mais recente para a mais antiga. Ignora pastas inválidas.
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

    /// Só considera pastas criadas pelo app (com `document.json`).
    private func captureFolders() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default
            .contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            .filter {
                FileManager.default.fileExists(atPath: $0.appendingPathComponent(Self.documentName).path)
            }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
