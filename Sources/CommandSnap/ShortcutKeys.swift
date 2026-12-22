import AppKit
import Carbon.HIToolbox
import CommandSnapCore

/// Bridges `Shortcut` to AppKit and Carbon.
extension Shortcut {
    init(event: NSEvent) {
        var modifiers: Modifiers = []
        if event.modifierFlags.contains(.control) { modifiers.insert(.control) }
        if event.modifierFlags.contains(.option) { modifiers.insert(.option) }
        if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
        if event.modifierFlags.contains(.command) { modifiers.insert(.command) }
        self.init(keyCode: Int(event.keyCode), modifiers: modifiers)
    }

    var displayName: String { modifiers.symbols + keyName }

    var isSafe: Bool { isSafe(isFunctionKey: Self.functionKeys[keyCode] != nil) }

    var carbonModifiers: Int {
        (modifiers.contains(.control) ? controlKey : 0) | (modifiers.contains(.option) ? optionKey : 0)
            | (modifiers.contains(.shift) ? shiftKey : 0) | (modifiers.contains(.command) ? cmdKey : 0)
    }

    var menuModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if modifiers.contains(.command) { flags.insert(.command) }
        return flags
    }

    /// Character that makes a menu item show this shortcut.
    var menuKey: String {
        if let number = Self.functionKeys[keyCode], let scalar = UnicodeScalar(NSF1FunctionKey + number - 1) {
            return String(Character(scalar))
        }
        return Self.specialKeys[keyCode]?.character ?? layoutCharacter?.lowercased() ?? ""
    }

    private var keyName: String {
        if let number = Self.functionKeys[keyCode] { return "F\(number)" }
        return Self.specialKeys[keyCode]?.name ?? layoutCharacter?.uppercased() ?? "?"
    }

    private static let functionKeys: [Int: Int] = {
        let codes = [
            kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
        ]
        return Dictionary(uniqueKeysWithValues: codes.enumerated().map { ($1, $0 + 1) })
    }()

    private static let specialKeys: [Int: (name: String, character: String)] = [
        kVK_Space: ("␣", " "), kVK_Return: ("↩", "\r"), kVK_Tab: ("⇥", "\t"), kVK_Delete: ("⌫", "\u{8}"),
        kVK_LeftArrow: ("←", "\u{F702}"), kVK_RightArrow: ("→", "\u{F703}"),
        kVK_UpArrow: ("↑", "\u{F700}"), kVK_DownArrow: ("↓", "\u{F701}"),
    ]

    /// What the key types in the current keyboard layout, without modifiers.
    private var layoutCharacter: String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes in
            UCKeyTranslate(
                bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(keyCode), UInt16(kUCKeyActionDisplay),
                0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys,
                characters.count, &length, &characters
            )
        }
        guard status == noErr, length > 0 else { return nil }
        let text = String(utf16CodeUnits: characters, count: length).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}
