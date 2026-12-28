import AppKit
import CommandSnapCore
import SwiftUI

/// Opens and tracks editor windows, one per capture.
final class EditorPresenter {
    private var controllers: [UUID: EditorWindowController] = [:]

    /// - Parameters:
    ///   - selectingText: opens ready to select text on the image.
    ///   - onPin: receives the image to pin to the screen.
    ///   - onDone: receives the result when the user clicks Done.
    func open(
        _ capture: StoredCapture, store: CaptureStore, selectingText: Bool,
        onPin: @escaping (CaptureDocument, CGImage, Data) -> Void,
        onDone: @escaping (CaptureDocument, CGImage, Data) -> Void
    ) {
        let id = capture.document.id
        if let existing = controllers[id] {
            NSApp.activate()
            existing.window?.makeKeyAndOrderFront(nil)
            if selectingText { existing.startSelectingText() }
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
        model.onPin = onPin
        model.onDone = { [weak self] document, image, data in
            self?.controllers[id]?.close()
            onDone(document, image, data)
        }
        let controller = EditorWindowController(model: model) { [weak self] in
            if let window = self?.controllers[id]?.window { DockPresence.windowClosed(window) }
            self?.controllers[id] = nil
        }
        controllers[id] = controller
        if let window = controller.window { DockPresence.windowOpened(window) }
        NSApp.activate()
        controller.showWindow(nil)
        if selectingText { controller.startSelectingText() }
    }

    func close(_ id: UUID) { controllers[id]?.close() }
    func closeAll() { controllers.values.forEach { $0.close() } }
}

final class EditorWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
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
        window.title = model.document.metadata.origin ?? String(localized: "Capture")
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self

        let area = (NSScreen.underPointer ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        let image = model.visibleRect.size
        let size = CGSize(
            width: min(max(image.width + 80, 1200), area.width * 0.9),
            height: min(max(image.height + 140, 520), area.height * 0.9)
        )
        window.setFrame(
            CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height),
            display: false
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func startSelectingText() { model.startSelectingText() }

    /// Copies the selected text, if any; otherwise, the image.
    @objc func copy(_ sender: Any?) {
        if model.tool == .selectText, let text = model.textSelection?.selected, !text.isEmpty {
            model.copyText(text)
        } else {
            model.copy()
        }
    }

    @objc func toggleTextSelection(_ sender: Any?) {
        if model.tool == .selectText { model.stopSelectingText() } else { model.startSelectingText() }
    }

    @objc func saveDocument(_ sender: Any?) { model.save() }
    @objc func saveEditableFile(_ sender: Any?) { model.saveEditableFile(for: window) }
    @objc func rotateLeft(_ sender: Any?) { model.turn(.left) }
    @objc func rotateRight(_ sender: Any?) { model.turn(.right) }
    @objc func flipHorizontal(_ sender: Any?) { model.turn(.flipHorizontal) }
    @objc func flipVertical(_ sender: Any?) { model.turn(.flipVertical) }
    @objc func chooseBackdrop(_ sender: Any?) {
        showImageControls()
        model.isChoosingBackdrop = true
    }
    /// The buttons these forms open from are hidden in some modes.
    private func showImageControls() {
        if model.tool == .crop { model.finishCrop() }
        model.stopSelectingText()
    }
    @objc func resizeImage(_ sender: Any?) {
        showImageControls()
        model.isResizing = true
    }

    /// Text being edited handles its own pasting.
    @objc func paste(_ sender: Any?) { model.addImages(ImageInput.read(from: .general)) }
    @objc func addImage(_ sender: Any?) { model.chooseImages(for: window) }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action != #selector(paste(_:)) || ImageInput.isAvailable(in: .general)
    }

    func windowWillClose(_ notification: Notification) {
        model.close()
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
        .frame(minWidth: 1200, minHeight: 420)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Tool", selection: Binding(get: { model.tool }, set: { model.choose($0) })) {
                    ForEach(EditorTool.drawingTools) { tool in
                        Label(tool.title, systemImage: tool.symbol)
                            .help("\(tool.title) (\(tool.key.uppercased()))")
                            .tag(tool)
                    }
                }
                .pickerStyle(.segmented)
                .labelStyle(.iconOnly)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                ColorButton(hex: model.colorHex, onChange: { model.setColor($0) })
                    .frame(width: 36, height: 28)
                    .help("Color")
                    .disabled(!model.usesColor)
                Button("Add Image…", systemImage: "photo.badge.plus") { model.chooseImages(for: NSApp.keyWindow) }
                    .help("Add Image… (⇧⌘I)")
            }
            // Liquid Glass draws each group on its own surface.
            if #available(macOS 26, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Copy", systemImage: "doc.on.doc", action: model.copy)
                    .help("Copy image (⌘C)")
                Toggle("Select Text", systemImage: EditorTool.selectText.symbol, isOn: Binding(
                    get: { model.tool == .selectText },
                    set: { $0 ? model.startSelectingText() : model.stopSelectingText() }
                ))
                .help("Select Text (⇧⌘C)")
                Button("Pin to Screen", systemImage: "pin", action: model.pin)
                    .help("Pin to Screen")
                Button("Save", systemImage: "square.and.arrow.down", action: model.save)
                    .help("Save image (⌘S)")
            }
            // Pushes Done to the trailing edge, away from the other buttons even in a narrow window.
            if #available(macOS 26, *) {
                ToolbarSpacer(.flexible, placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) { Color.clear.frame(width: 16, height: 1).accessibilityHidden(true) }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .primaryAction) { Spacer(minLength: 24) }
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
                if model.tool != .crop, model.tool != .selectText { styleControls }
                Spacer()
                if model.tool != .crop, model.tool != .selectText { ImageControls(model: model).padding(.trailing, 8) }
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
                Picker("Proportion", selection: Binding(get: { model.cropRatio }, set: { model.setCropRatio($0) })) {
                    ForEach(AspectRatio.allCases, id: \.self) { ratio in
                        Text(ratio == .free ? String(localized: "Free") : ratio.rawValue).tag(ratio)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .help("Proportion")
                Button("Entire Image") { model.cropWholeImage() }
                    .disabled(model.cropDraft == model.fullRect)
                Button("Cancel", action: model.cancelCrop)
                Button("Crop", action: model.finishCrop).buttonStyle(.borderedProminent)
            }
        } else if let status = model.status {
            Label(status, systemImage: "checkmark.circle.fill")
        } else if model.tool == .selectText {
            textControls
        }
    }

    @ViewBuilder private var textControls: some View {
        if let text = model.textSelection {
            HStack {
                if !text.codes.isEmpty {
                    Button("Copy QR Code", systemImage: "qrcode") { model.copyCodes(text.codes) }
                        .labelStyle(.titleAndIcon)
                        .help(text.codes.joined(separator: "\n"))
                }
                if !text.all.isEmpty {
                    Text("Drag over the text you want")
                    Button("Copy All") { model.copyText(text.all) }
                    Button("Copy Selection") { model.copyText(text.selected) }
                        .buttonStyle(.borderedProminent)
                        .disabled(text.selected.isEmpty)
                } else if text.codes.isEmpty {
                    Label("No text found", systemImage: "text.magnifyingglass")
                }
            }
        } else {
            HStack {
                ProgressView().controlSize(.small)
                Text("Reading text…")
            }
        }
    }

    private var styleControls: some View {
        HStack(spacing: 8) {
            if let kind = model.styledKind {
                if kind.hasThickness { thickness }
                if kind == .highlighter, model.selection == nil {
                    Toggle("Fit to Text", systemImage: "text.line.first.and.arrowtriangle.forward", isOn: Binding(
                        get: { model.fitsHighlighter }, set: { model.setFitsHighlighter($0) }
                    ))
                    .toggleStyle(.button)
                    .labelStyle(.titleAndIcon)
                    .help("Over text, the highlighter takes the height of the line and follows it")
                }
                if kind == .spotlight {
                    intensity(
                        model.spotlightDimming, in: 0.2...0.9, help: "How much spotlights darken what is around them",
                        onChange: model.setSpotlightDimming
                    )
                }
                if kind == .blur, model.blurStyle != .solid {
                    intensity(
                        model.blurIntensity, in: 0...1, help: "Strength of the blur. Large text needs more.",
                        onChange: model.setBlurIntensity
                    )
                }
                if kind == .arrow {
                    StylePicker(
                        title: "Arrow Style", options: Annotation.ArrowStyle.allCases,
                        selection: Binding(get: { model.arrowStyle }, set: { model.setArrowStyle($0) })
                    ) { ($0.title, $0.icon) }
                }
                if kind == .text {
                    StylePicker(
                        title: "Text Style", options: Annotation.TextStyle.allCases,
                        selection: Binding(get: { model.textStyle }, set: { model.setTextStyle($0) })
                    ) { ($0.title, $0.icon) }
                }
                if kind.hasFill {
                    StylePicker(
                        title: "Fill Style", options: Annotation.FillStyle.allCases,
                        selection: Binding(get: { model.fillStyle }, set: { model.setFillStyle($0) })
                    ) { ($0.title, $0.icon) }
                }
                if kind.hasFill, model.fillStyle == .tinted {
                    intensity(
                        model.fillOpacity, in: 0.05...0.95, title: "Opacity", help: "Opacity of the fill",
                        onChange: model.setFillOpacity
                    )
                }
                if kind.hasCorners {
                    StylePicker(
                        title: "Corner Style", options: Annotation.CornerStyle.allCases,
                        selection: Binding(get: { model.cornerStyle }, set: { model.setCornerStyle($0) })
                    ) { ($0.title, $0.icon) }
                }
                if kind == .blur {
                    StylePicker(
                        title: "Blur Style", options: Annotation.BlurStyle.allCases,
                        selection: Binding(get: { model.blurStyle }, set: { model.setBlurStyle($0) })
                    ) { ($0.title, $0.icon) }
                }
            }
        }
    }

    private var thickness: some View {
        HStack(spacing: 8) {
            Image(systemName: model.styledKind == .text ? "textformat.size" : "lineweight")
                .foregroundStyle(.secondary)
            Slider(value: Binding(get: { model.lineWidth }, set: { model.setLineWidth($0.rounded()) }), in: model.minimumLineWidth...30) {
                Text("Thickness")
            }
            .labelsHidden()
            .frame(width: 130)
            Text(verbatim: "\(Int(model.lineWidth)) pt")
                .monospacedDigit()
                .frame(width: 38, alignment: .leading)
        }
        .help("Thickness of lines; also sets the size of text and numbering")
    }

    private func intensity(
        _ value: Double, in range: ClosedRange<Double>, title: LocalizedStringKey = "Intensity", help: LocalizedStringKey,
        onChange: @escaping (Double) -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "circle.lefthalf.filled").foregroundStyle(.secondary)
            Slider(value: Binding(get: { value }, set: { onChange(($0 * 100).rounded() / 100) }), in: range) {
                Text(title)
            }
            .labelsHidden()
            .frame(width: 130)
            Text(value, format: .percent.precision(.fractionLength(0)))
                .monospacedDigit()
                .frame(width: 44, alignment: .leading)
        }
        .help(help)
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
