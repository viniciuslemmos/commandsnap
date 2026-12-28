import AppKit
import CommandSnapCore

enum AppFolders {
    /// Screenshots saved by the user.
    static var saved: URL { Preferences.shared.saveFolder }
    /// Internal history, with metadata and annotations.
    static let history = URL.applicationSupportDirectory
        .appending(path: "CommandSnap/Captures", directoryHint: .isDirectory)

    static var savedMessage: String { String(localized: "Saved to \(saved.displayName)") }

    /// Saves to the chosen folder, in the chosen format, without overwriting existing files.
    /// - Parameter previous: file saved before with the same image, to update instead of creating another one.
    static func save(png data: Data, named fileName: String, replacing previous: URL? = nil) throws -> URL {
        let preferences = Preferences.shared
        let data = preferences.imageFormat == .jpeg
            ? try ImageExport.jpeg(fromPNG: data, quality: preferences.jpegQuality) : data
        let fileName = preferences.imageFormat.fileName(for: fileName)
        // Unless the format changed since then.
        if let previous, previous.pathExtension == (fileName as NSString).pathExtension {
            try data.write(to: previous, options: .atomic)
            return previous
        }
        try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: true)
        let url = FileNaming.availableURL(for: fileName, in: saved)
        try data.write(to: url, options: .withoutOverwriting)
        return url
    }
}

enum Clipboard {
    static func copy(text: String) -> Bool {
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(text, forType: .string)
    }

    static func copy(file: URL) -> Bool {
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.writeObjects([file as NSURL])
    }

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

enum MicrophonePermission {
    /// Returns whether to record without it.
    static func explain() -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "CommandSnap can’t use the microphone")
        alert.informativeText = String(localized: "Turn it on in System Settings › Privacy & Security › Microphone.")
        alert.addButton(withTitle: String(localized: "Open Settings"))
        alert.addButton(withTitle: String(localized: "Record Without It"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        NSApp.activate()
        let answer = alert.runModal()
        if answer == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
        return answer == .alertSecondButtonReturn
    }
}

extension URL {
    /// Name as shown in the Finder, such as “Imagens” for Pictures in Portuguese.
    var displayName: String { FileManager.default.displayName(atPath: path(percentEncoded: false)) }
}

/// Shows the app in the Dock and the app switcher while it has regular windows.
enum DockPresence {
    /// Windows, or objects that show windows of their own.
    private static var windows: Set<ObjectIdentifier> = []

    static func windowOpened(_ window: AnyObject) {
        windows.insert(ObjectIdentifier(window))
        NSApp.setActivationPolicy(.regular)
    }

    static func windowClosed(_ window: AnyObject) {
        windows.remove(ObjectIdentifier(window))
        if windows.isEmpty { NSApp.setActivationPolicy(.accessory) }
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
