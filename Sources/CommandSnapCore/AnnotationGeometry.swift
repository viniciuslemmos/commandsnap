import CoreGraphics
import Foundation

extension Annotation {
    /// Resize handles: the four corners of rectangular shapes, or the two ends of lines.
    /// Curved arrows also have one in the middle, to bend them.
    public enum Handle: Sendable {
        case start, end, startXEndY, endXStartY, bend
    }

    public var handles: [Handle] {
        switch kind {
        case .arrow where arrowStyle == .curved: [.start, .end, .bend]
        case .arrow, .line: [.start, .end]
        case .rectangle, .ellipse, .blur, .image, .spotlight: [.start, .end, .startXEndY, .endXStartY]
        case .text, .step, .pencil, .highlighter: []
        }
    }

    public func position(of handle: Handle) -> CGPoint {
        switch handle {
        case .start: start.cgPoint
        case .end: end.cgPoint
        case .startXEndY: CGPoint(x: start.x, y: end.y)
        case .endXStartY: CGPoint(x: end.x, y: start.y)
        case .bend: curvePoint(at: 0.5)
        }
    }

    public mutating func move(_ handle: Handle, to point: CGPoint) {
        let point = kind == .image ? proportional(point, for: handle) : point
        switch handle {
        case .start: start = Point(point)
        case .end: end = Point(point)
        case .startXEndY: start.x = point.x; end.y = point.y
        case .endXStartY: end.x = point.x; start.y = point.y
        case .bend:
            let dx = end.x - start.x, dy = end.y - start.y
            let lengthSquared = dx * dx + dy * dy
            guard lengthSquared > 0 else { return }
            let mx = point.x - (start.x + end.x) / 2, my = point.y - (start.y + end.y) / 2
            bend = min(max((mx * -dy + my * dx) / lengthSquared, -1.5), 1.5)
        }
    }

    /// Closest point that keeps the proportions, measured from the opposite corner.
    private func proportional(_ point: CGPoint, for handle: Handle) -> CGPoint {
        let corner = position(of: handle)
        let anchor = CGPoint(x: start.x + end.x - corner.x, y: start.y + end.y - corner.y)
        guard rect.width > 0, rect.height > 0 else { return point }
        let dx = point.x - anchor.x, dy = point.y - anchor.y
        let smallest = 8 / min(rect.width, rect.height)
        let factor = max(abs(dx) / rect.width, abs(dy) / rect.height, smallest)
        return CGPoint(
            x: anchor.x + (dx < 0 ? -factor : factor) * rect.width,
            y: anchor.y + (dy < 0 ? -factor : factor) * rect.height
        )
    }

    public static let defaultBend = 0.2

    /// Control point of the quadratic curve. It sits twice as far as the point the curve goes through.
    var curveControl: CGPoint {
        let offset = arrowStyle == .curved ? 2 * (bend ?? Self.defaultBend) : 0
        return CGPoint(
            x: (start.x + end.x) / 2 - (end.y - start.y) * offset,
            y: (start.y + end.y) / 2 + (end.x - start.x) * offset
        )
    }

    func curvePoint(at t: Double) -> CGPoint {
        let c = curveControl, u = 1 - t
        return CGPoint(
            x: u * u * start.x + 2 * u * t * c.x + t * t * end.x,
            y: u * u * start.y + 2 * u * t * c.y + t * t * end.y
        )
    }

    public mutating func translate(by offset: CGSize) {
        start = Point(x: start.x + offset.width, y: start.y + offset.height)
        end = Point(x: end.x + offset.width, y: end.y + offset.height)
        points = points?.map { Point(x: $0.x + offset.width, y: $0.y + offset.height) }
    }

    public var isFreehand: Bool { kind == .pencil || kind == .highlighter }

    /// Adds a point to a freehand drawing, unless it is too close to the last one.
    public mutating func extend(to point: CGPoint, spacing: Double) {
        let points = points ?? [start]
        guard let last = points.last, hypot(point.x - last.x, point.y - last.y) >= spacing else { return }
        self.points = points + [Point(point)]
        end = Point(point)
    }

    /// Makes a freehand drawing a straight line.
    public mutating func straighten(to point: CGPoint) {
        points = [start, Point(point)]
        end = Point(point)
    }

    /// Thickness on the image: a highlighter has to cover a line of text.
    public var strokeWidth: Double { kind == .highlighter ? lineWidth * 3 + 5 : lineWidth }

    /// Makes a highlighter that starts over a line of text as tall as the line, and centered on it.
    public mutating func fit(toLine line: CGRect) {
        // The box barely touches the letters; the slider goes from 1 to 30.
        lineWidth = min(max((line.height * 1.15 - 5) / 3, 1), 30)
        start.y = line.midY
        end = start
    }

    /// Line of text under a point, if any.
    public static func line(at point: CGPoint, in lines: [CGRect], tolerance: Double) -> CGRect? {
        lines.filter { $0.insetBy(dx: -max(tolerance, $0.height), dy: -tolerance).contains(point) }
            .min { abs($0.midY - point.y) < abs($1.midY - point.y) }
    }

    /// Freehand drawing, with its corners smoothed out.
    var path: CGPath {
        let path = CGMutablePath(), points = (points ?? [start, end]).map(\.cgPoint)
        guard let first = points.first else { return path }
        path.move(to: first)
        for (point, next) in zip(points.dropFirst(), points.dropFirst(2)) {
            path.addQuadCurve(to: CGPoint(x: (point.x + next.x) / 2, y: (point.y + next.y) / 2), control: point)
        }
        path.addLine(to: points.last ?? first)
        return path
    }

    /// Even the weakest blur uses blocks larger than the letters of regular text, so it can't be made out or recovered.
    private static let blurBlocks = 12.0...60.0

    /// Side of the blocks that make up the blur, in points.
    var blurBlock: Double {
        let range = Self.blurBlocks
        guard let blurIntensity else { return min(max(min(rect.width, rect.height) / 2, range.lowerBound), 40) }
        return range.lowerBound + min(max(blurIntensity, 0), 1) * (range.upperBound - range.lowerBound)
    }

    /// Intensity in use, even if it adapts to the area.
    public var effectiveBlurIntensity: Double {
        (blurBlock - Self.blurBlocks.lowerBound) / (Self.blurBlocks.upperBound - Self.blurBlocks.lowerBound)
    }

    /// Rectangle between `start` and `end`.
    public var rect: CGRect { Geometry.rect(from: start.cgPoint, to: end.cgPoint) }

    public var fontSize: Double { lineWidth * 4 + 4 }
    /// Room between the text and the edges of its box.
    public var textPadding: CGSize {
        guard textStyle == .filled || textStyle == .card else { return .zero }
        return CGSize(width: (fontSize * 0.45).rounded(), height: (fontSize * 0.2).rounded())
    }
    public var textCornerRadius: Double { fontSize * 0.28 }
    public var stepRadius: Double { lineWidth * 2 + 6 }
    /// Grows with the thickness, so thick frames still look rounded on the inside.
    var cornerRadius: Double {
        guard cornerStyle == .rounded else { return 0 }
        let side = min(rect.width, rect.height)
        return kind == .image ? side * 0.08 : min(lineWidth * 2 + 8, side / 2)
    }

    /// Area covered in the image, not counting line thickness.
    public var bounds: CGRect {
        switch kind {
        case .text:
            CGRect(origin: start.cgPoint, size: AnnotationRenderer.textSize(text ?? "", fontSize: fontSize, style: textStyle ?? .plain))
                .insetBy(dx: -textPadding.width, dy: -textPadding.height)
                .offsetBy(dx: textPadding.width, dy: textPadding.height)
        case .step:
            CGRect(x: start.x, y: start.y, width: 0, height: 0).insetBy(dx: -stepRadius, dy: -stepRadius)
        case .pencil, .highlighter:
            path.boundingBoxOfPath
        default:
            rect
        }
    }

    /// Annotation under the point, given the layers from bottom to top. Strokes and pictures take precedence
    /// over the inside of shapes, so a frame doesn't block what is inside it.
    public static func hitTest(_ layers: [Annotation], at point: CGPoint, tolerance: Double) -> Annotation? {
        // Nothing below a picture can be seen, so it can't be clicked either.
        let picture = layers.lastIndex { $0.isPicture && $0.bounds.contains(point) }
        let visible = layers[(picture.map { $0 + 1 } ?? 0)...]
        return visible.last { $0.isStroke(at: point, tolerance: tolerance) }
            ?? picture.map { layers[$0] }
            ?? visible.last { $0.bounds.contains(point) && $0.hasInside }
    }

    private var hasInside: Bool { kind != .arrow && kind != .line && !isFreehand }

    private func isStroke(at point: CGPoint, tolerance: Double) -> Bool {
        let reach = tolerance + strokeWidth / 2
        switch kind {
        case .arrow where arrowStyle == .curved:
            return (0..<24).contains {
                Self.distance(
                    from: point, toSegment: curvePoint(at: Double($0) / 24), curvePoint(at: Double($0 + 1) / 24)
                ) <= reach
            }
        case .arrow, .line:
            return Self.distance(from: point, toSegment: start.cgPoint, end.cgPoint) <= reach
        case .pencil, .highlighter:
            let points = (points ?? [start, end]).map(\.cgPoint)
            return zip(points, points.dropFirst()).contains { Self.distance(from: point, toSegment: $0, $1) <= reach }
        case .rectangle, .ellipse:
            if fillStyle == .solid { return rect.insetBy(dx: -reach, dy: -reach).contains(point) }
            let inner = rect.insetBy(dx: reach, dy: reach)
            return rect.insetBy(dx: -reach, dy: -reach).contains(point) && (inner.isNull || !inner.contains(point))
        case .text, .step:
            return bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        case .blur, .image, .spotlight:
            return false
        }
    }

    private static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> Double {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared, 0), 1)
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    /// With Shift: lines at multiples of 45°, shapes with equal sides.
    public static func constrain(_ point: CGPoint, from origin: CGPoint, kind: Kind) -> CGPoint {
        let dx = point.x - origin.x, dy = point.y - origin.y
        switch kind {
        case .arrow, .line, .pencil, .highlighter:
            let step = Double.pi / 4
            let angle = (atan2(dy, dx) / step).rounded() * step
            let length = hypot(dx, dy)
            return CGPoint(x: origin.x + cos(angle) * length, y: origin.y + sin(angle) * length)
        default:
            let side = max(abs(dx), abs(dy))
            return CGPoint(x: origin.x + (dx < 0 ? -side : side), y: origin.y + (dy < 0 ? -side : side))
        }
    }
}
