import AppKit
import CommandSnapCore
import SwiftUI

/// Stacks thumbnails in the bottom-left corner of the screen that contains the pointer.
/// Pinned ones don't go away on their own and keep their place on whichever screen they're on.
final class ThumbnailPresenter {
    static let size = CGSize(width: 288, height: 208)
    private static let margin: CGFloat = 20
    private static let spacing: CGFloat = 12
    private static let maximum = 4

    private struct Entry {
        let id: UUID
        let panel: NSPanel
        let model: ThumbnailModel
    }

    private var entries: [Entry] = [] { didSet { updateMonitors() } }
    private var screen: NSScreen?
    private var monitors: [Any] = []
    /// Where pinned thumbnails go back to after being edited.
    private var pinnedOrigins: [UUID: CGPoint] = [:]

    var hasPinned: Bool { entries.contains { $0.model.isPinned } }

    /// - Parameter file: the image dragged into other apps. It must match what the thumbnail shows.
    func show(
        _ capture: StoredCapture, image: CGImage, data: Data, file: URL?,
        onEdit: @escaping (_ selectingText: Bool) -> Void
    ) {
        close(capture.document.id)
        let id = capture.document.id
        let model = ThumbnailModel(
            capture: capture, image: image, data: data, file: file, isPinned: pinnedOrigins[id] != nil,
            onEdit: { [weak self] selectingText in
                self?.rememberPin(id)
                onEdit(selectingText)
            },
            onPinChange: { [weak self] in self?.layout() }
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
        panel.contentView = FirstMouseHostingView(rootView: AnyView(ThumbnailView(model: model)))

        entries.insert(Entry(id: id, panel: panel, model: model), at: 0)
        for entry in entries.filter({ !$0.model.isPinned }).dropFirst(Self.maximum) { close(entry.id) }
        if let origin = pinnedOrigins.removeValue(forKey: id) {
            panel.setFrame(CGRect(origin: origin, size: Self.size), display: true)
        }
        screen = NSScreen.underPointer
        layout()
        panel.orderFrontRegardless()
    }

    func closeAll() {
        entries.forEach { $0.panel.orderOut(nil) }
        entries = []
    }

    func closePinned() {
        for entry in entries where entry.model.isPinned { close(entry.id) }
    }

    private func rememberPin(_ id: UUID) {
        guard let entry = entries.first(where: { $0.id == id }), entry.model.isPinned else { return }
        pinnedOrigins[id] = entry.panel.frame.origin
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
        guard let screen else { return }
        let area = screen.visibleFrame
        for entry in entries where entry.model.isPinned {
            let frame = entry.panel.frame
            let center = CGPoint(x: frame.midX, y: frame.midY)
            guard let current = NSScreen.screens.first(where: { $0.frame.contains(center) }),
                  current.displayID != screen.displayID
            else { continue }
            entry.panel.setFrame(Geometry.move(frame, from: current.visibleFrame, to: area), display: true)
        }
        let stacked = entries.filter { !$0.model.isPinned }
        let origins = Geometry.stack(
            stacked.count, size: Self.size, in: area, margin: Self.margin, spacing: Self.spacing,
            avoiding: entries.filter(\.model.isPinned).map(\.panel.frame)
        )
        for (entry, origin) in zip(stacked, origins) {
            entry.panel.setFrame(CGRect(origin: origin, size: Self.size), display: true)
        }
    }
}

@Observable
final class ThumbnailModel {
    let capture: StoredCapture
    let image: CGImage
    let file: URL?
    private(set) var status: String?
    /// Stays on screen, even after copying or saving, until the user closes it.
    private(set) var isPinned: Bool
    private let data: Data
    private let onEdit: (_ selectingText: Bool) -> Void
    private let onPinChange: () -> Void
    @ObservationIgnored private var statusTask: Task<Void, Never>?
    private let onClose: () -> Void

    init(
        capture: StoredCapture, image: CGImage, data: Data, file: URL?, isPinned: Bool = false,
        onEdit: @escaping (_ selectingText: Bool) -> Void, onPinChange: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.capture = capture
        self.image = image
        self.data = data
        self.file = file
        self.onEdit = onEdit
        self.isPinned = isPinned
        self.onPinChange = onPinChange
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
        // Before closing, so a pinned thumbnail can come back to the same place.
        onEdit(selectingText)
        onClose()
    }

    func togglePin() {
        isPinned.toggle()
        onPinChange()
    }

    func close() { onClose() }

    private func finish(_ message: String) {
        status = message
        statusTask?.cancel()
        statusTask = Task {
            try? await Task.sleep(for: .seconds(0.9))
            guard !Task.isCancelled else { return }
            if isPinned { status = nil } else { onClose() }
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
                Button(
                    model.isPinned ? "Unpin Thumbnail" : "Pin Thumbnail",
                    systemImage: model.isPinned ? "pin.fill" : "pin", action: model.togglePin
                )
                .help(model.isPinned ? "Unpin Thumbnail" : "Pin Thumbnail")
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
        .overlay(alignment: .top) {
            if model.isPinned {
                Capsule().fill(.tertiary).frame(width: 36, height: 4).padding(.top, 4).allowsHitTesting(false)
            }
        }
        // Dragging the image takes it to another app; dragging anywhere else moves the thumbnail.
        .background { if model.isPinned { WindowDragArea() } }
        .modifier(SystemPanelBackground())
    }
}

/// Moves its window when dragged.
private struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowDragView { WindowDragView() }
    func updateNSView(_ view: WindowDragView, context: Context) {}
}

final class WindowDragView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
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
/// Not generic: a generic one crashes the Swift 6.3 optimizer (Xcode 26).
final class FirstMouseHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
