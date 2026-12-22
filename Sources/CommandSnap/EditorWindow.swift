import AppKit
import CommandSnapCore
import SwiftUI

/// Opens and tracks editor windows, one per capture.
final class EditorPresenter {
    private var controllers: [UUID: EditorWindowController] = [:]

    /// - Parameter onDone: receives the result when the user clicks Done.
    func open(
        _ capture: StoredCapture, store: CaptureStore,
        onDone: @escaping (CaptureDocument, CGImage, Data) -> Void
    ) {
        let id = capture.document.id
        if let existing = controllers[id] {
            NSApp.activate()
            existing.window?.makeKeyAndOrderFront(nil)
            return
        }
        guard let base = ImageExport.load(capture.imageURL) else {
            Alerts.show(
                title: String(localized: "Couldn’t open the capture"),
                message: String(localized: "The original image is no longer in the history.")
            )
            return
        }
        let model = EditorModel(capture: capture, base: base, store: store)
        model.onDone = { [weak self] document, image, data in
            self?.controllers[id]?.close()
            onDone(document, image, data)
        }
        let controller = EditorWindowController(model: model) { [weak self] in
            self?.controllers[id] = nil
            self?.updateActivationPolicy()
        }
        controllers[id] = controller
        updateActivationPolicy()
        NSApp.activate()
        controller.showWindow(nil)
    }

    func closeAll() { controllers.values.forEach { $0.close() } }

    /// While the editor is open, the app shows up in the Dock and the app switcher.
    private func updateActivationPolicy() {
        NSApp.setActivationPolicy(controllers.isEmpty ? .accessory : .regular)
    }
}

final class EditorWindowController: NSWindowController, NSWindowDelegate {
    private let model: EditorModel
    private let onClose: () -> Void

    init(model: EditorModel, onClose: @escaping () -> Void) {
        self.model = model
        self.onClose = onClose
        let hosting = NSHostingController(rootView: EditorView(model: model))
        hosting.sceneBridgingOptions = [.toolbars]
        hosting.sizingOptions = [.minSize]
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.title = model.document.metadata.source?.appName ?? String(localized: "Capture")
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self

        let area = (NSScreen.underPointer ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        let image = model.visibleRect.size
        let size = CGSize(
            width: min(max(image.width + 80, 1000), area.width * 0.9),
            height: min(max(image.height + 140, 520), area.height * 0.9)
        )
        window.setFrame(
            CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height),
            display: false
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc func copy(_ sender: Any?) { model.copy() }
    @objc func saveDocument(_ sender: Any?) { model.save() }

    func windowWillClose(_ notification: Notification) {
        model.commitPendingText?()
        if model.tool == .crop { model.applyCropDraft() }
        onClose()
    }
}

struct EditorView: View {
    let model: EditorModel

    var body: some View {
        VStack(spacing: 0) {
            EditorCanvas(model: model)
            Divider()
            bottomBar
        }
        // Narrower than this, toolbar items move to the overflow menu in some languages.
        .frame(minWidth: 960, minHeight: 420)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Tool", selection: Binding(get: { model.tool }, set: { model.choose($0) })) {
                    ForEach(EditorTool.allCases) { tool in
                        Label(tool.title, systemImage: tool.symbol)
                            .help("\(tool.title) (\(tool.key.uppercased()))")
                            .tag(tool)
                    }
                }
                .pickerStyle(.segmented)
                .labelStyle(.iconOnly)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                ColorPicker("Color", selection: color, supportsOpacity: false)
                    .labelsHidden()
                    .help("Color")
            }
            // Liquid Glass draws each group on its own surface.
            if #available(macOS 26, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Copy", systemImage: "doc.on.doc", action: model.copy)
                    .help("Copy image (⌘C)")
                Button("Save", systemImage: "square.and.arrow.down", action: model.save)
                    .help("Save to Pictures (⌘S)")
            }
            // Pushes Done to the trailing edge, away from the other buttons.
            if #available(macOS 26, *) {
                ToolbarSpacer(.flexible, placement: .primaryAction)
            } else {
                ToolbarItem(placement: .primaryAction) { Spacer() }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Done", action: model.done)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Finish and return to the thumbnail (⌘Return)")
            }
        }
    }

    private var bottomBar: some View {
        ZStack {
            message
            HStack {
                if model.tool != .crop { styleControls }
                Spacer()
                zoomControls
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(.bar)
    }

    @ViewBuilder private var message: some View {
        if model.tool == .crop {
            HStack {
                Text("Drag to choose the area")
                Button("Entire Image") { model.cropDraft = model.fullRect }
                    .disabled(model.cropDraft == model.fullRect)
                Button("Cancel", action: model.cancelCrop)
                Button("Crop", action: model.finishCrop).buttonStyle(.borderedProminent)
            }
        } else if let status = model.status {
            Label(status, systemImage: "checkmark.circle.fill")
        }
    }

    private var styleControls: some View {
        HStack(spacing: 8) {
            Image(systemName: model.styledKind == .text ? "textformat.size" : "lineweight")
                .foregroundStyle(.secondary)
            Slider(value: Binding(get: { model.lineWidth }, set: { model.setLineWidth($0.rounded()) }), in: 1...30) {
                Text("Thickness")
            }
            .labelsHidden()
            .frame(width: 130)
            Text(verbatim: "\(Int(model.lineWidth)) pt")
                .monospacedDigit()
                .frame(width: 38, alignment: .leading)
            if model.styledKind == .arrow {
                Picker("Arrow Style", selection: Binding(get: { model.arrowStyle }, set: { model.setArrowStyle($0) })) {
                    ForEach(Annotation.ArrowStyle.allCases, id: \.self) { style in
                        Image(nsImage: style.icon)
                            .accessibilityLabel(style.title)
                            .help(style.title)
                            .tag(style)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
        }
        // Blur has no lines, so there is nothing to adjust.
        .disabled(model.styledKind == .blur)
        .help("Thickness of lines; also sets the size of text and numbering")
    }

    private var zoomControls: some View {
        HStack(spacing: 4) {
            Button("Zoom Out", systemImage: "minus.magnifyingglass") { model.performZoom?(.zoomOut) }
                .help("Zoom Out")
            ZoomMenu(model: model).frame(width: 80)
            Button("Zoom In", systemImage: "plus.magnifyingglass") { model.performZoom?(.zoomIn) }
                .help("Zoom In")
        }
        .labelStyle(.iconOnly)
    }

    private var color: Binding<Color> {
        Binding(
            get: { Color(nsColor: NSColor(hex: model.colorHex)) },
            set: { model.setColor(NSColor($0).hex) }
        )
    }
}

/// Shows the current zoom and offers common levels.
private struct ZoomMenu: NSViewRepresentable {
    let model: EditorModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: true)
        button.setAccessibilityLabel(String(localized: "Zoom"))
        let menu = NSMenu()
        // A pull-down button shows its first item as the title.
        menu.addItem(NSMenuItem())
        let fit = menu.addItem(
            withTitle: String(localized: "Zoom to Fit"), action: #selector(Coordinator.fit), keyEquivalent: ""
        )
        fit.target = context.coordinator
        menu.addItem(.separator())
        for value in [0.25, 0.5, 0.75, 1, 1.5, 2, 4] {
            let title = value == 1 ? String(localized: "Actual Size") : Self.percent(value)
            let item = menu.addItem(withTitle: title, action: #selector(Coordinator.scale(_:)), keyEquivalent: "")
            item.target = context.coordinator
            item.representedObject = value
        }
        button.menu = menu
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        button.menu?.items.first?.title = Self.percent(model.zoom)
    }

    private static func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(0)))
    }

    final class Coordinator: NSObject {
        private let model: EditorModel

        init(model: EditorModel) { self.model = model }

        @objc func fit() { model.performZoom?(.fit) }

        @objc func scale(_ sender: NSMenuItem) {
            if let value = sender.representedObject as? Double { model.performZoom?(.scale(value)) }
        }
    }
}

extension NSColor {
    convenience init(hex: String) {
        let value = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0xFF3B30
        self.init(
            srgbRed: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255, alpha: 1
        )
    }

    var hex: String {
        guard let color = usingColorSpace(.sRGB) else { return "#FF3B30" }
        func byte(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(
            format: "#%02X%02X%02X", byte(color.redComponent), byte(color.greenComponent), byte(color.blueComponent)
        )
    }
}
