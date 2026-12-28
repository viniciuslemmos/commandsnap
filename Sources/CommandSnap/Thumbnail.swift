import AppKit
import CommandSnapCore
import SwiftUI

/// Lists thumbnails in a bottom corner of the screen that contains the pointer, oldest at the bottom.
/// Pinned ones leave the list and keep their place on whichever screen they're on.
final class ThumbnailPresenter {
    private static let margin: CGFloat = 20
    /// Older ones are closed beyond this, but stay in the history.
    private static let maximum = 30

    private struct Entry {
        let model: ThumbnailModel
        /// Only while pinned.
        var panel: NSPanel?
        let restore: () -> Void
        var id: UUID { model.id }
    }

    private struct Closed {
        let id: UUID
        let restore: () -> Void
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
    /// Close each thumbnail after a while, if the user wants to.
    private var timers: [UUID: Task<Void, Never>] = [:]
    private var swipe: Swipe?
    /// The end of a flick, after the fingers leave the trackpad.
    private var ignoresMomentum = false
    /// The ones the user closed last, together with any closed at the same time, to bring them back.
    private var closed: [[Closed]] = []
    private static let maximumClosed = 5
    /// Out of the way until the user wants them back, or until the next capture.
    private(set) var isHidden = false
    /// Where pinned thumbnails go back to after being edited.
    private var pinnedOrigins: [UUID: CGPoint] = [:]

    init() {
        list.onCloseAll = { [weak self] in
            guard let self else { return }
            dismiss(entries.filter { !$0.model.isPinned }.map(\.id))
        }
    }

    var hasPinned: Bool { entries.contains { $0.model.isPinned } }
    var isEmpty: Bool { entries.isEmpty }
    var canReopen: Bool { !closed.isEmpty }

    func recording(_ id: UUID) -> Recording? { entries.first { $0.id == id }?.model.recording }

    /// - Parameter file: the image dragged into other apps. It must match what the thumbnail shows.
    func show(
        _ capture: StoredCapture, image: CGImage, data: Data, file: URL?,
        onEdit: @escaping (_ selectingText: Bool) -> Void
    ) {
        let id = capture.document.id, metadata = capture.document.metadata
        let content = ThumbnailModel.Content.image(data, name: capture.document.imageFileName, edit: { [weak self] in
            self?.rememberPin(id)
            onEdit($0)
        })
        insert(id, date: metadata.capturedAt, origin: metadata.origin, image: image, file: file, content: content)
    }

    /// - Parameter onOpen: to play the recording or to cut its start and end.
    func show(_ recording: Recording, onOpen: @escaping (_ trimming: Bool) -> Void) {
        // Showing it again, after cutting it, keeps a pinned thumbnail where it was.
        rememberPin(recording.id)
        insert(
            recording.id, date: recording.date, origin: recording.origin, image: recording.poster, file: recording.file,
            content: .recording(recording, open: onOpen)
        )
    }

    private func insert(
        _ id: UUID, date: Date, origin: String?, image: CGImage, file: URL?, content: ThumbnailModel.Content
    ) {
        close(id)
        setHidden(false)
        let model = ThumbnailModel(
            id: id, date: date, origin: origin, image: image, file: file, content: content,
            isPinned: pinnedOrigins[id] != nil, onPinChange: { [weak self] in self?.pinChanged(id) }
        ) { [weak self] in self?.dismiss([id]) }

        // By when they were taken, so editing one doesn't change its place.
        let index = entries.firstIndex { $0.model.date <= date } ?? entries.endIndex
        entries.insert(Entry(model: model) { [weak self] in
            self?.insert(id, date: date, origin: origin, image: image, file: file, content: content)
        }, at: index)
        let excess = entries.filter { !$0.model.isPinned }.dropFirst(Self.maximum)
        // The one being shown stays, even if it's the oldest.
        for entry in excess where entry.id != id { close(entry.id) }
        if let origin = pinnedOrigins.removeValue(forKey: id) {
            showPinned(id, frame: CGRect(origin: origin, size: model.size))
        }
        screen = NSScreen.underPointer
        layout()
        startTimer(id)
        if !model.isPinned { list.reveal(id) }
    }

    func closeAll() {
        entries.forEach {
            $0.panel?.orderOut(nil)
            cancelTimer($0.id)
        }
        entries = []
        closed = []
        layout()
    }

    func closePinned() {
        dismiss(entries.filter(\.model.isPinned).map(\.id))
    }

    /// Closed by the user, who may want them back.
    private func dismiss(_ ids: [UUID]) {
        let group = entries.filter { ids.contains($0.id) }.map { Closed(id: $0.id, restore: $0.restore) }
        guard !group.isEmpty else { return }
        ids.forEach(close)
        closed = (closed + [group]).suffix(Self.maximumClosed)
    }

    /// Brings back the last one closed, or all of them if they were closed together.
    func reopenLast() { closed.popLast()?.forEach { $0.restore() } }

    func setHidden(_ hides: Bool) {
        guard hides != isHidden else { return }
        isHidden = hides
        // They don't close on their own while the user can't see them.
        for entry in entries { if hides { cancelTimer(entry.id) } else { startTimer(entry.id) } }
        for panel in entries.compactMap(\.panel) { if hides { panel.orderOut(nil) } else { panel.orderFrontRegardless() } }
        layout()
    }

    /// Closed for good, such as when the capture is opened in the editor or deleted.
    func close(_ id: UUID) {
        closed = closed.map { $0.filter { $0.id != id } }.filter { !$0.isEmpty }
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries.remove(at: index).panel?.orderOut(nil)
        cancelTimer(id)
        layout()
    }

    // MARK: - Closing on their own

    private func startTimer(_ id: UUID) {
        cancelTimer(id)
        let seconds = Preferences.shared.thumbnailTimeout
        guard seconds > 0, entries.contains(where: { $0.id == id && !$0.model.isPinned }) else { return }
        timers[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            // Never disappears from under the pointer, or while being dragged to another app.
            while !Task.isCancelled, self?.isInUse == true { try? await Task.sleep(for: .seconds(1)) }
            guard !Task.isCancelled else { return }
            self?.dismiss([id])
        }
    }

    private func cancelTimer(_ id: UUID) { timers.removeValue(forKey: id)?.cancel() }

    private var isInUse: Bool {
        NSEvent.pressedMouseButtons != 0 || listPanel.isVisible && listPanel.frame.contains(NSEvent.mouseLocation)
    }

    // MARK: - Swiping

    /// Two fingers moving a thumbnail towards the edge of the screen, to close it.
    private struct Swipe {
        let model: ThumbnailModel
        /// `nil` until it is clear whether the user is swiping or scrolling the list.
        var isHorizontal: Bool?
        /// Held back until then: the list takes over the gesture as soon as it gets this.
        var start: NSEvent?
        var speed: CGFloat = 0
    }

    /// Returns `nil` for events that are part of a swipe.
    private func handleScroll(_ event: NSEvent) -> NSEvent? {
        if !event.momentumPhase.isEmpty { return ignoresMomentum ? nil : event }
        switch event.phase {
        case .began:
            ignoresMomentum = false
            swipe = nil
            guard event.window == listPanel else { return event }
            let point = CGPoint(x: event.locationInWindow.x, y: listPanel.frame.height - event.locationInWindow.y)
            guard let model = list.models.first(where: { $0.frameInList.contains(point) }) else { return event }
            swipe = Swipe(model: model, start: event)
            return track(event)
        case .changed: return track(event)
        case .ended, .cancelled:
            guard let swipe else { return event }
            self.swipe = nil
            guard swipe.isHorizontal == true else {
                if let start = swipe.start { listPanel.sendEvent(start) }
                return event
            }
            ignoresMomentum = true
            finish(swipe)
            return nil
        default: return event
        }
    }

    private func track(_ event: NSEvent) -> NSEvent? {
        guard var swipe else { return event }
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        if swipe.isHorizontal == nil, dx != 0 || dy != 0 { swipe.isHorizontal = abs(dx) > abs(dy) }
        switch swipe.isHorizontal {
        case nil:
            self.swipe = swipe
            return nil
        case false:
            self.swipe = nil
            if let start = swipe.start, start !== event { listPanel.sendEvent(start) }
            return event
        case true:
            swipe.start = nil
            swipe.speed = dx
            swipe.model.swipe += dx
            self.swipe = swipe
            return nil
        }
    }

    private func finish(_ swipe: Swipe) {
        let model = swipe.model, direction: CGFloat = Preferences.shared.thumbnailSide == .left ? -1 : 1
        guard ThumbnailModel.closes(swipe: model.swipe * direction, speed: swipe.speed * direction, width: model.size.width) else {
            return withAnimation(.spring(duration: 0.3)) { model.swipe = 0 }
        }
        withAnimation(.easeOut(duration: 0.18)) {
            model.swipe = direction * (model.size.width + 2 * ThumbnailList.inset)
        } completion: { model.close() }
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
        // Pinned ones stay until the user closes them.
        startTimer(id)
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
            let scroll = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self else { return event }
                return handleScroll(event)
            }
            monitors = [global, local, scroll].compactMap(\.self)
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
        guard !listed.isEmpty, !isHidden else { return listPanel.orderOut(nil) }
        let size = list.contentSize
        let column = Geometry.column(
            size, in: area, margin: Self.margin, spacing: ThumbnailList.spacing,
            avoiding: entries.compactMap(\.panel?.frame), trailing: Preferences.shared.thumbnailSide == .right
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
            width: models.map(\.size.width).max() ?? 0,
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
                        ForEach(list.models, id: \.id) { model in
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
            .offset(x: model.visibleSwipe)
            .opacity(1 - min(abs(model.visibleSwipe) / model.size.width, 1) * 0.6)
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

    enum Content {
        case image(Data, name: String, edit: (_ selectingText: Bool) -> Void)
        case recording(Recording, open: (_ trimming: Bool) -> Void)
    }

    let id: UUID
    /// When it was captured.
    let date: Date
    let content: Content
    private let origin: String?
    /// Only as large as the card needs: many can be on screen at once.
    let image: CGImage
    let file: URL?
    /// Follows the shape of the capture, so the image reaches both sides of the card.
    /// Tall captures are shown whole, with room around them; extremely long ones show only their start.
    let imageSize: CGSize
    /// Set by the list, with a top-left origin.
    @ObservationIgnored var frameInList = CGRect.zero
    /// How far it was dragged sideways with two fingers.
    var swipe: CGFloat = 0
    /// Resists going the wrong way.
    var visibleSwipe: CGFloat {
        let isOutwards = Preferences.shared.thumbnailSide == .left ? swipe < 0 : swipe > 0
        return isOutwards ? swipe : swipe / 6
    }

    /// Both measured towards the edge of the screen.
    static func closes(swipe: CGFloat, speed: CGFloat, width: CGFloat) -> Bool {
        swipe > width * 0.35 || swipe > 20 && speed > 12
    }

    private(set) var status: String?
    /// Stays on screen, even after copying or saving, until the user closes it.
    private(set) var isPinned: Bool
    private let onPinChange: () -> Void
    @ObservationIgnored private var statusTask: Task<Void, Never>?
    private let onClose: () -> Void

    init(
        id: UUID, date: Date, origin: String?, image: CGImage, file: URL?, content: Content, isPinned: Bool = false,
        onPinChange: @escaping () -> Void, onClose: @escaping () -> Void
    ) {
        self.id = id
        self.date = date
        self.origin = origin
        self.content = content
        let width = Preferences.shared.thumbnailSize.width
        let image = Self.reduced(image, width: width)
        self.image = image
        let height = width * CGFloat(image.height) / CGFloat(image.width)
        imageSize = CGSize(width: width, height: min(max(height, width * 5 / 12), width * 2 / 3).rounded())
        self.file = file
        self.isPinned = isPinned
        self.onPinChange = onPinChange
        self.onClose = onClose
    }

    private static func reduced(_ image: CGImage, width cardWidth: CGFloat) -> CGImage {
        // A scrolling capture would be too thin to recognize.
        let isTall = image.height > image.width * 3, isWide = image.width > image.height * 6
        let start = CGRect(
            x: 0, y: 0, width: isWide ? image.height * 12 / 5 : image.width, height: isTall ? image.width * 2 / 3 : image.height
        )
        let image = isTall || isWide ? image.cropping(to: start) ?? image : image
        // Twice the size in points, for Retina displays.
        let size = Geometry.fit(CGSize(width: image.width, height: image.height), within: CGSize(width: cardWidth * 2, height: cardWidth * 4 / 3))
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
        origin ?? String(localized: "screen")
    }

    func copy() {
        let isCopied = switch content {
        case .image(let data, _, _): Clipboard.copy(png: data)
        case .recording(let recording, _): Clipboard.copy(file: recording.file)
        }
        guard isCopied else {
            return Alerts.show(title: String(localized: "Couldn’t copy"), message: String(localized: "Try again."))
        }
        finish(String(localized: "Copied"))
    }

    func save() {
        guard case .image(let data, let name, _) = content else { return }
        do {
            _ = try AppFolders.save(png: data, named: name)
            finish(AppFolders.savedMessage)
        } catch {
            Alerts.show(title: String(localized: "Couldn’t save"), message: error.localizedDescription)
        }
    }

    func edit(selectingText: Bool = false) {
        guard case .image(_, _, let edit) = content else { return }
        // Before closing, so a pinned thumbnail can come back to the same place.
        edit(selectingText)
        onClose()
    }

    /// The thumbnail stays: the recording is already saved, and it is updated after cutting.
    func open(trimming: Bool) {
        if case .recording(_, let open) = content { open(trimming) }
    }

    func showInFinder() { if let file { NSWorkspace.shared.activateFileViewerSelecting([file]) } }

    var recording: Recording? { if case .recording(let recording, _) = content { recording } else { nil } }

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
                .accessibilityLabel(
                    model.recording == nil ? "Capture of \(model.sourceName)" : "Recording of \(model.sourceName)"
                )
                .overlay { if model.recording != nil { playButton } }
                .overlay(alignment: .bottomTrailing) { if let recording = model.recording { details(of: recording) } }

            if let status = model.status {
                Label(status, systemImage: "checkmark.circle.fill")
                    .frame(height: ThumbnailModel.buttonHeight)
            } else if model.recording != nil {
                HStack {
                    Button("Trim", systemImage: "scissors") { model.open(trimming: true) }
                    Button("Copy", systemImage: "doc.on.doc", action: model.copy)
                    Button("Show", systemImage: "folder", action: model.showInFinder).help("Show in Finder")
                }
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
                if model.recording == nil {
                    Button("Select Text", systemImage: "text.viewfinder") { model.edit(selectingText: true) }
                        .help("Select Text")
                }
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

    private var playButton: some View {
        Button("Play", systemImage: "play.fill") { model.open(trimming: false) }
            .labelStyle(.iconOnly)
            .controlSize(.large)
            .buttonBorderShape(.circle)
            .modifier(FloatingButtonStyle())
            .help("Play")
    }

    private func details(of recording: Recording) -> some View {
        Text(verbatim: recording.format == .gif
            ? "GIF · \(RecordingSession.time(Int(recording.duration.rounded())))"
            : RecordingSession.time(Int(recording.duration.rounded())))
            .font(.caption.weight(.medium))
            .monospacedDigit()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.regularMaterial, in: .capsule)
            .padding(6)
            .allowsHitTesting(false)
    }
}

/// Moves its window when dragged.
struct WindowDragArea: NSViewRepresentable {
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
