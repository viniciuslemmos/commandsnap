import Carbon.HIToolbox
import CommandSnapCore

/// What the user can start from a shortcut or the menu.
/// By default, captures use ⇧⌘3, ⇧⌘4 and ⇧⌘5, like macOS.
enum CaptureCommand: String, CaseIterable {
    case screen, area, window, text

    var title: String {
        switch self {
        case .screen: String(localized: "Capture Entire Screen")
        case .area: String(localized: "Capture Area")
        case .window: String(localized: "Capture Window")
        case .text: String(localized: "Copy Text from Screen")
        }
    }

    var symbol: String {
        switch self {
        case .screen: "display"
        case .area: "rectangle.dashed"
        case .window: "macwindow"
        case .text: "text.viewfinder"
        }
    }

    var defaultShortcut: Shortcut {
        let keyCode = switch self {
        case .screen: kVK_ANSI_3
        case .area: kVK_ANSI_4
        case .window: kVK_ANSI_5
        case .text: kVK_ANSI_2
        }
        return Shortcut(keyCode: keyCode, modifiers: [.shift, .command])
    }

    var hotKeyID: UInt32 { UInt32(Self.allCases.firstIndex(of: self)!) + 1 }
}
