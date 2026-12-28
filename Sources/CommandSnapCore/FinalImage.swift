import CoreGraphics
import Foundation

extension CaptureStore {
    /// A capture from the history with all its edits.
    @concurrent
    public nonisolated func finalImage(of capture: StoredCapture) async throws -> (image: CGImage, data: Data) {
        let image = try render(capture)
        // The original file, whenever it will do.
        if !capture.document.hasEdits { return (image, try Data(contentsOf: capture.imageURL)) }
        return (image, try ImageExport.png(from: image, scale: capture.document.metadata.scale))
    }

    /// File with the final image: the original, or a new one next to it if the capture was edited.
    public nonisolated func finalFile(of capture: StoredCapture) throws -> URL {
        guard capture.document.hasEdits else { return capture.imageURL }
        return try Self.writeEdited(
            ImageExport.png(from: render(capture), scale: capture.document.metadata.scale), for: capture
        )
    }

    /// Small version of the final image. Very long ones show only their start, which would be unreadable otherwise.
    /// - Parameter side: longest side, in pixels.
    public nonisolated func preview(of capture: StoredCapture, side: Double) -> CGImage? {
        guard var image = try? render(capture) else { return nil }
        let size = CGSize(width: min(image.width, image.height * 2), height: min(image.height, image.width * 2))
        image = image.cropping(to: CGRect(origin: .zero, size: size)) ?? image
        let factor = min(1, side / max(size.width, size.height))
        return AnnotationRenderer.resized(image, to: CGSize(
            width: max(1, (size.width * factor).rounded()), height: max(1, (size.height * factor).rounded())
        ))
    }

    private nonisolated func render(_ capture: StoredCapture) throws -> CGImage {
        let document = capture.document
        guard let original = ImageExport.load(capture.imageURL) else { throw CocoaError(.fileReadCorruptFile) }
        guard document.hasEdits else { return original }
        guard let base = AnnotationRenderer.turned(original, document.orientation) else {
            throw ImageExportError.encodingFailed
        }
        return try AnnotationRenderer.render(document, base: base, images: images(for: document, in: capture.folder))
    }
}
