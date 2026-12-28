import AppKit
import CommandSnapCore
import SwiftUI

/// Changes to the whole image: turning it and its final size.
struct ImageControls: View {
    @Bindable var model: EditorModel

    var body: some View {
        HStack(spacing: 4) {
            BackdropButton(model: model)
            TurnMenu(model: model).fixedSize()
            Button { model.isResizing = true } label: {
                Text(verbatim: "\(Int(model.outputSize.width)) × \(Int(model.outputSize.height))").monospacedDigit()
            }
            .help("Resize Image…")
            .accessibilityLabel("Resize Image…")
            .popover(isPresented: $model.isResizing, arrowEdge: .top) { ResizeForm(model: model) }
        }
    }
}

private struct TurnMenu: NSViewRepresentable {
    let model: EditorModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: true)
        let name = String(localized: "Rotate and Flip")
        button.setAccessibilityLabel(name)
        button.toolTip = name
        button.imagePosition = .imageOnly
        let menu = NSMenu()
        // A pull-down button shows its first item.
        let face = NSMenuItem()
        face.image = NSImage(systemSymbolName: Turn.right.symbol, accessibilityDescription: name)
        menu.addItem(face)
        for (index, turn) in Turn.allCases.enumerated() {
            let item = menu.addItem(withTitle: turn.title, action: #selector(Coordinator.turn(_:)), keyEquivalent: "")
            item.target = context.coordinator
            item.image = NSImage(systemSymbolName: turn.symbol, accessibilityDescription: nil)
            item.tag = index
        }
        button.menu = menu
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {}

    final class Coordinator: NSObject {
        private let model: EditorModel

        init(model: EditorModel) { self.model = model }

        @objc func turn(_ sender: NSMenuItem) { model.turn(Turn.allCases[sender.tag]) }
    }
}

/// Final size in pixels, always with the same proportions.
struct ResizeForm: View {
    let model: EditorModel
    /// Size without resizing.
    private let original: CGSize
    @State private var width: String
    @State private var height: String

    init(model: EditorModel) {
        self.model = model
        original = model.originalSize
        _width = State(initialValue: String(Int(model.outputSize.width)))
        _height = State(initialValue: String(Int(model.outputSize.height)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Resize Image").font(.headline)
            HStack {
                field("Width", text: $width) { height = Self.other($0, original.height / original.width) }
                Text(verbatim: "×").foregroundStyle(.secondary)
                field("Height", text: $height) { width = Self.other($0, original.width / original.height) }
                Text(verbatim: "px").foregroundStyle(.secondary)
            }
            HStack {
                ForEach([25, 50, 75, 100], id: \.self) { percent in
                    Button((Double(percent) / 100).formatted(.percent)) { fill(Double(percent) / 100) }
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { model.isResizing = false }.keyboardShortcut(.cancelAction)
                Button("Resize", action: apply)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(factor == nil)
            }
        }
        .padding(16)
        .fixedSize()
    }

    private func field(
        _ title: LocalizedStringKey, text: Binding<String>, onEdit: @escaping (Double) -> Void
    ) -> some View {
        TextField(title, text: Binding(get: { text.wrappedValue }, set: { value in
            let digits = String(value.filter(\.isNumber).prefix(5))
            guard digits != text.wrappedValue else { return }
            text.wrappedValue = digits
            if let number = Double(digits) { onEdit(number) }
        }))
        .textFieldStyle(.roundedBorder)
        .monospacedDigit()
        .multilineTextAlignment(.trailing)
        .frame(width: 72)
    }

    private static func other(_ value: Double, _ ratio: Double) -> String { String(max(1, Int((value * ratio).rounded()))) }

    private func fill(_ factor: Double) {
        width = Self.other(original.width, factor)
        height = Self.other(original.height, factor)
    }

    /// `nil` if the size typed can't be used.
    private var factor: Double? {
        guard let width = Double(width), let height = Double(height), width >= 1, height >= 1 else { return nil }
        // The longer side is the more precise one.
        let factor = original.width >= original.height ? width / original.width : height / original.height
        guard CaptureDocument.resizeFactors.contains(factor), width * height <= 100_000_000 else { return nil }
        return factor
    }

    private func apply() {
        guard let factor else { return }
        model.resize(by: factor)
        model.isResizing = false
    }
}
