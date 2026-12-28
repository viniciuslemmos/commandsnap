import AppKit
import CommandSnapCore
import SwiftUI

/// Keeps captures floating above other windows.
final class PinPresenter {
    private var panels: [UUID: PinPanel] = [:]

    var isEmpty: Bool { panels.isEmpty }

    /// Whether clicks go through any of them.
    var hasClickThrough: Bool { panels.values.contains { $0.ignoresMouseEvents } }

    /// They can't be clicked to undo it, so this comes from the menu bar.
    func restoreClicks() { panels.values.forEach { $0.ignoresMouseEvents = false } }

    /// Pinning the same capture again updates it in place.
    func pin(_ capture: StoredCapture, image: CGImage, data: Data, onEdit: @escaping () -> Void) {
        let id = capture.document.id
        let scale = capture.document.metadata.scale
        let size = CGSize(width: Double(image.width) / scale, height: Double(image.height) / scale)
        let area = (NSScreen.underPointer ?? NSScreen.main)?.visibleFrame ?? CGRect(origin: .zero, size: size)
        let limit = CGSize(width: area.width * 0.6, height: area.height * 0.6)
        let fitted = Geometry.fit(size, within: limit)
        // Offsets each new one, so they don't hide each other.
        let offset = CGFloat(panels.count % 6) * 24
        var frame = CGRect(
            x: area.midX - fitted.width / 2 + offset, y: area.midY - fitted.height / 2 - offset,
            width: fitted.width, height: fitted.height
        )
        if let previous = panels[id] {
            frame.origin = CGPoint(x: previous.frame.minX, y: previous.frame.maxY - frame.height)
        }
        close(id)

        let view = PinView(image: image, data: data, fileName: capture.document.imageFileName, actualSize: size)
        view.onClose = { [weak self] in self?.close(id) }
        view.onEdit = { [weak self] in
            self?.close(id)
            onEdit()
        }
        let panel = PinPanel(contentView: view, frame: frame)
        panel.orderFrontRegardless()
        panels[id] = panel
    }

    func close(_ id: UUID) { panels.removeValue(forKey: id)?.orderOut(nil) }

    func closeAll() {
        panels.values.forEach { $0.orderOut(nil) }
        panels = [:]
    }
}

/// Never activates CommandSnap. It has the keyboard only after a click, until a key it doesn't use is pressed.
final class PinPanel: NSPanel {
    fileprivate var usesKeyboard = false
    override var canBecomeKey: Bool { usesKeyboard }

    init(contentView: NSView, frame: CGRect) {
        super.init(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered, defer: false
        )
        self.contentView = contentView
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .utilityWindow
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        contentAspectRatio = frame.size
        let smallest = PinView.minimumScale(for: frame.size)
        contentMinSize = CGSize(width: frame.width * smallest, height: frame.height * smallest)
        setFrame(frame, display: true)
    }
}

final class PinView: NSView {
    private static let opacities = [1, 0.75, 0.5, 0.25]
    /// Shortest side, so a pin never gets too small to grab.
    private static let minimumSide: CGFloat = 32
    private static let maximumEnlargement: CGFloat = 5

    var onClose: (() -> Void)?
    var onEdit: (() -> Void)?
    private let data: Data
    private let fileName: String
    private let actualSize: CGSize
    private let closeButton: NSView

    init(image: CGImage, data: Data, fileName: String, actualSize: CGSize) {
        self.data = data
        self.fileName = fileName
        self.actualSize = actualSize
        let button = PinCloseButton()
        closeButton = FirstMouseHostingView(rootView: AnyView(button))
        super.init(frame: CGRect(origin: .zero, size: actualSize))
        wantsLayer = true
        layer?.contents = image
        layer?.contentsGravity = .resize
        layer?.minificationFilter = .trilinear
        layer?.cornerRadius = 6
        layer?.masksToBounds = true

        button.action.perform = { [weak self] in self?.onClose?() }
        closeButton.isHidden = true
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(closeButton)
        NSLayoutConstraint.activate([
            closeButton.topAnchor.constraint(equalTo: topAnchor),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited], owner: self
        ))
        menu = makeMenu()
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(String(localized: "Pinned capture"))
        setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: String(localized: "Close")) { [weak self] in
                self?.onClose?()
                return true
            },
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { closeButton.isHidden = false }
    override func mouseExited(with event: NSEvent) { closeButton.isHidden = true }

    override func mouseDown(with event: NSEvent) {
        guard event.clickCount < 2 else {
            onEdit?()
            return
        }
        takeKeyboard()
        window?.performDrag(with: event)
    }

    // MARK: - Keyboard

    override var acceptsFirstResponder: Bool { true }

    private func takeKeyboard() {
        guard let panel = window as? PinPanel else { return }
        panel.usesKeyboard = true
        panel.makeKey()
        panel.makeFirstResponder(self)
    }

    /// Gives it back to the app in use, which macOS only does once the panel leaves the screen.
    private func returnKeyboard() {
        guard let panel = window as? PinPanel, panel.isKeyWindow else { return }
        panel.usesKeyboard = false
        panel.animationBehavior = .none
        panel.orderOut(nil)
        panel.orderFrontRegardless()
        panel.animationBehavior = .utilityWindow
    }

    /// The arrow keys move it one point at a time, or ten with Shift.
    override func keyDown(with event: NSEvent) {
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 123: move(-step, 0)
        case 124: move(step, 0)
        case 125: move(0, -step)
        case 126: move(0, step)
        default: returnKeyboard()
        }
    }

    private func move(_ dx: CGFloat, _ dy: CGFloat) {
        guard let window else { return }
        let origin = CGPoint(x: window.frame.minX + dx, y: window.frame.minY + dy)
        // Part of it always stays within reach.
        let size = window.frame.size
        let frame = CGRect(origin: origin, size: size).insetBy(dx: min(16, size.width / 4), dy: min(16, size.height / 4))
        guard NSScreen.screens.contains(where: { $0.frame.intersects(frame) }) else { return }
        window.setFrameOrigin(origin)
    }

    // MARK: - Size

    static func minimumScale(for size: CGSize) -> CGFloat {
        min(1, minimumSide / min(size.width, size.height))
    }

    override func magnify(with event: NSEvent) { zoom(by: 1 + event.magnification) }

    override func scrollWheel(with event: NSEvent) {
        // Without this, a flick would keep resizing after the fingers leave the trackpad.
        guard event.momentumPhase.isEmpty else { return }
        zoom(by: exp(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.005 : 0.05)))
    }

    /// Keeps the point under the pointer in place.
    private func zoom(by factor: CGFloat) {
        guard let window else { return }
        let current = window.frame.width / actualSize.width
        let target = min(max(current * factor, Self.minimumScale(for: actualSize)), Self.maximumEnlargement)
        resize(to: target, around: NSEvent.mouseLocation)
    }

    private func resize(to scale: CGFloat, around point: CGPoint) {
        guard let window else { return }
        // Always from the actual size, so rounding never adds up and distorts the image.
        let size = CGSize(width: actualSize.width * scale, height: actualSize.height * scale)
        window.setFrame(Geometry.resize(window.frame, to: size, around: point), display: true)
        window.invalidateShadow()
    }

    // MARK: - Menu

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        add(String(localized: "Copy"), "doc.on.doc", #selector(copyImage), to: menu)
        add(String(localized: "Save"), "square.and.arrow.down", #selector(saveImage), to: menu)
        add(String(localized: "Edit"), "pencil.tip.crop.circle", #selector(edit), to: menu)
        menu.addItem(.separator())
        add(String(localized: "Actual Size"), "1.magnifyingglass", #selector(showActualSize), to: menu)
        let opacity = add(String(localized: "Opacity"), "circle.lefthalf.filled", nil, to: menu)
        let submenu = NSMenu()
        for value in Self.opacities {
            let title = value.formatted(.percent.precision(.fractionLength(0)))
            let item = submenu.addItem(withTitle: title, action: #selector(setOpacity(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = value
            item.state = value == 1 ? .on : .off
        }
        opacity.submenu = submenu
        add(String(localized: "Let Clicks Through"), "cursorarrow.slash", #selector(letClicksThrough), to: menu)
        menu.addItem(.separator())
        add(String(localized: "Close"), "xmark", #selector(closePin), to: menu)
        return menu
    }

    @discardableResult
    private func add(_ title: String, _ symbol: String, _ action: Selector?, to menu: NSMenu) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return item
    }

    @objc private func copyImage() {
        guard !Clipboard.copy(png: data) else { return }
        Alerts.show(title: String(localized: "Couldn’t copy"), message: String(localized: "Try again."))
    }

    @objc private func saveImage() {
        do {
            _ = try AppFolders.save(png: data, named: fileName)
            NoticePresenter.shared.show(.init(title: AppFolders.savedMessage, symbol: "checkmark.circle.fill"))
        } catch {
            Alerts.show(title: String(localized: "Couldn’t save"), message: error.localizedDescription)
        }
    }

    @objc private func edit() { onEdit?() }
    @objc private func closePin() { onClose?() }

    @objc private func letClicksThrough() {
        guard let window else { return }
        window.ignoresMouseEvents = true
        // The pointer no longer leaves it.
        closeButton.isHidden = true
        NoticePresenter.shared.show(.init(
            title: String(localized: "Clicks now go through the image"),
            detail: String(localized: "To use it again, choose Make Pinned Captures Clickable from the CommandSnap menu."),
            symbol: "cursorarrow.slash",
            action: .init(title: String(localized: "Undo")) { [weak window] in window?.ignoresMouseEvents = false }
        ), for: .seconds(8))
    }

    @objc private func showActualSize() {
        guard let frame = window?.frame else { return }
        resize(to: 1, around: CGPoint(x: frame.midX, y: frame.midY))
    }

    @objc private func setOpacity(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? Double else { return }
        window?.alphaValue = value
        sender.menu?.items.forEach { $0.state = $0 == sender ? .on : .off }
    }
}

private struct PinCloseButton: View {
    /// Set after the view exists, because the button needs its owner.
    final class Action { var perform: () -> Void = {} }
    let action = Action()

    var body: some View {
        Button("Close", systemImage: "xmark") { action.perform() }
            .labelStyle(.iconOnly)
            .buttonBorderShape(.circle)
            .controlSize(.small)
            .modifier(FloatingButtonStyle())
            .padding(6)
            .help("Close")
    }
}
