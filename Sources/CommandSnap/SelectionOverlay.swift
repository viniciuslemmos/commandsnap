import AppKit
import CommandSnapCore

enum SelectionMode { case area, window }

enum Selection {
    /// Region in global Core Graphics coordinates.
    case area(CGRect, CGDirectDisplayID)
    case window(WindowInfo)
}

/// Covers every screen while the user picks an area or a window.
final class SelectionOverlay {
    private(set) var mode: SelectionMode
    private(set) var windows: [WindowInfo] = []
    private(set) var highlighted: WindowInfo?
    /// What each display was showing. Kept on screen when frozen, and used by the magnifier.
    private(set) var images: [CGDirectDisplayID: CapturedImage]
    private let isFrozen: Bool
    let showsCrosshair: Bool
    let showsMagnifier: Bool
    private var panels: [OverlayPanel] = []
    private var completion: ((Selection?) -> Void)?

    /// - Parameter images: what each display was showing, if the screen is to be frozen.
    init(mode: SelectionMode, images: [CGDirectDisplayID: CapturedImage] = [:], preferences: Preferences = .shared) {
        self.mode = mode
        self.images = images
        isFrozen = !images.isEmpty
        showsCrosshair = preferences.showsCrosshair
        showsMagnifier = preferences.showsMagnifier
    }

    /// Returns `nil` if the user cancels.
    func run() async -> Selection? {
        windows = WindowFinder.visibleWindows()
        return await withCheckedContinuation { continuation in
            completion = { continuation.resume(returning: $0) }
            showPanels()
            // The selection can start right away; the magnifier appears as soon as it has something to show.
            if showsMagnifier, !isFrozen {
                Task {
                    images = await ScreenCapturer.captureAllDisplays()
                    refresh()
                }
            }
        }
    }

    func finish(_ selection: Selection?) {
        guard let completion else { return }
        self.completion = nil
        panels.forEach { $0.orderOut(nil) }
        panels = []
        NSCursor.arrow.set()
        completion(selection)
    }

    /// The space bar switches between area and window, like macOS screenshots.
    func toggleMode() {
        mode = mode == .area ? .window : .area
        updateHighlight()
        refresh()
    }

    func updateHighlight() {
        let mouse = NSEvent.mouseLocation
        let point = CGPoint(x: mouse.x, y: NSScreen.primaryHeight - mouse.y)
        let found = mode == .window ? windows.first { $0.frame.contains(point) } : nil
        guard found != highlighted else { return }
        highlighted = found
        refresh()
    }

    /// Finishes with the window under the pointer, if any.
    func chooseWindow() {
        guard mode == .window else { return }
        updateHighlight()
        if let highlighted { finish(.window(highlighted)) }
    }

    private func refresh() { panels.forEach { $0.content?.needsDisplay = true } }

    private func showPanels() {
        let active = NSScreen.underPointer
        for screen in NSScreen.screens {
            guard let displayID = screen.displayID else { continue }
            let panel = OverlayPanel(
                screen: screen, content: SelectionView(overlay: self, displayID: displayID),
                image: isFrozen ? images[displayID]?.image : nil
            )
            panel.orderFrontRegardless()
            if screen == active { panel.makeKey() }
            panels.append(panel)
        }
        guard !panels.isEmpty else { return finish(nil) }
        updateHighlight()
        NSCursor.crosshair.set()
    }
}

final class SelectionView: NSView {
    private unowned let overlay: SelectionOverlay
    private let displayID: CGDirectDisplayID
    private var dragStart: CGPoint?
    private var selection: CGRect?
    /// `nil` while the pointer is on another display.
    private var pointer: CGPoint?

    init(overlay: SelectionOverlay, displayID: CGDirectDisplayID) {
        self.overlay = overlay
        self.displayID = displayID
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited, .cursorUpdate],
            owner: self
        ))
        setAccessibilityLabel(String(localized: "Capture selection. Drag to choose the area; Esc cancels."))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func rightMouseDown(with event: NSEvent) { overlay.finish(nil) }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }

    override func mouseExited(with event: NSEvent) {
        pointer = nil
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        NSCursor.crosshair.set()
        movePointer(to: clamped(event))
        overlay.updateHighlight()
    }

    private func movePointer(to point: CGPoint) {
        pointer = point
        if overlay.showsCrosshair || overlay.showsMagnifier { needsDisplay = true }
    }

    /// Moves the pointer itself, for precise selections.
    private func nudge(_ dx: CGFloat, _ dy: CGFloat, by step: CGFloat) {
        guard let window, let screen = window.screen else { return }
        let mouse = NSEvent.mouseLocation, area = screen.frame
        let target = CGPoint(
            x: min(max(mouse.x + dx * step, area.minX), area.maxX - 1), y: min(max(mouse.y + dy * step, area.minY + 1), area.maxY)
        )
        CGWarpMouseCursorPosition(CGPoint(x: target.x, y: NSScreen.primaryHeight - target.y))
        // Otherwise the mouse stays still for a moment after a jump.
        CGAssociateMouseAndMouseCursorPosition(1)
        overlay.updateHighlight()
        movePointer(to: convert(window.convertPoint(fromScreen: target), from: nil))
    }

    override func keyDown(with event: NSEvent) {
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 53: overlay.finish(nil) // Esc
        case 49 where dragStart == nil: overlay.toggleMode() // Space
        case 36, 76: overlay.chooseWindow() // Return, and Enter on the numeric keypad
        case 123: nudge(-1, 0, by: step)
        case 124: nudge(1, 0, by: step)
        case 125: nudge(0, -1, by: step)
        case 126: nudge(0, 1, by: step)
        default: break
        }
    }

    override func mouseDown(with event: NSEvent) {
        overlay.updateHighlight()
        guard overlay.mode == .area else { return }
        dragStart = clamped(event)
        selection = nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStart else { return }
        let point = clamped(event)
        selection = Geometry.rect(from: dragStart, to: point)
        pointer = point
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if overlay.mode == .window {
            overlay.chooseWindow()
            return
        }
        defer { dragStart = nil }
        guard let selection, let window, selection.width >= 3, selection.height >= 3 else {
            // Click without dragging: keep waiting for a selection.
            self.selection = nil
            needsDisplay = true
            return
        }
        let global = Geometry.flip(window.convertToScreen(selection), primaryScreenHeight: NSScreen.primaryHeight)
        overlay.finish(.area(global, displayID))
    }

    private func clamped(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(
            x: min(max(point.x, bounds.minX), bounds.maxX),
            y: min(max(point.y, bounds.minY), bounds.maxY)
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.25).setFill()
        bounds.fill()

        if overlay.mode == .window {
            drawHighlightedWindow()
        } else if let selection {
            NSColor.clear.setFill()
            selection.fill(using: .copy)
            NSColor.white.setStroke()
            NSBezierPath(rect: selection.insetBy(dx: -0.5, dy: -0.5)).stroke()
            SelectionLabel.draw(for: selection, scale: window?.backingScaleFactor ?? 1, in: bounds)
        }
        guard overlay.mode == .area, let pointer else { return }
        if overlay.showsCrosshair { drawCrosshair(at: pointer) }
        if overlay.showsMagnifier, let image = overlay.images[displayID] { Magnifier.draw(image, at: pointer, in: bounds) }
    }

    private func drawCrosshair(at point: CGPoint) {
        let path = NSBezierPath()
        path.move(to: CGPoint(x: bounds.minX, y: point.y.rounded(.down) + 0.5))
        path.line(to: CGPoint(x: bounds.maxX, y: point.y.rounded(.down) + 0.5))
        path.move(to: CGPoint(x: point.x.rounded(.down) + 0.5, y: bounds.minY))
        path.line(to: CGPoint(x: point.x.rounded(.down) + 0.5, y: bounds.maxY))
        // Dark below light, to stay visible over anything.
        NSColor.black.withAlphaComponent(0.4).setStroke()
        path.lineWidth = 3
        path.stroke()
        NSColor.white.setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    private func drawHighlightedWindow() {
        guard let window, let target = overlay.highlighted else { return }
        let screenFrame = Geometry.flip(target.frame, primaryScreenHeight: NSScreen.primaryHeight)
        let rect = window.convertFromScreen(screenFrame)
        guard rect.intersects(bounds) else { return }
        NSColor.controlAccentColor.withAlphaComponent(0.35).setFill()
        rect.fill(using: .copy)
        NSColor.controlAccentColor.setStroke()
        let border = NSBezierPath(rect: rect.insetBy(dx: 1, dy: 1))
        border.lineWidth = 2
        border.stroke()
    }
}

/// Size of the selection, in pixels, next to its corner.
enum SelectionLabel {
    static func draw(for rect: CGRect, scale: CGFloat, in bounds: CGRect) {
        let text = "\(Int((rect.width * scale).rounded())) × \(Int((rect.height * scale).rounded()))"
        let string = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium),
            .foregroundColor: NSColor.white,
        ])
        let size = string.size()
        var label = CGRect(x: rect.maxX - size.width - 12, y: rect.minY - size.height - 12,
                           width: size.width + 12, height: size.height + 6)
        if label.minY < bounds.minY { label.origin.y = rect.minY + 6 }
        label.origin.x = max(label.origin.x, bounds.minX + 4)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: label, xRadius: 5, yRadius: 5).fill()
        string.draw(at: CGPoint(x: label.minX + 6, y: label.minY + 3))
    }
}
