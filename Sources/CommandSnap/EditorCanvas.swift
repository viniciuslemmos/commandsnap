import AppKit
import CommandSnapCore
import SwiftUI

/// Drawing area with native zooming and scrolling.
struct EditorCanvas: NSViewRepresentable {
    let model: EditorModel

    func makeNSView(context: Context) -> CanvasScrollView { CanvasScrollView(model: model) }
    func updateNSView(_ view: CanvasScrollView, context: Context) {}
}

final class CanvasScrollView: NSScrollView {
    let canvas: CanvasView
    private let model: EditorModel
    /// Keeps the whole image visible as the window resizes, until the user picks a zoom level.
    private var isFitting = true
    private var fittedSize = CGSize.zero

    init(model: EditorModel) {
        self.model = model
        canvas = CanvasView(model: model)
        super.init(frame: .zero)
        contentView = CenteringClipView()
        documentView = canvas
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        allowsMagnification = true
        minMagnification = 0.01
        maxMagnification = 8
        backgroundColor = .underPageBackgroundColor
        canvas.onResize = { [weak self] in self?.zoomToFit() }
        model.performZoom = { [weak self] in self?.perform($0) }
        registerForDraggedTypes(ImageInput.pasteboardTypes)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: - Dropping images

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        ImageInput.isAvailable(in: sender.draggingPasteboard) ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { draggingEntered(sender) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let inputs = ImageInput.read(from: sender.draggingPasteboard)
        guard !inputs.isEmpty else { return false }
        model.addImages(inputs, at: canvas.convert(sender.draggingLocation, from: nil))
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        return true
    }

    // MARK: - Zoom

    override func layout() {
        super.layout()
        guard isFitting, bounds.size != fittedSize else { return }
        if fittedSize == .zero, showStart() { return }
        zoomToFit()
    }

    /// A scrolling capture would be too small to read as a whole, so it opens at its start.
    private func showStart() -> Bool {
        let size = canvas.frame.size, available = bounds.size, margin: CGFloat = 32
        guard max(size.width, size.height) > min(size.width, size.height) * 3,
              available.width > margin, available.height > margin
        else { return false }
        let fit = size.height > size.width ? (available.width - margin) / size.width : (available.height - margin) / size.height
        guard size.width * fit > available.width || size.height * fit > available.height else { return false }
        zoom(to: min(1, fit))
        canvas.scroll(canvas.bounds.origin)
        return true
    }

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        model.zoomDidChange(to: magnification)
    }

    func perform(_ command: ZoomCommand) {
        switch command {
        case .zoomIn: zoom(to: magnification * 1.25)
        case .zoomOut: zoom(to: magnification / 1.25)
        case .scale(let value): zoom(to: value)
        case .fit: zoomToFit()
        }
    }

    /// Shows the whole image without enlarging it past actual size.
    private func zoomToFit() {
        isFitting = true
        let margin: CGFloat = 32
        let size = canvas.frame.size
        // Uses `bounds` because `contentSize` varies with the scrollers, which a fitted image doesn't need.
        let available = bounds.size
        guard available.width > margin, available.height > margin, size.width > 0, size.height > 0 else { return }
        fittedSize = available
        magnification = min(
            1, (available.width - margin) / size.width, (available.height - margin) / size.height
        )
    }

    /// - Parameter point: point of the image that stays in place; the center by default.
    private func zoom(to value: CGFloat, around point: CGPoint? = nil) {
        isFitting = false
        let visible = contentView.bounds
        setMagnification(
            min(max(value, minMagnification), maxMagnification),
            centeredAt: point ?? CGPoint(x: visible.midX, y: visible.midY)
        )
    }

    override func magnify(with event: NSEvent) {
        isFitting = false
        super.magnify(with: event)
    }

    override func smartMagnify(with event: NSEvent) {
        isFitting = false
        super.smartMagnify(with: event)
    }

    /// Command-scroll zooms at the pointer, for people using a mouse.
    override func scrollWheel(with event: NSEvent) {
        guard event.modifierFlags.contains(.command) else { return super.scrollWheel(with: event) }
        let step = event.hasPreciseScrollingDeltas ? 0.01 : 0.1
        zoom(
            to: magnification * exp(event.scrollingDeltaY * step),
            around: contentView.convert(event.locationInWindow, from: nil)
        )
    }
}

private final class AnnotationTextView: NSTextView {
    var onEmptyDoubleClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, string.isEmpty { onEmptyDoubleClick?() } else { super.mouseDown(with: event) }
    }
}

/// Centers the image when it is smaller than the window.
private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let size = documentView?.frame.size else { return rect }
        if rect.width > size.width { rect.origin.x = (size.width - rect.width) / 2 }
        if rect.height > size.height { rect.origin.y = (size.height - rect.height) / 2 }
        return rect
    }
}

/// This view uses the original image's coordinates, even when cropped or zoomed.
final class CanvasView: NSView, NSTextViewDelegate, NSMenuItemValidation {
    private enum Gesture {
        case draw(Annotation)
        case move(Annotation, from: CGPoint)
        case resize(Annotation, Annotation.Handle)
        case cropMove(CGRect, from: CGPoint)
        case cropResize(CGRect, SelectionHandle)
    }

    var onResize: (() -> Void)?
    private let model: EditorModel
    private var gesture: Gesture?
    /// Line of text the highlighter is following.
    private var highlightedLine: CGRect?
    /// What the backdrop depends on, so it isn't drawn again with every annotation.
    private struct BackdropKey: Equatable {
        let backdrop: Backdrop, content: CGRect, crop: Rect?, orientation: Orientation?
    }
    private var backdropCache: (key: BackdropKey, image: CGImage)?
    /// Number added by the last click.
    private var clickedStep: UUID?
    private var textView: NSTextView?
    private var editedText: Annotation?
    private var liveText: LiveTextView?
    private let textUndoManager = UndoManager()

    init(model: EditorModel) {
        self.model = model
        super.init(frame: CGRect(origin: .zero, size: model.visibleRect.size))
        bounds = model.visibleRect
        model.onChange = { [weak self] in self?.refresh() }
        model.commitPendingText = { [weak self] in self?.finishText() }
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(String(localized: "Image being edited"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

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
        updateLiveText()
        needsDisplay = true
    }

    private func updateLiveText() {
        let isActive = model.tool == .selectText
        if let liveText, !isActive || liveText.document != model.document {
            liveText.close()
            self.liveText = nil
            window?.makeFirstResponder(self)
        }
        if isActive, liveText == nil {
            let view = LiveTextView(model: model)
            addSubview(view)
            liveText = view
        }
        window?.invalidateCursorRects(for: self)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        var document = model.document
        if case .draw(let item) = gesture {
            document.annotations.append(item)
            document.spotlightDimming = model.spotlightDimming
        }
        context.saveGState()
        let (shown, base, origin) = model.drawing(of: document)
        if let backdrop = model.visibleBackdrop {
            draw(backdrop, base: base, origin: origin, in: context)
            context.addPath(backdrop.contentPath(in: model.contentRect))
            context.clip()
        } else {
            context.clip(to: bounds)
        }
        context.saveGState()
        context.translateBy(x: origin.x, y: origin.y)
        AnnotationRenderer.draw(shown, base: base, images: model.images, in: context, hidden: editedText?.id)
        context.restoreGState()
        if let editedText, let textView {
            AnnotationRenderer.drawTextOutline(of: editedText, text: textView.string, in: context)
        }
        context.restoreGState()

        if model.tool == .crop, let crop = model.cropDraft {
            drawCrop(crop)
        } else if let selection = model.selection, editedText == nil {
            drawSelection(selection)
        }
    }

    /// - Parameter origin: where `base` starts in the coordinates of the original image.
    private func draw(_ backdrop: Backdrop, base: CGImage, origin: CGPoint, in context: CGContext) {
        let key = BackdropKey(
            backdrop: backdrop, content: model.contentRect, crop: model.document.crop, orientation: model.document.orientation
        )
        if backdropCache?.key != key {
            backdropCache = AnnotationRenderer.backdropImage(
                backdrop, base: base, content: model.contentRect.offsetBy(dx: -origin.x, dy: -origin.y), scale: model.scale, images: model.images
            ).map { (key, $0) }
        }
        guard let image = backdropCache?.image else { return }
        context.saveGState()
        context.interpolationQuality = .high
        context.translateBy(x: bounds.minX, y: bounds.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: bounds.size))
        context.restoreGState()
    }

    private func drawSelection(_ annotation: Annotation) {
        if annotation.handles.isEmpty {
            NSColor.controlAccentColor.setStroke()
            let margin = 4 / zoom + (annotation.isFreehand ? annotation.strokeWidth / 2 : 0)
            let path = NSBezierPath(rect: annotation.bounds.insetBy(dx: -margin, dy: -margin))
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
        SelectionHandle.all.forEach { drawHandle(at: $0.position(in: crop)) }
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
        case .select, .selectText: .arrow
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
            // Clicking outside only finishes the text. If there is none yet, this may be the rest of a double-click.
            let isEmpty = textView?.string.isEmpty == true
            finishText()
            if isEmpty, event.clickCount == 2 { switchToSelect(at: point) }
            return
        }
        window?.makeFirstResponder(self)
        if model.tool == .crop {
            return event.clickCount == 2 ? model.finishCrop() : beginCrop(at: point)
        }
        // With the text tool, double-clicking a text edits it.
        if event.clickCount == 2, model.tool != .select,
           model.tool != .text || hitTest(at: point)?.kind != .text {
            return switchToSelect(at: point)
        }

        if let selection = model.selection, let handle = handle(of: selection, at: point) {
            model.beginGesture()
            gesture = .resize(selection, handle)
            return
        }
        let hit = hitTest(at: point)
        // Existing text and numbers can be moved while their own tool is active.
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

        clickedStep = nil
        guard let kind = model.tool.annotationKind else { return }
        // Nothing shows over the backdrop, so drawings start at the edge of the capture and the others need a click inside.
        let content = model.contentRect
        if kind == .text || kind == .step, !content.contains(point) { return model.select(nil) }
        var new = model.makeAnnotation(kind, at: CGPoint(
            x: min(max(point.x, content.minX), content.maxX), y: min(max(point.y, content.minY), content.maxY)
        ))
        switch kind {
        case .text: editText(new)
        case .step:
            model.add(new, name: model.tool.title)
            clickedStep = new.id
        default:
            model.select(nil)
            highlightedLine = nil
            if kind == .highlighter, model.fitsHighlighter,
               let line = Annotation.line(at: new.start.cgPoint, in: model.textLines ?? [], tolerance: tolerance / 2) {
                new.fit(toLine: line)
                highlightedLine = line
            }
            gesture = .draw(new)
        }
    }

    private func hitTest(at point: CGPoint) -> Annotation? {
        Annotation.hitTest(model.document.layers, at: point, tolerance: tolerance)
    }

    /// Double-clicking leaves any drawing tool and selects what is under the pointer.
    private func switchToSelect(at point: CGPoint) {
        // The first click had already added a number.
        if model.tool == .step, let clickedStep, model.document.annotations.last?.id == clickedStep {
            model.undoManager.undo()
        }
        clickedStep = nil
        model.choose(.select)
        model.select(hitTest(at: point))
        window?.invalidateCursorRects(for: self)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let gesture else { return }
        autoscroll(with: event)
        let point = convert(event.locationInWindow, from: nil)
        let constrained = event.modifierFlags.contains(.shift)
        switch gesture {
        case .draw(var item):
            let target = constrained ? Annotation.constrain(point, from: item.start.cgPoint, kind: item.kind) : point
            // Leaving the line goes on by hand, from where it was.
            if let line = highlightedLine, abs(point.y - line.midY) > line.height * 1.5 { highlightedLine = nil }
            if let line = highlightedLine {
                item.straighten(to: CGPoint(x: point.x, y: line.midY))
            } else if !item.isFreehand {
                item.end = Point(target)
            } else if constrained {
                item.straighten(to: target)
            } else {
                item.extend(to: target, spacing: 1.5 / zoom)
            }
            self.gesture = .draw(item)
            needsDisplay = true
        case .move(var item, let start):
            item.translate(by: CGSize(width: point.x - start.x, height: point.y - start.y))
            model.preview(item)
        case .resize(var item, let handle):
            item.move(handle, to: point)
            model.preview(item)
        case .cropMove(let rect, let start):
            let moved = rect.offsetBy(dx: point.x - start.x, dy: point.y - start.y)
            model.drawCrop(Geometry.keep(Geometry.snap(moved, to: model.fullRect, within: snapping(event)), in: model.fullRect))
        case .cropResize(let rect, let handle):
            // Shift makes a square, as with the other tools.
            let ratio = model.cropRatio.value ?? (constrained ? 1 : nil)
            let result = Geometry.resize(
                rect, handle: handle, to: Geometry.snap(point, to: model.fullRect, within: snapping(event)), ratio: ratio,
                in: model.fullRect
            )
            if result.width >= 4, result.height >= 4 { model.drawCrop(result) }
        }
    }

    override func mouseUp(with event: NSEvent) {
        let finished = gesture
        gesture = nil
        switch finished {
        case .draw(let item):
            let length = hypot(item.end.x - item.start.x, item.end.y - item.start.y)
            // A freehand drawing may end where it started.
            if length * zoom >= 4 || (item.points?.count ?? 0) > 2 { model.add(item, name: model.tool.title) }
            needsDisplay = true
        case .move: model.endGesture(name: String(localized: "Move"))
        case .resize: model.endGesture(name: String(localized: "Resize"))
        default: break
        }
    }

    /// Selects what is under the pointer and offers to rearrange it.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard model.tool != .crop, model.tool != .selectText else { return nil }
        finishText()
        let point = convert(event.locationInWindow, from: nil)
        model.select(Annotation.hitTest(model.document.layers, at: point, tolerance: tolerance))
        return LayerMenu.make(for: model)
    }

    /// How close the crop has to be to the edges of the image to stick to them. Command turns it off.
    private func snapping(_ event: NSEvent) -> CGFloat { event.modifierFlags.contains(.command) ? 0 : 8 / zoom }

    private func beginCrop(at point: CGPoint) {
        let current = model.cropDraft ?? model.fullRect
        // Corners first: they overlap the sides in small areas.
        let handle = SelectionHandle.all.sorted { abs($0.x * $0.y) > abs($1.x * $1.y) }.first {
            let position = $0.position(in: current)
            return hypot(position.x - point.x, position.y - point.y) <= 9 / zoom
        }
        if let handle {
            gesture = .cropResize(current, handle)
        } else if current != model.fullRect, current.contains(point) {
            gesture = .cropMove(current, from: point)
        } else {
            gesture = .cropResize(CGRect(origin: clamp(point), size: .zero), SelectionHandle(x: 1, y: 1))
        }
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

    // MARK: - Text

    private func editText(_ annotation: Annotation) {
        editedText = annotation
        let view = AnnotationTextView(frame: CGRect(origin: annotation.start.cgPoint, size: .zero))
        view.onEmptyDoubleClick = { [weak self] in
            self?.finishText()
            self?.switchToSelect(at: annotation.start.cgPoint)
        }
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
        view.setAccessibilityLabel(String(localized: "Annotation text"))
        addSubview(view)
        textView = view
        styleTextView()
        window?.makeFirstResponder(view)
        view.selectAll(nil)
        needsDisplay = true
    }

    private func styleTextView() {
        guard let textView, var annotation = editedText else { return }
        annotation.lineWidth = model.lineWidth
        annotation.colorHex = model.colorHex
        annotation.textStyle = model.textStyle
        editedText = annotation
        let style = annotation.textStyle ?? .plain
        let look = AnnotationRenderer.textLook(style, colorHex: annotation.colorHex)
        let color = NSColor(cgColor: look.text) ?? .labelColor
        let font = AnnotationRenderer.font(size: annotation.fontSize, style: style) as NSFont
        textView.font = font
        textView.textColor = color
        textView.insertionPointColor = color
        textView.textContainerInset = annotation.textPadding
        textView.wantsLayer = true
        textView.layer?.backgroundColor = look.box
        textView.layer?.cornerRadius = look.box == nil ? 0 : annotation.textCornerRadius
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        textView.typingAttributes = attributes
        if let storage = textView.textStorage { storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length)) }
        textView.sizeToFit()
        needsDisplay = true
    }

    /// The outline is drawn here, behind the text view.
    func textDidChange(_ notification: Notification) { needsDisplay = true }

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
                model.perform(String(localized: "Edit Text")) { $0.annotations[index] = annotation }
            }
        } else if !text.isEmpty {
            model.add(annotation, name: String(localized: "Text"))
        }
        needsDisplay = true
    }

    func textDidEndEditing(_ notification: Notification) { finishText() }
    func undoManager(for view: NSTextView) -> UndoManager? { textUndoManager }

    /// Return or Esc finishes; Shift-Return or Option-Return inserts a line break.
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

    // MARK: - Keyboard and menus

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option])
        let key = event.charactersIgnoringModifiers?.lowercased()
        switch event.keyCode {
        case 53: // Esc
            switch model.tool {
            case .crop: model.cancelCrop()
            case .selectText: model.stopSelectingText()
            default: model.select(nil)
            }
        case 36, 76: // Return
            if model.tool == .crop { model.finishCrop() }
        case 51, 117: // Delete
            model.deleteSelection()
        default:
            if modifiers.isEmpty, let tool = EditorTool.drawingTools.first(where: { $0.key == key }) {
                model.choose(tool)
                window?.invalidateCursorRects(for: self)
            } else {
                super.keyDown(with: event)
            }
        }
    }

    @objc func delete(_ sender: Any?) { model.deleteSelection() }

    /// While typing, undoes only the text; otherwise, changes to the capture.
    private var activeUndoManager: UndoManager { textView == nil ? model.undoManager : textUndoManager }
    @objc func undo(_ sender: Any?) { activeUndoManager.undo() }
    @objc func redo(_ sender: Any?) { activeUndoManager.redo() }
    @objc func zoomIn(_ sender: Any?) { model.performZoom?(.zoomIn) }
    @objc func zoomOut(_ sender: Any?) { model.performZoom?(.zoomOut) }
    @objc func zoomToFit(_ sender: Any?) { model.performZoom?(.fit) }
    @objc func zoomToActualSize(_ sender: Any?) { model.performZoom?(.scale(1)) }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(delete(_:)):
            return model.selectionID != nil
        case #selector(undo(_:)):
            item.title = activeUndoManager.undoMenuItemTitle
            return activeUndoManager.canUndo
        case #selector(redo(_:)):
            item.title = activeUndoManager.redoMenuItemTitle
            return activeUndoManager.canRedo
        default:
            return true
        }
    }
}
