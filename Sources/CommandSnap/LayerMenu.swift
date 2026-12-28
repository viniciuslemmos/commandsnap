import AppKit
import CommandSnapCore

/// Context menu of the canvas: rearranges the selection and lists every layer.
enum LayerMenu {
    static func make(for model: EditorModel) -> NSMenu? {
        let document = model.document
        guard !document.annotations.isEmpty else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        if let selection = model.selection {
            for move in CaptureDocument.LayerMove.allCases {
                let item = Self.item(move.title, symbol: move.symbol) { model.moveSelection(move) }
                item.isEnabled = document.canMove(selection.id, move)
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }
        let layers = NSMenuItem(title: String(localized: "Layers"), action: nil, keyEquivalent: "")
        layers.image = NSImage(systemSymbolName: "square.3.layers.3d", accessibilityDescription: nil)
        layers.submenu = list(for: model)
        menu.addItem(layers)
        if model.selection != nil {
            menu.addItem(.separator())
            menu.addItem(item(String(localized: "Delete"), symbol: "trash") { model.deleteSelection() })
        }
        return menu
    }

    /// From top to bottom, ending with the capture itself.
    private static func list(for model: EditorModel) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let steps = model.document.stepNumbers
        for annotation in model.document.layers.reversed() {
            let item = Self.item(title(of: annotation, step: steps[annotation.id])) {
                model.choose(.select)
                model.select(annotation)
            }
            item.image = icon(of: annotation, images: model.images)
            item.state = annotation.id == model.selectionID ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let base = NSMenuItem(title: String(localized: "Capture"), action: nil, keyEquivalent: "")
        base.image = preview(of: model.base)
        base.isEnabled = false
        menu.addItem(base)
        return menu
    }

    private static func title(of annotation: Annotation, step: Int?) -> String {
        let name = EditorTool(rawValue: annotation.kind.rawValue)?.title ?? String(localized: "Image")
        if let step { return "\(name) \(step)" }
        guard annotation.kind == .text, let line = annotation.text?.split(separator: "\n").first else { return name }
        return line.count > 30 ? "\(name): \(line.prefix(30))…" : "\(name): \(line)"
    }

    private static func icon(of annotation: Annotation, images: [String: CGImage]) -> NSImage? {
        if annotation.kind == .image {
            return annotation.imageName.flatMap { images[$0] }.map(preview)
                ?? NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
        }
        let symbol = EditorTool(rawValue: annotation.kind.rawValue).flatMap {
            NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil)
        }
        // The color tells apart annotations of the same kind.
        guard annotation.kind != .spotlight, annotation.kind != .blur || annotation.blurStyle == .solid else { return symbol }
        return symbol?.withSymbolConfiguration(.init(paletteColors: [NSColor(hex: annotation.colorHex)]))
    }

    private static func preview(of image: CGImage) -> NSImage {
        let size = Geometry.fit(CGSize(width: image.width, height: image.height), within: CGSize(width: 24, height: 16))
        return NSImage(size: size, flipped: false) { rect in
            NSGraphicsContext.current?.cgContext.draw(image, in: rect)
            return true
        }
    }

    private static func item(
        _ title: String, symbol: String? = nil, handler: @escaping () -> Void
    ) -> NSMenuItem {
        let action = Action(handler: handler)
        let item = NSMenuItem(title: title, action: #selector(Action.run), keyEquivalent: "")
        item.target = action
        // The target is weak.
        item.representedObject = action
        item.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        return item
    }

    private final class Action: NSObject {
        private let handler: () -> Void

        init(handler: @escaping () -> Void) { self.handler = handler }

        @objc func run() { handler() }
    }
}

extension CaptureDocument.LayerMove {
    var title: String {
        switch self {
        case .toFront: String(localized: "Bring to Front")
        case .forward: String(localized: "Bring Forward")
        case .backward: String(localized: "Send Backward")
        case .toBack: String(localized: "Send to Back")
        }
    }

    var symbol: String {
        switch self {
        case .toFront: "square.3.layers.3d.top.filled"
        case .forward: "arrow.up"
        case .backward: "arrow.down"
        case .toBack: "square.3.layers.3d.bottom.filled"
        }
    }
}
