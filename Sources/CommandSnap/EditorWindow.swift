import AppKit
import CommandSnapCore
import SwiftUI

/// Abre e acompanha as janelas do editor, uma por captura.
final class EditorPresenter {
    private var controllers: [UUID: EditorWindowController] = [:]

    func open(_ capture: StoredCapture, store: CaptureStore) {
        let id = capture.document.id
        if let existing = controllers[id] {
            NSApp.activate()
            existing.window?.makeKeyAndOrderFront(nil)
            return
        }
        guard let base = ImageExport.load(capture.imageURL) else {
            Alerts.show(
                title: "Não foi possível abrir a captura",
                message: "A imagem original não está mais no histórico."
            )
            return
        }
        let controller = EditorWindowController(
            model: EditorModel(capture: capture, base: base, store: store)
        ) { [weak self] in
            self?.controllers[id] = nil
            self?.updateActivationPolicy()
        }
        controllers[id] = controller
        updateActivationPolicy()
        NSApp.activate()
        controller.showWindow(nil)
    }

    func closeAll() { controllers.values.forEach { $0.close() } }

    /// Com o editor aberto, o app aparece no Dock e no alternador de apps.
    private func updateActivationPolicy() {
        NSApp.setActivationPolicy(controllers.isEmpty ? .accessory : .regular)
    }
}

final class EditorWindowController: NSWindowController, NSWindowDelegate {
    private let model: EditorModel
    private let onClose: () -> Void

    init(model: EditorModel, onClose: @escaping () -> Void) {
        self.model = model
        self.onClose = onClose
        let hosting = NSHostingController(rootView: EditorView(model: model))
        hosting.sceneBridgingOptions = [.toolbars]
        hosting.sizingOptions = [.minSize]
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.title = model.document.metadata.source?.appName ?? "Captura"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self

        let area = (NSScreen.underPointer ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        let image = model.visibleRect.size
        let size = CGSize(
            width: min(max(image.width + 80, 860), area.width * 0.9),
            height: min(max(image.height + 140, 520), area.height * 0.9)
        )
        window.setFrame(
            CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height),
            display: false
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) não é usado") }

    @objc func copy(_ sender: Any?) { model.copy() }
    @objc func saveDocument(_ sender: Any?) { model.save() }

    func windowWillClose(_ notification: Notification) {
        model.commitPendingText?()
        if model.tool == .crop { model.applyCropDraft() }
        onClose()
    }
}

struct EditorView: View {
    let model: EditorModel

    var body: some View {
        EditorCanvas(model: model)
            .frame(minWidth: 760, minHeight: 420)
            .overlay(alignment: .bottom) { bottomBar.padding(16) }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Ferramenta", selection: Binding(get: { model.tool }, set: { model.choose($0) })) {
                        ForEach(EditorTool.allCases) { tool in
                            Label(tool.title, systemImage: tool.symbol)
                                .help("\(tool.title) (\(tool.key.uppercased()))")
                                .tag(tool)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelStyle(.iconOnly)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    ColorPicker("Cor", selection: color, supportsOpacity: false)
                        .labelsHidden()
                        .help("Cor")
                    Picker("Tamanho", selection: Binding(get: { model.size }, set: { model.setSize($0) })) {
                        ForEach(AnnotationSize.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .help("Tamanho do traço, do texto e da numeração")
                    Button("Copiar", systemImage: "doc.on.doc", action: model.copy)
                        .help("Copiar imagem (⌘C)")
                    Button("Salvar", systemImage: "square.and.arrow.down", action: model.save)
                        .help("Salvar em Imagens (⌘S)")
                }
            }
    }

    @ViewBuilder private var bottomBar: some View {
        if model.tool == .crop {
            HStack {
                Text("Arraste para escolher a área")
                Button("Imagem inteira") { model.cropDraft = model.fullRect }
                    .disabled(model.cropDraft == model.fullRect)
                Button("Cancelar", action: model.cancelCrop)
                Button("Recortar", action: model.finishCrop).buttonStyle(.borderedProminent)
            }
            .padding(10)
            .modifier(SystemPanelBackground())
        } else if let status = model.status {
            Label(status, systemImage: "checkmark.circle.fill")
                .padding(10)
                .modifier(SystemPanelBackground())
        }
    }

    private var color: Binding<Color> {
        Binding(
            get: { Color(nsColor: NSColor(hex: model.colorHex)) },
            set: { model.setColor(NSColor($0).hex) }
        )
    }
}

extension NSColor {
    convenience init(hex: String) {
        let value = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0xFF3B30
        self.init(
            srgbRed: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255, alpha: 1
        )
    }

    var hex: String {
        guard let color = usingColorSpace(.sRGB) else { return "#FF3B30" }
        func byte(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(
            format: "#%02X%02X%02X", byte(color.redComponent), byte(color.greenComponent), byte(color.blueComponent)
        )
    }
}
