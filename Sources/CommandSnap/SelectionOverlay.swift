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
    private var panels: [NSPanel] = []
    private var completion: ((Selection?) -> Void)?

    init(mode: SelectionMode) { self.mode = mode }

    /// Returns `nil` if the user cancels.
    func run() async -> Selection? {
        windows = WindowFinder.visibleWindows()
        return await withCheckedContinuation { continuation in
            completion = { continuation.resume(returning: $0) }
            showPanels()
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

    private func refresh() { panels.forEach { $0.contentView?.needsDisplay = true } }

    private func showPanels() {
        let active = NSScreen.underPointer
        for screen in NSScreen.screens {
            guard let displayID = screen.displayID else { continue }
            let panel = SelectionPanel(
                contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false
            )
            panel.level = .screenSaver
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.animationBehavior = .none
            panel.ignoresMouseEvents = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let view = SelectionView(overlay: self, displayID: displayID)
            panel.contentView = view
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            if screen == active {
                panel.makeKey()
                panel.makeFirstResponder(view)
            }
            panels.append(panel)
        }
        guard !panels.isEmpty else { return finish(nil) }
        updateHighlight()
        NSCursor.crosshair.set()
    }
}

private final class SelectionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class SelectionView: NSView {
    private unowned let overlay: SelectionOverlay
    private let displayID: CGDirectDisplayID
    private var dragStart: CGPoint?
    private var selection: CGRect?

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

    override func mouseMoved(with event: NSEvent) {
        NSCursor.crosshair.set()
        overlay.updateHighlight()
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: overlay.finish(nil) // Esc
        case 49 where dragStart == nil: overlay.toggleMode() // Space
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
        selection = Geometry.rect(from: dragStart, to: clamped(event))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if overlay.mode == .window {
            if let window = overlay.highlighted { overlay.finish(.window(window)) }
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
            drawSize(of: selection)
        }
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

    private func drawSize(of rect: CGRect) {
        let scale = window?.backingScaleFactor ?? 1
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
