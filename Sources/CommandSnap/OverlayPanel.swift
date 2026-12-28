import AppKit
import CommandSnapCore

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

    /// Puts a bar next to an area without covering it, if there is room.
    func place(_ size: CGSize, beside selection: CGRect, in visible: CGRect) {
        let gap: CGFloat = 14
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
        setFrame(Geometry.keep(CGRect(origin: origin, size: size), in: visible), display: true)
    }

    override var canBecomeKey: Bool { true }

    /// Panels are normally kept below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
