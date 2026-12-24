import AppKit
import CommandSnapCore
import SwiftUI

/// Captures an area over and over while the user scrolls what is inside it, and joins the captures.
@Observable
final class ScrollingCapture {
    enum Status { case waiting, moving, lost }

    fileprivate private(set) var status = Status.waiting
    fileprivate private(set) var size: CGSize
    @ObservationIgnored private let region: CGRect
    @ObservationIgnored private let displayID: CGDirectDisplayID
    @ObservationIgnored private var isFinished = false
    @ObservationIgnored private var isCancelled = false

    /// - Parameter region: in global Core Graphics coordinates.
    init(region: CGRect, displayID: CGDirectDisplayID) {
        self.region = region
        self.displayID = displayID
        let scale = NSScreen.screens.first { $0.displayID == displayID }?.backingScaleFactor ?? 1
        size = CGSize(width: region.width * scale, height: region.height * scale)
    }

    func finish() { isFinished = true }

    fileprivate func cancel() {
        isCancelled = true
        isFinished = true
    }

    /// Returns `nil` if the user cancels.
    func run() async throws -> CapturedImage? {
        let panels = showPanels()
        defer { panels.forEach { $0.orderOut(nil) } }
        let area = try await ScreenCapturer.prepare(displayID, region: region, leavingOut: panels)
        let worker = StitchWorker()
        var isLast = false
        while !isLast {
            // Once more after finishing, for what scrolled in the meantime.
            isLast = isFinished
            let (progress, size) = await worker.add(try await area.capture())
            guard !isCancelled else { return nil }
            self.size = size
            switch progress {
            case .still: if status == .lost { status = .moving }
            case .moved: status = .moving
            case .lost: status = .lost
            case .full: isLast = true
            }
            if !isLast { try? await Task.sleep(for: .milliseconds(15)) }
        }
        guard let image = await worker.makeImage() else { throw ImageExportError.encodingFailed }
        return CapturedImage(image: image, scale: Double(area.scale), region: area.region)
    }

    private func showPanels() -> [NSPanel] {
        guard let screen = NSScreen.screens.first(where: { $0.displayID == displayID }) else { return [] }
        let selection = Geometry.flip(region, primaryScreenHeight: NSScreen.primaryHeight)
        let frame = OverlayPanel(screen: screen, content: ScrollingFrameView(selection: selection), image: nil)
        // Scrolling and clicking go to the app below.
        frame.ignoresMouseEvents = true

        let hosting = FirstMouseHostingView(rootView: AnyView(ScrollingBar(capture: self)))
        let bar = OverlayPanel(content: hosting)
        let size = hosting.fittingSize, visible = screen.visibleFrame, gap: CGFloat = 14
        var origin = CGPoint(x: selection.midX - size.width / 2, y: selection.minY - gap - size.height)
        if origin.y < visible.minY { origin.y = selection.maxY + gap }
        if origin.y + size.height > visible.maxY {
            // No room above or below: beside it, or else over its bottom edge. It never shows up in the capture.
            origin.y = max(selection.minY, visible.minY) + gap
            if selection.maxX + gap + size.width <= visible.maxX {
                origin.x = selection.maxX + gap
            } else if selection.minX - gap - size.width >= visible.minX {
                origin.x = selection.minX - gap - size.width
            }
        }
        bar.setFrame(Geometry.keep(CGRect(origin: origin, size: size), in: visible), display: true)
        frame.orderFrontRegardless()
        bar.orderFrontRegardless()
        return [frame, bar]
    }
}

/// Compares and joins the captures off the main thread.
private actor StitchWorker {
    private var stitcher = ScrollStitcher()

    func add(_ image: CGImage) -> (ScrollStitcher.Progress, CGSize) { (stitcher.add(image), stitcher.currentSize) }
    func makeImage() -> CGImage? { stitcher.makeImage() }
}

struct ScrollingBar: View {
    let capture: ScrollingCapture

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: capture.status == .lost ? "exclamationmark.triangle.fill" : "arrow.up.and.down.text.horizontal")
                .font(.title2)
                .foregroundStyle(capture.status == .lost ? AnyShapeStyle(.yellow) : AnyShapeStyle(.primary))
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(verbatim: "\(Int(capture.size.width)) × \(Int(capture.size.height))")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            // Fits every message, so the bar doesn't change size.
            .frame(width: 275, alignment: .leading)
            Button("Cancel", action: capture.cancel)
            Button("Done", action: capture.finish).buttonStyle(.borderedProminent)
        }
        .fixedSize()
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .modifier(SystemPanelBackground())
    }

    private var title: LocalizedStringKey {
        switch capture.status {
        case .waiting: "Scroll through the content"
        case .moving: "Keep scrolling, or click Done"
        case .lost: "Too fast. Scroll back a little."
        }
    }
}

/// Dims everything but the area being captured.
final class ScrollingFrameView: NSView {
    private let selection: CGRect

    init(selection: CGRect) {
        self.selection = selection
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func draw(_ dirtyRect: NSRect) {
        guard let window else { return }
        // Whole pixels and a small gap: nothing drawn here may touch the area.
        let rect = backingAlignedRect(window.convertFromScreen(selection), options: .alignAllEdgesOutward)
            .insetBy(dx: -2, dy: -2)
        NSColor.black.withAlphaComponent(0.25).setFill()
        bounds.fill()
        NSColor.clear.setFill()
        rect.fill(using: .copy)
        NSColor.controlAccentColor.setStroke()
        let border = NSBezierPath(rect: rect.insetBy(dx: -1, dy: -1))
        border.lineWidth = 2
        border.stroke()
    }
}
