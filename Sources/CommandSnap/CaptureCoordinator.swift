import AppKit
import CommandSnapCore

/// Conduz a captura do atalho até a miniatura.
final class CaptureCoordinator {
    private let store = CaptureStore(directory: AppFolders.history)
    private let thumbnails = ThumbnailPresenter()
    private var isCapturing = false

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
        Task {
            do {
                try await store.removeAll()
            } catch {
                Alerts.show(title: "Não foi possível apagar o histórico", message: error.localizedDescription)
            }
        }
    }

    private func perform(_ command: CaptureCommand) async throws {
        switch command {
        case .screen:
            guard let displayID = NSScreen.underPointer?.displayID else { throw CaptureError.displayNotFound }
            let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let window = WindowFinder.visibleWindows().first { $0.processID == frontmost }
            let captured = try await ScreenCapturer.captureDisplay(displayID)
            try await deliver(captured, kind: .screen, window: window, displayID: displayID)

        case .area, .window:
            let overlay = SelectionOverlay(mode: command == .area ? .area : .window)
            switch await overlay.run() {
            case .area(let region, let displayID):
                let center = CGPoint(x: region.midX, y: region.midY)
                let window = overlay.windows.first { $0.frame.contains(center) }
                let captured = try await ScreenCapturer.captureDisplay(displayID, region: region)
                try await deliver(captured, kind: .area, window: window, displayID: displayID)
            case .window(let window):
                let displayID = NSScreen.underPointer?.displayID
                let captured = try await ScreenCapturer.captureWindow(window.id)
                try await deliver(captured, kind: .window, window: window, displayID: displayID)
            case nil:
                return
            }
        }
    }

    private func deliver(
        _ captured: CapturedImage, kind: CaptureKind, window: WindowInfo?, displayID: CGDirectDisplayID?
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
        let screen = NSScreen.screens.first { $0.displayID == displayID } ?? NSScreen.main
        thumbnails.show(stored, image: captured.image, data: data, on: screen)
    }

    /// Fora da thread principal: telas grandes levam alguns décimos de segundo.
    @concurrent
    private static func encode(_ image: CGImage, scale: Double) async throws -> Data {
        try ImageExport.png(from: image, scale: scale)
    }
}
