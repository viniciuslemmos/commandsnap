import AppKit
import AVKit
import CommandSnapCore

/// Plays recordings and cuts their start and end, with the same controls as QuickTime Player.
final class RecordingWindows {
    private var controllers: [UUID: RecordingWindowController] = [:]

    /// - Parameter onTrim: with what to keep, in seconds.
    func open(_ recording: Recording, trimming: Bool, onTrim: @escaping (ClosedRange<Double>) -> Void) {
        if let controller = controllers[recording.id] { return controller.show(trimming: trimming) }
        let controller = RecordingWindowController(recording: recording, onTrim: onTrim) { [weak self] in
            self?.controllers[recording.id] = nil
        }
        controllers[recording.id] = controller
        controller.show(trimming: trimming)
    }

    func recording(_ id: UUID) -> Recording? { controllers[id]?.recording }
    func close(_ id: UUID) { controllers[id]?.close() }
    func closeAll() { controllers.values.forEach { $0.close() } }
}

final class RecordingWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    let playerView = AVPlayerView()
    let recording: Recording
    private let player: AVPlayer
    private let onTrim: (ClosedRange<Double>) -> Void
    private let onClose: () -> Void
    private weak var trimButton: NSButton?
    /// The player shows its own buttons meanwhile.
    private var isTrimming = false { didSet { trimButton?.isEnabled = !isTrimming } }

    init(recording: Recording, onTrim: @escaping (ClosedRange<Double>) -> Void, onClose: @escaping () -> Void) {
        self.recording = recording
        self.onTrim = onTrim
        self.onClose = onClose
        let item = AVPlayerItem(url: recording.original)
        if let range = recording.range {
            item.reversePlaybackEndTime = CMTime(seconds: range.lowerBound, preferredTimescale: 600)
            item.forwardPlaybackEndTime = CMTime(seconds: range.upperBound, preferredTimescale: 600)
        }
        player = AVPlayer(playerItem: item)
        let area = (NSScreen.underPointer ?? NSScreen.main)?.visibleFrame.size ?? CGSize(width: 1200, height: 800)
        let image = CGSize(width: recording.poster.width, height: recording.poster.height)
        var size = Geometry.fit(CGSize(width: image.width * 4, height: image.height * 4), within: CGSize(
            width: min(area.width * 0.7, 1000), height: min(area.height * 0.7, 680)
        ))
        // Narrower than this, the trimming controls don't fit.
        size = CGSize(width: max(size.width, 560), height: max(size.height, 320))
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        super.init(window: window)
        playerView.player = player
        playerView.controlsStyle = .inline
        window.contentView = playerView
        window.contentMinSize = CGSize(width: 480, height: 280)
        window.title = recording.file.lastPathComponent
        window.representedURL = recording.file
        window.isReleasedWhenClosed = false
        window.delegate = self
        let toolbar = NSToolbar(identifier: "recording")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        // The toolbar takes its height from the window, which was sized for the movie.
        window.setContentSize(size)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(trimming: Bool) {
        guard let window else { return }
        DockPresence.windowOpened(window)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        if let start = recording.range?.lowerBound {
            player.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        if trimming { trim() } else { player.play() }
    }

    // MARK: - Toolbar

    private static let trimItem = NSToolbarItem.Identifier("trim")

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace, Self.trimItem] }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace, Self.trimItem] }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar: Bool
    ) -> NSToolbarItem? {
        let title = String(localized: "Trim")
        let button = NSButton(title: title, target: self, action: #selector(trim))
        button.image = NSImage(systemSymbolName: "scissors", accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.bezelStyle = .toolbar
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.view = button
        item.label = title
        trimButton = button
        return item
    }

    // MARK: - Trimming

    @objc private func trim() {
        guard !isTrimming else { return }
        isTrimming = true
        player.pause()
        Task {
            // Not until the movie is loaded.
            for _ in 0..<60 where !playerView.canBeginTrimming { try? await Task.sleep(for: .milliseconds(50)) }
            guard playerView.canBeginTrimming else {
                isTrimming = false
                return NSSound.beep()
            }
            let result = await playerView.beginTrimming()
            isTrimming = false
            if result == .okButton { trimmed() }
        }
    }

    private func trimmed() {
        guard let item = player.currentItem else { return }
        let start = item.reversePlaybackEndTime, end = item.forwardPlaybackEndTime
        let from = start.isNumeric ? start.seconds : 0, to = end.isNumeric ? end.seconds : item.duration.seconds
        close()
        if from < to { onTrim(from...to) }
    }

    func windowWillClose(_ notification: Notification) {
        player.pause()
        if let window { DockPresence.windowClosed(window) }
        onClose()
    }
}
