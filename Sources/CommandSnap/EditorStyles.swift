import AppKit
import CommandSnapCore
import SwiftUI

/// Segmented control for the styles of an annotation, with an icon for each.
struct StylePicker<Style: Hashable>: View {
    let title: LocalizedStringKey
    let options: [Style]
    let selection: Binding<Style>
    let label: (Style) -> (title: String, icon: NSImage)

    var body: some View {
        Picker(title, selection: selection) {
            ForEach(options, id: \.self) { style in
                let (title, icon) = label(style)
                Image(nsImage: icon)
                    .accessibilityLabel(title)
                    .help(title)
                    .tag(style)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

private func templateIcon(_ draw: @escaping (NSRect) -> Void) -> NSImage {
    let image = NSImage(size: NSSize(width: 24, height: 14), flipped: true) { rect in
        draw(rect)
        return true
    }
    image.isTemplate = true
    return image
}

extension Annotation.ArrowStyle {
    var title: String {
        switch self {
        case .straight: String(localized: "Straight Arrow")
        case .double: String(localized: "Double Arrow")
        case .curved: String(localized: "Curved Arrow")
        case .tapered: String(localized: "Tapered Arrow")
        }
    }

    /// Drawn with the same code as the real arrows.
    var icon: NSImage {
        templateIcon { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            // Drawn at twice the size, so the heads keep their proportions.
            context.scaleBy(x: 0.5, y: 0.5)
            let y = self == .curved ? 22.0 : 14.0
            let arrow = Annotation(
                kind: .arrow, start: Point(x: 3, y: y), end: Point(x: 45, y: y), lineWidth: self == .tapered ? 4 : 2.5,
                arrowStyle: self, bend: -0.35
            )
            AnnotationRenderer.drawArrow(arrow, in: context)
        }
    }
}

extension Annotation.TextStyle {
    var title: String {
        switch self {
        case .plain: String(localized: "Plain Text")
        case .outlined: String(localized: "Outlined Text")
        case .filled: String(localized: "Text on Color")
        case .card: String(localized: "Color on a Card")
        case .serif: String(localized: "Serif Text")
        case .monospaced: String(localized: "Monospaced Text")
        case .handwritten: String(localized: "Handwritten Text")
        }
    }

    var icon: NSImage {
        templateIcon { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            let hasBox = self == .filled || self == .card
            let font = AnnotationRenderer.font(size: hasBox ? 10 : 12, style: self) as NSFont
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
            if self == .outlined { attributes[.strokeWidth] = 8 }
            let text = NSAttributedString(string: "Aa", attributes: attributes)
            let size = text.size(), box = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 0.75), xRadius: 3, yRadius: 3)
            // The letters are cut out of the box.
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            if self == .filled { box.fill() }
            if self == .card { box.stroke() }
            if self == .filled { context.setBlendMode(.destinationOut) }
            text.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
            context.endTransparencyLayer()
        }
    }
}

extension Annotation.CornerStyle {
    var title: String {
        switch self {
        case .square: String(localized: "Square Corners")
        case .rounded: String(localized: "Rounded Corners")
        }
    }

    var icon: NSImage {
        templateIcon { rect in
            let radius = self == .rounded ? 4.5 : 0
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 3.5, dy: 1.5), xRadius: radius, yRadius: radius)
            path.lineWidth = 1.25
            path.stroke()
        }
    }
}

extension Annotation.FillStyle {
    var title: String {
        switch self {
        case .outline: String(localized: "Outline Only")
        case .tinted: String(localized: "Translucent Fill")
        case .solid: String(localized: "Solid Fill")
        }
    }

    var icon: NSImage {
        templateIcon { rect in
            let path = NSBezierPath(rect: rect.insetBy(dx: 3.5, dy: 1.5))
            path.lineWidth = 1.25
            path.stroke()
            guard self != .outline else { return }
            NSColor.black.withAlphaComponent(self == .solid ? 1 : 0.35).setFill()
            path.fill()
        }
    }
}

extension Annotation.BlurStyle {
    var title: String {
        switch self {
        case .soft: String(localized: "Soft Blur")
        case .pixelated: String(localized: "Pixelated")
        case .solid: String(localized: "Solid Cover")
        }
    }

    var icon: NSImage {
        let symbol = switch self {
        case .soft: "aqi.medium"
        case .pixelated: "checkerboard.rectangle"
        case .solid: "rectangle.fill"
        }
        return NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage()
    }
}

extension Turn {
    var title: String {
        switch self {
        case .left: String(localized: "Rotate Left")
        case .right: String(localized: "Rotate Right")
        case .flipHorizontal: String(localized: "Flip Horizontal")
        case .flipVertical: String(localized: "Flip Vertical")
        }
    }

    var symbol: String {
        switch self {
        case .left: "rotate.left"
        case .right: "rotate.right"
        case .flipHorizontal: "arrow.left.and.right.righttriangle.left.righttriangle.right"
        case .flipVertical: "arrow.up.and.down.righttriangle.up.righttriangle.down"
        }
    }
}
