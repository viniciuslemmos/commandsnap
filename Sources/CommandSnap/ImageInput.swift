import AppKit
import UniformTypeIdentifiers

/// An image pasted, dropped or chosen by the user, not read yet.
enum ImageInput: Sendable {
    case file(URL)
    case data(Data)

    static let pasteboardTypes = [NSPasteboard.PasteboardType.fileURL] + imageTypes

    /// Formats that keep transparency and quality come first.
    private static let imageTypes = [UTType.png, .heic, .jpeg, .webP, .gif, .tiff, .pdf]
        .map { NSPasteboard.PasteboardType($0.identifier) }

    private static let fileOptions: [NSPasteboard.ReadingOptionKey: Any] = [
        .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier],
    ]

    static func isAvailable(in pasteboard: NSPasteboard) -> Bool {
        pasteboard.canReadObject(forClasses: [NSURL.self], options: fileOptions)
            || !hasFiles(pasteboard) && pasteboard.availableType(from: imageTypes) != nil
    }

    static func read(from pasteboard: NSPasteboard) -> [ImageInput] {
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: fileOptions) as? [URL] ?? []
        if !files.isEmpty { return files.map(ImageInput.file) }
        // Other files come with a picture of their icon, which nobody wants to add.
        guard !hasFiles(pasteboard), let type = pasteboard.availableType(from: imageTypes),
              let data = pasteboard.data(forType: type)
        else { return [] }
        return [.data(data)]
    }

    private static func hasFiles(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.availableType(from: [.fileURL]) != nil
    }

    nonisolated func load() throws -> Data {
        switch self {
        case .file(let url): try Data(contentsOf: url)
        case .data(let data): data
        }
    }
}

extension EditorModel {
    /// Asks which images to add.
    func chooseImages(for window: NSWindow?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Add")
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            if response == .OK { self?.addImages(panel.urls.map(ImageInput.file)) }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: finish) } else { panel.begin(completionHandler: finish) }
    }
}
