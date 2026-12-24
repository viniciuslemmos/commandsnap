import AppKit
import CommandSnapCore
import SwiftUI

/// Lists thumbnails in the bottom-left corner of the screen that contains the pointer, oldest at the bottom.
/// Pinned ones leave the list and keep their place on whichever screen they're on.
final class ThumbnailPresenter {
    private static let margin: CGFloat = 20
    /// Older ones are closed beyond this, but stay in the history.
    private static let maximum = 30

    private struct Entry {
        let model: ThumbnailModel
        /// Only while pinned.
        var panel: NSPanel?
        var id: UUID { model.capture.document.id }
    }

    /// Newest first.
    private var entries: [Entry] = [] { didSet { updateMonitors() } }
    private let list = ThumbnailList()
    private lazy var listPanel: NSPanel = {
        let panel = Self.makePanel(ThumbnailListView(list: list))
        // The cards have their own: this one wouldn't follow them while scrolling.
        panel.hasShadow = false
        return panel
    }()
    private var screen: NSScreen?
    private var monitors: [Any] = []
    /// Where pinned thumbnails go back to after being edited.
    private var pinnedOrigins: [UUID: CGPoint] = [:]

    init() {
        list.onCloseAll = { [weak self] in
            self?.entries.removeAll { !$0.model.isPinned }
            self?.layout()
        }
    }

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
            onPinChange: { [weak self] in self?.pinChanged(id) }
        ) { [weak self] in self?.close(id) }

        // By when they were taken, so editing one doesn't change its place.
        let date = capture.document.metadata.capturedAt
        let index = entries.firstIndex { $0.model.capture.document.metadata.capturedAt <= date } ?? entries.endIndex
        entries.insert(Entry(model: model), at: index)
        let excess = entries.filter { !$0.model.isPinned }.dropFirst(Self.maximum)
        // The one being shown stays, even if it's the oldest.
        for entry in excess where entry.id != id { close(entry.id) }
        if let origin = pinnedOrigins.removeValue(forKey: id) {
            showPinned(id, frame: CGRect(origin: origin, size: model.size))
        }
        screen = NSScreen.underPointer
        layout()
        if !model.isPinned { list.reveal(id) }
    }

    func closeAll() {
        entries.forEach { $0.panel?.orderOut(nil) }
        entries = []
        layout()
    }

    func closePinned() {
        for entry in entries where entry.model.isPinned { close(entry.id) }
    }

    func close(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries.remove(at: index).panel?.orderOut(nil)
        layout()
    }

    // MARK: - Pinning

    private func rememberPin(_ id: UUID) {
        guard let panel = entries.first(where: { $0.id == id })?.panel else { return }
        pinnedOrigins[id] = panel.frame.origin
    }

    /// Pinning takes the thumbnail out of the list without moving it; unpinning puts it back.
    private func pinChanged(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let model = entries[index].model
        if model.isPinned {
            let place = model.frameInList, content = listPanel.frame
            showPinned(id, frame: CGRect(
                x: content.minX + place.minX, y: content.maxY - place.maxY, width: model.size.width, height: model.size.height
            ))
        } else {
            entries[index].panel?.orderOut(nil)
            entries[index].panel = nil
        }
        layout()
        if !model.isPinned { list.reveal(id) }
    }

    private func showPinned(_ id: UUID, frame: CGRect) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let panel = Self.makePanel(ThumbnailView(model: entries[index].model))
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let area = NSScreen.screens.first { $0.frame.contains(center) }?.visibleFrame
        // Keeps it inside the screen: editing may have changed its height.
        panel.setFrame(area.map { Geometry.move(frame, from: $0, to: $0) } ?? frame, display: true)
        panel.orderFrontRegardless()
        entries[index].panel = panel
    }

    private static func makePanel(_ content: some View) -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let hosting = FirstMouseHostingView(rootView: AnyView(content))
        // The presenter decides the size.
        hosting.sizingOptions = []
        panel.contentView = hosting
        return panel
    }

    // MARK: - Layout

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

    private func layout() {
        let listed = entries.map(\.model).filter { !$0.isPinned }
        guard let screen, !entries.isEmpty else {
            list.models = []
            return listPanel.orderOut(nil)
        }
        let area = screen.visibleFrame
        for panel in entries.compactMap(\.panel) {
            let frame = panel.frame
            let center = CGPoint(x: frame.midX, y: frame.midY)
            guard let current = NSScreen.screens.first(where: { $0.frame.contains(center) }),
                  current.displayID != screen.displayID
            else { continue }
            panel.setFrame(Geometry.move(frame, from: current.visibleFrame, to: area), display: true)
        }

        list.models = listed
        guard !listed.isEmpty else { return listPanel.orderOut(nil) }
        let size = list.contentSize
        let column = Geometry.column(
            size, in: area, margin: Self.margin, spacing: ThumbnailList.spacing,
            avoiding: entries.compactMap(\.panel?.frame)
        )
        list.isScrollable = column.height < size.height
        listPanel.setFrame(column.insetBy(dx: -ThumbnailList.inset, dy: -ThumbnailList.inset), display: true)
        listPanel.orderFrontRegardless()
    }
}

/// Thumbnails that aren't pinned.
@Observable
final class ThumbnailList {
    static let spacing: CGFloat = 12
    /// Room around the cards for their shadows.
    static let inset: CGFloat = 16

    /// Newest first.
    var models: [ThumbnailModel] = []
    /// There are more than fit on the screen.
    var isScrollable = false
    /// Changes on every request, even for the same thumbnail.
    private(set) var revealed: Reveal?
    @ObservationIgnored var onCloseAll: (() -> Void)?

    struct Reveal: Equatable {
        let id: UUID
        let request = UUID()
    }

    func reveal(_ id: UUID) { revealed = Reveal(id: id) }

    var contentSize: CGSize {
        CGSize(
            width: models.first?.size.width ?? 0,
            height: models.map(\.size.height).reduce(0, +) + Self.spacing * CGFloat(max(models.count - 1, 0))
        )
    }
}

struct ThumbnailListView: View {
    let list: ThumbnailList

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            if list.isScrollable {
                Button("Close All", systemImage: "xmark") { list.onCloseAll?() }
                    .controlSize(.small)
                    .buttonBorderShape(.capsule)
                    .modifier(FloatingButtonStyle(shape: AnyShape(.capsule)))
                    .padding([.top, .trailing], ThumbnailList.inset)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: ThumbnailList.spacing) {
                        ForEach(list.models, id: \.capture.document.id) { model in
                            card(model)
                        }
                    }
                    .padding(ThumbnailList.inset)
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: list.revealed) { _, revealed in
                    if let revealed { proxy.scrollTo(revealed.id, anchor: .center) }
                }
            }
        }
    }

    private func card(_ model: ThumbnailModel) -> some View {
        let height = model.size.height
        return ThumbnailView(model: model)
            .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.frameInList = $0 }
            // Cards leaving through the bottom pile up behind the ones above, as in Notification Center.
            .scrollTransition(.interactive, axis: .vertical) { content, phase in
                content
                    .scaleEffect(1 - 0.12 * abs(phase.value))
                    .offset(y: -max(phase.value, 0) * height * 0.8)
                    // The top has nothing to hide behind, so it fades sooner.
                    .opacity(1 - (phase.value < 0 ? -2.5 : 1) * phase.value)
            }
            .zIndex(-Double(list.models.firstIndex { $0 === model } ?? 0))
    }
}

@Observable
final class ThumbnailModel {
    static let padding: CGFloat = 12
    static let spacing: CGFloat = 10
    static let buttonHeight: CGFloat = 24
    private static let imageWidth: CGFloat = 264

    let capture: StoredCapture
    /// Only as large as the card needs: many can be on screen at once.
    let image: CGImage
    let file: URL?
    /// Follows the shape of the capture, so the image reaches both sides of the card.
    /// Tall captures are shown whole, with room around them; extremely long ones show only their start.
    let imageSize: CGSize
    /// Set by the list, with a top-left origin.
    @ObservationIgnored var frameInList = CGRect.zero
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
        let image = Self.reduced(image)
        self.image = image
        let height = Self.imageWidth * CGFloat(image.height) / CGFloat(image.width)
        imageSize = CGSize(width: Self.imageWidth, height: min(max(height.rounded(), 110), 176))
        self.data = data
        self.file = file
        self.onEdit = onEdit
        self.isPinned = isPinned
        self.onPinChange = onPinChange
        self.onClose = onClose
    }

    private static func reduced(_ image: CGImage) -> CGImage {
        // A scrolling capture would be too thin to recognize.
        let isTall = image.height > image.width * 3, isWide = image.width > image.height * 6
        let start = CGRect(
            x: 0, y: 0, width: isWide ? image.height * 12 / 5 : image.width, height: isTall ? image.width * 2 / 3 : image.height
        )
        let image = isTall || isWide ? image.cropping(to: start) ?? image : image
        // Twice the size in points, for Retina displays.
        let size = Geometry.fit(CGSize(width: image.width, height: image.height), within: CGSize(width: 528, height: 352))
        let width = max(Int(size.width.rounded()), 1), height = max(Int(size.height.rounded()), 1)
        guard width < image.width, let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }

    var size: CGSize {
        CGSize(
            width: imageSize.width + 2 * Self.padding,
            height: imageSize.height + Self.spacing + Self.buttonHeight + 2 * Self.padding
        )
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
        VStack(spacing: ThumbnailModel.spacing) {
            Image(decorative: model.image, scale: 1)
                .resizable()
                .scaledToFit()
                .frame(width: model.imageSize.width, height: model.imageSize.height)
                .background(.quaternary)
                .clipShape(.rect(cornerRadius: 6))
                .contentShape(.rect)
                .onDrag { model.file.flatMap(NSItemProvider.init(contentsOf:)) ?? NSItemProvider() }
                .help("Drag to another app")
                .accessibilityLabel("Capture of \(model.sourceName)")

            if let status = model.status {
                Label(status, systemImage: "checkmark.circle.fill")
                    .frame(height: ThumbnailModel.buttonHeight)
            } else {
                HStack {
                    Button("Edit", systemImage: "pencil.tip.crop.circle") { model.edit() }
                    Button("Copy", systemImage: "doc.on.doc", action: model.copy)
                    Button("Save", systemImage: "square.and.arrow.down", action: model.save)
                }
                .frame(height: ThumbnailModel.buttonHeight)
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
        .padding(ThumbnailModel.padding)
        .frame(width: model.size.width, height: model.size.height)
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
    var shape = AnyShape(.circle)

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.buttonStyle(.glass)
        } else {
            content.buttonStyle(.bordered).background(.regularMaterial, in: shape)
        }
    }
}

/// Lets buttons respond to the first click without activating the app.
/// Not generic: a generic one crashes the Swift 6.3 optimizer (Xcode 26).
final class FirstMouseHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Inside a scroll view, SwiftUI uses views of its own that ignore the first click.
    /// It handles clicks just the same when they arrive here.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let view = super.hitTest(point) else { return nil }
        guard NSApp.currentEvent?.type == .leftMouseDown, !view.acceptsFirstMouse(for: nil) else { return view }
        return self
    }
}
