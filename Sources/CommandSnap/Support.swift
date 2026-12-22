import AppKit
import CommandSnapCore

enum AppFolders {
    /// Prints salvos pelo usuário.
    static let saved = URL.picturesDirectory.appending(path: "CommandSnap", directoryHint: .isDirectory)
    /// Histórico interno, com metadados e anotações.
    static let history = URL.applicationSupportDirectory
        .appending(path: "CommandSnap/Captures", directoryHint: .isDirectory)

    /// Salva na pasta Imagens sem sobrescrever arquivos existentes.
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
        // Alguns apps mais antigos só aceitam TIFF.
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
        alert.addButton(withTitle: "Cancelar")
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }
}

enum ScreenPermission {
    static var isGranted: Bool { CGPreflightScreenCaptureAccess() }

    /// Mostra o pedido do sistema (o macOS só o exibe na primeira vez).
    static func request() { _ = CGRequestScreenCaptureAccess() }

    static func explain() {
        let alert = NSAlert()
        alert.messageText = "O CommandSnap precisa de permissão para capturar a tela"
        alert.informativeText = "Ative o CommandSnap em Ajustes do Sistema › Privacidade e Segurança › "
            + "Gravação de Tela e Áudio do Sistema. Depois, encerre e abra o app novamente."
        alert.addButton(withTitle: "Abrir Ajustes")
        alert.addButton(withTitle: "Agora não")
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

    /// Altura da tela principal, referência para converter coordenadas.
    static var primaryHeight: CGFloat { screens.first?.frame.height ?? 0 }

    static var underPointer: NSScreen? {
        let location = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(location, $0.frame, false) } ?? main
    }
}
