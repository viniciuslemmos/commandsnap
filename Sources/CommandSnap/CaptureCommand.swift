import Carbon.HIToolbox
import CommandSnapCore

/// The three capture modes. By default they use ⇧⌘3, ⇧⌘4 and ⇧⌘5, like macOS.
enum CaptureCommand: String, CaseIterable {
    case screen, area, window

    var title: String {
        switch self {
        case .screen: String(localized: "Capture Entire Screen")
        case .area: String(localized: "Capture Area")
        case .window: String(localized: "Capture Window")
        }
    }

    var symbol: String {
        switch self {
        case .screen: "display"
        case .area: "rectangle.dashed"
        case .window: "macwindow"
        }
    }

    var defaultShortcut: Shortcut {
        let keyCode = switch self {
        case .screen: kVK_ANSI_3
        case .area: kVK_ANSI_4
        case .window: kVK_ANSI_5
        }
        return Shortcut(keyCode: keyCode, modifiers: [.shift, .command])
    }

    var hotKeyID: UInt32 { UInt32(Self.allCases.firstIndex(of: self)!) + 1 }
}
