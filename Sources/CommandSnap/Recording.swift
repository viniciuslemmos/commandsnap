import AppKit
import AVFoundation
import CommandSnapCore

/// A finished recording. The user's copy is saved right away, and the original stays in the history,
/// so the start and the end can be cut again.
final class Recording {
    /// Still being recorded. What is found here when the app opens is from a recording that was interrupted.
    static let inProgress = URL.applicationSupportDirectory
        .appending(path: "CommandSnap/Recordings", directoryHint: .isDirectory)

    private(set) var capture: StoredCapture
    /// The one the user sees in the Finder.
    private(set) var file: URL
    private(set) var poster: CGImage
    private var info: RecordingInfo
    private let store: CaptureStore

    var id: UUID { capture.document.id }
    var date: Date { capture.document.metadata.capturedAt }
    /// App or window it came from.
    var origin: String? { capture.document.metadata.origin }
    var original: URL { capture.movieURL }
    var format: RecordingFormat { info.format }
    /// What was kept, in seconds; `nil` for everything.
    var range: ClosedRange<Double>? { info.range }
    var duration: Double { info.duration }

    private init(capture: StoredCapture, info: RecordingInfo, poster: CGImage, store: CaptureStore) {
        self.capture = capture
        self.info = info
        self.poster = poster
        self.store = store
        file = info.file
    }

    /// One from the history.
    convenience init?(_ capture: StoredCapture, store: CaptureStore) {
        guard let info = capture.document.recording, let poster = ImageExport.load(capture.imageURL) else { return nil }
        self.init(capture: capture, info: info, poster: poster, store: store)
    }

    /// Saves what was recorded to the user's folder and to the history.
    static func save(
        _ recorded: URL, date: Date, source: CaptureSource?, as format: RecordingFormat, store: CaptureStore
    ) async throws -> Recording {
        let exported = temporaryFile(for: format)
        try await MovieExporter.export(recorded, to: exported, as: format)
        try FileManager.default.createDirectory(at: AppFolders.saved, withIntermediateDirectories: true)
        let name = FileNaming.fileName(for: date)
        let file = FileNaming.availableURL(for: format.fileName(for: name), in: AppFolders.saved)
        try FileManager.default.moveItem(at: exported, to: file)
        let (poster, duration) = try await preview(of: recorded, at: 0)
        let info = RecordingInfo(format: format, duration: duration, file: file)
        var document = CaptureDocument(imageFileName: name, metadata: CaptureMetadata(
            kind: .recording, capturedAt: date,
            region: Rect(CGRect(x: 0, y: 0, width: poster.width, height: poster.height)), scale: 1, source: source
        ))
        document.recording = info
        let capture = try await store.save(document, poster: ImageExport.png(from: poster, scale: 1), movie: recorded)
        return Recording(capture: capture, info: info, poster: poster, store: store)
    }

    /// Updates the user's copy, always from the original.
    func trim(to newRange: ClosedRange<Double>) async throws {
        let whole = try await AVURLAsset(url: original).load(.duration).seconds
        let keepsAll = newRange.lowerBound < 0.05 && newRange.upperBound > whole - 0.05
        let range = keepsAll ? nil : newRange
        try await export(range)
        poster = try await Self.preview(of: original, at: range?.lowerBound ?? 0).poster
        info.range = range
        info.duration = range.map { $0.upperBound - $0.lowerBound } ?? whole
        try update()
    }

    /// The user's copy, made again if they deleted it.
    func existingFile() async throws -> URL {
        if !FileManager.default.fileExists(atPath: file.path) {
            try await export(range)
            try update()
        }
        return file
    }

    private func export(_ range: ClosedRange<Double>?) async throws {
        let exported = Self.temporaryFile(for: format)
        try await MovieExporter.export(original, to: exported, as: format, range: range)
        if FileManager.default.fileExists(atPath: file.path) {
            _ = try FileManager.default.replaceItemAt(file, withItemAt: exported)
        } else {
            try FileManager.default.createDirectory(at: AppFolders.saved, withIntermediateDirectories: true)
            file = FileNaming.availableURL(for: file.lastPathComponent, in: AppFolders.saved)
            try FileManager.default.moveItem(at: exported, to: file)
        }
    }

    private func update() throws {
        info.file = file
        var document = capture.document
        document.recording = info
        capture = StoredCapture(document: document, folder: capture.folder)
        try store.update(capture, poster: ImageExport.png(from: poster, scale: 1))
    }

    private static func temporaryFile(for format: RecordingFormat) -> URL {
        FileManager.default.temporaryDirectory.appending(path: "\(UUID()).\(format.rawValue)")
    }

    private static func preview(of movie: URL, at time: Double) async throws -> (poster: CGImage, duration: Double) {
        let asset = AVURLAsset(url: movie), generator = AVAssetImageGenerator(asset: asset)
        // Enough for the largest thumbnail.
        generator.maximumSize = CGSize(width: 1000, height: 1000)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let poster = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
        return (poster, try await asset.load(.duration).seconds)
    }

    // MARK: - Interrupted recordings

    static func newFile() throws -> URL {
        try FileManager.default.createDirectory(at: inProgress, withIntermediateDirectories: true)
        return inProgress.appending(path: "\(UUID()).mov")
    }

    /// Recordings left behind if the app quit unexpectedly, and when each one started.
    static func interrupted() -> [(file: URL, date: Date)] {
        let files = try? FileManager.default.contentsOfDirectory(
            at: inProgress, includingPropertiesForKeys: [.creationDateKey]
        )
        return (files ?? []).filter { $0.pathExtension == "mov" }.map {
            ($0, (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date())
        }
    }
}
