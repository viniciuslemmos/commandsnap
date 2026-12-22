import AppKit
import CommandSnapCore
import SwiftUI

/// Mostra as miniaturas empilhadas no canto inferior esquerdo da tela.
final class ThumbnailPresenter {
    static let size = CGSize(width: 232, height: 188)
    private static let margin: CGFloat = 20
    private static let spacing: CGFloat = 12
    private static let maximum = 4

    private struct Entry {
        let id: UUID
        let panel: NSPanel
        let screen: NSScreen
    }

    private var entries: [Entry] = []

    func show(_ capture: StoredCapture, image: CGImage, data: Data, on screen: NSScreen?) {
        guard let screen else { return }
        let id = capture.document.id
        let model = ThumbnailModel(capture: capture, image: image, data: data) { [weak self] in self?.close(id) }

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

        entries.insert(Entry(id: id, panel: panel, screen: screen), at: 0)
        while entries.count > Self.maximum { entries.removeLast().panel.orderOut(nil) }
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

    /// A mais recente fica embaixo; cada tela tem sua própria pilha.
    private func layout() {
        var heights: [NSScreen: CGFloat] = [:]
        for entry in entries {
            let area = entry.screen.visibleFrame
            let offset = heights[entry.screen, default: 0]
            let origin = CGPoint(x: area.minX + Self.margin, y: area.minY + Self.margin + offset)
            entry.panel.setFrame(CGRect(origin: origin, size: Self.size), display: true)
            heights[entry.screen] = offset + Self.size.height + Self.spacing
        }
    }
}

@Observable
final class ThumbnailModel {
    let capture: StoredCapture
    let image: CGImage
    private(set) var status: String?
    private let data: Data
    private let onClose: () -> Void

    init(capture: StoredCapture, image: CGImage, data: Data, onClose: @escaping () -> Void) {
        self.capture = capture
        self.image = image
        self.data = data
        self.onClose = onClose
    }

    func copy() {
        let item = NSPasteboardItem()
        item.setData(data, forType: .png)
        // Alguns apps mais antigos só aceitam TIFF.
        if let tiff = NSBitmapImageRep(data: data)?.tiffRepresentation { item.setData(tiff, forType: .tiff) }
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.writeObjects([item]) else {
            return Alerts.show(title: "Não foi possível copiar", message: "Tente novamente.")
        }
        finish("Copiado")
    }

    func save() {
        do {
            try FileManager.default.createDirectory(at: AppFolders.saved, withIntermediateDirectories: true)
            let url = FileNaming.availableURL(for: capture.document.imageFileName, in: AppFolders.saved)
            try data.write(to: url, options: .withoutOverwriting)
            finish("Salvo em Imagens")
        } catch {
            Alerts.show(title: "Não foi possível salvar", message: error.localizedDescription)
        }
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
private struct SystemPanelBackground: ViewModifier {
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
