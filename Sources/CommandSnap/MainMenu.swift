import AppKit
import CommandSnapCore

/// Menu bar shown while the editor is open.
enum MainMenu {
    static func make() -> NSMenu {
        let main = NSMenu()
        add(to: main, title: "CommandSnap", items: [
            item(String(localized: "About CommandSnap"), #selector(AppDelegate.showAbout)),
            .separator(),
            item(String(localized: "Settings…"), #selector(AppDelegate.showSettings), ","),
            .separator(),
            item(String(localized: "Hide CommandSnap"), #selector(NSApplication.hide(_:)), "h"),
            .separator(),
            item(String(localized: "Quit CommandSnap"), #selector(NSApplication.terminate(_:)), "q"),
        ])
        add(to: main, title: String(localized: "File"), items: [
            item(String(localized: "Open Editable File…"), #selector(AppDelegate.openEditableFile), "o"),
            item(String(localized: "History…"), #selector(AppDelegate.showHistory), "y"),
            .separator(),
            item(String(localized: "Add Image…"), #selector(EditorWindowController.addImage(_:)), "i", [.command, .shift]),
            item(String(localized: "Save"), #selector(EditorWindowController.saveDocument(_:)), "s"),
            item(
                String(localized: "Save as Editable File…"), #selector(EditorWindowController.saveEditableFile(_:)), "s", [.command, .shift]
            ),
            .separator(),
            item(String(localized: "Close"), #selector(NSWindow.performClose(_:)), "w"),
        ])
        add(to: main, title: String(localized: "menu.edit", defaultValue: "Edit"), items: [
            item(String(localized: "Undo"), #selector(CanvasView.undo(_:)), "z"),
            item(String(localized: "Redo"), #selector(CanvasView.redo(_:)), "z", [.command, .shift]),
            .separator(),
            item(String(localized: "Cut"), #selector(NSText.cut(_:)), "x"),
            item(String(localized: "Copy"), #selector(NSText.copy(_:)), "c"),
            item(String(localized: "Select Text"), #selector(EditorWindowController.toggleTextSelection(_:)), "c", [.command, .shift]),
            item(String(localized: "Paste"), #selector(NSText.paste(_:)), "v"),
            item(String(localized: "Delete"), #selector(NSText.delete(_:))),
            item(String(localized: "Select All"), #selector(NSText.selectAll(_:)), "a"),
        ])
        add(to: main, title: String(localized: "Image"), items: [
            item(Turn.left.title, #selector(EditorWindowController.rotateLeft(_:)), "l"),
            item(Turn.right.title, #selector(EditorWindowController.rotateRight(_:)), "r"),
            item(Turn.flipHorizontal.title, #selector(EditorWindowController.flipHorizontal(_:))),
            item(Turn.flipVertical.title, #selector(EditorWindowController.flipVertical(_:))),
            .separator(),
            item(String(localized: "Background…"), #selector(EditorWindowController.chooseBackdrop(_:))),
            item(String(localized: "Resize Image…"), #selector(EditorWindowController.resizeImage(_:))),
        ])
        add(to: main, title: String(localized: "View"), items: [
            item(String(localized: "Zoom In"), #selector(CanvasView.zoomIn(_:)), "+"),
            item(String(localized: "Zoom Out"), #selector(CanvasView.zoomOut(_:)), "-"),
            item(String(localized: "Actual Size"), #selector(CanvasView.zoomToActualSize(_:)), "0"),
            item(String(localized: "Zoom to Fit"), #selector(CanvasView.zoomToFit(_:)), "9"),
        ])
        let window = add(to: main, title: String(localized: "Window"), items: [
            item(String(localized: "Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m"),
            item(String(localized: "Zoom"), #selector(NSWindow.performZoom(_:))),
        ])
        NSApp.windowsMenu = window
        return main
    }

    @discardableResult
    private static func add(to main: NSMenu, title: String, items: [NSMenuItem]) -> NSMenu {
        let menu = NSMenu(title: title)
        menu.items = items
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        holder.submenu = menu
        main.addItem(holder)
        return menu
    }

    private static func item(
        _ title: String, _ action: Selector, _ key: String = "",
        _ modifiers: NSEvent.ModifierFlags = .command
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }
}
