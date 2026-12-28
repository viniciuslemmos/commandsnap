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
    /// The one going on, if any.
    private(set) var recording: RecordingSession?
    private let recordingWindows = RecordingWindows()
    /// When a recording starts, changes or ends.
    var onRecordingChange: (() -> Void)?
    /// Called once the recording going on is saved, such as to quit the app after it.
    private var onRecordingEnd: (() -> Void)?
    /// Most recent captures, to reopen in the editor.
    private(set) var recent: [StoredCapture] = []
    private let history = HistoryModel()
    private lazy var previews = PreviewCache(store: store)
    private lazy var historyWindow = HistoryWindowController(model: history, actions: HistoryActions(
        edit: { [weak self] in self?.edit($0) },
        copy: { [weak self] in self?.copy($0) },
        save: { [weak self] in self?.save($0) },
        pin: { [weak self] in self?.pin($0) },
        delete: { [weak self] in self?.delete($0) },
        refresh: { [weak self] in self?.refreshRecent() },
        trim: { [weak self] in self?.open($0, trimming: true) },
        reveal: { [weak self] in self?.reveal($0) },
        file: { [weak self] in self?.file(of: $0) },
        preview: { [weak self] in await self?.previews.preview(of: $0) }
    ))

    init(store: CaptureStore = CaptureStore(
        directory: AppFolders.history, limit: Preferences.shared.historyLimit
    )) {
        self.store = store
        refreshRecent()
    }

    func start(_ command: CaptureCommand) {
        // The same shortcut starts and stops a recording.
        if command == .record, let recording { return recording.finish() }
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

    /// Space the history takes up, ready to be shown.
    func historySize() async -> String { await store.size().formatted(.byteCount(style: .file)) }

    func clearHistory() {
        thumbnails.closeAll()
        editors.closeAll()
        recordingWindows.closeAll()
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
        if capture.document.recording != nil { return open(capture, trimming: false) }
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

    /// Opens images and captures saved as editable files. Each one becomes a new item in the history.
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

    /// Opens an image that comes from the Shortcuts app.
    func open(_ image: Data, fileName: String) {
        Task {
            do {
                edit(try await store.importImage(image, fileName: fileName))
            } catch {
                Alerts.show(
                    title: String(localized: "Couldn’t open “\(fileName)”"), message: CaptureFiles.message(for: error)
                )
            }
            refreshRecent()
        }
    }

    var hasThumbnails: Bool { !thumbnails.isEmpty }
    var canReopenThumbnail: Bool { thumbnails.canReopen }
    var hidesThumbnails: Bool { thumbnails.isHidden }
    func reopenThumbnail() { thumbnails.reopenLast() }
    func toggleThumbnails() { thumbnails.setHidden(!thumbnails.isHidden) }

    var hasPins: Bool { !pins.isEmpty || thumbnails.hasPinned }
    var hasClickThroughPins: Bool { pins.hasClickThrough }
    func makePinsClickable() { pins.restoreClicks() }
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
        Task {
            let all = (try? await store.all()) ?? []
            recent = Array(all.lazy.filter { $0.document.recording == nil }.prefix(10))
            history.captures = all
        }
    }

    // MARK: - History

    func showHistory() { historyWindow.show() }

    /// Does something with the final image of a capture, as it is now.
    private func withFinalImage(
        of capture: StoredCapture, orShow title: String, _ body: (StoredCapture, CGImage, Data) throws -> Void
    ) async {
        do {
            let capture = store.reload(capture)
            let (image, data) = try await store.finalImage(of: capture)
            try body(capture, image, data)
        } catch {
            Alerts.show(title: title, message: error.localizedDescription)
        }
    }

    private func copy(_ capture: StoredCapture) {
        if capture.document.recording != nil {
            return withFile(of: capture, orShow: String(localized: "Couldn’t copy")) { file in
                guard Clipboard.copy(file: file) else {
                    return Alerts.show(title: String(localized: "Couldn’t copy"), message: String(localized: "Try again."))
                }
                NoticePresenter.shared.show(.init(title: String(localized: "Copied"), symbol: "checkmark.circle.fill"))
            }
        }
        Task {
            await withFinalImage(of: capture, orShow: String(localized: "Couldn’t copy")) { _, _, data in
                guard Clipboard.copy(png: data) else {
                    return Alerts.show(title: String(localized: "Couldn’t copy"), message: String(localized: "Try again."))
                }
                NoticePresenter.shared.show(.init(title: String(localized: "Copied"), symbol: "checkmark.circle.fill"))
            }
        }
    }

    private func save(_ captures: [StoredCapture]) {
        Task {
            var saved = 0
            for capture in captures where capture.document.recording == nil {
                await withFinalImage(of: capture, orShow: String(localized: "Couldn’t save")) { capture, _, data in
                    _ = try AppFolders.save(png: data, named: capture.document.imageFileName)
                    saved += 1
                }
            }
            if saved > 0 { NoticePresenter.shared.show(.init(title: AppFolders.savedMessage, symbol: "checkmark.circle.fill")) }
        }
    }

    private func pin(_ capture: StoredCapture) {
        Task {
            await withFinalImage(of: capture, orShow: String(localized: "Couldn’t create the image")) { capture, image, data in
                pin(capture, image: image, data: data)
            }
        }
    }

    private func delete(_ captures: [StoredCapture]) {
        let confirmed = Alerts.confirm(
            title: captures.count == 1
                ? String(localized: "Delete this capture?") : String(localized: "Delete \(captures.count) captures?"),
            message: String(localized: "This can’t be undone. Screenshots you saved are not affected."),
            action: String(localized: "Delete")
        )
        guard confirmed else { return }
        Task {
            defer { refreshRecent() }
            do {
                for capture in captures {
                    thumbnails.close(capture.document.id)
                    editors.close(capture.document.id)
                    recordingWindows.close(capture.document.id)
                    try await store.remove(capture)
                }
            } catch {
                Alerts.show(title: String(localized: "Couldn’t delete the capture"), message: error.localizedDescription)
            }
        }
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
        case .record:
            try await record()
        }
    }

    // MARK: - Recording

    /// Returns as soon as it is recording, so captures can be taken meanwhile.
    private func record() async throws {
        let preferences = Preferences.shared, options = CaptureOptions(purpose: .recording)
        guard let target = await recordingTarget(options) else { return }
        if preferences.recording.usesMicrophone, preferences.recording.format != .gif, !(await Microphone.isAllowed()) {
            guard MicrophonePermission.explain() else { return }
            preferences.recording.usesMicrophone = false
        }
        guard await Countdown.run(seconds: options.delay, on: target.screen) else { return }

        let file = try Recording.newFile(), date = Date(), settings = preferences.recording
        let session = RecordingSession(target: target, options: settings, file: file)
        let source = source(of: target)
        session.onChange = { [weak self] in self?.onRecordingChange?() }
        recording = session
        onRecordingChange?()
        await withCheckedContinuation { started in
            Task {
                await finishRecording(session, file: file, date: date, source: source, format: settings.format) {
                    started.resume()
                }
            }
        }
    }

    private func recordingTarget(_ options: CaptureOptions) async -> RecordingTarget? {
        switch await options.run() {
        case .area(let region, let displayID):
            Preferences.shared.lastArea = LastArea(region: Rect(region), displayID: displayID)
            return .area(region, displayID)
        case .screen(let displayID): return .screen(displayID)
        case .window:
            switch await SelectionOverlay(mode: .window).run() {
            case .window(let window): return .window(window)
            case .area(let region, let displayID): return .area(region, displayID)
            case nil: return nil
            }
        case .scrolling, .text, nil: return nil
        }
    }

    private func source(of target: RecordingTarget) -> CaptureSource? {
        switch target {
        case .window(let window): return WindowFinder.source(for: window)
        case .area(let region, _):
            let center = CGPoint(x: region.midX, y: region.midY)
            return WindowFinder.visibleWindows().first { $0.frame.contains(center) }.map(WindowFinder.source(for:))
        case .screen: return nil
        }
    }

    private func finishRecording(
        _ session: RecordingSession, file: URL, date: Date, source: CaptureSource?, format: RecordingFormat, onStart: () -> Void
    ) async {
        defer {
            recording = nil
            onRecordingChange?()
            onRecordingEnd?()
            onRecordingEnd = nil
        }
        var failure: Error?
        do {
            guard try await session.run(onStart: onStart) else {
                try? FileManager.default.removeItem(at: file)
                return
            }
            failure = session.failure
        } catch {
            // What was written until then can usually still be saved.
            failure = error
        }
        await save(file, date: date, source: source, format: format, failure: failure)
    }

    /// - Parameter failure: why the recording stopped early, if it did.
    private func save(_ file: URL, date: Date, source: CaptureSource?, format: RecordingFormat, failure: Error?) async {
        guard FileManager.default.fileExists(atPath: file.path) else {
            return Alerts.show(
                title: String(localized: "Couldn’t record"), message: (failure ?? RecordingError.failed).localizedDescription
            )
        }
        NoticePresenter.shared.show(.init(title: String(localized: "Preparing the recording…")), for: nil)
        do {
            let recording = try await Recording.save(file, date: date, source: source, as: format, store: store)
            NoticePresenter.shared.hide()
            show(recording)
            refreshRecent()
            if let failure {
                Alerts.show(
                    title: String(localized: "The recording stopped early"),
                    message: String(localized: "What was recorded until then is saved. Reason: \(failure.localizedDescription)")
                )
            }
        } catch {
            NoticePresenter.shared.hide()
            Alerts.show(
                title: String(localized: "Couldn’t save the recording"),
                message: (failure ?? error).localizedDescription
            )
        }
    }

    private func show(_ recording: Recording) {
        thumbnails.show(recording) { [weak self] in self?.open(recording, trimming: $0) }
    }

    private func open(_ recording: Recording, trimming: Bool) {
        recordingWindows.open(recording, trimming: trimming) { [weak self] in self?.trim(recording, to: $0) }
    }

    /// Opens one from the history.
    private func open(_ capture: StoredCapture, trimming: Bool) {
        guard let recording = recording(for: capture), FileManager.default.fileExists(atPath: recording.original.path) else {
            return Alerts.show(
                title: String(localized: "Couldn’t open the recording"), message: CocoaError(.fileNoSuchFile).localizedDescription
            )
        }
        open(recording, trimming: trimming)
    }

    /// The same one its thumbnail and its window use, so what is trimmed in one place shows up in the others.
    private func recording(for capture: StoredCapture) -> Recording? {
        let id = capture.document.id
        return thumbnails.recording(id) ?? recordingWindows.recording(id) ?? Recording(store.reload(capture), store: store)
    }

    private func withFile(of capture: StoredCapture, orShow title: String, _ body: @escaping (URL) -> Void) {
        Task {
            do {
                guard let recording = recording(for: capture) else { throw CocoaError(.fileReadCorruptFile) }
                body(try await recording.existingFile())
            } catch {
                Alerts.show(title: title, message: error.localizedDescription)
            }
        }
    }

    /// Recordings show the file saved to the user's folder; captures, the original in the history.
    private func reveal(_ captures: [StoredCapture]) {
        let images = captures.filter { $0.document.recording == nil }.map(\.imageURL)
        if !images.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(images) }
        for capture in captures where capture.document.recording != nil {
            withFile(of: capture, orShow: String(localized: "Couldn’t open the recording")) {
                NSWorkspace.shared.activateFileViewerSelecting([$0])
            }
        }
    }

    /// To drag into other apps.
    private func file(of capture: StoredCapture) -> URL? {
        guard capture.document.recording != nil else { return try? store.finalFile(of: capture) }
        let file = recording(for: capture)?.file
        // Dragging can't wait for a new copy.
        return file.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } ?? capture.movieURL
    }

    private func trim(_ recording: Recording, to range: ClosedRange<Double>) {
        Task {
            NoticePresenter.shared.show(.init(title: String(localized: "Preparing the recording…")), for: nil)
            do {
                try await recording.trim(to: range)
                NoticePresenter.shared.hide()
                show(recording)
                refreshRecent()
            } catch {
                NoticePresenter.shared.hide()
                Alerts.show(title: String(localized: "Couldn’t trim the recording"), message: error.localizedDescription)
            }
        }
    }

    /// Saves what was left if the app quit unexpectedly during a recording.
    func recoverRecordings() {
        Task {
            for (file, date) in Recording.interrupted() {
                guard let recording = try? await Recording.save(file, date: date, source: nil, as: .mp4, store: store) else { continue }
                show(recording)
                refreshRecent()
                NoticePresenter.shared.show(.init(
                    title: String(localized: "Recording recovered"), detail: AppFolders.savedMessage,
                    symbol: "checkmark.circle.fill"
                ), for: .seconds(6))
            }
        }
    }

    /// Stops the recording and waits until it is saved.
    func endRecording(then action: @escaping () -> Void) {
        guard let recording else { return action() }
        onRecordingEnd = action
        recording.finish()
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
        // The image in the history is always as captured, so the editor can change or remove the backdrop.
        let stored = try await store.save(
            document, imageData: data, backdrop: Preferences.shared.backdrop(forNew: kind)
        )
        if stored.document.hasEdits {
            let (image, edited) = try await store.finalImage(of: stored)
            showThumbnail(for: stored, image: image, data: edited, file: try? await store.saveEdited(edited, for: stored))
        } else {
            showThumbnail(for: stored, image: captured.image, data: data, file: stored.imageURL)
        }
        refreshRecent()
    }

    /// Off the main thread: large displays take a few tenths of a second.
    @concurrent
    private static func encode(_ image: CGImage, scale: Double) async throws -> Data {
        try ImageExport.png(from: image, scale: scale)
    }
}
