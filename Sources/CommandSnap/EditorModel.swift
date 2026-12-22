import AppKit
import CommandSnapCore
import Observation

enum EditorTool: String, CaseIterable, Identifiable {
    case select, arrow, line, rectangle, ellipse, text, step, blur, crop

    var id: Self { self }

    var title: String {
        switch self {
        case .select: "Selecionar"
        case .arrow: "Seta"
        case .line: "Linha"
        case .rectangle: "Retângulo"
        case .ellipse: "Elipse"
        case .text: "Texto"
        case .step: "Numeração"
        case .blur: "Desfoque"
        case .crop: "Recortar"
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
        case .blur: "eye.slash"
        case .crop: "crop"
        }
    }

    /// Tecla única que escolhe a ferramenta.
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
        }
    }

    var annotationKind: Annotation.Kind? { Annotation.Kind(rawValue: rawValue) }
}

enum AnnotationSize: Double, CaseIterable, Identifiable {
    case small = 3, medium = 5, large = 8

    var id: Self { self }

    var title: String {
        switch self {
        case .small: "Pequeno"
        case .medium: "Médio"
        case .large: "Grande"
        }
    }
}

/// Estado de uma captura aberta no editor. Cada alteração é gravada no histórico.
@Observable
final class EditorModel {
    let base: CGImage
    let undoManager = UndoManager()
    private(set) var tool: EditorTool = .arrow
    private(set) var document: CaptureDocument
    private(set) var selectionID: UUID?
    private(set) var colorHex = "#FF3B30"
    private(set) var size = AnnotationSize.medium
    /// Recorte em ajuste; só vale depois de aplicado.
    var cropDraft: CGRect? { didSet { onChange?() } }
    var status: String?

    @ObservationIgnored var onChange: (() -> Void)?
    /// Conclui um texto em edição antes de trocar de ferramenta ou exportar.
    @ObservationIgnored var commitPendingText: (() -> Void)?
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let store: CaptureStore
    @ObservationIgnored private var gestureStart: CaptureDocument?
    @ObservationIgnored private var lastCoalescingKey: String?
    @ObservationIgnored private var didReportSaveError = false
    @ObservationIgnored private var statusTask: Task<Void, Never>?
    /// Arquivo criado por este editor; salvar de novo atualiza o mesmo arquivo.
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
    /// Parte da imagem visível no editor. Ao recortar, mostra a imagem inteira.
    var visibleRect: CGRect { tool == .crop ? fullRect : document.crop?.cgRect ?? fullRect }
    var selection: Annotation? { document.annotations.first { $0.id == selectionID } }

    // MARK: - Ferramentas e estilo

    func choose(_ newTool: EditorTool) {
        commitPendingText?()
        guard newTool != tool else { return }
        if tool == .crop { applyCropDraft() }
        tool = newTool
        selectionID = nil
        cropDraft = newTool == .crop ? document.crop?.cgRect ?? fullRect : nil
        onChange?()
    }

    func select(_ annotation: Annotation?) {
        selectionID = annotation?.id
        lastCoalescingKey = nil
        if let annotation {
            colorHex = annotation.colorHex
            size = AnnotationSize.allCases.min {
                abs($0.rawValue - annotation.lineWidth) < abs($1.rawValue - annotation.lineWidth)
            } ?? .medium
        }
        onChange?()
    }

    func setColor(_ hex: String) {
        guard hex != colorHex else { return }
        colorHex = hex
        // O seletor de cores envia vários valores seguidos: tudo vira um único "Desfazer".
        updateSelection("Cor", coalescing: "color") { $0.colorHex = hex }
        onChange?()
    }

    func setSize(_ newSize: AnnotationSize) {
        size = newSize
        updateSelection("Tamanho") { $0.lineWidth = newSize.rawValue }
        onChange?()
    }

    private func updateSelection(_ name: String, coalescing key: String? = nil, _ change: (inout Annotation) -> Void) {
        guard let index = document.annotations.firstIndex(where: { $0.id == selectionID }) else { return }
        perform(name, coalescing: key) { change(&$0.annotations[index]) }
    }

    // MARK: - Alterações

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
        perform("Apagar") { $0.annotations.removeAll { $0.id == id } }
        select(nil)
    }

    /// Durante o arraste a mudança aparece na hora; ao final vira um único "Desfazer".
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
                title: "As alterações não estão sendo guardadas no histórico",
                message: "Copie ou salve a imagem antes de fechar. \(error.localizedDescription)"
            )
        }
    }

    // MARK: - Recorte

    func applyCropDraft() {
        guard let draft = cropDraft else { return }
        let rect = Geometry.alignToPixels(draft, scale: scale).intersection(fullRect)
        guard rect.width >= 1, rect.height >= 1 else { return }
        perform("Recortar") { $0.crop = rect == fullRect ? nil : Rect(rect) }
    }

    func finishCrop() { choose(.select) }

    func cancelCrop() {
        cropDraft = nil
        choose(.select)
    }

    // MARK: - Exportação

    func copy() {
        export { model, data in
            guard Clipboard.copy(png: data) else {
                return Alerts.show(title: "Não foi possível copiar", message: "Tente novamente.")
            }
            model.show("Copiado")
        }
    }

    func save() {
        export { model, data in
            do {
                if let url = model.savedURL {
                    try data.write(to: url, options: .atomic)
                } else {
                    model.savedURL = try AppFolders.save(png: data, named: model.document.imageFileName)
                }
                model.show("Salvo em Imagens")
            } catch {
                Alerts.show(title: "Não foi possível salvar", message: error.localizedDescription)
            }
        }
    }

    private func export(_ completion: @escaping (EditorModel, Data) -> Void) {
        commitPendingText?()
        if tool == .crop { finishCrop() }
        let document = document, base = base
        Task {
            do {
                completion(self, try await Self.png(document, base: base))
            } catch {
                Alerts.show(title: "Não foi possível gerar a imagem", message: error.localizedDescription)
            }
        }
    }

    @concurrent
    private static func png(_ document: CaptureDocument, base: CGImage) async throws -> Data {
        let image = try AnnotationRenderer.render(document, base: base)
        return try ImageExport.png(from: image, scale: document.metadata.scale)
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
