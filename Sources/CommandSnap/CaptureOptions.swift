import AppKit
import CommandSnapCore
import SwiftUI

/// What was chosen in the options bar.
enum CaptureChoice {
    case area(CGRect, CGDirectDisplayID)
    case scrolling(CGRect, CGDirectDisplayID)
    case screen(CGDirectDisplayID)
    case window, text
}

/// An area that can be adjusted before capturing, with a bar for its size, proportions and timer.
@Observable
final class CaptureOptions {
    static let delays = [0, 3, 5, 10]

    /// In global AppKit coordinates.
    private(set) var selection: CGRect
    private(set) var screen: NSScreen
    var ratio: AspectRatio {
        didSet {
            preferences.selectionRatio = ratio
            if let value = ratio.value { selection = Geometry.fit(selection, ratio: value) }
            refresh()
        }
    }
    var delay: Int { didSet { preferences.captureDelay = delay } }
    @ObservationIgnored fileprivate let images: [CGDirectDisplayID: CapturedImage]
    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private var panels: [NSPanel] = []
    @ObservationIgnored private var bar: NSPanel?
    @ObservationIgnored private var completion: ((CaptureChoice?) -> Void)?

    /// - Parameter images: what each display was showing, if the screen is to be frozen.
    init(images: [CGDirectDisplayID: CapturedImage] = [:], preferences: Preferences = .shared) {
        self.images = images
        self.preferences = preferences
        let ratio = preferences.selectionRatio
        self.ratio = ratio
        delay = preferences.captureDelay
        let area: CGRect
        if let last = preferences.lastArea, let screen = last.screen {
            self.screen = screen
            area = Geometry.flip(last.region.cgRect, primaryScreenHeight: NSScreen.primaryHeight)
        } else {
            let screen = NSScreen.underPointer ?? NSScreen.screens[0]
            self.screen = screen
            area = screen.frame.insetBy(dx: screen.frame.width / 4, dy: screen.frame.height / 4)
        }
        selection = ratio.value.map { Geometry.fit(area, ratio: $0) } ?? area
    }

    /// Returns `nil` if the user cancels.
    func run() async -> CaptureChoice? {
        await withCheckedContinuation { continuation in
            completion = { continuation.resume(returning: $0) }
            showPanels()
        }
    }

    func finish(_ choice: CaptureChoice?) {
        guard let completion else { return }
        self.completion = nil
        (panels + [bar].compactMap(\.self)).forEach { $0.orderOut(nil) }
        panels = []
        bar = nil
        NSCursor.arrow.set()
        completion(choice)
    }

    func capture(scrolling: Bool = false) {
        guard let displayID = screen.displayID, selection.width >= 1, selection.height >= 1 else { return }
        let region = Geometry.flip(selection, primaryScreenHeight: NSScreen.primaryHeight)
        finish(scrolling ? .scrolling(region, displayID) : .area(region, displayID))
    }

    func captureScreen() { finish(screen.displayID.map(CaptureChoice.screen)) }

    // MARK: - Selection

    func select(_ rect: CGRect, on screen: NSScreen) {
        self.screen = screen
        selection = rect
        refresh()
    }

    /// In pixels of the display, which is what the final image will have.
    var pixelSize: CGSize {
        let scale = screen.backingScaleFactor
        return CGSize(width: (selection.width * scale).rounded(), height: (selection.height * scale).rounded())
    }

    func setPixels(width: Double? = nil, height: Double? = nil) {
        let scale = screen.backingScaleFactor
        var size = selection.size
        if let width { size.width = max(width, 1) / scale }
        if let height { size.height = max(height, 1) / scale }
        if let value = ratio.value {
            if width != nil { size.height = size.width / value } else { size.width = size.height * value }
            size = Geometry.fit(size, within: screen.frame.size)
        }
        selection = Geometry.resize(selection, to: size, in: screen.frame)
        refresh()
        panels.first { $0.screen == screen }?.makeKey()
    }

    // MARK: - Panels

    private func refresh() {
        panels.forEach { ($0 as? OverlayPanel)?.content?.needsDisplay = true }
        placeBar()
    }

    /// Hidden while dragging, so it doesn't cover what is being selected.
    func setAdjusting(_ isAdjusting: Bool) { bar?.alphaValue = isAdjusting ? 0 : 1 }

    private func placeBar() {
        guard let bar, let content = bar.contentView else { return }
        let size = content.fittingSize, area = screen.visibleFrame, gap: CGFloat = 14
        var y = selection.minY - gap - size.height
        if y < area.minY { y = selection.maxY + gap }
        if y + size.height > area.maxY { y = max(selection.minY, area.minY) + gap }
        bar.setFrame(Geometry.keep(
            CGRect(x: selection.midX - size.width / 2, y: y, width: size.width, height: size.height), in: area
        ), display: true)
    }

    private func showPanels() {
        for screen in NSScreen.screens {
            guard let displayID = screen.displayID else { continue }
            let panel = OverlayPanel(
                screen: screen, content: OptionsView(options: self, screen: screen), image: images[displayID]?.image
            )
            panel.orderFrontRegardless()
            panels.append(panel)
        }
        let bar = OverlayPanel(content: FirstMouseHostingView(rootView: AnyView(OptionsBar(options: self))))
        self.bar = bar
        placeBar()
        bar.orderFrontRegardless()
        (panels.first { $0.screen == screen } ?? panels.first)?.makeKey()
    }
}

private struct OptionsBar: View {
    @Bindable var options: CaptureOptions

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                size("Width", \.width) { options.setPixels(width: $0) }
                Text(verbatim: "×").foregroundStyle(.secondary)
                size("Height", \.height) { options.setPixels(height: $0) }
            }
            Picker("Proportions", selection: $options.ratio) {
                Text("Free").tag(AspectRatio.free)
                Divider()
                ForEach(AspectRatio.allCases.filter { $0 != .free }, id: \.self) { Text(verbatim: $0.rawValue).tag($0) }
            }
            .help("Proportions")
            Picker("Timer", selection: $options.delay) {
                Label("No Timer", systemImage: "timer").tag(0)
                ForEach(CaptureOptions.delays.filter { $0 > 0 }, id: \.self) { seconds in
                    Label("\(seconds) seconds", systemImage: "timer").tag(seconds)
                }
            }
            .help("Timer")
            Divider().frame(height: 20)
            HStack(spacing: 4) {
                Button("Scrolling Capture", systemImage: CaptureCommand.scrolling.symbol) { options.capture(scrolling: true) }
                    .help("Scrolling Capture")
                Button("Capture Entire Screen", systemImage: CaptureCommand.screen.symbol, action: options.captureScreen)
                    .help("Capture Entire Screen")
                Button("Capture Window", systemImage: CaptureCommand.window.symbol) { options.finish(.window) }
                    .help("Capture Window")
                Button("Copy Text from Screen", systemImage: CaptureCommand.text.symbol) { options.finish(.text) }
                    .help("Copy Text from Screen")
            }
            .labelStyle(.iconOnly)
            Divider().frame(height: 20)
            Button("Cancel") { options.finish(nil) }
            Button("Capture Area") { options.capture() }.buttonStyle(.borderedProminent)
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .fixedSize()
        .padding(12)
        .modifier(SystemPanelBackground())
        .onExitCommand { options.finish(nil) }
    }

    private func size(
        _ title: LocalizedStringKey, _ side: KeyPath<CGSize, CGFloat>, set: @escaping @MainActor @Sendable (Double) -> Void
    ) -> some View {
        TextField(title, value: Binding(get: { Double(options.pixelSize[keyPath: side]) }, set: { set($0) }),
                  format: .number.precision(.fractionLength(0)).grouping(.never))
            .textFieldStyle(.roundedBorder)
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .frame(width: 56)
            .help(title)
    }
}

/// Dims one display and lets the selection be drawn, moved and resized.
final class OptionsView: NSView {
    private enum Gesture {
        case resize(CGRect, SelectionHandle)
        case move(CGRect, from: CGPoint)
    }

    private unowned let options: CaptureOptions
    private let screen: NSScreen
    private var gesture: Gesture?

    init(options: CaptureOptions, screen: NSScreen) {
        self.options = options
        self.screen = screen
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseMoved, .cursorUpdate], owner: self
        ))
        setAccessibilityLabel(String(localized: "Area to capture. Drag to adjust it; Return captures and Esc cancels."))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func global(_ event: NSEvent) -> CGPoint { window?.convertPoint(toScreen: event.locationInWindow) ?? .zero }

    private func handle(at point: CGPoint) -> SelectionHandle? {
        guard options.screen == screen else { return nil }
        // Corners first: they overlap the sides in small selections.
        return SelectionHandle.all.sorted { abs($0.x * $0.y) > abs($1.x * $1.y) }.first {
            let position = $0.position(in: options.selection)
            return hypot(position.x - point.x, position.y - point.y) <= 10
        }
    }

    override func cursorUpdate(with event: NSEvent) { updateCursor(event) }
    override func mouseMoved(with event: NSEvent) { updateCursor(event) }

    private func updateCursor(_ event: NSEvent) {
        let point = global(event)
        if let handle = handle(at: point) {
            if handle.y == 0 {
                NSCursor.resizeLeftRight.set()
            } else if handle.x == 0 {
                NSCursor.resizeUpDown.set()
            } else {
                NSCursor.crosshair.set()
            }
        } else if options.screen == screen, options.selection.contains(point) {
            NSCursor.openHand.set()
        } else {
            NSCursor.crosshair.set()
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        let point = global(event)
        if let handle = handle(at: point) {
            gesture = .resize(options.selection, handle)
        } else if options.screen == screen, options.selection.contains(point) {
            if event.clickCount == 2 { return options.capture() }
            NSCursor.closedHand.set()
            gesture = .move(options.selection, from: point)
        } else {
            gesture = .resize(CGRect(origin: point, size: .zero), SelectionHandle(x: 1, y: 1))
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = global(event), bounds = screen.frame
        switch gesture {
        case .resize(let rect, let handle):
            // Shift makes a square, like in the editor.
            let ratio = options.ratio.value ?? (event.modifierFlags.contains(.shift) ? 1 : nil)
            let result = Geometry.resize(rect, handle: handle, to: point, ratio: ratio, in: bounds)
            // A click that barely moves keeps the current selection.
            if result.width >= 3, result.height >= 3 { options.select(result, on: screen) }
        case .move(let rect, let start):
            options.select(
                Geometry.keep(rect.offsetBy(dx: point.x - start.x, dy: point.y - start.y), in: bounds), on: screen
            )
        case nil:
            return
        }
        options.setAdjusting(true)
    }

    override func mouseUp(with event: NSEvent) {
        gesture = nil
        options.setAdjusting(false)
        updateCursor(event)
    }

    override func rightMouseDown(with event: NSEvent) { options.finish(nil) }

    override func keyDown(with event: NSEvent) {
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 53: options.finish(nil) // Esc
        case 36, 76: options.capture() // Return
        case 123: nudge(-step, 0)
        case 124: nudge(step, 0)
        case 125: nudge(0, -step)
        case 126: nudge(0, step)
        default: break
        }
    }

    private func nudge(_ dx: CGFloat, _ dy: CGFloat) {
        let bounds = options.screen.frame
        options.select(Geometry.keep(options.selection.offsetBy(dx: dx, dy: dy), in: bounds), on: options.screen)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.35).setFill()
        bounds.fill()
        guard options.screen == screen, let window else { return }
        let rect = window.convertFromScreen(options.selection)
        // Almost clear instead of clear, so clicks inside still arrive here.
        NSColor.black.withAlphaComponent(0.01).setFill()
        rect.fill(using: .copy)
        NSColor.white.setStroke()
        NSBezierPath(rect: rect.insetBy(dx: -0.5, dy: -0.5)).stroke()
        for handle in SelectionHandle.all {
            let position = handle.position(in: rect)
            let knob = NSBezierPath(ovalIn: CGRect(x: position.x - 5, y: position.y - 5, width: 10, height: 10))
            NSColor.white.setFill()
            knob.fill()
            NSColor.controlAccentColor.setStroke()
            knob.lineWidth = 1.5
            knob.stroke()
        }
        if gesture != nil { SelectionLabel.draw(for: rect, scale: screen.backingScaleFactor, in: bounds) }
    }
}
