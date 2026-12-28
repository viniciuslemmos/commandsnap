import AppKit
import CommandSnapCore
import VisionKit

/// Text found in the capture while the user picks what to copy.
struct TextSelection: Equatable {
    var all = ""
    var selected = ""
    /// Contents of QR Codes.
    var codes: [String] = []
}

/// Apple's Live Text over the capture, so its text can be selected with the pointer.
final class LiveTextView: NSView, ImageAnalysisOverlayViewDelegate {
    /// Live Text misses small text in larger areas, in points, so each part gets its own overlay.
    private nonisolated static let partSize = CGSize(width: 1280, height: 720)

    /// What was read. Changes to the capture need a new view.
    let document: CaptureDocument
    private let model: EditorModel
    private var overlays: [ImageAnalysisOverlayView] = []
    private var task: Task<Void, Never>?
    private var clickMonitor: Any?

    init(model: EditorModel) {
        self.model = model
        document = model.document
        super.init(frame: model.contentRect)
        model.textSelection = nil
        task = Task { [weak self] in await self?.read() }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            self?.clearOtherSelections(for: event)
            return event
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    func close() {
        task?.cancel()
        removeMonitor()
        removeFromSuperview()
    }

    /// Also runs when the window closes.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { removeMonitor() }
    }

    private func removeMonitor() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }

    private func read() async {
        do {
            // The edited image, so blurred or cropped parts can't be selected, but in the size and place it has here.
            var (document, base, _) = model.drawing(of: document)
            document.backdrop = nil
            document.resizeFactor = nil
            let image = try await EditorModel.render(document, base: base, images: model.images)
            let scale = model.scale
            let tiles = await Self.tiles(of: image, scale: scale)
            let analyzer = ImageAnalyzer()
            var configuration = ImageAnalyzer.Configuration([.text])
            configuration.locales = TextRecognizer.recognitionLanguages(
                preferred: Locale.preferredLanguages, supported: ImageAnalyzer.supportedTextRecognitionLanguages
            )
            for tile in tiles {
                guard let part = image.cropping(to: tile) else { continue }
                let analysis = try await analyzer.analyze(part, orientation: .up, configuration: configuration)
                guard !Task.isCancelled else { return }
                guard analysis.hasResults(for: .text) else { continue }
                addOverlay(for: analysis, frame: CGRect(
                    x: tile.minX / scale, y: tile.minY / scale, width: tile.width / scale, height: tile.height / scale
                ))
            }
            // Text is still useful without them.
            let codes = (try? await CodeReader.codes(in: image)) ?? []
            guard !Task.isCancelled else { return }
            model.textSelection = TextSelection(all: overlays.map(\.text).joined(separator: "\n"), codes: codes)
            // The first parts can already be selected while the others are being read.
            updateSelection()
            window?.invalidateCursorRects(for: self)
        } catch {
            guard !Task.isCancelled else { return }
            model.stopSelectingText()
            Alerts.show(title: String(localized: "Couldn’t read the text"), message: error.localizedDescription)
        }
    }

    private func addOverlay(for analysis: ImageAnalysis, frame: CGRect) {
        let overlay = ImageAnalysisOverlayView(frame: frame)
        overlay.delegate = self
        overlay.preferredInteractionTypes = .textSelection
        overlay.isSupplementaryInterfaceHidden = true
        overlay.analysis = analysis
        addSubview(overlay)
        overlays.append(overlay)
    }

    /// A new selection replaces the one in any other part. This happens on mouse down because
    /// Live Text doesn't clear selections properly while the user is dragging.
    private func clearOtherSelections(for event: NSEvent) {
        // Asks the window, because a zoomed image extends under the bars and their buttons.
        guard let window, event.window == window,
              let target = window.contentView?.superview?.hitTest(event.locationInWindow),
              target.isDescendant(of: self)
        else { return }
        for overlay in overlays where overlay.hasActiveTextSelection && !target.isDescendant(of: overlay) {
            overlay.resetSelection()
        }
        updateSelection()
    }

    private func updateSelection() {
        model.textSelection?.selected = overlays.first(where: \.hasActiveTextSelection)?.selectedText ?? ""
    }

    @concurrent
    private static func tiles(of image: CGImage, scale: Double) async -> [CGRect] {
        ImageTiler.tiles(
            of: image, maxWidth: Int(partSize.width * scale), maxHeight: Int(partSize.height * scale)
        )
    }

    // MARK: - ImageAnalysisOverlayViewDelegate

    func textSelectionDidChange(_ overlayView: ImageAnalysisOverlayView) {
        updateSelection()
    }

    func overlayView(_ overlayView: ImageAnalysisOverlayView, shouldHandleKeyDownEvent event: NSEvent) -> Bool {
        guard event.keyCode == 53 else { return true } // Esc
        model.stopSelectingText()
        return false
    }
}
