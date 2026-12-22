import AppKit

/// Barra de menus exibida enquanto o editor está aberto.
enum MainMenu {
    static func make() -> NSMenu {
        let main = NSMenu()
        add(to: main, title: "CommandSnap", items: [
            item("Sobre o CommandSnap", #selector(AppDelegate.showAbout)),
            .separator(),
            item("Ocultar CommandSnap", #selector(NSApplication.hide(_:)), "h"),
            .separator(),
            item("Encerrar CommandSnap", #selector(NSApplication.terminate(_:)), "q"),
        ])
        add(to: main, title: "Arquivo", items: [
            item("Salvar em Imagens", #selector(EditorWindowController.saveDocument(_:)), "s"),
            .separator(),
            item("Fechar", #selector(NSWindow.performClose(_:)), "w"),
        ])
        add(to: main, title: "Editar", items: [
            item("Desfazer", #selector(CanvasView.undo(_:)), "z"),
            item("Refazer", #selector(CanvasView.redo(_:)), "z", [.command, .shift]),
            .separator(),
            item("Recortar", #selector(NSText.cut(_:)), "x"),
            item("Copiar", #selector(NSText.copy(_:)), "c"),
            item("Colar", #selector(NSText.paste(_:)), "v"),
            item("Apagar", #selector(NSText.delete(_:))),
            item("Selecionar Tudo", #selector(NSText.selectAll(_:)), "a"),
        ])
        add(to: main, title: "Visualizar", items: [
            item("Ampliar", #selector(CanvasView.zoomIn(_:)), "+"),
            item("Reduzir", #selector(CanvasView.zoomOut(_:)), "-"),
            item("Ajustar à Janela", #selector(CanvasView.zoomToFit(_:)), "0"),
        ])
        let window = add(to: main, title: "Janela", items: [
            item("Minimizar", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.performZoom(_:))),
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
