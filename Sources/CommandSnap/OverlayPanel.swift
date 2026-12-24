import AppKit

/// Borderless panel above everything else, used while choosing what to capture.
final class OverlayPanel: NSPanel {
    /// The view that handles the selection, above the frozen screen if there is one.
    private(set) var content: NSView?

    /// Covers a whole display.
    /// - Parameter image: what the display was showing, to keep it still.
    convenience init(screen: NSScreen, content: NSView, image: CGImage?) {
        let container = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        if let image {
            let backdrop = NSView(frame: container.bounds)
            backdrop.wantsLayer = true
            backdrop.layer?.contents = image
            backdrop.layer?.contentsGravity = .resize
            container.addSubview(backdrop)
        }
        content.frame = container.bounds
        container.addSubview(content)
        self.init(content: container)
        self.content = content
        setFrame(screen.frame, display: true)
        makeFirstResponder(content)
    }

    init(content: NSView) {
        super.init(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        ignoresMouseEvents = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = content
    }

    override var canBecomeKey: Bool { true }

    /// Panels are normally kept below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
