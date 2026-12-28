import AppKit
import SwiftUI

/// Shows the current color and opens a palette right below it.
/// The system color picker opens a separate window, and its compact version looks like a pop-up menu.
struct ColorButton: NSViewRepresentable {
    let model: EditorModel

    func makeNSView(context: Context) -> ColorButtonView { ColorButtonView(model: model) }

    func updateNSView(_ view: ColorButtonView, context: Context) {
        view.show(NSColor(hex: model.colorHex), isEnabled: context.environment.isEnabled)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ColorButtonView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 36, height: 28))
    }
}

/// Not an `NSButton`: in a toolbar, those ignore clicks near their edges and take the color out of their image.
final class ColorButtonView: NSView, NSPopoverDelegate {
    private let model: EditorModel
    private let popover = NSPopover()
    private var closedAt = 0.0
    private var color = NSColor.black
    private var isEnabled = true
    private var isHovered = false { didSet { needsDisplay = true } }
    private var isPressed = false { didSet { needsDisplay = true } }

    init(model: EditorModel) {
        self.model = model
        super.init(frame: .zero)
        popover.behavior = .transient
        // While it fades out, clicks on the button would be ignored.
        popover.animates = false
        popover.delegate = self
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self
        ))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(String(localized: "Color"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ color: NSColor, isEnabled: Bool) {
        self.color = color
        self.isEnabled = isEnabled
        setAccessibilityEnabled(isEnabled)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if isEnabled, isHovered || isPressed {
            NSColor.labelColor.withAlphaComponent(isPressed ? 0.16 : 0.08).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
        let size: CGFloat = 18
        let circle = NSBezierPath(ovalIn: CGRect(
            x: bounds.midX - size / 2, y: bounds.midY - size / 2, width: size, height: size
        ))
        color.withAlphaComponent(isEnabled ? 1 : 0.3).setFill()
        circle.fill()
        // Keeps black and white visible over any toolbar.
        (isEnabled ? NSColor.secondaryLabelColor : .quaternaryLabelColor).setStroke()
        circle.lineWidth = 1
        circle.stroke()
    }

    // MARK: - Clicks

    /// Dragging from here must not move the window.
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func mouseDown(with event: NSEvent) { isPressed = isEnabled }
    override func mouseDragged(with event: NSEvent) { isPressed = isEnabled && contains(event) }

    override func mouseUp(with event: NSEvent) {
        isPressed = false
        if isEnabled, contains(event) { togglePalette() }
    }

    override func accessibilityPerformPress() -> Bool {
        if isEnabled { togglePalette() }
        return isEnabled
    }

    private func contains(_ event: NSEvent) -> Bool { bounds.contains(convert(event.locationInWindow, from: nil)) }

    // MARK: - Palette

    private func togglePalette() {
        if popover.isShown { return popover.close() }
        // Clicking the button already closed the palette, which must not open again.
        guard ProcessInfo.processInfo.systemUptime - closedAt > 0.3 else { return }
        popover.contentViewController = NSHostingController(
            rootView: ColorPalette(model: model) { [weak self] in self?.popover.close() }
        )
        popover.show(relativeTo: bounds, of: self, preferredEdge: .minY)
    }

    func popoverWillClose(_ notification: Notification) { closedAt = ProcessInfo.processInfo.systemUptime }
}

struct ColorPalette: View {
    let model: EditorModel
    let close: () -> Void
    @State private var code: String

    /// The system colors people reach for most.
    static let main = [
        "#FF3B30", "#FF9500", "#FFCC00", "#34C759", "#00C7BE", "#007AFF", "#5856D6", "#FF2D55", "#FFFFFF", "#000000",
    ]
    /// From light to dark, with grays at the end.
    static let shades: [[String]] = [(0.25, 1.0), (0.5, 1), (0.8, 0.9), (0.9, 0.65), (0.9, 0.4)].enumerated().map { row, tone in
        let hues = [3.0, 35, 48, 135, 177, 211, 241, 285, 340].map {
            NSColor(hue: $0 / 360, saturation: tone.0, brightness: tone.1, alpha: 1).hex
        }
        return hues + [NSColor(white: 0.85 - Double(row) * 0.17, alpha: 1).hex]
    }

    init(model: EditorModel, close: @escaping () -> Void) {
        self.model = model
        self.close = close
        _code = State(initialValue: model.colorHex)
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) { ForEach(Self.main, id: \.self) { cell($0, in: Circle()) } }
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(Self.shades, id: \.self) { row in
                    GridRow { ForEach(row, id: \.self) { cell($0, in: RoundedRectangle(cornerRadius: 5)) } }
                }
            }
            HStack {
                TextField("Color Code", text: $code)
                    .textFieldStyle(.roundedBorder)
                    .monospaced()
                    .onChange(of: code) { if let hex = Self.hex(from: code) { model.setColor(hex) } }
                    .onSubmit(close)
                Button("Pick from Screen", systemImage: "eyedropper", action: pickFromScreen)
                    .labelStyle(.iconOnly)
                    .help("Pick from Screen")
            }
        }
        .padding(14)
        .fixedSize()
    }

    private func cell(_ hex: String, in shape: some InsettableShape) -> some View {
        Button {
            model.setColor(hex)
            close()
        } label: {
            shape
                .fill(Color(nsColor: NSColor(hex: hex)))
                .overlay { shape.strokeBorder(.secondary.opacity(0.4), lineWidth: 0.5) }
                .frame(width: 22, height: 22)
                .overlay {
                    if hex == model.colorHex { shape.inset(by: -3).strokeBorder(.tint, lineWidth: 2) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: hex))
        .accessibilityAddTraits(hex == model.colorHex ? .isSelected : [])
    }

    private func pickFromScreen() {
        close()
        NSColorSampler().show { color in
            // Always called on the main thread, though it isn't declared that way.
            MainActor.assumeIsolated {
                if let color { model.setColor(color.hex) }
            }
        }
    }

    /// `nil` unless it is a complete code, with or without `#`.
    static func hex(from text: String) -> String? {
        let digits = text.trimmingCharacters(in: .whitespaces).trimmingPrefix("#")
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit) else { return nil }
        return "#" + digits.uppercased()
    }
}
