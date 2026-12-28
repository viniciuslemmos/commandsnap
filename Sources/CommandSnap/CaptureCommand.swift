import Carbon.HIToolbox
import CommandSnapCore

/// What the user can start from a shortcut or the menu.
/// By default, captures use ⇧⌘3, ⇧⌘4 and ⇧⌘5, like macOS.
enum CaptureCommand: String, CaseIterable {
    case screen, area, window, lastArea, scrolling, options, text, record

    var title: String {
        switch self {
        case .screen: String(localized: "Capture Entire Screen")
        case .area: String(localized: "Capture Area")
        case .window: String(localized: "Capture Window")
        case .lastArea: String(localized: "Capture Previous Area")
        case .scrolling: String(localized: "Scrolling Capture")
        case .options: String(localized: "Capture with Options…")
        case .text: String(localized: "Copy Text or QR Code")
        case .record: String(localized: "Record Screen…")
        }
    }

    var symbol: String {
        switch self {
        case .screen: "display"
        case .area: "rectangle.dashed"
        case .window: "macwindow"
        case .lastArea: "arrow.counterclockwise"
        case .scrolling: "arrow.up.and.down.text.horizontal"
        case .options: "slider.horizontal.3"
        case .text: "text.viewfinder"
        case .record: "record.circle"
        }
    }

    var defaultShortcut: Shortcut {
        let keyCode = switch self {
        case .screen, .scrolling: kVK_ANSI_3
        case .area, .lastArea: kVK_ANSI_4
        case .window, .options: kVK_ANSI_5
        case .text: kVK_ANSI_2
        case .record: kVK_ANSI_6
        }
        // The less common ones add Option to the shortcut they resemble.
        let isVariant = self == .lastArea || self == .scrolling || self == .options
        return Shortcut(keyCode: keyCode, modifiers: isVariant ? [.option, .shift, .command] : [.shift, .command])
    }

    var hotKeyID: UInt32 { UInt32(Self.allCases.firstIndex(of: self)!) + 1 }
}
