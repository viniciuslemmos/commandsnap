import AppKit

/// Brand elements used in the interface. The accent color comes from `AccentColor` in Assets.xcassets.
enum Brand {
    /// Monochrome glyph; the system adapts its color to the menu bar.
    static var menuBarIcon: NSImage? {
        // The file doesn't exist outside the .app bundle (for example, with `swift run`).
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
        let text = String(localized: "Capture without limits.\nCommunity edition, open source.")
        return NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: style,
        ])
    }
}
