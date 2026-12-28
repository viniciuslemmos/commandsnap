import CoreGraphics

/// Proportions a selection can be locked to.
public enum AspectRatio: String, Codable, Sendable, CaseIterable {
    case free
    case square = "1:1", classic = "4:3", photo = "3:2", wide = "16:9", portrait = "4:5", story = "9:16"

    /// Width divided by height.
    public var value: CGFloat? {
        switch self {
        case .free: nil
        case .square: 1
        case .classic: 4 / 3
        case .photo: 3 / 2
        case .wide: 16 / 9
        case .portrait: 4 / 5
        case .story: 9 / 16
        }
    }
}

/// Side or corner of a selection. 1 is the maximum edge of an axis, -1 the minimum and 0 neither.
public struct SelectionHandle: Sendable, Hashable {
    public let x, y: Int

    public init(x: Int, y: Int) {
        self.x = x
        self.y = y
    }

    public static let all = [-1, 0, 1].flatMap { x in [-1, 0, 1].map { SelectionHandle(x: x, y: $0) } }
        .filter { $0.x != 0 || $0.y != 0 }

    public func position(in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX + rect.width / 2 * CGFloat(x), y: rect.midY + rect.height / 2 * CGFloat(y))
    }
}

/// Works in any coordinate system.
extension Geometry {
    /// Drags a handle of a selection to a point, keeping it inside `bounds` and, if locked, its proportions.
    public static func resize(
        _ rect: CGRect, handle: SelectionHandle, to point: CGPoint, ratio: CGFloat?, in bounds: CGRect
    ) -> CGRect {
        let point = CGPoint(
            x: min(max(point.x, bounds.minX), bounds.maxX), y: min(max(point.y, bounds.minY), bounds.maxY)
        )
        let anchor = SelectionHandle(x: -handle.x, y: -handle.y).position(in: rect)
        guard let ratio else {
            let x = handle.x == 0 ? (rect.minX, rect.maxX) : (anchor.x, point.x)
            let y = handle.y == 0 ? (rect.minY, rect.maxY) : (anchor.y, point.y)
            return Geometry.rect(from: CGPoint(x: x.0, y: y.0), to: CGPoint(x: x.1, y: y.1))
        }
        /// Room from the anchor towards the point, or to both sides when the handle doesn't move this axis.
        func room(_ handle: Int, _ anchor: CGFloat, _ point: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            if handle == 0 { return 2 * min(anchor - low, high - anchor) }
            return point < anchor ? anchor - low : high - anchor
        }
        let dx = point.x - anchor.x, dy = point.y - anchor.y
        let wanted = max(handle.x == 0 ? 0 : abs(dx), handle.y == 0 ? 0 : abs(dy) * ratio)
        let width = min(
            wanted, room(handle.x, anchor.x, point.x, bounds.minX, bounds.maxX),
            room(handle.y, anchor.y, point.y, bounds.minY, bounds.maxY) * ratio
        )
        let height = width / ratio
        return CGRect(
            x: handle.x == 0 ? anchor.x - width / 2 : dx < 0 ? anchor.x - width : anchor.x,
            y: handle.y == 0 ? anchor.y - height / 2 : dy < 0 ? anchor.y - height : anchor.y,
            width: width, height: height
        )
    }

    /// Pulls a point to the edges of `bounds` it is close to.
    public static func snap(_ point: CGPoint, to bounds: CGRect, within distance: CGFloat) -> CGPoint {
        CGPoint(
            x: nearest(to: point.x, among: [bounds.minX, bounds.maxX], within: distance),
            y: nearest(to: point.y, among: [bounds.minY, bounds.maxY], within: distance)
        )
    }

    /// Pulls a rectangle being moved to the edges and the center of `bounds`.
    public static func snap(_ rect: CGRect, to bounds: CGRect, within distance: CGFloat) -> CGRect {
        CGRect(
            x: nearest(
                to: rect.minX, among: [bounds.minX, bounds.maxX - rect.width, bounds.midX - rect.width / 2], within: distance
            ),
            y: nearest(
                to: rect.minY, among: [bounds.minY, bounds.maxY - rect.height, bounds.midY - rect.height / 2], within: distance
            ),
            width: rect.width, height: rect.height
        )
    }

    private static func nearest(to value: CGFloat, among targets: [CGFloat], within distance: CGFloat) -> CGFloat {
        targets.filter { abs($0 - value) <= distance }.min { abs($0 - value) < abs($1 - value) } ?? value
    }

    /// Changes the size around the center, moving the rectangle only if needed to stay inside `bounds`.
    public static func resize(_ rect: CGRect, to size: CGSize, in bounds: CGRect) -> CGRect {
        let width = min(size.width, bounds.width), height = min(size.height, bounds.height)
        return keep(
            CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height), in: bounds
        )
    }

    /// Moves a rectangle the least possible to fit inside `bounds`.
    public static func keep(_ rect: CGRect, in bounds: CGRect) -> CGRect {
        CGRect(
            x: max(min(rect.minX, bounds.maxX - rect.width), bounds.minX),
            y: max(min(rect.minY, bounds.maxY - rect.height), bounds.minY),
            width: rect.width, height: rect.height
        )
    }

    /// Fits a rectangle being dragged in the screen the pointer is on, which may be smaller than the one it came from.
    /// - Parameter point: where it is held, which stays under the pointer.
    public static func carry(_ rect: CGRect, heldAt point: CGPoint, into bounds: CGRect) -> CGRect {
        keep(resize(rect, to: fit(rect.size, within: bounds.size), around: point), in: bounds)
    }

    /// Largest rectangle with these proportions that fits in the current one, around its center.
    public static func fit(_ rect: CGRect, ratio: CGFloat) -> CGRect {
        let width = min(rect.width, rect.height * ratio)
        let height = width / ratio
        return CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
    }
}
