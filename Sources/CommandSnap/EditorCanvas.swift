import AppKit
import CommandSnapCore
import SwiftUI

/// Área de desenho com zoom e rolagem nativos.
struct EditorCanvas: NSViewRepresentable {
    let model: EditorModel

    func makeNSView(context: Context) -> CanvasScrollView { CanvasScrollView(model: model) }
    func updateNSView(_ view: CanvasScrollView, context: Context) {}
}

final class CanvasScrollView: NSScrollView {
    let canvas: CanvasView
    private var needsFit = true

    init(model: EditorModel) {
        canvas = CanvasView(model: model)
        super.init(frame: .zero)
        contentView = CenteringClipView()
        documentView = canvas
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        allowsMagnification = true
        minMagnification = 0.05
        maxMagnification = 8
        backgroundColor = .underPageBackgroundColor
        canvas.onResize = { [weak self] in self?.zoomToFit() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) não é usado") }

    override func layout() {
        super.layout()
        guard needsFit, contentSize.width > 0, contentSize.height > 0 else { return }
        needsFit = false
        zoomToFit()
    }

    /// Mostra a imagem inteira, sem ampliar além do tamanho real.
    func zoomToFit() {
        let margin: CGFloat = 32
        let size = canvas.frame.size
        guard contentSize.width > margin, contentSize.height > margin, size.width > 0, size.height > 0 else {
            needsFit = true
            return
        }
        magnification = min(
            1, (contentSize.width - margin) / size.width, (contentSize.height - margin) / size.height
        )
    }
}

/// Centraliza a imagem quando ela é menor que a janela.
private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let size = documentView?.frame.size else { return rect }
        if rect.width > size.width { rect.origin.x = (size.width - rect.width) / 2 }
        if rect.height > size.height { rect.origin.y = (size.height - rect.height) / 2 }
        return rect
    }
}

/// As coordenadas desta view são as da imagem original, mesmo com recorte e zoom.
final class CanvasView: NSView, NSTextViewDelegate, NSMenuItemValidation {
    private enum Gesture {
        case draw(Annotation)
        case move(Annotation, from: CGPoint)
        case resize(Annotation, Annotation.Handle)
        case cropNew(from: CGPoint)
        case cropMove(CGRect, from: CGPoint)
        case cropResize(Annotation, Annotation.Handle)
    }

    var onResize: (() -> Void)?
    private let model: EditorModel
    private var gesture: Gesture?
    private var textView: NSTextView?
    private var editedText: Annotation?
    private let textUndoManager = UndoManager()

    init(model: EditorModel) {
        self.model = model
        super.init(frame: CGRect(origin: .zero, size: model.visibleRect.size))
        bounds = model.visibleRect
        model.onChange = { [weak self] in self?.refresh() }
        model.commitPendingText = { [weak self] in self?.finishText() }
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Imagem em edição")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) não é usado") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }

    private var zoom: CGFloat { enclosingScrollView?.magnification ?? 1 }
    private var tolerance: CGFloat { 6 / zoom }

    private func refresh() {
        let visible = model.visibleRect
        if bounds != visible {
            setFrameSize(visible.size)
            bounds = visible
            onResize?()
            window?.invalidateCursorRects(for: self)
        }
        styleTextView()
        needsDisplay = true
    }

    // MARK: - Desenho

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        var annotations = model.document.annotations
        if case .draw(let item) = gesture { annotations.append(item) }
        context.saveGState()
        context.clip(to: bounds)
        AnnotationRenderer.draw(
            annotations, base: model.base, scale: model.scale, in: context, hidden: editedText?.id
        )
        context.restoreGState()

        if model.tool == .crop, let crop = model.cropDraft {
            drawCrop(crop)
        } else if let selection = model.selection, editedText == nil {
            drawSelection(selection)
        }
    }

    private func drawSelection(_ annotation: Annotation) {
        if annotation.handles.isEmpty {
            NSColor.controlAccentColor.setStroke()
            let path = NSBezierPath(rect: annotation.bounds.insetBy(dx: -4 / zoom, dy: -4 / zoom))
            path.lineWidth = 1.5 / zoom
            path.stroke()
        }
        annotation.handles.forEach { drawHandle(at: annotation.position(of: $0)) }
    }

    private func drawCrop(_ crop: CGRect) {
        let outside = NSBezierPath(rect: bounds)
        outside.append(NSBezierPath(rect: crop))
        outside.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.5).setFill()
        outside.fill()
        NSColor.white.setStroke()
        let border = NSBezierPath(rect: crop)
        border.lineWidth = 1.5 / zoom
        border.stroke()
        let shape = Self.cropShape(crop)
        shape.handles.forEach { drawHandle(at: shape.position(of: $0)) }
    }

    private func drawHandle(at point: CGPoint) {
        let radius = 5 / zoom
        let path = NSBezierPath(ovalIn: CGRect(x: point.x, y: point.y, width: 0, height: 0)
            .insetBy(dx: -radius, dy: -radius))
        NSColor.white.setFill()
        path.fill()
        NSColor.controlAccentColor.setStroke()
        path.lineWidth = 1.5 / zoom
        path.stroke()
    }

    override func resetCursorRects() {
        let cursor: NSCursor = switch model.tool {
        case .select: .arrow
        case .text: .iBeam
        default: .crosshair
        }
        addCursorRect(visibleRect, cursor: cursor)
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        window?.invalidateCursorRects(for: self)
        let point = convert(event.locationInWindow, from: nil)
        if textView != nil {
            // O clique fora apenas conclui o texto.
            finishText()
            return
        }
        window?.makeFirstResponder(self)
        if model.tool == .crop { return beginCrop(at: point) }

        if let selection = model.selection, let handle = handle(of: selection, at: point) {
            model.beginGesture()
            gesture = .resize(selection, handle)
            return
        }
        let hit = Annotation.hitTest(model.document.annotations, at: point, tolerance: tolerance)
        // Textos e números já criados podem ser movidos com a própria ferramenta ativa.
        let grabs = model.tool == .select
            || (model.tool == .text && hit?.kind == .text) || (model.tool == .step && hit?.kind == .step)
        if grabs {
            model.select(hit)
            guard let hit else { return }
            if hit.kind == .text, event.clickCount == 2 { return editText(hit) }
            model.beginGesture()
            gesture = .move(hit, from: point)
            return
        }

        guard let kind = model.tool.annotationKind else { return }
        let new = Annotation(
            kind: kind, start: Point(point), end: Point(point), colorHex: model.colorHex,
            lineWidth: model.size.rawValue
        )
        switch kind {
        case .text: editText(new)
        case .step: model.add(new, name: model.tool.title)
        default:
            model.select(nil)
            gesture = .draw(new)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let gesture else { return }
        autoscroll(with: event)
        let point = convert(event.locationInWindow, from: nil)
        let constrained = event.modifierFlags.contains(.shift)
        switch gesture {
        case .draw(var item):
            item.end = Point(constrained
                ? Annotation.constrain(point, from: item.start.cgPoint, kind: item.kind) : point)
            self.gesture = .draw(item)
            needsDisplay = true
        case .move(var item, let start):
            item.translate(by: CGSize(width: point.x - start.x, height: point.y - start.y))
            model.preview(item)
        case .resize(var item, let handle):
            item.move(handle, to: point)
            model.preview(item)
        case .cropNew(let start):
            let rect = Geometry.rect(from: start, to: clamp(point))
            if rect.width >= 4, rect.height >= 4 { model.cropDraft = rect }
        case .cropMove(let rect, let start):
            let full = model.fullRect
            model.cropDraft = CGRect(
                x: min(max(rect.minX + point.x - start.x, 0), full.width - rect.width),
                y: min(max(rect.minY + point.y - start.y, 0), full.height - rect.height),
                width: rect.width, height: rect.height
            )
        case .cropResize(var shape, let handle):
            shape.move(handle, to: clamp(point))
            if shape.rect.width >= 4, shape.rect.height >= 4 { model.cropDraft = shape.rect }
        }
    }

    override func mouseUp(with event: NSEvent) {
        let finished = gesture
        gesture = nil
        switch finished {
        case .draw(let item):
            let length = hypot(item.end.x - item.start.x, item.end.y - item.start.y)
            if length * zoom >= 4 { model.add(item, name: model.tool.title) }
            needsDisplay = true
        case .move: model.endGesture(name: "Mover")
        case .resize: model.endGesture(name: "Redimensionar")
        default: break
        }
    }

    private func beginCrop(at point: CGPoint) {
        let current = model.cropDraft ?? model.fullRect
        let shape = Self.cropShape(current)
        if let handle = handle(of: shape, at: point) {
            gesture = .cropResize(shape, handle)
        } else if current != model.fullRect, current.contains(point) {
            gesture = .cropMove(current, from: point)
        } else {
            gesture = .cropNew(from: clamp(point))
        }
    }

    private static func cropShape(_ rect: CGRect) -> Annotation {
        Annotation(
            kind: .rectangle, start: Point(x: rect.minX, y: rect.minY), end: Point(x: rect.maxX, y: rect.maxY)
        )
    }

    private func handle(of annotation: Annotation, at point: CGPoint) -> Annotation.Handle? {
        annotation.handles.first {
            let position = annotation.position(of: $0)
            return hypot(position.x - point.x, position.y - point.y) <= 9 / zoom
        }
    }

    private func clamp(_ point: CGPoint) -> CGPoint {
        let full = model.fullRect
        return CGPoint(x: min(max(point.x, 0), full.width), y: min(max(point.y, 0), full.height))
    }

    // MARK: - Texto

    private func editText(_ annotation: Annotation) {
        editedText = annotation
        let view = NSTextView(frame: CGRect(origin: annotation.start.cgPoint, size: .zero))
        view.isRichText = false
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.size = CGSize(width: 10_000, height: 10_000)
        view.isHorizontallyResizable = true
        view.isVerticallyResizable = true
        view.minSize = CGSize(width: 20, height: 10)
        view.maxSize = CGSize(width: 10_000, height: 10_000)
        view.allowsUndo = true
        view.string = annotation.text ?? ""
        view.delegate = self
        view.setAccessibilityLabel("Texto da anotação")
        addSubview(view)
        textView = view
        styleTextView()
        window?.makeFirstResponder(view)
        view.selectAll(nil)
        needsDisplay = true
    }

    private func styleTextView() {
        guard let textView, var annotation = editedText else { return }
        annotation.lineWidth = model.size.rawValue
        annotation.colorHex = model.colorHex
        editedText = annotation
        let color = NSColor(hex: annotation.colorHex)
        textView.font = AnnotationRenderer.font(size: annotation.fontSize) as NSFont
        textView.textColor = color
        textView.insertionPointColor = color
        textView.sizeToFit()
    }

    private func finishText() {
        guard let view = textView, var annotation = editedText else { return }
        textView = nil
        editedText = nil
        let text = view.string.trimmingCharacters(in: .whitespacesAndNewlines)
        view.delegate = nil
        view.removeFromSuperview()
        textUndoManager.removeAllActions()
        window?.makeFirstResponder(self)

        annotation.text = text
        if let index = model.document.annotations.firstIndex(where: { $0.id == annotation.id }) {
            if text.isEmpty {
                model.select(annotation)
                model.deleteSelection()
            } else {
                model.perform("Editar texto") { $0.annotations[index] = annotation }
            }
        } else if !text.isEmpty {
            model.add(annotation, name: "Texto")
        }
        needsDisplay = true
    }

    func textDidEndEditing(_ notification: Notification) { finishText() }
    func undoManager(for view: NSTextView) -> UndoManager? { textUndoManager }

    /// Return ou Esc concluem; Shift + Return ou Option + Return quebram a linha.
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(insertNewline(_:)):
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { return false }
            finishText()
            return true
        case #selector(cancelOperation(_:)):
            finishText()
            return true
        default:
            return false
        }
    }

    // MARK: - Teclado e menus

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option])
        let key = event.charactersIgnoringModifiers?.lowercased()
        switch event.keyCode {
        case 53: // Esc
            if model.tool == .crop { model.cancelCrop() } else { model.select(nil) }
        case 36, 76: // Return
            if model.tool == .crop { model.finishCrop() }
        case 51, 117: // Apagar
            model.deleteSelection()
        default:
            if modifiers.isEmpty, let tool = EditorTool.allCases.first(where: { $0.key == key }) {
                model.choose(tool)
                window?.invalidateCursorRects(for: self)
            } else {
                super.keyDown(with: event)
            }
        }
    }

    @objc func delete(_ sender: Any?) { model.deleteSelection() }

    /// Durante a digitação, desfaz só o texto; fora dela, as alterações da captura.
    private var activeUndoManager: UndoManager { textView == nil ? model.undoManager : textUndoManager }
    @objc func undo(_ sender: Any?) { activeUndoManager.undo() }
    @objc func redo(_ sender: Any?) { activeUndoManager.redo() }
    @objc func zoomIn(_ sender: Any?) { enclosingScrollView?.animator().magnification *= 1.25 }
    @objc func zoomOut(_ sender: Any?) { enclosingScrollView?.animator().magnification /= 1.25 }
    @objc func zoomToFit(_ sender: Any?) { (enclosingScrollView as? CanvasScrollView)?.zoomToFit() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(delete(_:)): model.selectionID != nil
        case #selector(undo(_:)): activeUndoManager.canUndo
        case #selector(redo(_:)): activeUndoManager.canRedo
        default: true
        }
    }
}
