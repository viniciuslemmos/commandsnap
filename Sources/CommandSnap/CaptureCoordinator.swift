import AppKit
import CommandSnapCore

/// Drives a capture from the shortcut to the thumbnail.
final class CaptureCoordinator {
    private let store: CaptureStore
    private let thumbnails = ThumbnailPresenter()
    private let editors = EditorPresenter()
    private let pins = PinPresenter()
    private var isCapturing = false
    private var scrolling: ScrollingCapture?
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
        guard !isCapturing else {
            // The same shortcut starts and finishes a scrolling capture.
            if command == .scrolling { scrolling?.finish() }
            return
        }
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

    /// Opens captures saved as editable files. Each one becomes a new capture in the history.
    func open(_ files: [URL]) {
        Task {
            for file in files {
                do {
                    edit(try await CaptureFiles.open(file, in: store))
                } catch {
                    Alerts.show(
                        title: String(localized: "Couldn’t open “\(file.lastPathComponent)”"),
                        message: CaptureFiles.message(for: error)
                    )
                }
            }
            refreshRecent()
        }
    }

    var hasPins: Bool { !pins.isEmpty || thumbnails.hasPinned }
    func closePins() {
        pins.closeAll()
        thumbnails.closePinned()
    }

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
        }
    }

    private func refreshRecent() {
        Task { recent = Array(((try? await store.all()) ?? []).prefix(10)) }
    }

    private func perform(_ command: CaptureCommand) async throws {
        switch command {
        case .screen:
            guard let displayID = NSScreen.underPointer?.displayID else { throw CaptureError.displayNotFound }
            try await captureScreen(displayID)
        case .area, .window:
            try await select(command == .area ? .area : .window)
        case .lastArea:
            // Nothing to repeat yet, or its display is gone: choose one instead.
            guard let last = Preferences.shared.lastArea, last.screen != nil else { return try await select(.area) }
            try await captureArea(last.region.cgRect, on: last.displayID)
        case .scrolling:
            switch await SelectionOverlay(mode: .area).run() {
            case .area(let region, let displayID):
                try await captureScrolling(region, on: displayID)
            case .window(let window):
                guard let displayID = NSScreen.underPointer?.displayID else { throw CaptureError.displayNotFound }
                try await captureScrolling(window.frame.intersection(CGDisplayBounds(displayID)), on: displayID)
            case nil:
                return
            }
        case .options:
            try await captureWithOptions()
        case .text:
            try await copyText()
        }
    }

    /// What the displays show right now, if the user wants the screen to stay still while selecting.
    private func frozenScreens() async -> [CGDirectDisplayID: CapturedImage] {
        Preferences.shared.freezesScreen ? await ScreenCapturer.captureAllDisplays() : [:]
    }

    private func captureWithOptions() async throws {
        let frozen = await frozenScreens()
        let options = CaptureOptions(images: frozen)
        let choice = await options.run()
        switch choice {
        case .area(let region, let displayID):
            try await captureArea(region, on: displayID, delay: options.delay, frozen: frozen)
        case .scrolling(let region, let displayID):
            try await captureScrolling(region, on: displayID)
        case .screen(let displayID):
            guard await Countdown.run(seconds: options.delay, on: options.screen) else { return }
            try await captureScreen(displayID)
        case .window:
            try await select(.window, delay: options.delay)
        case .text:
            try await copyText()
        case nil:
            return
        }
    }

    /// Only the text is kept: the image never goes to the history.
    private func copyText() async throws {
        let frozen = await frozenScreens()
        switch await SelectionOverlay(mode: .area, images: frozen).run() {
        case .area(let region, let displayID):
            let captured = try await captured(region, on: displayID, frozen: frozen)
            TextCopier.shared.copyText(from: captured.image)
        case .window(let window):
            TextCopier.shared.copyText(from: try await ScreenCapturer.captureWindow(window.id).image)
        case nil:
            return
        }
    }

    private func select(_ mode: SelectionMode, delay: Int = 0) async throws {
        let frozen = await frozenScreens()
        let overlay = SelectionOverlay(mode: mode, images: frozen)
        switch await overlay.run() {
        case .area(let region, let displayID):
            try await captureArea(region, on: displayID, delay: delay, frozen: frozen, windows: overlay.windows)
        case .window(let window):
            guard await Countdown.run(seconds: delay, on: NSScreen.underPointer) else { return }
            let captured = try await ScreenCapturer.captureWindow(window.id)
            try await deliver(captured, kind: .window, window: window)
        case nil:
            return
        }
    }

    private func captureScreen(_ displayID: CGDirectDisplayID) async throws {
        let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let window = WindowFinder.visibleWindows().first { $0.processID == frontmost }
        let captured = try await ScreenCapturer.captureDisplay(displayID)
        try await deliver(captured, kind: .screen, window: window)
    }

    /// - Parameter windows: the ones visible when the area was chosen; by default, the current ones.
    private func captureArea(
        _ region: CGRect, on displayID: CGDirectDisplayID, delay: Int = 0,
        frozen: [CGDirectDisplayID: CapturedImage] = [:], windows: [WindowInfo]? = nil
    ) async throws {
        Preferences.shared.lastArea = LastArea(region: Rect(region), displayID: displayID)
        let screen = NSScreen.screens.first { $0.displayID == displayID }
        guard await Countdown.run(seconds: delay, on: screen) else { return }
        // After waiting, what matters is the screen as it is now.
        let captured = try await captured(region, on: displayID, frozen: delay > 0 ? [:] : frozen)
        let center = CGPoint(x: region.midX, y: region.midY)
        let window = (windows ?? WindowFinder.visibleWindows()).first { $0.frame.contains(center) }
        try await deliver(captured, kind: .area, window: window)
    }

    private func captureScrolling(_ region: CGRect, on displayID: CGDirectDisplayID) async throws {
        Preferences.shared.lastArea = LastArea(region: Rect(region), displayID: displayID)
        let center = CGPoint(x: region.midX, y: region.midY)
        let window = WindowFinder.visibleWindows().first { $0.frame.contains(center) }
        let capture = ScrollingCapture(region: region, displayID: displayID)
        scrolling = capture
        defer { scrolling = nil }
        if let captured = try await capture.run() { try await deliver(captured, kind: .scrolling, window: window) }
    }

    private func captured(
        _ region: CGRect, on displayID: CGDirectDisplayID, frozen: [CGDirectDisplayID: CapturedImage]
    ) async throws -> CapturedImage {
        if let image = frozen[displayID] { return try image.cropped(to: region) }
        return try await ScreenCapturer.captureDisplay(displayID, region: region)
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
