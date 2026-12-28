import AppKit
import CommandSnapCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let hotKeys = HotKeyCenter()
    private let coordinator = CaptureCoordinator()
    private let preferences = Preferences.shared
    private lazy var recording = ShortcutRecording(preferences: preferences)
    private lazy var settings = SettingsWindowController(
        preferences: preferences, recording: recording, coordinator: coordinator
    )
    private var commandItems: [CaptureCommand: NSMenuItem] = [:]
    private var statusItem: NSStatusItem?
    private var shortcutsItem: NSMenuItem?
    private var recentItem: NSMenuItem?
    private var closePinsItem: NSMenuItem?
    private var clickablePinsItem: NSMenuItem?
    private var reopenItem: NSMenuItem?
    private var hideItem: NSMenuItem?
    private var updatesItem: NSMenuItem?
    private var pauseItem: NSMenuItem?
    private var discardItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installStatusItem()
        installHotKeys()
        IntentHandler.current = IntentHandler(
            capture: { [coordinator] in if let command = CaptureCommand(rawValue: $0.rawValue) { coordinator.start(command) } },
            edit: { [coordinator] in coordinator.open($0, fileName: $1) }
        )
        warnAboutUnavailableShortcuts()
        preferences.onShortcutsChange = { [weak self] in self?.installHotKeys() }
        recording.onActiveChange = { [weak self] active in
            if active { self?.hotKeys.unregisterAll() } else { self?.installHotKeys() }
        }
        coordinator.onRecordingChange = { [weak self] in self?.showRecording() }
        coordinator.recoverRecordings()
        TextCopier.shared.prepare()
        Updater.shared.start()
        updatesItem?.isHidden = !Updater.shared.isAvailable
        if ScreenPermission.isGranted {
            explainShortcutsOnce()
        } else {
            ScreenPermission.request()
        }
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Brand.menuBarIcon
        item.menu = makeMenu()
        statusItem = item
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        for command in CaptureCommand.allCases {
            let item = addItem(command.title, symbol: command.symbol, action: #selector(capture(_:)), to: menu)
            item.representedObject = command.rawValue
            commandItems[command] = item
        }
        pauseItem = addItem(String(localized: "Pause Recording"), symbol: "pause", action: #selector(pauseRecording), to: menu)
        discardItem = addItem(
            String(localized: "Discard Recording"), symbol: "trash", action: #selector(discardRecording), to: menu
        )
        shortcutsItem = addItem(
            String(localized: "Free Up macOS Shortcuts…"), symbol: "keyboard", action: #selector(explainShortcuts), to: menu
        )
        menu.addItem(.separator())
        recentItem = addItem(
            String(localized: "Edit Recent Capture"), symbol: "pencil.tip.crop.circle", action: nil, to: menu
        )
        addItem(String(localized: "Open Image…"), symbol: "photo", action: #selector(openFiles), to: menu)
        reopenItem = addItem(
            String(localized: "Reopen Last Thumbnail"), symbol: "arrow.uturn.backward", action: #selector(reopenThumbnail), to: menu
        )
        hideItem = addItem(String(localized: "Hide Thumbnails"), symbol: "eye.slash", action: #selector(toggleThumbnails), to: menu)
        clickablePinsItem = addItem(
            String(localized: "Make Pinned Captures Clickable"), symbol: "cursorarrow", action: #selector(makePinsClickable), to: menu
        )
        closePinsItem = addItem(
            String(localized: "Close Pinned Captures"), symbol: "pin.slash", action: #selector(closePins), to: menu
        )
        addItem(String(localized: "Open Screenshots Folder"), symbol: "folder", action: #selector(openSavedFolder), to: menu)
        addItem(String(localized: "History…"), symbol: "clock", action: #selector(showHistory), to: menu)
        addItem(String(localized: "Delete History…"), symbol: "trash", action: #selector(clearHistory), to: menu)
        menu.addItem(.separator())
        addItem(String(localized: "Settings…"), symbol: "gearshape", action: #selector(showSettings), to: menu)
            .keyEquivalent = ","
        updatesItem = addItem(
            String(localized: "Check for Updates…"), symbol: "arrow.triangle.2.circlepath", action: #selector(checkForUpdates), to: menu
        )
        addItem(String(localized: "About CommandSnap"), symbol: "info.circle", action: #selector(showAbout), to: menu)
        let quit = menu.addItem(
            withTitle: String(localized: "Quit CommandSnap"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"
        )
        quit.target = NSApp
        return menu
    }

    /// Shows the time next to the icon, since the controls can be on another screen.
    private func showRecording() {
        let session = coordinator.recording
        statusItem?.length = session == nil ? NSStatusItem.squareLength : NSStatusItem.variableLength
        guard let button = statusItem?.button else { return }
        button.imagePosition = session == nil ? .imageOnly : .imageLeading
        button.font = .monospacedDigitSystemFont(ofSize: 0, weight: .regular)
        button.title = session.map { RecordingSession.time($0.elapsed) } ?? ""
    }

    @objc private func pauseRecording() { coordinator.recording?.togglePause() }
    @objc private func discardRecording() { coordinator.recording?.discard() }

    /// A recording going on is saved first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard coordinator.recording != nil else { return .terminateNow }
        coordinator.endRecording { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    @discardableResult
    private func addItem(_ title: String, symbol: String, action: Selector?, to menu: NSMenu) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu == statusItem?.menu else { return }
        // Items that only make sense in some situations.
        let recording = coordinator.recording
        commandItems[.record]?.title = recording == nil ? CaptureCommand.record.title : String(localized: "Stop Recording")
        commandItems[.record]?.image = NSImage(
            systemSymbolName: recording == nil ? CaptureCommand.record.symbol : "stop.circle", accessibilityDescription: nil
        )
        pauseItem?.isHidden = recording == nil
        pauseItem?.title = recording?.state == .paused ? String(localized: "Resume Recording") : String(localized: "Pause Recording")
        discardItem?.isHidden = recording == nil
        shortcutsItem?.isHidden = SystemShortcuts.conflicts.isEmpty
        reopenItem?.isHidden = !coordinator.canReopenThumbnail
        hideItem?.isHidden = !coordinator.hasThumbnails
        hideItem?.title = coordinator.hidesThumbnails ? String(localized: "Show Thumbnails") : String(localized: "Hide Thumbnails")
        hideItem?.image = NSImage(
            systemSymbolName: coordinator.hidesThumbnails ? "eye" : "eye.slash", accessibilityDescription: nil
        )
        closePinsItem?.isHidden = !coordinator.hasPins
        clickablePinsItem?.isHidden = !coordinator.hasClickThroughPins

        let submenu = NSMenu()
        for (index, capture) in coordinator.recent.enumerated() {
            let metadata = capture.document.metadata
            let time = metadata.capturedAt.formatted(date: .abbreviated, time: .shortened)
            let title = [metadata.origin, time].compactMap(\.self).joined(separator: " — ")
            let item = submenu.addItem(withTitle: title, action: #selector(editRecent(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
        }
        recentItem?.submenu = submenu
        recentItem?.isEnabled = !coordinator.recent.isEmpty
    }

    @objc private func editRecent(_ sender: NSMenuItem) {
        guard coordinator.recent.indices.contains(sender.tag) else { return }
        coordinator.edit(coordinator.recent[sender.tag])
    }

    @objc private func reopenThumbnail() { coordinator.reopenThumbnail() }
    @objc private func toggleThumbnails() { coordinator.toggleThumbnails() }
    @objc private func makePinsClickable() { coordinator.makePinsClickable() }
    @objc func openFiles() { coordinator.open(CaptureFiles.choose()) }
    func application(_ application: NSApplication, open urls: [URL]) { coordinator.open(urls.filter(\.isFileURL)) }

    private func explainShortcutsOnce() {
        let key = "didExplainShortcuts"
        guard !SystemShortcuts.conflicts.isEmpty, !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        SystemShortcuts.explain()
    }

    @objc private func explainShortcuts() { SystemShortcuts.explain() }

    private func installHotKeys() {
        hotKeys.unregisterAll()
        preferences.unavailable = Set(CaptureCommand.allCases.filter { command in
            let shortcut = preferences.shortcuts[command]
            commandItems[command]?.keyEquivalent = shortcut?.menuKey ?? ""
            commandItems[command]?.keyEquivalentModifierMask = shortcut?.menuModifiers ?? []
            guard let shortcut else { return false }
            return !hotKeys.register(shortcut, id: command.hotKeyID) { [coordinator] in coordinator.start(command) }
        })
    }

    private func warnAboutUnavailableShortcuts() {
        let failed = CaptureCommand.allCases.filter(preferences.unavailable.contains)
        guard !failed.isEmpty else { return }
        let keys = failed.compactMap { preferences.shortcuts[$0]?.displayName }.joined(separator: ", ")
        Alerts.show(
            title: String(localized: "Some shortcuts are unavailable"),
            message: String(localized: "Another app already uses \(keys). You can still capture from the menu bar.")
        )
    }

    @objc private func capture(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let command = CaptureCommand(rawValue: raw) else { return }
        coordinator.start(command)
    }

    @objc private func closePins() { coordinator.closePins() }
    @objc private func openSavedFolder() { open(AppFolders.saved) }
    @objc func showHistory() { coordinator.showHistory() }

    private func open(_ folder: URL) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(folder)
        } catch {
            Alerts.show(title: String(localized: "Couldn’t open the folder"), message: error.localizedDescription)
        }
    }

    @objc private func clearHistory() {
        let confirmed = Alerts.confirm(
            title: String(localized: "Delete the capture history?"),
            message: String(localized: """
                Captures in the history will be permanently deleted. \
                Screenshots you saved are not affected.
                """),
            action: String(localized: "Delete")
        )
        if confirmed { coordinator.clearHistory() }
    }

    @objc private func checkForUpdates() { Updater.shared.checkForUpdates() }
    @objc func showSettings() { settings.show() }

    @objc func showAbout() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [.credits: Brand.credits])
    }
}
