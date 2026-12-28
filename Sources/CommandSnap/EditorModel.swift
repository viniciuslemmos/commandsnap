import AppKit
import CommandSnapCore
import Observation
import VisionKit

enum EditorTool: String, Codable, CaseIterable, Identifiable {
    case select, arrow, line, pencil, highlighter, rectangle, ellipse, text, step, blur, spotlight, crop
    /// Has its own button instead of a place among the drawing tools.
    case selectText

    static let drawingTools = allCases.filter { $0 != .selectText }

    var id: Self { self }

    var title: String {
        switch self {
        case .select: String(localized: "Select")
        case .arrow: String(localized: "Arrow")
        case .line: String(localized: "Line")
        case .pencil: String(localized: "Pencil")
        case .highlighter: String(localized: "Highlighter")
        case .rectangle: String(localized: "Rectangle")
        case .ellipse: String(localized: "Ellipse")
        case .text: String(localized: "Text")
        case .step: String(localized: "Numbering")
        case .blur: String(localized: "Blur")
        case .spotlight: String(localized: "Spotlight")
        case .crop: String(localized: "Crop")
        case .selectText: String(localized: "Select Text")
        }
    }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .arrow: "arrow.up.right"
        case .line: "line.diagonal"
        case .pencil: "scribble"
        case .highlighter: "highlighter"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .text: "textformat"
        case .step: "1.circle"
        case .blur: "checkerboard.rectangle"
        case .spotlight: "flashlight.on.fill"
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
        case .pencil: "p"
        case .highlighter: "h"
        case .rectangle: "r"
        case .ellipse: "o"
        case .text: "t"
        case .step: "n"
        case .blur: "b"
        case .spotlight: "s"
        case .crop: "c"
        case .selectText: ""
        }
    }

    var annotationKind: Annotation.Kind? { Annotation.Kind(rawValue: rawValue) }
}

extension Annotation.Kind {
    var hasCorners: Bool { self == .rectangle || self == .spotlight || self == .image }
    var hasFill: Bool { self == .rectangle || self == .ellipse }
    var hasThickness: Bool { self != .image && self != .blur && self != .spotlight }
}

enum ZoomCommand {
    case zoomIn, zoomOut, fit
    /// 1 shows the capture at the size it had on screen.
    case scale(Double)
}

/// State of a capture open in the editor. Every change is written to the history.
@Observable
final class EditorModel {
    /// The capture, turned as the document says.
    private(set) var base: CGImage
    /// Added images, by name. Deleted ones stay here, so undo can bring them back.
    private(set) var images: [String: CGImage]
    let undoManager = UndoManager()
    private(set) var tool: EditorTool
    private(set) var document: CaptureDocument {
        didSet {
            if document.orientation != oldValue.orientation {
                base = AnnotationRenderer.turned(original, document.orientation) ?? original
                textLinesTask?.cancel()
                textLinesTask = nil
                textLines = nil
                findTextLines()
            }
        }
    }
    private(set) var selectionID: UUID?
    private(set) var colorHex: String
    private(set) var lineWidth: Double
    private(set) var arrowStyle: Annotation.ArrowStyle
    private(set) var cornerStyle: Annotation.CornerStyle
    private(set) var fillStyle: Annotation.FillStyle
    private(set) var fillOpacity: Double
    private(set) var textStyle: Annotation.TextStyle
    private(set) var blurStyle: Annotation.BlurStyle
    private(set) var blurIntensity: Double
    /// For the first spotlight of an image. After that, the document has its own.
    private var lastSpotlightDimming: Double
    /// Whether the form with the final size is open.
    var isResizing = false
    var isChoosingBackdrop = false
    private(set) var fitsHighlighter: Bool
    /// Proportions the crop is locked to.
    private(set) var cropRatio = AspectRatio.free
    /// What the user drew, so trying several proportions doesn't keep shrinking it.
    @ObservationIgnored private var cropBeforeRatio: CGRect?
    /// Lines of text of the capture, for the highlighter; `nil` until they are found.
    @ObservationIgnored private(set) var textLines: [CGRect]?
    @ObservationIgnored private var textLinesTask: Task<Void, Never>?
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
    @ObservationIgnored private let original: CGImage
    @ObservationIgnored private var isFinishing = false
    @ObservationIgnored private var toolBeforeText = EditorTool.select
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let store: CaptureStore
    @ObservationIgnored let preferences: Preferences
    @ObservationIgnored private var gestureStart: CaptureDocument?
    @ObservationIgnored private var lastCoalescingKey: String?
    @ObservationIgnored private var didReportSaveError = false
    @ObservationIgnored private var statusTask: Task<Void, Never>?
    /// File created by this editor; saving again updates the same file.
    @ObservationIgnored private var savedURL: URL?

    init(capture: StoredCapture, base original: CGImage, store: CaptureStore, preferences: Preferences = .shared) {
        let style = preferences.editorStyle
        tool = style.tool
        colorHex = style.tool.annotationKind.map { style[color: $0] } ?? style.colorHex
        lineWidth = style.tool.annotationKind.map { style[lineWidth: $0] } ?? EditorStyle.defaultLineWidth
        arrowStyle = style.arrowStyle
        cornerStyle = style.cornerStyle
        fillStyle = style.fillStyle ?? .outline
        fillOpacity = style.fillOpacity ?? Annotation.defaultFillOpacity
        textStyle = style.textStyle ?? .plain
        blurStyle = style.blurStyle ?? .soft
        blurIntensity = style.blurIntensity ?? EditorStyle.defaultBlurIntensity
        fitsHighlighter = style.fitsHighlighter ?? true
        lastSpotlightDimming = style.spotlightDimming ?? CaptureDocument.defaultSpotlightDimming
        document = capture.document
        folder = capture.folder
        images = store.images(for: capture.document, in: capture.folder)
        self.original = original
        base = AnnotationRenderer.turned(original, capture.document.orientation) ?? original
        self.store = store
        self.preferences = preferences
        lineWidth = max(lineWidth, minimumLineWidth)
        findTextLines()
    }

    var scale: Double { document.metadata.scale }
    var fullRect: CGRect {
        CGRect(x: 0, y: 0, width: Double(base.width) / scale, height: Double(base.height) / scale)
    }
    /// Part of the image visible in the editor. Shows the whole image while cropping.
    /// With a balanced backdrop, it also reaches beyond the crop.
    var contentRect: CGRect { tool == .crop ? fullRect : balancedArea ?? document.crop?.cgRect ?? fullRect }
    /// The same, with its backdrop, which extends beyond the image.
    var visibleRect: CGRect { visibleBackdrop?.frame(around: contentRect, scale: scale) ?? contentRect }
    var visibleBackdrop: Backdrop? { tool == .crop ? nil : document.backdrop }

    private struct BalanceKey: Equatable { let crop: Rect?, orientation: Orientation? }
    @ObservationIgnored private var marginsCache: (key: BalanceKey, margins: CaptureMargins?)?
    @ObservationIgnored private var balancedCache: (key: BalanceKey, area: CGRect, image: CGImage)?

    /// Visible area that leaves the content in the middle of the backdrop, if the user wants that.
    private var balancedArea: CGRect? {
        guard document.backdrop?.isBalanced == true else { return nil }
        let key = BalanceKey(crop: document.crop, orientation: document.orientation)
        if marginsCache?.key != key { marginsCache = (key, AnnotationRenderer.margins(of: document, base: base)) }
        guard let margins = marginsCache?.margins else { return nil }
        var document = document
        // The capture stays still under an annotation being dragged.
        if let gestureStart { document.annotations = gestureStart.annotations }
        return document.balancedArea(margins, base: CGSize(width: base.width, height: base.height))
    }

    /// What the canvas has to draw, and where, in the coordinates of the original image.
    func drawing(of document: CaptureDocument) -> (document: CaptureDocument, base: CGImage, origin: CGPoint) {
        guard tool != .crop, let area = balancedArea else { return (document, base, .zero) }
        let key = BalanceKey(crop: document.crop, orientation: document.orientation)
        if balancedCache?.key != key || balancedCache?.area != area {
            balancedCache = AnnotationRenderer.balancedBase(document, base: base, area: area).map { (key, area, $0) }
        }
        guard let image = balancedCache?.image else { return (document, base, .zero) }
        return (document.balanced(in: area), image, area.origin)
    }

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
        if let kind = newTool.annotationKind {
            preferences.editorStyle.tool = newTool
            useLastStyle(for: kind)
        }
        cropRatio = .free
        cropBeforeRatio = nil
        findTextLines()
        cropDraft = newTool == .crop ? document.crop?.cgRect ?? fullRect : nil
        onChange?()
    }

    /// Selecting an annotation shows its style in the controls; a new one starts from the last style chosen.
    private func useLastStyle(for kind: Annotation.Kind) {
        let style = preferences.editorStyle
        colorHex = style[color: kind]
        arrowStyle = style.arrowStyle
        cornerStyle = style.cornerStyle
        fillStyle = style.fillStyle ?? .outline
        fillOpacity = style.fillOpacity ?? Annotation.defaultFillOpacity
        lineWidth = max(style[lineWidth: kind], minimumLineWidth)
        textStyle = style.textStyle ?? .plain
        blurStyle = style.blurStyle ?? .soft
        blurIntensity = style.blurIntensity ?? EditorStyle.defaultBlurIntensity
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
            if annotation.kind == .text { textStyle = annotation.textStyle ?? .plain }
            if annotation.kind == .arrow { arrowStyle = annotation.arrowStyle ?? .straight }
            if annotation.kind.hasCorners { cornerStyle = annotation.cornerStyle ?? .square }
            if annotation.kind.hasFill {
                fillStyle = annotation.fillStyle ?? .outline
                fillOpacity = annotation.fillOpacity ?? Annotation.defaultFillOpacity
            }
            if annotation.kind == .blur {
                blurStyle = annotation.blurStyle ?? .soft
                blurIntensity = annotation.effectiveBlurIntensity
            }
        }
        onChange?()
    }

    func setColor(_ hex: String) {
        guard hex != colorHex else { return }
        colorHex = hex
        if let kind = styledKind { preferences.editorStyle[color: kind] = hex } else { preferences.editorStyle.colorHex = hex }
        // The color picker sends many values in a row: they all become a single undo step.
        updateSelection(String(localized: "Color"), coalescing: "color") { $0.colorHex = hex }
        onChange?()
    }

    func setLineWidth(_ width: Double) {
        guard width != lineWidth else { return }
        lineWidth = width
        if let kind = styledKind { preferences.editorStyle[lineWidth: kind] = width }
        updateSelection(String(localized: "Thickness"), coalescing: "lineWidth") { $0.lineWidth = width }
        onChange?()
    }

    func setArrowStyle(_ style: Annotation.ArrowStyle) {
        arrowStyle = style
        preferences.editorStyle.arrowStyle = style
        if selection?.kind == .arrow {
            updateSelection(String(localized: "Arrow Style")) { $0.arrowStyle = style }
        }
        onChange?()
    }

    func setTextStyle(_ style: Annotation.TextStyle) {
        textStyle = style
        preferences.editorStyle.textStyle = style
        if selection?.kind == .text {
            updateSelection(String(localized: "Text Style")) { $0.textStyle = style }
        }
        onChange?()
    }

    func setCornerStyle(_ style: Annotation.CornerStyle) {
        cornerStyle = style
        if selection?.kind == .image {
            preferences.editorStyle.imageCornerStyle = style
        } else {
            preferences.editorStyle.cornerStyle = style
        }
        if selection?.kind.hasCorners == true {
            updateSelection(String(localized: "Corner Style")) { $0.cornerStyle = style }
        }
        onChange?()
    }

    /// A filled shape can do without an outline; anything else would disappear.
    var minimumLineWidth: Double { styledKind?.hasFill == true && fillStyle != .outline ? 0 : 1 }

    func setFillStyle(_ style: Annotation.FillStyle) {
        fillStyle = style
        preferences.editorStyle.fillStyle = style
        lineWidth = max(lineWidth, minimumLineWidth)
        let width = lineWidth
        if selection?.kind.hasFill == true {
            updateSelection(String(localized: "Fill Style")) {
                $0.fillStyle = style
                $0.lineWidth = width
            }
        }
        onChange?()
    }

    func setFillOpacity(_ value: Double) {
        guard value != fillOpacity else { return }
        fillOpacity = value
        preferences.editorStyle.fillOpacity = value
        if selection?.kind.hasFill == true {
            updateSelection(String(localized: "Opacity"), coalescing: "fillOpacity") { $0.fillOpacity = value }
        }
    }

    func setBlurStyle(_ style: Annotation.BlurStyle) {
        blurStyle = style
        preferences.editorStyle.blurStyle = style
        if selection?.kind == .blur {
            // Blur from earlier versions has the color of the other tools, which was never visible.
            let color = preferences.editorStyle[color: .blur]
            updateSelection(String(localized: "Blur Style")) {
                if $0.blurStyle == nil { $0.colorHex = color }
                $0.blurStyle = style
            }
            colorHex = selection?.colorHex ?? colorHex
        }
        onChange?()
    }

    func setBlurIntensity(_ value: Double) {
        guard value != blurIntensity else { return }
        blurIntensity = value
        preferences.editorStyle.blurIntensity = value
        if selection?.kind == .blur {
            updateSelection(String(localized: "Intensity"), coalescing: "blurIntensity") { $0.blurIntensity = value }
        }
    }

    func setFitsHighlighter(_ fits: Bool) {
        fitsHighlighter = fits
        preferences.editorStyle.fitsHighlighter = fits
        findTextLines()
    }

    /// Takes a moment, so it starts as soon as the highlighter is chosen.
    private func findTextLines() {
        guard tool == .highlighter, fitsHighlighter, textLines == nil, textLinesTask == nil else { return }
        let image = base, scale = scale
        textLinesTask = Task { [weak self] in
            // Without them, the highlighter uses the chosen thickness.
            let lines = (try? await TextRecognizer.lines(in: image, languages: Locale.preferredLanguages)) ?? []
            guard !Task.isCancelled else { return }
            self?.textLines = lines.map {
                CGRect(x: $0.minX / scale, y: $0.minY / scale, width: $0.width / scale, height: $0.height / scale)
            }
        }
    }

    /// How much spotlights darken what is around them.
    var spotlightDimming: Double {
        document.annotations.contains { $0.kind == .spotlight }
            ? document.spotlightDimming ?? CaptureDocument.defaultSpotlightDimming : lastSpotlightDimming
    }

    func setSpotlightDimming(_ value: Double) {
        guard value != spotlightDimming else { return }
        lastSpotlightDimming = value
        preferences.editorStyle.spotlightDimming = value
        if document.annotations.contains(where: { $0.kind == .spotlight }) {
            perform(String(localized: "Intensity"), coalescing: "spotlightDimming") { $0.spotlightDimming = value }
        }
    }

    /// A new annotation with the current style.
    func makeAnnotation(_ kind: Annotation.Kind, at point: CGPoint) -> Annotation {
        Annotation(
            kind: kind, start: Point(point), end: Point(point), colorHex: colorHex, lineWidth: lineWidth,
            arrowStyle: kind == .arrow ? arrowStyle : nil,
            cornerStyle: kind.hasCorners ? cornerStyle : nil,
            fillStyle: kind.hasFill ? fillStyle : nil,
            fillOpacity: kind.hasFill ? fillOpacity : nil,
            blurStyle: kind == .blur ? blurStyle : nil,
            blurIntensity: kind == .blur ? blurIntensity : nil,
            textStyle: kind == .text ? textStyle : nil
        )
    }

    /// Whether the color changes anything in the current tool or selection.
    var usesColor: Bool {
        switch styledKind {
        case .blur: blurStyle == .solid
        case .image, .spotlight: false
        default: true
        }
    }

    func moveSelection(_ move: CaptureDocument.LayerMove) {
        guard let selectionID else { return }
        perform(move.title) { $0.move(selectionID, move) }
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
        let dimming = spotlightDimming
        perform(name) {
            $0.annotations.append(annotation)
            if annotation.kind == .spotlight { $0.spotlightDimming = dimming }
        }
        // A drawing usually takes several strokes, and a frame around each one would be in the way.
        select(annotation.isFreehand ? nil : annotation)
    }

    /// - Parameter center: where to place them, or `nil` for the middle of the image.
    func addImages(_ inputs: [ImageInput], at center: CGPoint? = nil) {
        guard !inputs.isEmpty else { return }
        Task {
            var failure: Error?
            for (index, input) in inputs.enumerated() {
                do {
                    let (data, image) = try await Self.read(input)
                    let name = try store.addImage(data, to: folder)
                    images[name] = image
                    // Ready to be moved, and never on top of each other.
                    choose(.select)
                    addImage(image, name: name, at: center, offset: Double(index) * 24)
                } catch {
                    failure = error
                }
            }
            if let failure {
                Alerts.show(title: String(localized: "Couldn’t add the image"), message: failure.localizedDescription)
            }
        }
    }

    private func addImage(_ image: CGImage, name: String, at center: CGPoint?, offset: Double) {
        let area = contentRect
        // Same resolution as the capture, unless that would cover most of it.
        let size = Geometry.fit(
            CGSize(width: Double(image.width) / scale, height: Double(image.height) / scale),
            within: CGSize(width: area.width * 0.6, height: area.height * 0.6)
        )
        let middle = center ?? CGPoint(x: area.midX, y: area.midY)
        let x = min(max(middle.x + offset - size.width / 2, area.minX), area.maxX - size.width)
        let y = min(max(middle.y + offset - size.height / 2, area.minY), area.maxY - size.height)
        add(
            Annotation(
                kind: .image, start: Point(x: x, y: y), end: Point(x: x + size.width, y: y + size.height),
                cornerStyle: preferences.editorStyle.imageCornerStyle, imageName: name
            ),
            name: String(localized: "Add Image")
        )
    }

    @concurrent
    private static func read(_ input: ImageInput) async throws -> (Data, CGImage) {
        let data = try input.load()
        guard let image = ImageExport.decode(data) else { throw CocoaError(.fileReadCorruptFile) }
        return (data, image)
    }

    /// Once the editor closes, undo can no longer bring back deleted images.
    func close() {
        commitPendingText?()
        textLinesTask?.cancel()
        if tool == .crop { applyCropDraft() }
        store.removeUnusedImages(for: document, in: folder)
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
        onChange?()
    }

    private func registerUndo(to previous: CaptureDocument, name: String) {
        // One group per change, whatever triggered it.
        undoManager.groupsByEvent = false
        undoManager.beginUndoGrouping()
        defer { undoManager.endUndoGrouping() }
        undoManager.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.registerUndo(to: model.document, name: name)
                let changesBackdrop = model.document.backdrop != previous.backdrop
                model.document = previous
                if changesBackdrop { model.rememberBackdrop() }
                model.lastCoalescingKey = nil
                // Also brings the style controls up to date.
                model.select(model.selection)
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

    /// Locks the crop to some proportions, fitting it in what the user had drawn.
    func setCropRatio(_ ratio: AspectRatio) {
        let drawn = cropBeforeRatio ?? cropDraft ?? fullRect
        cropBeforeRatio = drawn
        cropRatio = ratio
        cropDraft = ratio.value.map { Geometry.fit(drawn, ratio: $0) } ?? drawn
    }

    /// Set by dragging, unlike the ones that come from choosing proportions.
    func drawCrop(_ rect: CGRect) {
        cropBeforeRatio = nil
        cropDraft = rect
    }

    func cropWholeImage() {
        cropRatio = .free
        drawCrop(fullRect)
    }

    func finishCrop() { choose(.select) }

    func cancelCrop() {
        cropDraft = nil
        choose(.select)
    }

    // MARK: - Whole image

    func turn(_ turn: Turn) {
        commitPendingText?()
        if tool == .crop { finishCrop() }
        let size = fullRect.size
        perform(turn.title) { $0.turn(turn, size: size) }
    }

    /// Final size in pixels.
    var outputSize: CGSize { document.outputSize(base: CGSize(width: base.width, height: base.height)) }

    /// Final size in pixels, without resizing.
    var originalSize: CGSize {
        var document = document
        document.resizeFactor = nil
        return document.outputSize(base: CGSize(width: base.width, height: base.height))
    }

    func resize(by factor: Double) {
        perform(String(localized: "Resize Image")) { $0.resizeFactor = abs(factor - 1) < 0.000_1 ? nil : factor }
    }

    // MARK: - Backdrop

    /// Starts from the last one used, if the capture has none.
    func changeBackdrop(coalescing key: String? = nil, _ change: (inout Backdrop) -> Void) {
        var backdrop = document.backdrop ?? preferences.editorStyle.lastBackdrop
        change(&backdrop)
        perform(String(localized: "Background"), coalescing: key.map { "backdrop." + $0 }) { $0.backdrop = backdrop }
        rememberBackdrop()
    }

    func removeBackdrop() {
        perform(String(localized: "Remove Background")) { $0.backdrop = nil }
        rememberBackdrop()
    }

    /// The next captures get the same background, or none, until it changes again.
    private func rememberBackdrop() {
        preferences.addsBackdrop = document.backdrop != nil
        guard var backdrop = document.backdrop else { return }
        if let name = backdrop.imageName {
            do {
                try store.keepBackdropImage(named: name, from: folder)
            } catch {
                backdrop.imageName = nil
            }
        } else {
            store.removeBackdropImage()
        }
        preferences.editorStyle.lastBackdrop = backdrop
    }

    func setBackdropImage(_ input: ImageInput) {
        Task {
            do {
                let (data, image) = try await Self.read(input)
                let name = try store.addImage(data, to: folder)
                images[name] = image
                changeBackdrop { $0.imageName = name }
                // Back to the options, to adjust the rest.
                isChoosingBackdrop = true
            } catch {
                Alerts.show(title: String(localized: "Couldn’t add the image"), message: error.localizedDescription)
            }
        }
    }

    // MARK: - Export

    func writeEditableFile(to url: URL) {
        let document = document
        Task {
            do {
                try await CaptureFiles.write(document, folder: folder, store: store, to: url)
                show(String(localized: "Saved to \(url.deletingLastPathComponent().displayName)"))
            } catch {
                Alerts.show(title: String(localized: "Couldn’t save"), message: error.localizedDescription)
            }
        }
    }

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

    func copyCodes(_ codes: [String]) {
        guard Clipboard.copy(text: codes.joined(separator: "\n")) else {
            return Alerts.show(title: String(localized: "Couldn’t copy"), message: String(localized: "Try again."))
        }
        show(String(localized: "QR Code copied"))
    }

    func save() {
        export { model, _, data in
            do {
                let url = try AppFolders.save(png: data, named: model.document.imageFileName, replacing: model.savedURL)
                model.savedURL = url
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
        let document = document, base = base, images = images
        Task {
            do {
                let (image, data) = try await Self.png(document, base: base, images: images)
                completion(self, image, data)
            } catch {
                isFinishing = false
                Alerts.show(title: String(localized: "Couldn’t create the image"), message: error.localizedDescription)
            }
        }
    }

    @concurrent
    static func render(
        _ document: CaptureDocument, base: CGImage, images: [String: CGImage]
    ) async throws -> CGImage {
        try AnnotationRenderer.render(document, base: base, images: images)
    }

    @concurrent
    private static func png(
        _ document: CaptureDocument, base: CGImage, images: [String: CGImage]
    ) async throws -> (CGImage, Data) {
        let image = try await render(document, base: base, images: images)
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
