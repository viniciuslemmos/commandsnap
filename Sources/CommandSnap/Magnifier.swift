import AppKit

/// Enlarged pixels around the pointer, to start and end a selection exactly where intended.
enum Magnifier {
    /// Odd, so one pixel is at the center.
    private static let pixels = 17
    private static let size: CGFloat = 136

    /// - Parameter image: the whole display that `bounds` covers.
    static func draw(_ image: CapturedImage, at point: CGPoint, in bounds: CGRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let column = Int(((point.x - bounds.minX) * image.scale).rounded(.down))
        let row = Int(((bounds.maxY - point.y) * image.scale).rounded(.down))
        let half = pixels / 2, cell = size / CGFloat(pixels)

        // Away from the pointer, on whichever side has room.
        var origin = CGPoint(x: point.x + 24, y: point.y - 24 - size)
        if origin.x + size > bounds.maxX - 4 { origin.x = point.x - 24 - size }
        if origin.y < bounds.minY + 4 { origin.y = point.y + 24 }
        let frame = CGRect(origin: origin, size: CGSize(width: size, height: size))
        let circle = NSBezierPath(ovalIn: frame)

        context.saveGState()
        circle.addClip()
        NSColor.black.setFill()
        frame.fill()
        // Near an edge of the display, only part of the square has pixels.
        let wanted = CGRect(x: column - half, y: row - half, width: pixels, height: pixels)
        let available = wanted.intersection(CGRect(x: 0, y: 0, width: image.image.width, height: image.image.height))
        if !available.isEmpty, let part = image.image.cropping(to: available) {
            context.interpolationQuality = .none
            context.draw(part, in: CGRect(
                x: frame.minX + (available.minX - wanted.minX) * cell, y: frame.maxY - (available.maxY - wanted.minY) * cell,
                width: available.width * cell, height: available.height * cell
            ))
        }
        context.restoreGState()

        let center = CGRect(x: frame.midX - cell / 2, y: frame.midY - cell / 2, width: cell, height: cell)
        for (color, inset) in [(NSColor.black, -1.0), (.white, 0)] {
            color.setStroke()
            NSBezierPath(rect: center.insetBy(dx: inset, dy: inset)).stroke()
        }
        NSColor.white.setStroke()
        circle.lineWidth = 2
        circle.stroke()
    }
}
