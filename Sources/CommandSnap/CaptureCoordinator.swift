import AppKit
import CommandSnapCore

/// Drives a capture from the shortcut to the thumbnail.
final class CaptureCoordinator {
    private let store: CaptureStore
    private let thumbnails = ThumbnailPresenter()
    private let editors = EditorPresenter()
    private let pins = PinPresenter()
    private var isCapturing = false
    /// Most recent captures, to reopen in the editor.
    private(set) var recent: [StoredCapture] = []

    init(store: CaptureStore = CaptureStore(
        directory: AppFolders.history, limit: Preferences.shared.historyLimit
    )) {
        self.store = store
        refreshRecent()
    }

    func start(_ command: CaptureCommand) {
        // Ignore repeated shortcuts while a selection is in progress.
        guard !isCapturing else { return }
        guard ScreenPermission.isGranted else { return ScreenPermission.explain() }
        isCapturing = true
        Task {
            defer { isCapturing = false }
            do {
                try await perform(command)
            } catch {
                Alerts.show(title: String(localized: "Couldn’t capture"), message: error.localizedDescription)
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
                Alerts.show(
                    title: String(localized: "Couldn’t delete the history"), message: error.localizedDescription
                )
            }
        }
    }

    /// Asks before deleting captures. Returns `false` if nothing changed.
    func changeHistoryLimit(to limit: Int) async -> Bool {
        do {
            let excess = try await store.excess(over: limit)
            if excess > 0 {
                let confirmed = Alerts.confirm(
                    title: String(localized: "Keep only the \(limit) most recent captures?"),
                    message: String(localized: """
                        The oldest captures in the history (\(excess)) will be permanently deleted. \
                        Screenshots you saved are not affected.
                        """),
                    action: String(localized: "Delete")
                )
                guard confirmed else { return false }
            }
            try await store.setLimit(limit)
            refreshRecent()
            return true
        } catch {
            Alerts.show(
                title: String(localized: "Couldn’t change the history size"), message: error.localizedDescription
            )
            return false
        }
    }

    func edit(_ capture: StoredCapture, selectingText: Bool = false) {
        // An unedited thumbnail would be out of date from here on.
        thumbnails.close(capture.document.id)
        // Reload the document: it may have been edited after it was listed.
        editors.open(
            store.reload(capture), store: store, selectingText: selectingText,
            onPin: { [weak self] document, image, data in
                self?.pin(StoredCapture(document: document, folder: capture.folder), image: image, data: data)
            },
            onDone: { [weak self] document, image, data in
                self?.finishEditing(StoredCapture(document: document, folder: capture.folder), image: image, data: data)
            }
        )
    }

    var hasPins: Bool { !pins.isEmpty }
    func closePins() { pins.closeAll() }

    private func pin(_ capture: StoredCapture, image: CGImage, data: Data) {
        pins.pin(capture, image: image, data: data) { [weak self] in self?.edit(capture) }
    }

    private func finishEditing(_ capture: StoredCapture, image: CGImage, data: Data) {
        Task {
            // Without the file, the thumbnail still works; it just can't be dragged.
            let file = try? await store.saveEdited(data, for: capture)
            showThumbnail(for: capture, image: image, data: data, file: file)
            refreshRecent()
        }
    }

    private func showThumbnail(for capture: StoredCapture, image: CGImage, data: Data, file: URL?) {
        thumbnails.show(capture, image: image, data: data, file: file) { [weak self] selectingText in
            self?.edit(capture, selectingText: selectingText)
        } onPin: { [weak self] in
            self?.pin(capture, image: image, data: data)
        }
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

        case .text:
            // Only the text is kept: the image never goes to the history.
            switch await SelectionOverlay(mode: .area).run() {
            case .area(let region, let displayID):
                TextCopier.shared.copyText(from: try await ScreenCapturer.captureDisplay(displayID, region: region).image)
            case .window(let window):
                TextCopier.shared.copyText(from: try await ScreenCapturer.captureWindow(window.id).image)
            case nil:
                return
            }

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
        showThumbnail(for: stored, image: captured.image, data: data, file: stored.imageURL)
        refreshRecent()
    }

    /// Off the main thread: large displays take a few tenths of a second.
    @concurrent
    private static func encode(_ image: CGImage, scale: Double) async throws -> Data {
        try ImageExport.png(from: image, scale: scale)
    }
}
