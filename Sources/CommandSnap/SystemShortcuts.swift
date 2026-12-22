import AppKit
import Carbon.HIToolbox

/// Detecta se a captura nativa do macOS ainda usa os mesmos atalhos do CommandSnap.
/// O sistema tem prioridade: enquanto estiverem ativos, os nossos não respondem.
enum SystemShortcuts {
    static var conflicts: [CaptureCommand] {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr,
              let hotKeys = list?.takeRetainedValue() as? [[String: Any]]
        else { return [] }
        return CaptureCommand.allCases.filter { command in
            hotKeys.contains { hotKey in
                hotKey[kHISymbolicHotKeyEnabled as String] as? Bool == true
                    && hotKey[kHISymbolicHotKeyCode as String] as? Int == Int(command.keyCode)
                    && hotKey[kHISymbolicHotKeyModifiers as String] as? Int == Int(HotKeyCenter.modifiers)
            }
        }
    }

    static func explain() {
        let keys = conflicts.map { "⇧⌘\($0.keyEquivalent)" }.joined(separator: ", ")
        let alert = NSAlert()
        alert.messageText = "Libere os atalhos para o CommandSnap"
        alert.informativeText = "A captura do macOS ainda usa \(keys).\n\n"
            + "Em Ajustes do Sistema › Teclado, clique em “Atalhos de Teclado…”, escolha “Capturas de Tela” "
            + "e desmarque esses atalhos."
        alert.addButton(withTitle: "Abrir Ajustes")
        alert.addButton(withTitle: "Agora não")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn,
              let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")
        else { return }
        NSWorkspace.shared.open(url)
    }
}
