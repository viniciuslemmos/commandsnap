import AppKit
import CommandSnapCore
import SwiftUI

extension Backdrop {
    /// Gradients from the top left to the bottom right.
    static let gradients: [[String]] = [
        ["#3A7BFF", "#8E5CFF"], ["#5AC8FA", "#007AFF"], ["#34C8A0", "#0A84C6"], ["#A8E063", "#34A853"],
        ["#FFD75E", "#FF9500"], ["#FF9A5A", "#FF2D55"], ["#FF7EB3", "#A24BFF"], ["#C9B6FF", "#7FB5FF"],
        ["#F6D5F7", "#FBE9D7"], ["#E3E9F0", "#B4C0D0"], ["#4B5568", "#1C222E"], ["#2B1055", "#7597DE"],
    ]
    static let plainColors = ["#FFFFFF", "#E5E5EA", "#8E8E93", "#1C1C1E", "#000000"]
}

/// Opens the background options from the bottom bar.
struct BackdropButton: View {
    @Bindable var model: EditorModel

    var body: some View {
        Button("Background", systemImage: "photo.artframe") { model.isChoosingBackdrop = true }
            .labelStyle(.iconOnly)
            .help("Background, margins and shadow")
            .popover(isPresented: $model.isChoosingBackdrop, arrowEdge: .top) { BackdropForm(model: model) }
    }
}

struct BackdropForm: View {
    let model: EditorModel
    @State private var code = ""

    private static let columns = Array(repeating: GridItem(.fixed(38), spacing: 8), count: 6)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Background").font(.headline)
                Spacer()
                Button("Remove") { model.removeBackdrop() }.disabled(model.document.backdrop == nil)
            }
            LazyVGrid(columns: Self.columns, spacing: 8) {
                ForEach(Backdrop.gradients, id: \.self) { colors in
                    swatch(colors, name: String(localized: "Gradient")) {
                        LinearGradient(
                            colors: colors.map { Color(nsColor: NSColor(hex: $0)) }, startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                    }
                }
                swatch([], name: String(localized: "Transparent")) { TransparencyPattern() }
                ForEach(Backdrop.plainColors, id: \.self) { hex in
                    swatch([hex], name: hex) { Color(nsColor: NSColor(hex: hex)) }
                }
            }
            HStack {
                TextField("Color Code", text: $code, prompt: Text(verbatim: "#3A7BFF"))
                    .textFieldStyle(.roundedBorder)
                    .monospaced()
                    .frame(width: 96)
                    .onChange(of: code) { if let hex = ColorPalette.hex(from: code) { model.setBackdropColors([hex]) } }
                Spacer()
                Button("Choose Image…", action: model.chooseBackdropImage)
            }
            Divider()
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                slider("Margins", backdrop.padding, in: Backdrop.paddings, unit: "pt") { value in
                    model.changeBackdrop(coalescing: "padding") { $0.padding = value }
                }
                slider("Corners", backdrop.cornerRadius, in: Backdrop.cornerRadii, unit: "pt") { value in
                    model.changeBackdrop(coalescing: "corners") { $0.cornerRadius = value }
                }
                slider("Shadow", backdrop.shadow * 100, in: 0...100, unit: "%") { value in
                    model.changeBackdrop(coalescing: "shadow") { $0.shadow = value / 100 }
                }
                GridRow {
                    Text("Balance").fixedSize()
                    Toggle("Center the content", isOn: Binding(
                        get: { backdrop.isBalanced == true },
                        set: { isOn in model.changeBackdrop { $0.isBalanced = isOn ? true : nil } }
                    ))
                    .toggleStyle(.checkbox)
                    .fixedSize()
                    .help("Evens out the space around what is in the capture, when its edges have a single color")
                    .gridCellColumns(2)
                }
                GridRow {
                    Text("Proportion").fixedSize()
                    Picker("Proportion", selection: Binding(
                        get: { backdrop.ratio ?? .free },
                        set: { ratio in model.changeBackdrop { $0.ratio = ratio == .free ? nil : ratio } }
                    )) {
                        ForEach(AspectRatio.allCases, id: \.self) { ratio in
                            Text(ratio == .free ? String(localized: "Automatic") : ratio.rawValue).tag(ratio)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .gridCellColumns(2)
                }
            }
            .disabled(model.document.backdrop == nil)
        }
        .padding(16)
        .fixedSize()
    }

    /// Before there is one, the controls show what it will start with.
    private var backdrop: Backdrop { model.document.backdrop ?? model.lastBackdrop }

    private func swatch(_ colors: [String], name: String, @ViewBuilder content: () -> some View) -> some View {
        let current = model.document.backdrop
        let isSelected = current != nil && current?.imageName == nil && current?.colors == colors
        let shape = RoundedRectangle(cornerRadius: 7)
        return Button { model.setBackdropColors(colors) } label: {
            content()
                .frame(width: 38, height: 28)
                .clipShape(shape)
                .overlay { shape.strokeBorder(.secondary.opacity(0.4), lineWidth: 0.5) }
                .overlay { if isSelected { shape.inset(by: -3).strokeBorder(.tint, lineWidth: 2) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func slider(
        _ title: LocalizedStringKey, _ value: Double, in range: ClosedRange<Double>, unit: String,
        onChange: @escaping (Double) -> Void
    ) -> some View {
        GridRow {
            Text(title).fixedSize()
            Slider(value: Binding(get: { value }, set: { onChange($0.rounded()) }), in: range) { Text(title) }
                .labelsHidden()
                .frame(width: 130)
            Text(verbatim: "\(Int(value.rounded())) \(unit)")
                .monospacedDigit()
                .frame(width: 46, alignment: .trailing)
        }
    }
}

/// The usual checkerboard for what is transparent.
private struct TransparencyPattern: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            let side = 6.0
            for row in 0...Int(size.height / side) {
                for column in 0...Int(size.width / side) where (row + column) % 2 == 0 {
                    let square = CGRect(x: Double(column) * side, y: Double(row) * side, width: side, height: side)
                    context.fill(Path(square), with: .color(Color(white: 0.8)))
                }
            }
        }
    }
}

extension EditorModel {
    var lastBackdrop: Backdrop { preferences.editorStyle.lastBackdrop }

    func setBackdropColors(_ colors: [String]) {
        changeBackdrop {
            $0.colors = colors
            $0.imageName = nil
        }
    }

    func chooseBackdropImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            if response == .OK, let url = panel.url { self?.setBackdropImage(.file(url)) }
        }
        // The popover closes on its own when the panel takes the focus.
        let window = NSApp.mainWindow
        isChoosingBackdrop = false
        if let window { panel.beginSheetModal(for: window, completionHandler: finish) } else { panel.begin(completionHandler: finish) }
    }
}
