import CoreGraphics
import Foundation

/// What goes behind and around the finished capture.
public struct Backdrop: Codable, Sendable, Equatable {
    public static let paddings = 0.0...200.0
    public static let cornerRadii = 0.0...60.0

    /// None for a transparent background, one for a plain color, and more for a gradient from the top left.
    /// Kept as colors, not as the name of a preset, so presets can change without affecting saved captures.
    public var colors: [String]
    /// File of an image used instead of the colors, inside the capture's folder.
    public var imageName: String?
    /// In points, like the corners.
    public var padding: Double
    public var cornerRadius: Double
    /// From 0 to 1.
    public var shadow: Double
    /// Proportions of the final image. `nil` follows the capture.
    public var ratio: AspectRatio?
    /// Centers what is in the capture, instead of the capture itself. See `Balance.swift`.
    public var isBalanced: Bool?

    public init(
        colors: [String] = [], imageName: String? = nil, padding: Double = 64, cornerRadius: Double = 12,
        shadow: Double = 0.5, ratio: AspectRatio? = nil
    ) {
        self.colors = colors
        self.imageName = imageName
        self.padding = padding
        self.cornerRadius = cornerRadius
        self.shadow = shadow
        self.ratio = ratio
    }

    /// Like the shadow macOS gives to windows, with just enough room for it.
    public static let windowShadow = Backdrop(padding: 60, cornerRadius: 0, shadow: 0.7)

    /// Where the capture goes, in whole pixels and with a top-left origin, so it stays sharp.
    struct Layout: Equatable {
        /// Largest final image, in pixels. A square around a long scrolling capture could take gigabytes.
        static let maximumArea = 100_000_000.0

        var size: CGSize
        var content: CGRect

        /// How much to shrink everything to stay within `maximumArea`.
        var reduction: Double { min(1, (Self.maximumArea / (size.width * size.height)).squareRoot()) }
    }

    /// - Parameters:
    ///   - content: size in pixels of the capture.
    ///   - scale: pixels per point.
    func layout(content: CGSize, scale: Double) -> Layout {
        let padding = (Self.clamp(padding, to: Self.paddings) * scale).rounded()
        var size = CGSize(width: content.width + 2 * padding, height: content.height + 2 * padding)
        if let ratio = ratio?.value {
            if size.width < size.height * ratio {
                size.width = (size.height * ratio).rounded()
            } else {
                size.height = (size.width / ratio).rounded()
            }
        }
        let origin = CGPoint(
            x: ((size.width - content.width) / 2).rounded(.down), y: ((size.height - content.height) / 2).rounded(.down)
        )
        return Layout(size: size, content: CGRect(origin: origin, size: content))
    }

    /// Area of the finished capture, in the coordinates of the image. It extends beyond the image.
    /// - Parameter content: visible part of the image, in points.
    public func frame(around content: CGRect, scale: Double) -> CGRect {
        let layout = layout(content: CGSize(width: content.width * scale, height: content.height * scale), scale: scale)
        return CGRect(
            x: content.minX - layout.content.minX / scale, y: content.minY - layout.content.minY / scale,
            width: layout.size.width / scale, height: layout.size.height / scale
        )
    }

    /// Outline of the capture. - Parameter unit: how many units of `rect` make a point.
    public func contentPath(in rect: CGRect, unit: Double = 1) -> CGPath {
        let radius = min(Self.clamp(cornerRadius, to: Self.cornerRadii) * unit, rect.width / 2, rect.height / 2)
        return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    /// The numbers may come from a file made by anyone.
    static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : range.lowerBound
    }
}

extension CaptureDocument {
    /// Files of every image the capture needs besides the original.
    public var usedImageNames: Set<String> {
        Set(annotations.compactMap(\.imageName) + [backdrop?.imageName].compactMap(\.self))
    }

    /// Whether the final image differs from the original.
    public var hasEdits: Bool {
        !annotations.isEmpty || crop != nil || orientation != nil || resizeFactor != nil || backdrop != nil
    }
}

extension AnnotationRenderer {
    /// The finished capture over its backdrop.
    /// - Parameters:
    ///   - content: the capture with its annotations.
    ///   - shape: the capture without them. The shadow follows what isn't transparent in it.
    static func compose(
        _ content: CGImage, shape: CGImage, on backdrop: Backdrop, scale: Double, images: [String: CGImage]
    ) -> CGImage? {
        let layout = backdrop.layout(content: CGSize(width: content.width, height: content.height), scale: scale)
        guard let context = backdropContext(
            backdrop, shape: shape, layout: layout, scale: scale, reduction: layout.reduction, images: images
        ) else { return nil }
        let rect = contentRect(of: layout, reduction: layout.reduction)
        context.addPath(backdrop.contentPath(in: rect, unit: scale * layout.reduction))
        context.clip()
        context.interpolationQuality = .high
        context.draw(content, in: rect)
        return context.makeImage()
    }

    /// Only what goes behind the capture, no larger than the screen needs.
    /// - Parameter content: visible part of `base`, in points.
    public static func backdropImage(
        _ backdrop: Backdrop, base: CGImage, content: CGRect, scale: Double, images: [String: CGImage]
    ) -> CGImage? {
        let pixels = CGRect(
            x: content.minX * scale, y: content.minY * scale, width: content.width * scale, height: content.height * scale
        ).integral
        guard let shape = base.cropping(to: pixels) else { return nil }
        let layout = backdrop.layout(content: CGSize(width: shape.width, height: shape.height), scale: scale)
        let reduction = min(1, 2048 / max(layout.size.width, layout.size.height))
        return backdropContext(
            backdrop, shape: shape, layout: layout, scale: scale, reduction: reduction, images: images
        )?.makeImage()
    }

    /// With a bottom-left origin, as in any bitmap.
    private static func contentRect(of layout: Backdrop.Layout, reduction: Double) -> CGRect {
        CGRect(
            x: layout.content.minX * reduction, y: (layout.size.height - layout.content.maxY) * reduction,
            width: layout.content.width * reduction, height: layout.content.height * reduction
        )
    }

    private static func backdropContext(
        _ backdrop: Backdrop, shape: CGImage, layout: Backdrop.Layout, scale: Double, reduction: Double,
        images: [String: CGImage]
    ) -> CGContext? {
        let size = CGSize(
            width: max(1, (layout.size.width * reduction).rounded()), height: max(1, (layout.size.height * reduction).rounded())
        )
        guard let context = makeContext(width: Int(size.width), height: Int(size.height), like: shape) else { return nil }
        context.interpolationQuality = .high
        fill(CGRect(origin: .zero, size: size), with: backdrop, images: images, in: context)

        let strength = Backdrop.clamp(backdrop.shadow, to: 0...1)
        let rect = contentRect(of: layout, reduction: reduction), unit = scale * reduction
        if strength > 0, let outline = outline(of: shape, size: rect.size, backdrop: backdrop, unit: unit) {
            context.saveGState()
            // Drawn out of sight, so only the shadow shows: the capture would otherwise be drawn twice,
            // which thickens its smooth edges.
            context.setShadow(
                offset: CGSize(width: size.width * 2, height: -20 * strength * unit), blur: 60 * strength * unit,
                color: CGColor(gray: 0, alpha: 0.7 * strength)
            )
            context.draw(outline, in: rect.offsetBy(dx: -size.width * 2, dy: 0))
            context.restoreGState()
        }
        return context
    }

    private static func outline(of shape: CGImage, size: CGSize, backdrop: Backdrop, unit: Double) -> CGImage? {
        let rect = CGRect(x: 0, y: 0, width: max(1, size.width.rounded()), height: max(1, size.height.rounded()))
        guard let context = makeContext(width: Int(rect.width), height: Int(rect.height), like: shape) else { return nil }
        context.addPath(backdrop.contentPath(in: rect, unit: unit))
        context.clip()
        context.draw(shape, in: rect)
        return context.makeImage()
    }

    private static func fill(
        _ rect: CGRect, with backdrop: Backdrop, images: [String: CGImage], in context: CGContext
    ) {
        if let image = backdrop.imageName.flatMap({ images[$0] }) {
            // Covers everything, around the center.
            let factor = max(rect.width / CGFloat(image.width), rect.height / CGFloat(image.height))
            let size = CGSize(width: CGFloat(image.width) * factor, height: CGFloat(image.height) * factor)
            context.draw(image, in: CGRect(
                x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height
            ))
            return
        }
        let colors = backdrop.colors.map(color(fromHex:))
        guard let first = colors.first else { return }
        guard colors.count > 1, let gradient = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil
        ) else {
            context.setFillColor(first)
            return context.fill(rect)
        }
        context.drawLinearGradient(
            gradient, start: CGPoint(x: rect.minX, y: rect.maxY), end: CGPoint(x: rect.maxX, y: rect.minY), options: []
        )
    }
}
