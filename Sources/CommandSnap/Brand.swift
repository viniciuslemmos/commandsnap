import AppKit

/// Elementos da marca usados na interface. A cor de destaque vem do `AccentColor` em Assets.xcassets.
enum Brand {
    /// Glifo monocromático; o sistema ajusta a cor ao fundo da barra de menus.
    static var menuBarIcon: NSImage? {
        // Fora do pacote .app (por exemplo, em `swift run`) o arquivo não existe.
        let image = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "svg").flatMap(NSImage.init(contentsOf:))
            ?? NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: nil)
        image?.size = NSSize(width: 16, height: 16)
        image?.isTemplate = true
        image?.accessibilityDescription = "CommandSnap"
        return image
    }

    static var credits: NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        return NSAttributedString(string: "Capture sem limites.\nEdição Community, de código aberto.", attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: style,
        ])
    }
}
