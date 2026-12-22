import AppKit
import CommandSnapCore
import SwiftUI

/// Mostra as miniaturas empilhadas no canto inferior esquerdo da tela onde está o ponteiro.
final class ThumbnailPresenter {
    static let size = CGSize(width: 288, height: 208)
    private static let margin: CGFloat = 20
    private static let spacing: CGFloat = 12
    private static let maximum = 4

    private struct Entry {
        let id: UUID
        let panel: NSPanel
    }

    private var entries: [Entry] = [] { didSet { updateMonitors() } }
    private var screen: NSScreen?
    private var monitors: [Any] = []

    func show(_ capture: StoredCapture, image: CGImage, data: Data, onEdit: @escaping () -> Void) {
        let id = capture.document.id
        let model = ThumbnailModel(
            capture: capture, image: image, data: data, onEdit: onEdit
        ) { [weak self] in self?.close(id) }

        let panel = NSPanel(
            contentRect: CGRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = FirstMouseHostingView(rootView: ThumbnailView(model: model))

        entries.insert(Entry(id: id, panel: panel), at: 0)
        while entries.count > Self.maximum { entries.removeLast().panel.orderOut(nil) }
        screen = NSScreen.underPointer
        layout()
        panel.orderFrontRegardless()
    }

    func closeAll() {
        entries.forEach { $0.panel.orderOut(nil) }
        entries = []
    }

    private func close(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries.remove(at: index).panel.orderOut(nil)
        layout()
    }

    /// Observa o ponteiro só enquanto há miniaturas. Não exige permissão de Acessibilidade.
    private func updateMonitors() {
        if entries.isEmpty {
            monitors.forEach(NSEvent.removeMonitor)
            monitors = []
        } else if monitors.isEmpty {
            // Arrastes não geram `mouseMoved`, então a miniatura fica parada enquanto é arrastada.
            let global = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
                self?.follow(to: NSScreen.underPointer)
            }
            let local = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
                self?.follow(to: NSScreen.underPointer)
                return event
            }
            monitors = [global, local].compactMap(\.self)
        }
    }

    func follow(to newScreen: NSScreen?) {
        guard let newScreen, newScreen.displayID != screen?.displayID else { return }
        screen = newScreen
        layout()
    }

    /// A mais recente fica embaixo.
    private func layout() {
        guard let area = screen?.visibleFrame else { return }
        var origin = CGPoint(x: area.minX + Self.margin, y: area.minY + Self.margin)
        for entry in entries {
            entry.panel.setFrame(CGRect(origin: origin, size: Self.size), display: true)
            origin.y += Self.size.height + Self.spacing
        }
    }
}

@Observable
final class ThumbnailModel {
    let capture: StoredCapture
    let image: CGImage
    private(set) var status: String?
    private let data: Data
    private let onEdit: () -> Void
    private let onClose: () -> Void

    init(capture: StoredCapture, image: CGImage, data: Data, onEdit: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.capture = capture
        self.image = image
        self.data = data
        self.onEdit = onEdit
        self.onClose = onClose
    }

    func copy() {
        guard Clipboard.copy(png: data) else {
            return Alerts.show(title: "Não foi possível copiar", message: "Tente novamente.")
        }
        finish("Copiado")
    }

    func save() {
        do {
            _ = try AppFolders.save(png: data, named: capture.document.imageFileName)
            finish("Salvo em Imagens")
        } catch {
            Alerts.show(title: "Não foi possível salvar", message: error.localizedDescription)
        }
    }

    func edit() {
        onClose()
        onEdit()
    }

    func close() { onClose() }

    private func finish(_ message: String) {
        status = message
        Task {
            try? await Task.sleep(for: .seconds(0.9))
            onClose()
        }
    }
}

struct ThumbnailView: View {
    let model: ThumbnailModel

    var body: some View {
        VStack(spacing: 10) {
            Image(decorative: model.image, scale: 1)
                .resizable()
                .scaledToFit()
                .clipShape(.rect(cornerRadius: 6))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
                .onDrag { NSItemProvider(contentsOf: model.capture.imageURL) ?? NSItemProvider() }
                .help("Arraste para outro app")
                .accessibilityLabel("Captura de \(model.capture.document.metadata.source?.appName ?? "tela")")

            if let status = model.status {
                Label(status, systemImage: "checkmark.circle.fill")
                    .frame(height: 24)
            } else {
                HStack {
                    Button("Editar", systemImage: "pencil.tip.crop.circle", action: model.edit)
                    Button("Copiar", systemImage: "doc.on.doc", action: model.copy)
                    Button("Salvar", systemImage: "square.and.arrow.down", action: model.save)
                    Spacer()
                    Button("Fechar", systemImage: "xmark", action: model.close)
                        .labelStyle(.iconOnly)
                        .help("Fechar")
                }
                .frame(height: 24)
            }
        }
        .controlSize(.small)
        .padding(12)
        .frame(width: ThumbnailPresenter.size.width, height: ThumbnailPresenter.size.height)
        .modifier(SystemPanelBackground())
    }
}

/// Liquid Glass no macOS 26 ou mais novo; material padrão do sistema nos anteriores.
struct SystemPanelBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffect(.regular, in: .rect(cornerRadius: 18))
        } else {
            content.background(.regularMaterial, in: .rect(cornerRadius: 14))
        }
    }
}

/// Faz os botões responderem no primeiro clique, sem ativar o app.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
