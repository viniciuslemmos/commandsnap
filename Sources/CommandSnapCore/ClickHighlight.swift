import CoreGraphics
import CoreMedia
import CoreVideo

/// How clicks are marked in a recording.
public struct ClickStyle: Sendable, Equatable {
    /// In points, on the screen being recorded.
    public static let radii = 10.0...50.0
    static let fade = 0.35
    /// Without the animation, a quick click would only be there for an image or two.
    static let hold = 0.15

    public var color: CGColor
    public var radius: Double
    /// Translucent inside, or only the outline.
    public var isFilled: Bool
    /// Grows and fades when the button goes up, instead of just disappearing.
    public var isAnimated: Bool

    public init(
        color: CGColor = CGColor(srgbRed: 0, green: 0.48, blue: 1, alpha: 1), radius: Double = 20,
        isFilled: Bool = true, isAnimated: Bool = true
    ) {
        self.color = color
        self.radius = radius
        self.isFilled = isFilled
        self.isAnimated = isAnimated
    }

    /// - Parameter strength: from 1 while the button is down to 0, when it is over.
    public func draw(at position: CGPoint, strength: Double = 1, in context: CGContext) {
        let radius = radius * (1 + (1 - strength) * 0.5)
        let circle = CGRect(x: position.x - radius, y: position.y - radius, width: radius * 2, height: radius * 2)
        context.saveGState()
        context.setAlpha(strength)
        if isFilled {
            context.setFillColor(color.copy(alpha: 0.3) ?? color)
            context.fillEllipse(in: circle)
        }
        context.setStrokeColor(color)
        // Thicker on its own, to stay as visible.
        context.setLineWidth(radius * (isFilled ? 0.12 : 0.18))
        context.strokeEllipse(in: circle)
        context.restoreGState()
    }
}

/// A circle around the pointer, from the moment a button goes down until shortly after it goes up.
struct ClickHighlight {
    /// In pixels of the movie, with a top-left origin.
    var position: CGPoint
    var releasedAt: CMTime?

    func strength(at time: CMTime, style: ClickStyle) -> Double {
        guard let releasedAt else { return 1 }
        let elapsed = (time - releasedAt).seconds
        guard style.isAnimated else { return elapsed < ClickStyle.hold ? 1 : 0 }
        return 1 - min(max(elapsed / ClickStyle.fade, 0), 1)
    }
}

extension CVPixelBuffer {
    /// Copies the image from another BGRA buffer of the same size, and draws over it with a top-left origin.
    func fill(with source: CVPixelBuffer, drawing: (CGContext) -> Void) -> Bool {
        let width = CVPixelBufferGetWidth(self), height = CVPixelBufferGetHeight(self)
        guard CVPixelBufferGetWidth(source) == width, CVPixelBufferGetHeight(source) == height,
              CVPixelBufferLockBaseAddress(source, .readOnly) == kCVReturnSuccess
        else { return false }
        defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
        guard CVPixelBufferLockBaseAddress(self, []) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(self, []) }
        guard let from = CVPixelBufferGetBaseAddress(source), let to = CVPixelBufferGetBaseAddress(self) else { return false }
        let fromRow = CVPixelBufferGetBytesPerRow(source), toRow = CVPixelBufferGetBytesPerRow(self)
        for row in 0..<height { memcpy(to + row * toRow, from + row * fromRow, min(width * 4, fromRow, toRow)) }
        guard let context = CGContext(
            data: to, width: width, height: height, bitsPerComponent: 8, bytesPerRow: toRow,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return false }
        context.translateBy(x: 0, y: Double(height))
        context.scaleBy(x: 1, y: -1)
        drawing(context)
        CVBufferPropagateAttachments(source, self)
        return true
    }
}
