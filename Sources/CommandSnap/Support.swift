import AppKit
import CommandSnapCore

enum AppFolders {
    /// Screenshots saved by the user.
    static let saved = URL.picturesDirectory.appending(path: "CommandSnap", directoryHint: .isDirectory)
    /// Internal history, with metadata and annotations.
    static let history = URL.applicationSupportDirectory
        .appending(path: "CommandSnap/Captures", directoryHint: .isDirectory)

    /// Saves to the Pictures folder without overwriting existing files.
    static func save(png data: Data, named fileName: String) throws -> URL {
        try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: true)
        let url = FileNaming.availableURL(for: fileName, in: saved)
        try data.write(to: url, options: .withoutOverwriting)
        return url
    }
}

enum Clipboard {
    static func copy(png data: Data) -> Bool {
        let item = NSPasteboardItem()
        item.setData(data, forType: .png)
        // Some older apps only accept TIFF.
        if let tiff = NSBitmapImageRep(data: data)?.tiffRepresentation { item.setData(tiff, forType: .tiff) }
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.writeObjects([item])
    }
}

enum Alerts {
    static func show(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate()
        alert.runModal()
    }

    static func confirm(title: String, message: String, action: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: action).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }
}

enum ScreenPermission {
    static var isGranted: Bool { CGPreflightScreenCaptureAccess() }

    /// Shows the system prompt (macOS only displays it the first time).
    static func request() { _ = CGRequestScreenCaptureAccess() }

    static func explain() {
        let alert = NSAlert()
        alert.messageText = String(localized: "CommandSnap needs permission to capture the screen")
        alert.informativeText = String(localized: """
            Turn on CommandSnap in System Settings › Privacy & Security › \
            Screen & System Audio Recording. Then quit and reopen the app.
            """)
        alert.addButton(withTitle: String(localized: "Open Settings"))
        alert.addButton(withTitle: String(localized: "Not Now"))
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn,
              let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        else { return }
        NSWorkspace.shared.open(url)
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// Height of the primary screen, the reference for converting coordinates.
    static var primaryHeight: CGFloat { screens.first?.frame.height ?? 0 }

    static var underPointer: NSScreen? {
        let location = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(location, $0.frame, false) } ?? main
    }
}
