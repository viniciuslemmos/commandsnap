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

    /// Moves a rectangle to another area, at the same distance from the nearest edges.
    public static func move(_ rect: CGRect, from old: CGRect, to new: CGRect) -> CGRect {
        let x = rect.midX <= old.midX ? new.minX + rect.minX - old.minX : new.maxX - (old.maxX - rect.minX)
        let y = rect.midY <= old.midY ? new.minY + rect.minY - old.minY : new.maxY - (old.maxY - rect.minY)
        return CGRect(
            x: max(min(x, new.maxX - rect.width), new.minX), y: max(min(y, new.maxY - rect.height), new.minY),
            width: rect.width, height: rect.height
        )
    }

    /// Origins for `count` items stacked upwards from the bottom-left corner, skipping `obstacles`.
    /// Continues in a new column when one is full.
    public static func stack(
        _ count: Int, size: CGSize, in area: CGRect, margin: CGFloat, spacing: CGFloat, avoiding obstacles: [CGRect]
    ) -> [CGPoint] {
        var origins: [CGPoint] = []
        var next = CGPoint(x: area.minX + margin, y: area.minY + margin)
        while origins.count < count {
            let frame = CGRect(origin: next, size: size)
            if frame.maxY > area.maxY, next.y > area.minY + margin, frame.maxX + spacing + size.width <= area.maxX {
                next = CGPoint(x: next.x + size.width + spacing, y: area.minY + margin)
            } else if let obstacle = obstacles.first(where: { $0.intersects(frame) }) {
                next.y = obstacle.maxY + spacing
            } else {
                origins.append(next)
                next.y += size.height + spacing
            }
        }
        return origins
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
