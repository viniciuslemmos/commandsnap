import CoreGraphics
import CoreText
import Foundation

/// Draws the capture with its annotations. The editor and the export share this code,
/// so the final file matches what is on screen.
public enum AnnotationRenderer {
    /// Final image, already cropped, over its backdrop and resized.
    /// - Parameters:
    ///   - base: the capture, already turned. See `turned(_:_:)`.
    ///   - images: the added images, by name.
    public static func render(
        _ document: CaptureDocument, base: CGImage, images: [String: CGImage] = [:]
    ) throws -> CGImage {
        if let balanced = balanced(document, base: base) {
            return try render(balanced.document, base: balanced.base, images: images)
        }
        let scale = document.metadata.scale
        let baseSize = CGSize(width: base.width, height: base.height)
        let output = document.outputArea(base: baseSize)
        guard let context = makeContext(width: Int(output.width), height: Int(output.height), like: base) else {
            throw ImageExportError.encodingFailed
        }
        // Top-left origin and units in points, like the model.
        context.translateBy(x: -output.minX, y: output.height + output.minY)
        context.scaleBy(x: scale, y: -scale)
        draw(document, base: base, images: images, in: context)
        var image = context.makeImage()
        if let backdrop = document.backdrop, let content = image, let shape = base.cropping(to: output) {
            image = compose(content, shape: shape, on: backdrop, scale: scale, images: images)
        }
        // Resized only at the end, so blur hides just as much at any size.
        image = image.flatMap { resized($0, to: document.outputSize(base: baseSize)) }
        guard let image else { throw ImageExportError.encodingFailed }
        return image
    }

    /// Expects a context with a top-left origin and units in image points.
    /// - Parameter hidden: annotation to skip (for example, text being edited).
    public static func draw(
        _ document: CaptureDocument, base: CGImage, images: [String: CGImage] = [:], in context: CGContext,
        hidden: UUID? = nil
    ) {
        let scale = document.metadata.scale
        let size = CGSize(width: Double(base.width) / scale, height: Double(base.height) / scale)
        draw(base, in: CGRect(origin: .zero, size: size), context: context)

        let steps = document.stepNumbers
        /// Annotations drawn so far, which blur has to hide.
        var below: [Annotation] = []
        let spotlights = document.annotations.filter { $0.kind == .spotlight && $0.id != hidden }
        let dimming = min(max(document.spotlightDimming ?? CaptureDocument.defaultSpotlightDimming, 0), 1)
        let lowestSpotlight = document.layers.first { $0.kind == .spotlight && $0.id != hidden }?.id
        func drawAll(_ annotations: [Annotation], in context: CGContext) {
            for annotation in annotations {
                if annotation.kind == .spotlight {
                    // All together, so one doesn't darken what another shows.
                    if annotation.id == lowestSpotlight { draw(spotlights, over: size, dimming: dimming, in: context) }
                    continue
                }
                context.saveGState()
                if annotation.kind == .image {
                    if let image = annotation.imageName.flatMap({ images[$0] }) { draw(image, for: annotation, in: context) }
                } else {
                    draw(annotation, step: steps[annotation.id] ?? 0, in: context)
                }
                context.restoreGState()
            }
        }
        for annotation in document.layers where annotation.id != hidden {
            if annotation.kind == .blur {
                drawBlur(annotation, base: base, scale: scale, in: context, below: below.isEmpty ? nil : {
                    drawAll(below, in: $0)
                })
            } else {
                drawAll([annotation], in: context)
                below.append(annotation)
            }
        }
    }

    // MARK: - Shapes

    private static func draw(_ annotation: Annotation, step: Int, in context: CGContext) {
        let color = color(fromHex: annotation.colorHex)
        context.setStrokeColor(color)
        context.setFillColor(color)
        context.setLineWidth(annotation.lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        switch annotation.kind {
        case .line:
            context.strokeLineSegments(between: [annotation.start.cgPoint, annotation.end.cgPoint])
        case .arrow:
            drawArrow(annotation, in: context)
        case .rectangle, .ellipse:
            let shape = outline(of: annotation)
            if let fill = annotation.fillStyle, fill != .outline {
                let opacity = min(max(annotation.fillOpacity ?? Annotation.defaultFillOpacity, 0), 1)
                context.setFillColor(fill == .tinted ? color.copy(alpha: opacity) ?? color : color)
                context.addPath(shape)
                context.fillPath()
                // Only the fill. Core Graphics would still draw a thin line.
                if annotation.lineWidth <= 0 { break }
            }
            context.setLineWidth(max(annotation.lineWidth, 1))
            context.addPath(shape)
            context.strokePath()
        case .pencil:
            context.addPath(annotation.path)
            context.strokePath()
        case .highlighter:
            context.setStrokeColor(color.copy(alpha: 0.4) ?? color)
            context.setLineWidth(annotation.strokeWidth)
            context.setLineCap(.butt)
            context.addPath(annotation.path)
            context.strokePath()
        case .text:
            let style = annotation.textStyle ?? .plain, look = textLook(style, colorHex: annotation.colorHex)
            let padding = annotation.textPadding, radius = annotation.textCornerRadius
            if let box = look.box {
                context.setFillColor(box)
                context.addPath(CGPath(roundedRect: annotation.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
                context.fillPath()
            }
            let origin = CGPoint(x: annotation.start.x + padding.width, y: annotation.start.y + padding.height)
            drawText(
                annotation.text ?? "", at: origin, fontSize: annotation.fontSize, style: style,
                color: look.text, outline: look.outline, in: context
            )
        case .step:
            context.fillEllipse(in: annotation.bounds)
            let fontSize = annotation.stepRadius * 1.15
            let size = textSize("\(step)", fontSize: fontSize)
            let origin = CGPoint(x: annotation.start.x - size.width / 2, y: annotation.start.y - size.height / 2)
            let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
            let black = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
            drawText("\(step)", at: origin, fontSize: fontSize, color: isLight(color) ? black : white, in: context)
        case .blur, .image, .spotlight:
            break
        }
    }

    private static func outline(of annotation: Annotation) -> CGPath {
        let rect = annotation.rect, radius = annotation.cornerRadius
        if annotation.kind == .ellipse { return CGPath(ellipseIn: rect, transform: nil) }
        guard radius > 0 else { return CGPath(rect: rect, transform: nil) }
        return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    /// Darkens the capture, except for the spotlights.
    private static func draw(_ spotlights: [Annotation], over size: CGSize, dimming: Double, in context: CGContext) {
        context.saveGState()
        context.clip(to: CGRect(origin: .zero, size: size))
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: dimming))
        context.fill(CGRect(origin: .zero, size: size))
        context.setBlendMode(.clear)
        for spotlight in spotlights {
            context.addPath(outline(of: spotlight))
            context.fillPath()
        }
        context.endTransparencyLayer()
        context.restoreGState()
    }

    /// Draws an arrow on its own, for previews. Same expectations as `draw(_:base:images:in:hidden:)`.
    public static func drawArrow(_ annotation: Annotation, in context: CGContext) {
        let start = annotation.start.cgPoint, end = annotation.end.cgPoint
        let length = hypot(end.x - start.x, end.y - start.y)
        guard length > 0 else { return }
        let style = annotation.arrowStyle ?? .straight
        let width = annotation.lineWidth
        let head = min(width * 3 + 6, style == .double ? length / 2 : length)
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        if style == .curved { return drawCurvedArrow(annotation, head: head, in: context) }
        if style == .tapered { return drawTaperedArrow(from: start, to: end, width: width, head: head, in: context) }

        let angle = atan2(end.y - start.y, end.x - start.x)
        if length > head {
            // The shaft ends inside the head, so it doesn't stick out past it.
            let shaftStart = style == .double ? offset(start, by: head * 0.8, along: angle) : start
            context.strokeLineSegments(between: [shaftStart, offset(end, by: -head * 0.8, along: angle)])
        }
        fillHead(at: end, angle: angle, length: head, in: context)
        if style == .double { fillHead(at: start, angle: angle + .pi, length: head, in: context) }
    }

    private static func drawCurvedArrow(_ annotation: Annotation, head: Double, in context: CGContext) {
        let start = annotation.start.cgPoint, end = annotation.end.cgPoint
        // Cut the curve where the head begins, so the rest still passes exactly through its handle.
        var t = 1.0, cut = end
        while t > 0, hypot(end.x - cut.x, end.y - cut.y) < head * 0.8 {
            t = max(0, t - 0.005)
            cut = annotation.curvePoint(at: t)
        }
        if t > 0 {
            let control = annotation.curveControl
            context.beginPath()
            context.move(to: start)
            context.addQuadCurve(to: cut, control: CGPoint(
                x: start.x + (control.x - start.x) * t, y: start.y + (control.y - start.y) * t
            ))
            context.strokePath()
        }
        fillHead(at: end, angle: atan2(end.y - cut.y, end.x - cut.x), length: head, in: context)
    }

    /// Starts as a point and widens towards the head.
    private static func drawTaperedArrow(
        from start: CGPoint, to end: CGPoint, width: Double, head: Double, in context: CGContext
    ) {
        let angle = atan2(end.y - start.y, end.x - start.x)
        let neck = offset(end, by: -head * 0.85, along: angle)
        let back = offset(end, by: -head * 1.1, along: angle)
        let side = angle + .pi / 2
        context.beginPath()
        context.move(to: start)
        context.addLine(to: offset(neck, by: width * 0.75, along: side))
        context.addLine(to: offset(back, by: head * 0.65, along: side))
        context.addLine(to: end)
        context.addLine(to: offset(back, by: -head * 0.65, along: side))
        context.addLine(to: offset(neck, by: -width * 0.75, along: side))
        context.closePath()
        // A thin outline rounds the corners.
        context.setLineWidth(max(1, width * 0.3))
        context.drawPath(using: .fillStroke)
    }

    private static func fillHead(at tip: CGPoint, angle: Double, length: Double, in context: CGContext) {
        let back = offset(tip, by: -length, along: angle)
        context.beginPath()
        context.move(to: tip)
        context.addLine(to: offset(back, by: length * 0.55, along: angle + .pi / 2))
        context.addLine(to: offset(back, by: -length * 0.55, along: angle + .pi / 2))
        context.closePath()
        context.fillPath()
    }

    private static func offset(_ point: CGPoint, by distance: Double, along angle: Double) -> CGPoint {
        CGPoint(x: point.x + cos(angle) * distance, y: point.y + sin(angle) * distance)
    }

    // MARK: - Images and blur

    private static func draw(_ image: CGImage, for annotation: Annotation, in context: CGContext) {
        let rect = annotation.rect, radius = annotation.cornerRadius
        context.saveGState()
        if radius > 0 {
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.clip()
        }
        context.interpolationQuality = .high
        if let orientation = annotation.orientation {
            context.translateBy(x: rect.midX, y: rect.midY)
            orientation.apply(to: context)
            let size = orientation.swapsSides ? CGSize(width: rect.height, height: rect.width) : rect.size
            draw(image, in: CGRect(origin: CGPoint(x: -size.width / 2, y: -size.height / 2), size: size), context: context)
        } else {
            draw(image, in: rect, context: context)
        }
        context.restoreGState()
    }

    /// Part of the capture, in pixels, including what is drawn over it.
    private static func region(
        _ pixels: CGRect, of base: CGImage, scale: Double, below: ((CGContext) -> Void)?
    ) -> CGImage? {
        guard let region = base.cropping(to: pixels), let below else { return base.cropping(to: pixels) }
        guard let context = makeContext(width: Int(pixels.width), height: Int(pixels.height), like: base) else { return nil }
        context.translateBy(x: -pixels.minX, y: pixels.height + pixels.minY)
        context.scaleBy(x: scale, y: -scale)
        draw(region, in: CGRect(
            x: pixels.minX / scale, y: pixels.minY / scale, width: pixels.width / scale, height: pixels.height / scale
        ), context: context)
        below(context)
        return context.makeImage()
    }

    /// Reduces the region to a few averaged blocks before enlarging it. The original detail is discarded,
    /// not just smeared, so it can't be recovered from the exported image.
    private static func drawBlur(
        _ annotation: Annotation, base: CGImage, scale: Double, in context: CGContext, below: ((CGContext) -> Void)?
    ) {
        let rect = annotation.rect
        let pixels = CGRect(
            x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale
        ).integral.intersection(CGRect(x: 0, y: 0, width: base.width, height: base.height))
        guard !pixels.isEmpty else { return }
        let target = CGRect(
            x: pixels.minX / scale, y: pixels.minY / scale, width: pixels.width / scale, height: pixels.height / scale
        )
        if annotation.blurStyle == .solid {
            context.saveGState()
            context.setFillColor(color(fromHex: annotation.colorHex))
            context.fill(target)
            context.restoreGState()
            return
        }
        guard let region = region(pixels, of: base, scale: scale, below: below) else { return }

        let block = annotation.blurBlock * scale
        let columns = max(1, Int((pixels.width / block).rounded()))
        let rows = max(1, Int((pixels.height / block).rounded()))
        guard let image = averaged(region, columns: columns, rows: rows) else { return }

        context.saveGState()
        context.clip(to: target)
        // Without this, the original would show through transparent areas.
        context.clear(target)
        context.interpolationQuality = annotation.blurStyle == .pixelated ? .none : .high
        draw(image, in: target, context: context)
        context.restoreGState()
    }

    /// Exact average of each block. Core Graphics downscaling doesn't account for every pixel
    /// and would let some of the content through.
    private static func averaged(_ image: CGImage, columns: Int, rows: Int) -> CGImage? {
        let width = image.width, height = image.height
        guard let source = makeContext(width: width, height: height, like: image),
              let result = makeContext(width: columns, height: rows, like: image)
        else { return nil }
        source.setBlendMode(.copy)
        source.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let input = source.data?.assumingMemoryBound(to: UInt8.self),
              let output = result.data?.assumingMemoryBound(to: UInt8.self)
        else { return nil }

        for row in 0..<rows {
            let yRange = (row * height / rows)..<max((row + 1) * height / rows, row * height / rows + 1)
            for column in 0..<columns {
                let xRange = (column * width / columns)..<max((column + 1) * width / columns, column * width / columns + 1)
                var red = 0, green = 0, blue = 0, alpha = 0
                for y in yRange {
                    var pixel = input + y * source.bytesPerRow + xRange.lowerBound * 4
                    for _ in xRange {
                        red += Int(pixel[0]); green += Int(pixel[1]); blue += Int(pixel[2]); alpha += Int(pixel[3])
                        pixel += 4
                    }
                }
                let count = xRange.count * yRange.count
                let target = output + row * result.bytesPerRow + column * 4
                target[0] = UInt8(red / count)
                target[1] = UInt8(green / count)
                target[2] = UInt8(blue / count)
                target[3] = UInt8(alpha / count)
            }
        }
        return result.makeImage()
    }

    // MARK: - Text

    /// Colors of a text style. The box and the outline contrast with the chosen color.
    public static func textLook(
        _ style: Annotation.TextStyle, colorHex: String
    ) -> (text: CGColor, box: CGColor?, outline: CGColor?) {
        let color = color(fromHex: colorHex)
        let contrast = isLight(color) ? CGColor(srgbRed: 0.07, green: 0.07, blue: 0.08, alpha: 1) : CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        return switch style {
        case .filled: (contrast, color, nil)
        case .card: (color, contrast, nil)
        case .outlined: (color, nil, contrast)
        case .plain, .serif, .monospaced, .handwritten: (color, nil, nil)
        }
    }

    /// Thickness of the line around outlined text, half of it outside the letters.
    public static func outlineWidth(fontSize: Double) -> Double { max(2, fontSize * 0.2) }

    public static func font(size: Double, style: Annotation.TextStyle = .plain) -> CTFont {
        // All of them come with macOS.
        let name: String? = switch style {
        case .serif: "Georgia-Bold"
        case .monospaced: "Menlo-Bold"
        case .handwritten: "Noteworthy-Bold"
        case .plain, .outlined, .filled, .card: nil
        }
        if let name { return CTFontCreateWithName(name as CFString, size, nil) }
        return CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil)
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
    }

    public static func textSize(
        _ text: String, fontSize: Double, style: Annotation.TextStyle = .plain
    ) -> CGSize {
        let font = font(size: fontSize, style: style)
        let lines = lines(of: text, font: font, color: nil)
        let width = lines.map { CTLineGetTypographicBounds($0, nil, nil, nil) }.max() ?? 0
        return CGSize(width: width.rounded(.up), height: lineHeight(font) * Double(lines.count))
    }

    private static func drawText(
        _ text: String, at origin: CGPoint, fontSize: Double, style: Annotation.TextStyle = .plain,
        color: CGColor, outline: CGColor? = nil, in context: CGContext
    ) {
        // First, so it stays behind the letters.
        if let outline { drawOutline(outline, of: text, at: origin, fontSize: fontSize, style: style, in: context) }
        drawLines(text, at: origin, fontSize: fontSize, style: style, color: color, in: context)
    }

    /// Draws only the line around the letters, for the editor to show behind the text being typed.
    public static func drawTextOutline(of annotation: Annotation, text: String, in context: CGContext) {
        let style = annotation.textStyle ?? .plain, padding = annotation.textPadding
        guard let outline = textLook(style, colorHex: annotation.colorHex).outline else { return }
        let origin = CGPoint(x: annotation.start.x + padding.width, y: annotation.start.y + padding.height)
        drawOutline(outline, of: text, at: origin, fontSize: annotation.fontSize, style: style, in: context)
    }

    private static func drawOutline(
        _ color: CGColor, of text: String, at origin: CGPoint, fontSize: Double, style: Annotation.TextStyle,
        in context: CGContext
    ) {
        context.saveGState()
        context.setTextDrawingMode(.stroke)
        context.setStrokeColor(color)
        context.setLineWidth(outlineWidth(fontSize: fontSize))
        context.setLineJoin(.round)
        drawLines(text, at: origin, fontSize: fontSize, style: style, color: nil, in: context)
        context.restoreGState()
    }

    /// - Parameter color: `nil` uses the ones of the context.
    private static func drawLines(
        _ text: String, at origin: CGPoint, fontSize: Double, style: Annotation.TextStyle, color: CGColor?,
        in context: CGContext
    ) {
        let font = font(size: fontSize, style: style)
        var baseline = origin.y + CTFontGetAscent(font)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for line in lines(of: text, font: font, color: color) {
            context.textPosition = CGPoint(x: origin.x, y: baseline)
            CTLineDraw(line, context)
            baseline += lineHeight(font)
        }
    }

    private static func lines(of text: String, font: CTFont, color: CGColor?) -> [CTLine] {
        var attributes: [CFString: Any] = [kCTFontAttributeName: font]
        if let color {
            attributes[kCTForegroundColorAttributeName] = color
        } else {
            attributes[kCTForegroundColorFromContextAttributeName] = true
        }
        return text.components(separatedBy: "\n").map {
            CTLineCreateWithAttributedString(
                CFAttributedStringCreate(nil, $0 as CFString, attributes as CFDictionary)
            )
        }
    }

    private static func lineHeight(_ font: CTFont) -> Double {
        (CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)).rounded(.up)
    }

    // MARK: - Helpers

    /// Draws an upright image in a context with a top-left origin.
    private static func draw(_ image: CGImage, in rect: CGRect, context: CGContext) {
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    static func makeContext(width: Int, height: Int, like image: CGImage) -> CGContext? {
        func make(_ space: CGColorSpace) -> CGContext? {
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        }
        // Keeps the display's color profile; falls back to sRGB if it can't be used for drawing.
        if let space = image.colorSpace, space.model == .rgb, let context = make(space) { return context }
        return CGColorSpace(name: CGColorSpace.sRGB).flatMap(make)
    }

    static func color(fromHex hex: String) -> CGColor {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        let value = digits.count == 6 ? UInt32(digits, radix: 16) ?? 0xFF3B30 : 0xFF3B30
        return CGColor(
            srgbRed: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255, alpha: 1
        )
    }

    private static func isLight(_ color: CGColor) -> Bool {
        guard let c = color.components, c.count >= 3 else { return false }
        return 0.299 * c[0] + 0.587 * c[1] + 0.114 * c[2] > 0.65
    }
}
