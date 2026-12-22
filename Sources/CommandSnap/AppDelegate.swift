import AppKit
import CommandSnapCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let hotKeys = HotKeyCenter()
    private let coordinator = CaptureCoordinator()
    private var statusItem: NSStatusItem?
    private var shortcutsItem: NSMenuItem?
    private var recentItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installStatusItem()
        installHotKeys()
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
            item.keyEquivalent = command.keyEquivalent
            item.keyEquivalentModifierMask = [.command, .shift]
        }
        shortcutsItem = addItem(
            String(localized: "Free Up macOS Shortcuts…"), symbol: "keyboard", action: #selector(explainShortcuts), to: menu
        )
        menu.addItem(.separator())
        recentItem = addItem(
            String(localized: "Edit Recent Capture"), symbol: "pencil.tip.crop.circle", action: nil, to: menu
        )
        addItem(String(localized: "Open Screenshots Folder"), symbol: "folder", action: #selector(openSavedFolder), to: menu)
        addItem(String(localized: "Show History in Finder"), symbol: "clock", action: #selector(openHistory), to: menu)
        addItem(String(localized: "Delete History…"), symbol: "trash", action: #selector(clearHistory), to: menu)
        menu.addItem(.separator())
        addItem(String(localized: "About CommandSnap"), symbol: "info.circle", action: #selector(showAbout), to: menu)
        let quit = menu.addItem(
            withTitle: String(localized: "Quit CommandSnap"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"
        )
        quit.target = NSApp
        return menu
    }

    @discardableResult
    private func addItem(_ title: String, symbol: String, action: Selector?, to menu: NSMenu) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return item
    }

    /// The item is only visible while macOS still uses the same shortcuts.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu == statusItem?.menu else { return }
        shortcutsItem?.isHidden = SystemShortcuts.conflicts.isEmpty

        let submenu = NSMenu()
        for (index, capture) in coordinator.recent.enumerated() {
            let metadata = capture.document.metadata
            let time = metadata.capturedAt.formatted(date: .abbreviated, time: .shortened)
            let title = [metadata.source?.appName, time].compactMap(\.self).joined(separator: " — ")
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

    private func explainShortcutsOnce() {
        let key = "didExplainShortcuts"
        guard !SystemShortcuts.conflicts.isEmpty, !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        SystemShortcuts.explain()
    }

    @objc private func explainShortcuts() { SystemShortcuts.explain() }

    private func installHotKeys() {
        let failed = CaptureCommand.allCases.filter { command in
            !hotKeys.register(keyCode: command.keyCode, id: command.hotKeyID) { [coordinator] in
                coordinator.start(command)
            }
        }
        guard !failed.isEmpty else { return }
        let keys = failed.map { "⇧⌘\($0.keyEquivalent)" }.joined(separator: ", ")
        Alerts.show(
            title: String(localized: "Some shortcuts are unavailable"),
            message: String(localized: "Another app already uses \(keys). You can still capture from the menu bar.")
        )
    }

    @objc private func capture(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let command = CaptureCommand(rawValue: raw) else { return }
        coordinator.start(command)
    }

    @objc private func openSavedFolder() { open(AppFolders.saved) }
    @objc private func openHistory() { open(AppFolders.history) }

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
                Screenshots you saved to the Pictures folder are not affected.
                """),
            action: String(localized: "Delete")
        )
        if confirmed { coordinator.clearHistory() }
    }

    @objc func showAbout() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [.credits: Brand.credits])
    }
}
