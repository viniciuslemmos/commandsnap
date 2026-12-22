import AppKit
import CommandSnapCore
import Observation

/// Listens for the next key combination while the user changes a shortcut.
@Observable
final class ShortcutRecording {
    private(set) var command: CaptureCommand?
    private(set) var message: String?
    /// Global shortcuts are paused while recording, so they can be typed.
    @ObservationIgnored var onActiveChange: ((Bool) -> Void)?
    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private var monitor: Any?

    init(preferences: Preferences) { self.preferences = preferences }

    func toggle(_ command: CaptureCommand) {
        if self.command == command { return stop() }
        let wasActive = self.command != nil
        self.command = command
        message = nil
        guard !wasActive else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handle(event)
            return nil
        }
        onActiveChange?(true)
    }

    func stop() {
        guard command != nil else { return }
        command = nil
        message = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        onActiveChange?(false)
    }

    func handle(_ event: NSEvent) {
        guard let command else { return }
        let shortcut = Shortcut(event: event)
        if shortcut.modifiers.isEmpty, event.keyCode == 53 { return stop() } // Esc
        if shortcut.modifiers.isEmpty, [51, 117].contains(event.keyCode) { // Delete
            preferences.setShortcut(nil, for: command)
            return stop()
        }
        guard shortcut.isSafe else {
            message = String(localized: "Include ⌘, ⌥ or ⌃ in the shortcut.")
            return NSSound.beep()
        }
        if let other = preferences.command(using: shortcut), other != command {
            message = String(localized: "\(shortcut.displayName) is already used by “\(other.title)”.")
            return NSSound.beep()
        }
        preferences.setShortcut(shortcut, for: command)
        stop()
    }
}
