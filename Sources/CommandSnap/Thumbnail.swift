import AppKit
import CommandSnapCore
import SwiftUI

/// Stacks thumbnails in the bottom-left corner of the screen that contains the pointer.
final class ThumbnailPresenter {
    static let size = CGSize(width: 288, height: 208)
    private static let margin: CGFloat = 20
    private static let spacing: CGFloat = 12
    private static let maximum = 4

    private struct Entry {
        let id: UUID
        let panel: NSPanel
    }

    private var entries: [Entry] = [] { didSet { updateMonitors() } }
    private var screen: NSScreen?
    private var monitors: [Any] = []

    /// - Parameter file: the image dragged into other apps. It must match what the thumbnail shows.
    func show(
        _ capture: StoredCapture, image: CGImage, data: Data, file: URL?,
        onEdit: @escaping (_ selectingText: Bool) -> Void, onPin: @escaping () -> Void
    ) {
        close(capture.document.id)
        let id = capture.document.id
        let model = ThumbnailModel(
            capture: capture, image: image, data: data, file: file, onEdit: onEdit, onPin: onPin
        ) { [weak self] in self?.close(id) }

        let panel = NSPanel(
            contentRect: CGRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = FirstMouseHostingView(rootView: ThumbnailView(model: model))

        entries.insert(Entry(id: id, panel: panel), at: 0)
        while entries.count > Self.maximum { entries.removeLast().panel.orderOut(nil) }
        screen = NSScreen.underPointer
        layout()
        panel.orderFrontRegardless()
    }

    func closeAll() {
        entries.forEach { $0.panel.orderOut(nil) }
        entries = []
    }

    func close(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries.remove(at: index).panel.orderOut(nil)
        layout()
    }

    /// Watches the pointer only while there are thumbnails. Needs no Accessibility permission.
    private func updateMonitors() {
        if entries.isEmpty {
            monitors.forEach(NSEvent.removeMonitor)
            monitors = []
        } else if monitors.isEmpty {
            // Dragging doesn't send `mouseMoved`, so a thumbnail stays put while being dragged.
            let global = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
                self?.follow(to: NSScreen.underPointer)
            }
            let local = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
                self?.follow(to: NSScreen.underPointer)
                return event
            }
            monitors = [global, local].compactMap(\.self)
        }
    }

    func follow(to newScreen: NSScreen?) {
        guard let newScreen, newScreen.displayID != screen?.displayID else { return }
        screen = newScreen
        layout()
    }

    /// The most recent one is at the bottom.
    private func layout() {
        guard let area = screen?.visibleFrame else { return }
        var origin = CGPoint(x: area.minX + Self.margin, y: area.minY + Self.margin)
        for entry in entries {
            entry.panel.setFrame(CGRect(origin: origin, size: Self.size), display: true)
            origin.y += Self.size.height + Self.spacing
        }
    }
}

@Observable
final class ThumbnailModel {
    let capture: StoredCapture
    let image: CGImage
    let file: URL?
    private(set) var status: String?
    private let data: Data
    private let onEdit: (_ selectingText: Bool) -> Void
    private let onPin: () -> Void
    private let onClose: () -> Void

    init(
        capture: StoredCapture, image: CGImage, data: Data, file: URL?,
        onEdit: @escaping (_ selectingText: Bool) -> Void, onPin: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.capture = capture
        self.image = image
        self.data = data
        self.file = file
        self.onEdit = onEdit
        self.onPin = onPin
        self.onClose = onClose
    }

    var sourceName: String {
        capture.document.metadata.source?.appName ?? String(localized: "screen")
    }

    func copy() {
        guard Clipboard.copy(png: data) else {
            return Alerts.show(title: String(localized: "Couldn’t copy"), message: String(localized: "Try again."))
        }
        finish(String(localized: "Copied"))
    }

    func save() {
        do {
            _ = try AppFolders.save(png: data, named: capture.document.imageFileName)
            finish(AppFolders.savedMessage)
        } catch {
            Alerts.show(title: String(localized: "Couldn’t save"), message: error.localizedDescription)
        }
    }

    func edit(selectingText: Bool = false) {
        onClose()
        onEdit(selectingText)
    }

    func pin() {
        onClose()
        onPin()
    }

    func close() { onClose() }

    private func finish(_ message: String) {
        status = message
        Task {
            try? await Task.sleep(for: .seconds(0.9))
            onClose()
        }
    }
}

struct ThumbnailView: View {
    let model: ThumbnailModel

    var body: some View {
        VStack(spacing: 10) {
            Image(decorative: model.image, scale: 1)
                .resizable()
                .scaledToFit()
                .clipShape(.rect(cornerRadius: 6))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
                .onDrag { model.file.flatMap(NSItemProvider.init(contentsOf:)) ?? NSItemProvider() }
                .help("Drag to another app")
                .accessibilityLabel("Capture of \(model.sourceName)")

            if let status = model.status {
                Label(status, systemImage: "checkmark.circle.fill")
                    .frame(height: 24)
            } else {
                HStack {
                    Button("Edit", systemImage: "pencil.tip.crop.circle") { model.edit() }
                    Button("Copy", systemImage: "doc.on.doc", action: model.copy)
                    Button("Save", systemImage: "square.and.arrow.down", action: model.save)
                }
                .frame(height: 24)
            }
        }
        .overlay(alignment: .topLeading) {
            HStack(spacing: 4) {
                Button("Select Text", systemImage: "text.viewfinder") { model.edit(selectingText: true) }
                    .help("Select Text")
                Button("Pin to Screen", systemImage: "pin", action: model.pin)
                    .help("Pin to Screen")
            }
            .labelStyle(.iconOnly)
            .buttonBorderShape(.circle)
            .modifier(FloatingButtonStyle())
            .padding(6)
        }
        .overlay(alignment: .topTrailing) {
            Button("Close", systemImage: "xmark", action: model.close)
                .labelStyle(.iconOnly)
                .buttonBorderShape(.circle)
                .modifier(FloatingButtonStyle())
                .padding(6)
                .help("Close")
        }
        .controlSize(.small)
        .padding(12)
        .frame(width: ThumbnailPresenter.size.width, height: ThumbnailPresenter.size.height)
        .modifier(SystemPanelBackground())
    }
}

/// Liquid Glass on macOS 26 or later; the standard system material on earlier versions.
struct SystemPanelBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffect(.regular, in: .rect(cornerRadius: 18))
        } else {
            content.background(.regularMaterial, in: .rect(cornerRadius: 14))
        }
    }
}

/// Glass button that stays legible over any image.
struct FloatingButtonStyle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.buttonStyle(.glass)
        } else {
            content.buttonStyle(.bordered).background(.regularMaterial, in: .circle)
        }
    }
}

/// Lets buttons respond to the first click without activating the app.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
