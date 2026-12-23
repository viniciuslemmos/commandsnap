import CoreGraphics

public enum Geometry {
    /// Converts between AppKit coordinates (bottom-left origin) and Core Graphics ones
    /// (top-left origin). The operation is symmetric: it works both ways.
    public static func flip(_ rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.minX,
            y: primaryScreenHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    /// Rectangle between two points, for any drag direction.
    public static func rect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// Largest size with the same proportions that fits, without enlarging.
    public static func fit(_ size: CGSize, within limit: CGSize) -> CGSize {
        let factor = min(1, limit.width / size.width, limit.height / size.height)
        return CGSize(width: size.width * factor, height: size.height * factor)
    }

    /// Resizes while keeping `point` at the same spot of the rectangle.
    public static func resize(_ rect: CGRect, to size: CGSize, around point: CGPoint) -> CGRect {
        CGRect(
            x: point.x - (point.x - rect.minX) * size.width / rect.width,
            y: point.y - (point.y - rect.minY) * size.height / rect.height,
            width: size.width, height: size.height
        )
    }

    /// Snaps to physical pixels, avoiding blurry edges on Retina displays.
    public static func alignToPixels(_ rect: CGRect, scale: CGFloat) -> CGRect {
        let minX = (rect.minX * scale).rounded() / scale
        let minY = (rect.minY * scale).rounded() / scale
        let maxX = (rect.maxX * scale).rounded() / scale
        let maxY = (rect.maxY * scale).rounded() / scale
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
