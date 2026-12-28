import AppKit
import CommandSnapCore
import SwiftUI

extension CaptureKind {
    static let filters: [CaptureKind] = [.area, .window, .screen, .scrolling, .recording, .file]

    var title: String {
        switch self {
        case .area: String(localized: "Area")
        case .window: String(localized: "Window")
        case .screen: String(localized: "Screen")
        case .scrolling: String(localized: "Scrolling")
        case .recording: String(localized: "Recording")
        case .file: String(localized: "File")
        }
    }

    var symbol: String {
        switch self {
        case .area: CaptureCommand.area.symbol
        case .window: CaptureCommand.window.symbol
        case .screen: CaptureCommand.screen.symbol
        case .scrolling: CaptureCommand.scrolling.symbol
        case .recording: CaptureCommand.record.symbol
        case .file: "photo"
        }
    }
}

/// Captures in the history and which of them are shown.
@Observable
final class HistoryModel {
    /// Newest first.
    var captures: [StoredCapture] = []
    /// `nil` shows every kind.
    var kind: CaptureKind?
    var search = ""

    var shown: [StoredCapture] {
        let words = search.split(separator: " ")
        return captures.filter { capture in
            guard kind == nil || capture.document.metadata.kind == kind else { return false }
            let text = Self.searchableText(of: capture)
            return words.allSatisfy { text.localizedStandardContains($0) }
        }
    }

    /// App, window, date and the text added in the editor.
    private static func searchableText(of capture: StoredCapture) -> String {
        let metadata = capture.document.metadata
        let texts = [
            metadata.origin, metadata.source?.windowTitle,
            metadata.capturedAt.formatted(date: .long, time: .shortened),
        ] + capture.document.annotations.map(\.text)
        return texts.compactMap(\.self).joined(separator: "\n")
    }
}

/// What can be done with captures in the history.
struct HistoryActions {
    var edit: (StoredCapture) -> Void
    var copy: (StoredCapture) -> Void
    var save: ([StoredCapture]) -> Void
    var pin: (StoredCapture) -> Void
    var delete: ([StoredCapture]) -> Void
    var refresh: () -> Void
    /// Only for recordings.
    var trim: (StoredCapture) -> Void
    var reveal: ([StoredCapture]) -> Void
    /// File to drag into other apps.
    var file: (StoredCapture) -> URL?
    var preview: (StoredCapture) async -> NSImage?
}

final class HistoryWindowController: NSWindowController, NSWindowDelegate {
    private let actions: HistoryActions

    init(model: HistoryModel, actions: HistoryActions) {
        self.actions = actions
        let hosting = NSHostingController(rootView: HistoryView(model: model, actions: actions))
        hosting.sceneBridgingOptions = [.toolbars]
        hosting.sizingOptions = [.minSize]
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.title = String(localized: "History")
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        window.setContentSize(CGSize(width: 1080, height: 680))
        window.center()
        window.setFrameAutosaveName("History")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show() {
        guard let window else { return }
        actions.refresh()
        DockPresence.windowOpened(window)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    /// Captures may have changed in the editor.
    func windowDidBecomeKey(_ notification: Notification) { actions.refresh() }
    func windowWillClose(_ notification: Notification) { if let window { DockPresence.windowClosed(window) } }
}

struct HistoryView: View {
    @Bindable var model: HistoryModel
    let actions: HistoryActions

    var body: some View {
        let shown = model.shown
        HistoryGrid(captures: shown, actions: actions)
            .overlay {
                if model.captures.isEmpty {
                    ContentUnavailableView(
                        "No Captures Yet", systemImage: "photo.on.rectangle",
                        description: Text("Your captures appear here, ready to edit, copy or save again.")
                    )
                } else if shown.isEmpty {
                    ContentUnavailableView(
                        "No Results", systemImage: "magnifyingglass", description: Text("Try another search or kind of capture.")
                    )
                }
            }
            // Narrower than this, the search field moves to the overflow menu in some languages.
            .frame(minWidth: 1040, minHeight: 360)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Kind", selection: $model.kind) {
                        Text("All").tag(CaptureKind?.none)
                        ForEach(CaptureKind.filters, id: \.self) { Text($0.title).tag(CaptureKind?.some($0)) }
                    }
                    .pickerStyle(.segmented)
                }
                ToolbarItem(placement: .primaryAction) {
                    SearchField(text: $model.search).frame(width: 200)
                }
            }
    }
}

private struct SearchField: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = String(localized: "Search")
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>

        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField { text.wrappedValue = field.stringValue }
        }
    }
}

// MARK: - Grid

/// The system's collection view, for its selection, keyboard and dragging.
private struct HistoryGrid: NSViewRepresentable {
    let captures: [StoredCapture]
    let actions: HistoryActions

    func makeCoordinator() -> HistoryGridController { HistoryGridController(actions: actions) }
    func makeNSView(context: Context) -> NSScrollView { context.coordinator.scrollView }
    func updateNSView(_ view: NSScrollView, context: Context) { context.coordinator.show(captures) }
}

final class HistoryGridController: NSObject, NSCollectionViewDelegate, NSMenuDelegate, NSMenuItemValidation {
    private static let itemID = NSUserInterfaceItemIdentifier("capture")
    private static let headerID = NSUserInterfaceItemIdentifier("day")

    let scrollView = NSScrollView()
    let collection = HistoryCollectionView()
    private let actions: HistoryActions
    private var captures: [UUID: StoredCapture] = [:]
    private var order: [UUID] = []
    private var source: NSCollectionViewDiffableDataSource<Date, UUID>?

    init(actions: HistoryActions) {
        self.actions = actions
        super.init()
        collection.collectionViewLayout = Self.makeLayout()
        collection.isSelectable = true
        collection.allowsMultipleSelection = true
        collection.backgroundColors = [.clear]
        collection.delegate = self
        collection.controller = self
        collection.register(HistoryItem.self, forItemWithIdentifier: Self.itemID)
        collection.register(
            HistoryHeader.self, forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader,
            withIdentifier: Self.headerID
        )
        collection.setDraggingSourceOperationMask(.copy, forLocal: false)
        collection.setAccessibilityLabel(String(localized: "Captures"))
        let menu = NSMenu()
        menu.delegate = self
        collection.menu = menu
        scrollView.documentView = collection
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false

        let source = NSCollectionViewDiffableDataSource<Date, UUID>(collectionView: collection) { [weak self] view, path, id in
            let item = view.makeItem(withIdentifier: Self.itemID, for: path)
            if let self, let item = item as? HistoryItem, let capture = captures[id] {
                item.show(capture, preview: self.actions.preview)
            }
            return item
        }
        source.supplementaryViewProvider = { [weak self] view, kind, path in
            let header = view.makeSupplementaryView(ofKind: kind, withIdentifier: Self.headerID, for: path) as? HistoryHeader
            let days = self?.source?.snapshot().sectionIdentifiers ?? []
            if days.indices.contains(path.section) { header?.show(days[path.section]) }
            return header
        }
        self.source = source
    }

    private static func makeLayout() -> NSCollectionViewLayout {
        NSCollectionViewCompositionalLayout { _, environment in
            let spacing: CGFloat = 16, margin: CGFloat = 20
            let width = environment.container.effectiveContentSize.width - 2 * margin
            let columns = max(1, Int((width + spacing) / (210 + spacing)))
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1)))
            let group = NSCollectionLayoutGroup.horizontal(
                layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(HistoryItem.height)),
                subitem: item, count: columns
            )
            group.interItemSpacing = .fixed(spacing)
            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = spacing
            section.contentInsets = .init(top: 4, leading: margin, bottom: 20, trailing: margin)
            section.boundarySupplementaryItems = [NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(34)),
                elementKind: NSCollectionView.elementKindSectionHeader, alignment: .top
            )]
            return section
        }
    }

    func show(_ list: [StoredCapture]) {
        let previous = captures
        captures = Dictionary(list.map { ($0.document.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ids = list.map(\.document.id)
        let changed = ids.filter { id in previous[id].map { $0 != captures[id] } ?? false }
        guard ids != order || !changed.isEmpty else { return }
        order = ids

        var snapshot = NSDiffableDataSourceSnapshot<Date, UUID>()
        for capture in list where captures[capture.document.id] == capture {
            let day = Calendar.current.startOfDay(for: capture.document.metadata.capturedAt)
            if snapshot.sectionIdentifiers.last != day {
                // Out of order only if the clock or the time zone changed.
                guard !snapshot.sectionIdentifiers.contains(day) else {
                    snapshot.appendItems([capture.document.id], toSection: day)
                    continue
                }
                snapshot.appendSections([day])
            }
            snapshot.appendItems([capture.document.id])
        }
        source?.apply(snapshot, animatingDifferences: false)
        // Edited ones keep their place and selection.
        for id in changed {
            guard let path = source?.indexPath(for: id), let capture = captures[id] else { continue }
            (collection.item(at: path) as? HistoryItem)?.show(capture, preview: actions.preview)
        }
    }

    private var selected: [StoredCapture] {
        collection.selectionIndexPaths.sorted().compactMap { source?.itemIdentifier(for: $0) }.compactMap { captures[$0] }
    }

    // MARK: - Dragging

    func collectionView(_ collectionView: NSCollectionView, canDragItemsAt indexes: Set<IndexPath>, with event: NSEvent) -> Bool { true }

    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt path: IndexPath) -> NSPasteboardWriting? {
        guard let capture = source?.itemIdentifier(for: path).flatMap({ captures[$0] }) else { return nil }
        return DraggedCapture.item(for: capture, file: actions.file)
    }

    // MARK: - Actions

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        // Like the Finder: a right-click outside the selection changes it.
        guard let path = collection.clickedPath else { return }
        if !collection.selectionIndexPaths.contains(path) {
            collection.deselectAll(nil)
            collection.selectItems(at: [path], scrollPosition: [])
        }
        func add(_ title: String, _ symbol: String, _ action: Selector) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        if selected.allSatisfy({ $0.document.recording != nil }) {
            // Already saved to the user's folder.
            add(String(localized: "Play"), "play", #selector(edit))
            add(String(localized: "Trim"), "scissors", #selector(trim))
            add(String(localized: "Copy"), "doc.on.doc", #selector(copyImage))
        } else {
            add(String(localized: "menu.edit", defaultValue: "Edit"), "pencil.tip.crop.circle", #selector(edit))
            add(String(localized: "Copy"), "doc.on.doc", #selector(copyImage))
            add(String(localized: "Save"), "square.and.arrow.down", #selector(save))
            add(String(localized: "Pin to Screen"), "pin", #selector(pin))
        }
        menu.addItem(.separator())
        add(String(localized: "Show in Finder"), "folder", #selector(reveal))
        add(String(localized: "Delete"), "trash", #selector(delete))
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let count = collection.selectionIndexPaths.count
        let single = [#selector(edit), #selector(copyImage), #selector(pin), #selector(trim)]
        return item.action.map(single.contains) == true ? count == 1 : count > 0
    }

    @objc func edit() { if selected.count == 1 { actions.edit(selected[0]) } }
    @objc func copyImage() { if selected.count == 1 { actions.copy(selected[0]) } }
    @objc func save() { actions.save(selected) }
    @objc func pin() { if selected.count == 1 { actions.pin(selected[0]) } }
    @objc func trim() { if selected.count == 1 { actions.trim(selected[0]) } }
    @objc func reveal() { actions.reveal(selected) }
    @objc func delete() { if !selected.isEmpty { actions.delete(selected) } }
}

final class HistoryCollectionView: NSCollectionView, NSMenuItemValidation {
    weak var controller: HistoryGridController?
    /// Under the pointer when the menu was requested.
    private(set) var clickedPath: IndexPath?

    override func menu(for event: NSEvent) -> NSMenu? {
        clickedPath = indexPathForItem(at: convert(event.locationInWindow, from: nil))
        return clickedPath == nil ? nil : super.menu(for: event)
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        let point = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2, indexPathForItem(at: point) != nil { controller?.edit() }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: controller?.edit() // Return
        case 51, 117: controller?.delete() // Delete
        default: super.keyDown(with: event)
        }
    }

    @objc func copy(_ sender: Any?) { controller?.copyImage() }
    @objc func delete(_ sender: Any?) { controller?.delete() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(copy(_:)): selectionIndexPaths.count == 1
        case #selector(delete(_:)): !selectionIndexPaths.isEmpty
        default: true
        }
    }
}

/// Creates the image only once it is dropped.
private final class DraggedCapture: NSObject, NSPasteboardItemDataProvider {
    private let capture: StoredCapture
    private let file: (StoredCapture) -> URL?

    private init(_ capture: StoredCapture, file: @escaping (StoredCapture) -> URL?) {
        self.capture = capture
        self.file = file
    }

    static func item(for capture: StoredCapture, file: @escaping (StoredCapture) -> URL?) -> NSPasteboardWriting {
        // Nothing to create.
        guard capture.document.hasEdits || capture.document.recording != nil else { return capture.imageURL as NSURL }
        let item = NSPasteboardItem()
        // The pasteboard keeps the provider for as long as it needs it.
        item.setDataProvider(DraggedCapture(capture, file: file), forTypes: [.fileURL])
        return item
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        if let url = file(capture) { item.setString(url.absoluteString, forType: type) }
    }
}

private final class HistoryHeader: NSView, NSCollectionViewElement {
    private let label = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = .preferredFont(forTextStyle: .headline)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor), label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// “Today” and “Yesterday”, and dates for the others.
    func show(_ day: Date) {
        let formatter = DateFormatter()
        formatter.dateStyle = .long
        formatter.doesRelativeDateFormatting = true
        let text = formatter.string(from: day)
        label.stringValue = text.prefix(1).localizedUppercase + text.dropFirst()
    }
}

final class HistoryItem: NSCollectionViewItem {
    static let height: CGFloat = 188
    /// Twice the largest size on screen.
    nonisolated static let previewSide = 560.0

    private let picture = NSImageView()
    private let frameView = NSBox()
    private let name = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private let play = NSImageView()
    private var task: Task<Void, Never>?

    override func loadView() {
        view = NSView()
        frameView.boxType = .custom
        frameView.titlePosition = .noTitle
        frameView.cornerRadius = 10
        frameView.contentViewMargins = .zero
        picture.imageScaling = .scaleProportionallyDown
        // The collection view handles every click.
        picture.unregisterDraggedTypes()
        name.lineBreakMode = .byTruncatingTail
        name.font = .preferredFont(forTextStyle: .body)
        detail.font = .preferredFont(forTextStyle: .subheadline)
        detail.textColor = .secondaryLabelColor
        icon.contentTintColor = .secondaryLabelColor
        icon.symbolConfiguration = .init(textStyle: .subheadline)
        for label in [name, detail] { label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        play.image = NSImage(systemSymbolName: "play.circle.fill", accessibilityDescription: nil)
        play.symbolConfiguration = .init(pointSize: 34, weight: .regular)
            .applying(.init(paletteColors: [.white, .black.withAlphaComponent(0.55)]))
        for subview in [frameView, picture, play, name, icon, detail] as [NSView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        icon.setContentHuggingPriority(.required, for: .horizontal)
        for axis in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            picture.setContentCompressionResistancePriority(.init(1), for: axis)
            picture.setContentHuggingPriority(.init(1), for: axis)
        }
        NSLayoutConstraint.activate([
            frameView.topAnchor.constraint(equalTo: view.topAnchor),
            frameView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            frameView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            frameView.heightAnchor.constraint(equalToConstant: Self.height - 44),
            picture.topAnchor.constraint(equalTo: frameView.topAnchor, constant: 8),
            picture.bottomAnchor.constraint(equalTo: frameView.bottomAnchor, constant: -8),
            picture.leadingAnchor.constraint(equalTo: frameView.leadingAnchor, constant: 8),
            picture.trailingAnchor.constraint(equalTo: frameView.trailingAnchor, constant: -8),
            play.centerXAnchor.constraint(equalTo: frameView.centerXAnchor),
            play.centerYAnchor.constraint(equalTo: frameView.centerYAnchor),
            name.topAnchor.constraint(equalTo: frameView.bottomAnchor, constant: 6),
            name.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            name.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
            icon.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            icon.centerYAnchor.constraint(equalTo: detail.centerYAnchor),
            detail.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 2),
            detail.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 4),
            detail.trailingAnchor.constraint(equalTo: name.trailingAnchor),
        ])
        updateSelection()
    }

    func show(_ capture: StoredCapture, preview: @escaping (StoredCapture) async -> NSImage?) {
        let metadata = capture.document.metadata
        name.stringValue = metadata.origin ?? metadata.kind.title
        view.toolTip = metadata.source?.windowTitle ?? metadata.fileName
        let recording = capture.document.recording
        play.isHidden = recording == nil
        detail.stringValue = [
            metadata.capturedAt.formatted(date: .omitted, time: .shortened),
            recording.map { RecordingSession.time(Int($0.duration.rounded())) }, recording?.format == .gif ? "GIF" : nil,
        ].compactMap(\.self).joined(separator: " · ")
        icon.image = NSImage(systemSymbolName: metadata.kind.symbol, accessibilityDescription: metadata.kind.title)
        view.setAccessibilityLabel([
            name.stringValue, metadata.kind.title, metadata.capturedAt.formatted(date: .abbreviated, time: .shortened),
        ].joined(separator: ", "))
        task?.cancel()
        task = Task { [weak self] in
            let image = await preview(capture)
            guard !Task.isCancelled else { return }
            self?.picture.image = image ?? NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        task?.cancel()
        picture.image = nil
    }

    override var isSelected: Bool { didSet { updateSelection() } }
    override var highlightState: NSCollectionViewItem.HighlightState { didSet { updateSelection() } }

    private func updateSelection() {
        let isMarked = highlightState == .forSelection || isSelected && highlightState != .forDeselection
        frameView.fillColor = isMarked ? .controlAccentColor.withAlphaComponent(0.18) : .quaternarySystemFill
        frameView.borderColor = isMarked ? .controlAccentColor : .separatorColor
        frameView.borderWidth = isMarked ? 2 : 1
    }
}

/// Makes the small images of the history, a few at a time, and remembers the latest ones.
final class PreviewCache {
    private actor Worker {
        func preview(of capture: StoredCapture, in store: CaptureStore) -> CGImage? {
            Task.isCancelled ? nil : store.preview(of: capture, side: HistoryItem.previewSide)
        }
    }

    private struct Entry {
        let document: CaptureDocument
        let image: NSImage
    }

    private let store: CaptureStore
    /// Large captures take a lot of memory while they are read.
    private let workers = [Worker(), Worker(), Worker()]
    private var next = 0
    private var entries: [UUID: Entry] = [:]
    /// Oldest first.
    private var order: [UUID] = []

    init(store: CaptureStore) { self.store = store }

    func preview(of capture: StoredCapture) async -> NSImage? {
        let id = capture.document.id
        if let entry = entries[id], entry.document == capture.document { return entry.image }
        next = (next + 1) % workers.count
        guard let image = await workers[next].preview(of: capture, in: store) else { return nil }
        let result = NSImage(cgImage: image, size: CGSize(width: image.width / 2, height: image.height / 2))
        entries[id] = Entry(document: capture.document, image: result)
        order.removeAll { $0 == id }
        order.append(id)
        if order.count > 200 { entries[order.removeFirst()] = nil }
        return result
    }
}
