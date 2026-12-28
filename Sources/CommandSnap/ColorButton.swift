import AppKit
import SwiftUI

/// Shows the current color and opens a palette right below it.
/// The system color picker opens a separate window, and its compact version looks like a pop-up menu.
struct ColorButton: NSViewRepresentable {
    let hex: String
    let onChange: @MainActor (String) -> Void

    func makeNSView(context: Context) -> ColorButtonView { ColorButtonView() }

    func updateNSView(_ view: ColorButtonView, context: Context) {
        view.show(hex, isEnabled: context.environment.isEnabled, onChange: onChange)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ColorButtonView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 36, height: 28))
    }
}

/// Not an `NSButton`: in a toolbar, those ignore clicks near their edges and take the color out of their image.
final class ColorButtonView: NSView, NSPopoverDelegate {
    private var onChange: @MainActor (String) -> Void = { _ in }
    private let popover = NSPopover()
    private var closedAt = 0.0
    private var hex = "#000000"
    private var isEnabled = true
    private var isHovered = false { didSet { needsDisplay = true } }
    private var isPressed = false { didSet { needsDisplay = true } }

    init() {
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

    func show(_ hex: String, isEnabled: Bool, onChange: @escaping @MainActor (String) -> Void) {
        self.hex = hex
        self.onChange = onChange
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
        NSColor(hex: hex).withAlphaComponent(isEnabled ? 1 : 0.3).setFill()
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
            rootView: ColorPalette(color: hex, onChange: onChange) { [weak self] in self?.popover.close() }
        )
        popover.show(relativeTo: bounds, of: self, preferredEdge: .minY)
    }

    func popoverWillClose(_ notification: Notification) { closedAt = ProcessInfo.processInfo.systemUptime }
}

struct ColorPalette: View {
    let onChange: @MainActor (String) -> Void
    let close: () -> Void
    @State private var color: String
    @State private var code: String
    private let preferences: Preferences

    /// As many as there are colors in a row.
    private static let columns = Array(repeating: GridItem(.fixed(22), spacing: 6), count: 10)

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

    init(
        color: String, preferences: Preferences = .shared, onChange: @escaping @MainActor (String) -> Void, close: @escaping () -> Void
    ) {
        self.preferences = preferences
        self.onChange = onChange
        self.close = close
        _color = State(initialValue: color)
        _code = State(initialValue: color)
    }

    private func choose(_ hex: String) {
        color = hex
        onChange(hex)
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) { ForEach(Self.main, id: \.self) { cell($0, in: Circle()) } }
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(Self.shades, id: \.self) { row in
                    GridRow { ForEach(row, id: \.self) { cell($0, in: RoundedRectangle(cornerRadius: 5)) } }
                }
            }
            if !preferences.favoriteColors.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Favorites").font(.subheadline).foregroundStyle(.secondary)
                    LazyVGrid(columns: Self.columns, spacing: 6) {
                        ForEach(preferences.favoriteColors, id: \.self) { cell($0, in: Circle()) }
                    }
                }
            }
            HStack {
                TextField("Color Code", text: $code)
                    .textFieldStyle(.roundedBorder)
                    .monospaced()
                    .onChange(of: code) { if let hex = Self.hex(from: code) { choose(hex) } }
                    .onSubmit(close)
                Button(
                    isFavorite(color) ? "Remove from Favorites" : "Add to Favorites",
                    systemImage: isFavorite(color) ? "star.fill" : "star"
                ) { preferences.toggleFavorite(color) }
                    .labelStyle(.iconOnly)
                    .help(isFavorite(color) ? "Remove from Favorites" : "Add to Favorites")
                Button("Pick from Screen", systemImage: "eyedropper", action: pickFromScreen)
                    .labelStyle(.iconOnly)
                    .help("Pick from Screen")
            }
        }
        .padding(14)
        .fixedSize()
    }

    private func isFavorite(_ hex: String) -> Bool { preferences.favoriteColors.contains(hex) }

    private func cell(_ hex: String, in shape: some InsettableShape) -> some View {
        Button {
            choose(hex)
            close()
        } label: {
            shape
                .fill(Color(nsColor: NSColor(hex: hex)))
                .overlay { shape.strokeBorder(.secondary.opacity(0.4), lineWidth: 0.5) }
                .frame(width: 22, height: 22)
                .overlay {
                    if hex == color { shape.inset(by: -3).strokeBorder(.tint, lineWidth: 2) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: hex))
        .accessibilityAddTraits(hex == color ? .isSelected : [])
        .contextMenu {
            Button(isFavorite(hex) ? "Remove from Favorites" : "Add to Favorites") { preferences.toggleFavorite(hex) }
        }
    }

    private func pickFromScreen() {
        close()
        NSColorSampler().show { [onChange] color in
            // Always called on the main thread, though it isn't declared that way.
            MainActor.assumeIsolated {
                if let color { onChange(color.hex) }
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
