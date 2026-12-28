import CoreGraphics

public enum Geometry {
    /// Size of a movie in pixels: even, as H.264 requires, and within what video chips can encode.
    /// - Parameter limit: the longest and the shortest side.
    public static func movieSize(_ size: CGSize, limit: CGSize = CGSize(width: 4096, height: 2304)) -> CGSize {
        let bounds = size.width >= size.height ? limit : CGSize(width: limit.height, height: limit.width)
        let scale = min(bounds.width / size.width, bounds.height / size.height, 1)
        func even(_ value: CGFloat) -> CGFloat { max((value * scale / 2).rounded(.down) * 2, 2) }
        return CGSize(width: even(size.width), height: even(size.height))
    }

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

    /// The same as below, at the bottom-right corner when `trailing`.
    public static func column(
        _ size: CGSize, in area: CGRect, margin: CGFloat, spacing: CGFloat, avoiding obstacles: [CGRect], trailing: Bool
    ) -> CGRect {
        guard trailing else { return column(size, in: area, margin: margin, spacing: spacing, avoiding: obstacles) }
        func mirrored(_ rect: CGRect) -> CGRect {
            CGRect(x: area.minX + area.maxX - rect.maxX, y: rect.minY, width: rect.width, height: rect.height)
        }
        return mirrored(column(size, in: area, margin: margin, spacing: spacing, avoiding: obstacles.map(mirrored)))
    }

    /// Place for a column of the given size at the bottom-left corner, above or below any `obstacles`.
    /// Shorter than requested when there isn't enough room; moves to the right when most of the height is taken.
    public static func column(
        _ size: CGSize, in area: CGRect, margin: CGFloat, spacing: CGFloat, avoiding obstacles: [CGRect]
    ) -> CGRect {
        let bounds = area.insetBy(dx: margin, dy: margin)
        let height = min(size.height, bounds.height)
        func frame(x: CGFloat, y: CGFloat, height: CGFloat) -> CGRect {
            CGRect(x: x, y: y, width: size.width, height: height)
        }
        var x = bounds.minX
        repeat {
            let strip = frame(x: x, y: bounds.minY, height: bounds.height)
            var tallest = frame(x: x, y: bounds.minY, height: 0), y = bounds.minY
            for obstacle in obstacles.filter(strip.intersects).sorted(by: { $0.minY < $1.minY }) {
                let free = obstacle.minY - spacing - y
                if free >= height { return frame(x: x, y: y, height: height) }
                if free > tallest.height { tallest = frame(x: x, y: y, height: free) }
                y = max(y, obstacle.maxY + spacing)
            }
            let free = bounds.maxY - y
            if free >= height { return frame(x: x, y: y, height: height) }
            if free > tallest.height { tallest = frame(x: x, y: y, height: free) }
            if tallest.height >= bounds.height / 2 { return tallest }
            x += size.width + spacing
        } while x + size.width <= bounds.maxX
        // No room anywhere: better to cover something than to disappear.
        return frame(x: bounds.minX, y: bounds.minY, height: height)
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
