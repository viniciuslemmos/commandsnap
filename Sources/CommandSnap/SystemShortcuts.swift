import AppKit
import Carbon.HIToolbox

/// Detects whether the built-in macOS screenshots still use CommandSnap's shortcuts.
/// The system takes priority: while those are enabled, ours don't respond.
enum SystemShortcuts {
    static var conflicts: [CaptureCommand] {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr,
              let hotKeys = list?.takeRetainedValue() as? [[String: Any]]
        else { return [] }
        return CaptureCommand.allCases.filter { command in
            guard let shortcut = Preferences.shared.shortcuts[command] else { return false }
            return hotKeys.contains { hotKey in
                hotKey[kHISymbolicHotKeyEnabled as String] as? Bool == true
                    && hotKey[kHISymbolicHotKeyCode as String] as? Int == shortcut.keyCode
                    && hotKey[kHISymbolicHotKeyModifiers as String] as? Int == shortcut.carbonModifiers
            }
        }
    }

    static func explain() {
        let keys = conflicts.compactMap { Preferences.shared.shortcuts[$0]?.displayName }.joined(separator: ", ")
        let alert = NSAlert()
        alert.messageText = String(localized: "Free up the shortcuts for CommandSnap")
        alert.informativeText = String(localized: """
            macOS screenshots still use \(keys).

            In System Settings › Keyboard, click “Keyboard Shortcuts…”, choose “Screenshots” \
            and turn off those shortcuts.
            """)
        alert.addButton(withTitle: String(localized: "Open Settings"))
        alert.addButton(withTitle: String(localized: "Not Now"))
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn,
              let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")
        else { return }
        NSWorkspace.shared.open(url)
    }
}
