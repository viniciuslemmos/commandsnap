import AppKit
import CommandSnapCore

/// Conduz a captura do atalho até a miniatura.
final class CaptureCoordinator {
    private let store = CaptureStore(directory: AppFolders.history)
    private let thumbnails = ThumbnailPresenter()
    private let editors = EditorPresenter()
    private var isCapturing = false
    /// Capturas mais recentes, para reabrir no editor.
    private(set) var recent: [StoredCapture] = []

    init() { refreshRecent() }

    func start(_ command: CaptureCommand) {
        // Ignora atalhos repetidos enquanto há uma seleção aberta.
        guard !isCapturing else { return }
        guard ScreenPermission.isGranted else { return ScreenPermission.explain() }
        isCapturing = true
        Task {
            defer { isCapturing = false }
            do {
                try await perform(command)
            } catch {
                Alerts.show(title: "Não foi possível capturar", message: error.localizedDescription)
            }
        }
    }

    func clearHistory() {
        thumbnails.closeAll()
        editors.closeAll()
        Task {
            defer { refreshRecent() }
            do {
                try await store.removeAll()
            } catch {
                Alerts.show(title: "Não foi possível apagar o histórico", message: error.localizedDescription)
            }
        }
    }

    func edit(_ capture: StoredCapture) {
        // Relê o documento: ele pode ter sido editado depois de entrar na lista.
        editors.open(store.reload(capture), store: store)
    }

    private func refreshRecent() {
        Task { recent = Array(((try? await store.all()) ?? []).prefix(10)) }
    }

    private func perform(_ command: CaptureCommand) async throws {
        switch command {
        case .screen:
            guard let displayID = NSScreen.underPointer?.displayID else { throw CaptureError.displayNotFound }
            let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let window = WindowFinder.visibleWindows().first { $0.processID == frontmost }
            let captured = try await ScreenCapturer.captureDisplay(displayID)
            try await deliver(captured, kind: .screen, window: window)

        case .area, .window:
            let overlay = SelectionOverlay(mode: command == .area ? .area : .window)
            switch await overlay.run() {
            case .area(let region, let displayID):
                let center = CGPoint(x: region.midX, y: region.midY)
                let window = overlay.windows.first { $0.frame.contains(center) }
                let captured = try await ScreenCapturer.captureDisplay(displayID, region: region)
                try await deliver(captured, kind: .area, window: window)
            case .window(let window):
                let captured = try await ScreenCapturer.captureWindow(window.id)
                try await deliver(captured, kind: .window, window: window)
            case nil:
                return
            }
        }
    }

    private func deliver(
        _ captured: CapturedImage, kind: CaptureKind, window: WindowInfo?
    ) async throws {
        let date = Date()
        let document = CaptureDocument(
            imageFileName: FileNaming.fileName(for: date),
            metadata: CaptureMetadata(
                kind: kind,
                capturedAt: date,
                region: Rect(captured.region),
                scale: captured.scale,
                source: window.map(WindowFinder.source(for:))
            )
        )
        let data = try await Self.encode(captured.image, scale: captured.scale)
        let stored = try await store.save(document, imageData: data)
        thumbnails.show(stored, image: captured.image, data: data) { [weak self] in self?.edit(stored) }
        refreshRecent()
    }

    /// Fora da thread principal: telas grandes levam alguns décimos de segundo.
    @concurrent
    private static func encode(_ image: CGImage, scale: Double) async throws -> Data {
        try ImageExport.png(from: image, scale: scale)
    }
}
