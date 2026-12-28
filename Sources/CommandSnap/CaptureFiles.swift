import AppKit
import CommandSnapCore
import UniformTypeIdentifiers

extension UTType {
    static let commandSnapCapture = UTType(exportedAs: CaptureFile.typeIdentifier)
}

/// Opens images and captures saved as editable files, and writes the latter.
enum CaptureFiles {
    static func choose() -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ImageFile.types + [.commandSnapCapture]
        panel.allowsMultipleSelection = true
        NSApp.activate()
        return panel.runModal() == .OK ? panel.urls : []
    }

    static func open(_ url: URL, in store: CaptureStore) async throws -> StoredCapture {
        let data = try await read(url)
        guard isImage(url) else { return try await store.importFile(data) }
        return try await store.importImage(data, fileName: url.lastPathComponent)
    }

    private static func isImage(_ url: URL) -> Bool {
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType ?? UTType(filenameExtension: url.pathExtension)
        return type?.conforms(to: .image) ?? false
    }

    static func message(for error: Error) -> String {
        if error is ImageFile.ReadingError {
            return String(localized: "The file is damaged or isn’t an image CommandSnap can open.")
        }
        return switch error as? CaptureFile.ReadingError {
        case .damaged: String(localized: "The file is damaged or isn’t a CommandSnap capture.")
        case .newerVersion: String(localized: "The file was created by a newer version of CommandSnap.")
        case nil: error.localizedDescription
        }
    }

    @concurrent
    private static func read(_ url: URL) async throws -> Data { try Data(contentsOf: url) }

    @concurrent
    static func write(_ document: CaptureDocument, folder: URL, store: CaptureStore, to url: URL) async throws {
        try store.file(for: document, in: folder).write(to: url, options: .atomic)
    }
}

extension EditorModel {
    /// Asks where to save the capture with everything that can still be edited.
    func saveEditableFile(for window: NSWindow?) {
        commitPendingText?()
        if tool == .crop { finishCrop() }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commandSnapCapture]
        panel.nameFieldStringValue = (document.imageFileName as NSString).deletingPathExtension
        panel.message = String(localized: """
            This file keeps the original image, including what you blurred or cropped. \
            To share it without those parts, save an image instead.
            """)
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            if response == .OK, let url = panel.url { self?.writeEditableFile(to: url) }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: finish) } else { panel.begin(completionHandler: finish) }
    }
}
