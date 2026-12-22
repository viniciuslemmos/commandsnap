import Carbon.HIToolbox

/// The three capture modes, with their ⇧⌘3, ⇧⌘4 and ⇧⌘5 shortcuts.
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

    var keyEquivalent: String {
        switch self {
        case .screen: "3"
        case .area: "4"
        case .window: "5"
        }
    }

    var keyCode: UInt32 {
        switch self {
        case .screen: UInt32(kVK_ANSI_3)
        case .area: UInt32(kVK_ANSI_4)
        case .window: UInt32(kVK_ANSI_5)
        }
    }

    var hotKeyID: UInt32 { UInt32(Self.allCases.firstIndex(of: self)!) + 1 }
}
