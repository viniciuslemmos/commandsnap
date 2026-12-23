import AppKit
import CommandSnapCore
import Observation
import VisionKit

enum EditorTool: String, CaseIterable, Identifiable {
    case select, arrow, line, rectangle, ellipse, text, step, blur, crop
    /// Has its own button instead of a place among the drawing tools.
    case selectText

    static let drawingTools = allCases.filter { $0 != .selectText }

    var id: Self { self }

    var title: String {
        switch self {
        case .select: String(localized: "Select")
        case .arrow: String(localized: "Arrow")
        case .line: String(localized: "Line")
        case .rectangle: String(localized: "Rectangle")
        case .ellipse: String(localized: "Ellipse")
        case .text: String(localized: "Text")
        case .step: String(localized: "Numbering")
        case .blur: String(localized: "Blur")
        case .crop: String(localized: "Crop")
        case .selectText: String(localized: "Select Text")
        }
    }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .arrow: "arrow.up.right"
        case .line: "line.diagonal"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .text: "textformat"
        case .step: "1.circle"
        case .blur: "checkerboard.rectangle"
        case .crop: "crop"
        case .selectText: "text.viewfinder"
        }
    }

    /// Single key that picks a drawing tool.
    var key: String {
        switch self {
        case .select: "v"
        case .arrow: "a"
        case .line: "l"
        case .rectangle: "r"
        case .ellipse: "o"
        case .text: "t"
        case .step: "n"
        case .blur: "b"
        case .crop: "c"
        case .selectText: ""
        }
    }

    var annotationKind: Annotation.Kind? { Annotation.Kind(rawValue: rawValue) }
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
        let image = NSImage(size: NSSize(width: 24, height: 14), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            // Drawn at twice the size, so the heads keep their proportions.
            context.scaleBy(x: 0.5, y: 0.5)
            let y = self == .curved ? 22.0 : 14.0
            let arrow = Annotation(
                kind: .arrow, start: Point(x: 3, y: y), end: Point(x: 45, y: y), lineWidth: self == .tapered ? 4 : 2.5,
                arrowStyle: self, bend: -0.35
            )
            AnnotationRenderer.drawArrow(arrow, in: context)
            return true
        }
        image.isTemplate = true
        return image
    }
}

enum ZoomCommand {
    case zoomIn, zoomOut, fit
    /// 1 shows the capture at the size it had on screen.
    case scale(Double)
}

/// State of a capture open in the editor. Every change is written to the history.
@Observable
final class EditorModel {
    let base: CGImage
    let undoManager = UndoManager()
    private(set) var tool: EditorTool = .arrow
    private(set) var document: CaptureDocument
    private(set) var selectionID: UUID?
    private(set) var colorHex = "#FF3B30"
    private(set) var lineWidth = 5.0
    private(set) var arrowStyle = Annotation.ArrowStyle.straight
    /// Crop being adjusted; only takes effect once applied.
    var cropDraft: CGRect? { didSet { onChange?() } }
    var status: String?
    /// `nil` while the text is being read.
    var textSelection: TextSelection?
    private(set) var zoom = 1.0

    @ObservationIgnored var onChange: (() -> Void)?
    /// Finishes any text being edited before switching tools or exporting.
    @ObservationIgnored var commitPendingText: (() -> Void)?
    @ObservationIgnored var performZoom: ((ZoomCommand) -> Void)?
    /// Receives the final document and image when the user finishes editing.
    @ObservationIgnored var onDone: ((CaptureDocument, CGImage, Data) -> Void)?
    /// Receives the image as it is now, to pin it to the screen.
    @ObservationIgnored var onPin: ((CaptureDocument, CGImage, Data) -> Void)?
    @ObservationIgnored private var isFinishing = false
    @ObservationIgnored private var toolBeforeText = EditorTool.select
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let store: CaptureStore
    @ObservationIgnored private var gestureStart: CaptureDocument?
    @ObservationIgnored private var lastCoalescingKey: String?
    @ObservationIgnored private var didReportSaveError = false
    @ObservationIgnored private var statusTask: Task<Void, Never>?
    /// File created by this editor; saving again updates the same file.
    @ObservationIgnored private var savedURL: URL?

    init(capture: StoredCapture, base: CGImage, store: CaptureStore) {
        document = capture.document
        folder = capture.folder
        self.base = base
        self.store = store
    }

    var scale: Double { document.metadata.scale }
    var fullRect: CGRect {
        CGRect(x: 0, y: 0, width: Double(base.width) / scale, height: Double(base.height) / scale)
    }
    /// Part of the image visible in the editor. Shows the whole image while cropping.
    var visibleRect: CGRect { tool == .crop ? fullRect : document.crop?.cgRect ?? fullRect }
    var selection: Annotation? { document.annotations.first { $0.id == selectionID } }

    /// Called by the canvas during layout, so the change is published afterwards.
    func zoomDidChange(to value: Double) {
        Task { if abs(zoom - value) > 0.0005 { zoom = value } }
    }

    // MARK: - Tools and style

    func choose(_ newTool: EditorTool) {
        commitPendingText?()
        guard newTool != tool else { return }
        if tool == .crop { applyCropDraft() }
        tool = newTool
        selectionID = nil
        cropDraft = newTool == .crop ? document.crop?.cgRect ?? fullRect : nil
        onChange?()
    }

    func startSelectingText() {
        guard tool != .selectText else { return }
        // Some Macs don't support Live Text: copy everything instead.
        guard ImageAnalyzer.isSupported else {
            return export { _, image, _ in TextCopier.shared.copyText(from: image) }
        }
        toolBeforeText = tool == .crop ? .select : tool
        choose(.selectText)
    }

    func stopSelectingText() {
        if tool == .selectText { choose(toolBeforeText) }
    }

    func select(_ annotation: Annotation?) {
        selectionID = annotation?.id
        lastCoalescingKey = nil
        if let annotation {
            colorHex = annotation.colorHex
            lineWidth = annotation.lineWidth
            if annotation.kind == .arrow { arrowStyle = annotation.arrowStyle ?? .straight }
        }
        onChange?()
    }

    func setColor(_ hex: String) {
        guard hex != colorHex else { return }
        colorHex = hex
        // The color picker sends many values in a row: they all become a single undo step.
        updateSelection(String(localized: "Color"), coalescing: "color") { $0.colorHex = hex }
        onChange?()
    }

    func setLineWidth(_ width: Double) {
        guard width != lineWidth else { return }
        lineWidth = width
        updateSelection(String(localized: "Thickness"), coalescing: "lineWidth") { $0.lineWidth = width }
        onChange?()
    }

    func setArrowStyle(_ style: Annotation.ArrowStyle) {
        arrowStyle = style
        if selection?.kind == .arrow {
            updateSelection(String(localized: "Arrow Style")) { $0.arrowStyle = style }
        }
        onChange?()
    }

    /// Kind of annotation the style controls apply to.
    var styledKind: Annotation.Kind? { selection?.kind ?? tool.annotationKind }

    private func updateSelection(_ name: String, coalescing key: String? = nil, _ change: (inout Annotation) -> Void) {
        guard let index = document.annotations.firstIndex(where: { $0.id == selectionID }) else { return }
        perform(name, coalescing: key) { change(&$0.annotations[index]) }
    }

    // MARK: - Changes

    func perform(_ name: String, coalescing key: String? = nil, _ change: (inout CaptureDocument) -> Void) {
        var updated = document
        change(&updated)
        guard updated != document else { return }
        if key == nil || key != lastCoalescingKey { registerUndo(to: document, name: name) }
        lastCoalescingKey = key
        document = updated
        persist()
        onChange?()
    }

    func add(_ annotation: Annotation, name: String) {
        perform(name) { $0.annotations.append(annotation) }
        select(annotation)
    }

    func deleteSelection() {
        guard let id = selectionID else { return }
        perform(String(localized: "Delete")) { $0.annotations.removeAll { $0.id == id } }
        select(nil)
    }

    /// Changes show up live while dragging and become a single undo step at the end.
    func beginGesture() { gestureStart = document }

    func preview(_ annotation: Annotation) {
        guard let index = document.annotations.firstIndex(where: { $0.id == annotation.id }) else { return }
        document.annotations[index] = annotation
        onChange?()
    }

    func endGesture(name: String) {
        guard let start = gestureStart else { return }
        gestureStart = nil
        guard start != document else { return }
        registerUndo(to: start, name: name)
        lastCoalescingKey = nil
        persist()
    }

    private func registerUndo(to previous: CaptureDocument, name: String) {
        // One group per change, whatever triggered it.
        undoManager.groupsByEvent = false
        undoManager.beginUndoGrouping()
        defer { undoManager.endUndoGrouping() }
        undoManager.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.registerUndo(to: model.document, name: name)
                model.document = previous
                model.lastCoalescingKey = nil
                if model.selection == nil { model.selectionID = nil }
                if model.tool == .crop { model.cropDraft = previous.crop?.cgRect ?? model.fullRect }
                model.persist()
                model.onChange?()
            }
        }
        undoManager.setActionName(name)
    }

    private func persist() {
        do {
            try store.update(document, in: folder)
        } catch {
            guard !didReportSaveError else { return }
            didReportSaveError = true
            Alerts.show(
                title: String(localized: "Changes aren’t being saved to the history"),
                message: String(localized: "Copy or save the image before closing. \(error.localizedDescription)")
            )
        }
    }

    // MARK: - Crop

    func applyCropDraft() {
        guard let draft = cropDraft else { return }
        let rect = Geometry.alignToPixels(draft, scale: scale).intersection(fullRect)
        guard rect.width >= 1, rect.height >= 1 else { return }
        perform(String(localized: "Crop")) { $0.crop = rect == fullRect ? nil : Rect(rect) }
    }

    func finishCrop() { choose(.select) }

    func cancelCrop() {
        cropDraft = nil
        choose(.select)
    }

    // MARK: - Export

    func copy() {
        export { model, _, data in
            guard Clipboard.copy(png: data) else {
                return Alerts.show(title: String(localized: "Couldn’t copy"), message: String(localized: "Try again."))
            }
            model.show(String(localized: "Copied"))
        }
    }

    func copyText(_ text: String) {
        guard Clipboard.copy(text: text) else {
            return Alerts.show(title: String(localized: "Couldn’t copy"), message: String(localized: "Try again."))
        }
        show(String(localized: "Text copied"))
    }

    func save() {
        export { model, _, data in
            do {
                let url: URL
                if let saved = model.savedURL {
                    try data.write(to: saved, options: .atomic)
                    url = saved
                } else {
                    url = try AppFolders.save(png: data, named: model.document.imageFileName)
                    model.savedURL = url
                }
                model.show(String(localized: "Saved to \(url.deletingLastPathComponent().displayName)"))
            } catch {
                Alerts.show(title: String(localized: "Couldn’t save"), message: error.localizedDescription)
            }
        }
    }

    func pin() { export { model, image, data in model.onPin?(model.document, image, data) } }

    func done() {
        guard !isFinishing else { return }
        isFinishing = true
        export { model, image, data in model.onDone?(model.document, image, data) }
    }

    private func export(_ completion: @escaping (EditorModel, CGImage, Data) -> Void) {
        commitPendingText?()
        if tool == .crop { finishCrop() }
        let document = document, base = base
        Task {
            do {
                let (image, data) = try await Self.png(document, base: base)
                completion(self, image, data)
            } catch {
                isFinishing = false
                Alerts.show(title: String(localized: "Couldn’t create the image"), message: error.localizedDescription)
            }
        }
    }

    @concurrent
    static func render(_ document: CaptureDocument, base: CGImage) async throws -> CGImage {
        try AnnotationRenderer.render(document, base: base)
    }

    @concurrent
    private static func png(_ document: CaptureDocument, base: CGImage) async throws -> (CGImage, Data) {
        let image = try await render(document, base: base)
        return (image, try ImageExport.png(from: image, scale: document.metadata.scale))
    }

    private func show(_ message: String) {
        status = message
        statusTask?.cancel()
        statusTask = Task {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { status = nil }
        }
    }
}
