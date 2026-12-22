import Carbon.HIToolbox

/// As três formas de captura, com seus atalhos ⇧⌘3, ⇧⌘4 e ⇧⌘5.
enum CaptureCommand: String, CaseIterable {
    case screen, area, window

    var title: String {
        switch self {
        case .screen: "Capturar tela inteira"
        case .area: "Capturar área"
        case .window: "Capturar janela"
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
