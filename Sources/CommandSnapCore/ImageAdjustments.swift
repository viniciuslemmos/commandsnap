import CoreGraphics

/// How an image is turned from its original position: mirrored first, if at all, and then rotated.
public struct Orientation: Codable, Sendable, Equatable {
    /// Clockwise quarter turns, from 0 to 3.
    public private(set) var quarterTurns = 0
    /// Left and right swapped.
    public private(set) var isMirrored = false

    public init() {}

    public var swapsSides: Bool { quarterTurns % 2 != 0 }

    mutating func apply(_ turn: Turn) {
        switch turn {
        case .right: quarterTurns = (quarterTurns + 1) % 4
        case .left: quarterTurns = (quarterTurns + 3) % 4
        case .flipHorizontal:
            quarterTurns = (4 - quarterTurns) % 4
            isMirrored.toggle()
        case .flipVertical:
            quarterTurns = (6 - quarterTurns) % 4
            isMirrored.toggle()
        }
    }

    /// Turns the drawing around the origin, in a context with a top-left origin.
    func apply(to context: CGContext) {
        // Exact values: a rotation by an angle would leave tiny errors that blur the pixels.
        let (cos, sin): (CGFloat, CGFloat) = [(1, 0), (0, 1), (-1, 0), (0, -1)][((quarterTurns % 4) + 4) % 4]
        context.concatenate(CGAffineTransform(a: cos, b: sin, c: -sin, d: cos, tx: 0, ty: 0))
        if isMirrored { context.scaleBy(x: -1, y: 1) }
    }
}

public enum Turn: Sendable, CaseIterable {
    case left, right, flipHorizontal, flipVertical

    /// Where a point ends up, given the size of the image before the change.
    func apply(to point: CGPoint, in size: CGSize) -> CGPoint {
        switch self {
        case .right: CGPoint(x: size.height - point.y, y: point.x)
        case .left: CGPoint(x: point.y, y: size.width - point.x)
        case .flipHorizontal: CGPoint(x: size.width - point.x, y: point.y)
        case .flipVertical: CGPoint(x: point.x, y: size.height - point.y)
        }
    }
}

extension CaptureDocument {
    /// Limits for `resizeFactor`.
    public static let resizeFactors = 0.02...4.0

    /// Turns the capture along with everything on it. Text and numbers move, but stay readable.
    /// - Parameter size: size of the image before the change, in points.
    public mutating func turn(_ turn: Turn, size: CGSize) {
        var orientation = orientation ?? Orientation()
        orientation.apply(turn)
        self.orientation = orientation == Orientation() ? nil : orientation
        if let area = crop?.cgRect {
            crop = Rect(Geometry.rect(
                from: turn.apply(to: CGPoint(x: area.minX, y: area.minY), in: size),
                to: turn.apply(to: CGPoint(x: area.maxX, y: area.maxY), in: size)
            ))
        }
        for index in annotations.indices { annotations[index].turn(turn, in: size) }
    }

    /// Size in pixels of the final image.
    /// - Parameter base: size in pixels of the capture, already turned.
    public func outputSize(base: CGSize) -> CGSize {
        var size = outputArea(base: base).size
        if let layout = backdrop?.layout(content: size, scale: metadata.scale) {
            size = CGSize(
                width: (layout.size.width * layout.reduction).rounded(), height: (layout.size.height * layout.reduction).rounded()
            )
        }
        let factor = clampedResizeFactor
        return CGSize(width: max(1, (size.width * factor).rounded()), height: max(1, (size.height * factor).rounded()))
    }

    var clampedResizeFactor: Double {
        guard let resizeFactor, resizeFactor.isFinite else { return 1 }
        return min(max(resizeFactor, Self.resizeFactors.lowerBound), Self.resizeFactors.upperBound)
    }

    /// Visible part of the capture, in pixels, before resizing.
    func outputArea(base: CGSize) -> CGRect {
        let full = CGRect(origin: .zero, size: base), scale = metadata.scale
        guard let crop = crop?.cgRect else { return full }
        let pixels = CGRect(
            x: crop.minX * scale, y: crop.minY * scale, width: crop.width * scale, height: crop.height * scale
        ).integral.intersection(full)
        return pixels.isEmpty ? full : pixels
    }
}

extension Annotation {
    fileprivate mutating func turn(_ turn: Turn, in size: CGSize) {
        switch kind {
        case .text:
            let box = bounds
            let center = turn.apply(to: CGPoint(x: box.midX, y: box.midY), in: size)
            translate(by: CGSize(width: center.x - box.midX, height: center.y - box.midY))
            return
        case .image:
            var orientation = orientation ?? Orientation()
            orientation.apply(turn)
            self.orientation = orientation == Orientation() ? nil : orientation
        case .arrow:
            // Mirrored, the curve goes to the other side.
            if turn == .flipHorizontal || turn == .flipVertical {
                bend = arrowStyle == .curved ? -(bend ?? Self.defaultBend) : bend.map { -$0 }
            }
        default: break
        }
        start = Point(turn.apply(to: start.cgPoint, in: size))
        end = Point(turn.apply(to: end.cgPoint, in: size))
        points = points?.map { Point(turn.apply(to: $0.cgPoint, in: size)) }
    }
}

extension AnnotationRenderer {
    /// The capture turned as the document says. Every pixel is kept.
    public static func turned(_ image: CGImage, _ orientation: Orientation?) -> CGImage? {
        guard let orientation, orientation != Orientation() else { return image }
        let width = orientation.swapsSides ? image.height : image.width
        let height = orientation.swapsSides ? image.width : image.height
        guard let context = makeContext(width: width, height: height, like: image) else { return nil }
        context.interpolationQuality = .none
        context.setBlendMode(.copy)
        // Top-left origin, centered.
        context.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
        context.scaleBy(x: 1, y: -1)
        orientation.apply(to: context)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(
            x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2,
            width: CGFloat(image.width), height: CGFloat(image.height)
        ))
        return context.makeImage()
    }

    /// Halves the image as many times as needed before the last step, so small text doesn't get jagged.
    static func resized(_ image: CGImage, to size: CGSize) -> CGImage? {
        var image = image
        while CGFloat(image.width) >= size.width * 2, CGFloat(image.height) >= size.height * 2, image.width > 1, image.height > 1 {
            guard let half = scaled(image, width: image.width / 2, height: image.height / 2) else { return nil }
            image = half
        }
        return scaled(image, width: Int(size.width), height: Int(size.height))
    }

    private static func scaled(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard width != image.width || height != image.height else { return image }
        guard let context = makeContext(width: width, height: height, like: image) else { return nil }
        context.interpolationQuality = .high
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
