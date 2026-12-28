import CoreGraphics
import Foundation

/// Space around what is in a capture, when all its edges have the same color, in pixels.
public struct CaptureMargins: Sendable, Equatable {
    public var left, top, right, bottom: Double
}

/// Centers what is in a capture over its backdrop, even if it wasn't in the middle of the selected area.
///
/// The visible area moves over the capture without changing size. What it reaches beyond the edges
/// is filled with their color, never with what the user cropped out.
extension AnnotationRenderer {
    /// How different two values of a color can be, out of 255, to pass as the same.
    private static let tolerance = 8
    /// Large captures are measured on a smaller copy.
    private static let maximumArea = 4_000_000.0

    /// - Parameter base: the capture, already turned.
    /// - Returns: `nil` if the edges don't have a single color.
    public static func margins(of document: CaptureDocument, base: CGImage) -> CaptureMargins? {
        let area = document.outputArea(base: CGSize(width: base.width, height: base.height))
        guard let part = base.cropping(to: area) else { return nil }
        let factor = min(1, (maximumArea / (area.width * area.height)).squareRoot())
        let width = max(Int(area.width * factor), 1), height = max(Int(area.height * factor), 1)
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(part, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return nil }
        let pixels = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: width * height * 4)
        /// Rows go from top to bottom.
        func isEdge(_ x: Int, _ y: Int) -> Bool {
            let index = (y * width + x) * 4
            return (0..<4).allSatisfy { abs(Int(pixels[index + $0]) - Int(pixels[$0])) <= tolerance }
        }
        // Transparent corners, such as those of a window, have nothing to continue.
        guard pixels[3] == 255, isEdge(width - 1, 0), isEdge(0, height - 1), isEdge(width - 1, height - 1),
              let top = (0..<height).first(where: { y in !(0..<width).allSatisfy { isEdge($0, y) } }),
              let last = (0..<height).last(where: { y in !(0..<width).allSatisfy { isEdge($0, y) } }),
              let left = (0..<width).first(where: { x in !(top...last).allSatisfy { isEdge(x, $0) } }),
              let right = (0..<width).last(where: { x in !(top...last).allSatisfy { isEdge(x, $0) } })
        else { return nil }
        return CaptureMargins(
            left: Double(left) / factor, top: Double(top) / factor,
            right: Double(width - 1 - right) / factor, bottom: Double(height - 1 - last) / factor
        )
    }

    /// The document and the capture with its content centered, or `nil` if there is nothing to center.
    static func balanced(_ document: CaptureDocument, base: CGImage) -> (document: CaptureDocument, base: CGImage)? {
        guard document.backdrop?.isBalanced == true, let margins = margins(of: document, base: base),
              let area = document.balancedArea(margins, base: CGSize(width: base.width, height: base.height)),
              let image = balancedBase(document, base: base, area: area)
        else { return nil }
        return (document.balanced(in: area), image)
    }

    /// The capture with the visible area moved.
    /// - Parameter area: from `balancedArea`.
    public static func balancedBase(_ document: CaptureDocument, base: CGImage, area: CGRect) -> CGImage? {
        let scale = document.metadata.scale
        let visible = document.outputArea(base: CGSize(width: base.width, height: base.height))
        guard let part = base.cropping(to: visible),
              let corner = part.cropping(to: CGRect(x: 0, y: 0, width: 1, height: 1)),
              let context = makeContext(width: part.width, height: part.height, like: base)
        else { return nil }
        let size = CGSize(width: part.width, height: part.height)
        context.interpolationQuality = .none
        // The color of the edges, exactly as it is in the capture.
        context.draw(corner, in: CGRect(origin: .zero, size: size))
        context.draw(part, in: CGRect(
            origin: CGPoint(x: visible.minX - area.minX * scale, y: area.minY * scale - visible.minY), size: size
        ))
        return context.makeImage()
    }
}

extension CaptureDocument {
    /// Visible area that leaves the content in the middle, in points; `nil` if it already is.
    /// Annotations count as content, so they are never cut.
    public func balancedArea(_ margins: CaptureMargins, base: CGSize) -> CGRect? {
        let scale = metadata.scale, area = outputArea(base: base)
        let visible = CGRect(x: area.minX / scale, y: area.minY / scale, width: area.width / scale, height: area.height / scale)
        var margins = margins
        for annotation in annotations {
            // The head of an arrow is wider than its line.
            let reach = annotation.kind == .arrow ? annotation.lineWidth * 2.5 : annotation.strokeWidth / 2
            let box = annotation.bounds.insetBy(dx: -reach, dy: -reach)
            guard box.intersects(visible) else { continue }
            margins.left = min(margins.left, max(0, box.minX * scale - area.minX))
            margins.top = min(margins.top, max(0, box.minY * scale - area.minY))
            margins.right = min(margins.right, max(0, area.maxX - box.maxX * scale))
            margins.bottom = min(margins.bottom, max(0, area.maxY - box.maxY * scale))
        }
        // In whole pixels, so it stays sharp.
        let dx = ((margins.left - margins.right) / 2).rounded(), dy = ((margins.top - margins.bottom) / 2).rounded()
        guard dx != 0 || dy != 0 else { return nil }
        let moved = area.offsetBy(dx: dx, dy: dy)
        return CGRect(x: moved.minX / scale, y: moved.minY / scale, width: moved.width / scale, height: moved.height / scale)
    }

    /// The same document over `balancedBase`.
    public func balanced(in area: CGRect) -> CaptureDocument {
        var document = self
        document.crop = nil
        document.backdrop?.isBalanced = nil
        for index in document.annotations.indices {
            document.annotations[index].translate(by: CGSize(width: -area.minX, height: -area.minY))
        }
        return document
    }
}
