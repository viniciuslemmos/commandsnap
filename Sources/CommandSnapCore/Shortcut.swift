/// A key combination, independent of any keyboard API.
public struct Shortcut: Codable, Sendable, Equatable {
    public struct Modifiers: OptionSet, Codable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let control = Modifiers(rawValue: 1)
        public static let option = Modifiers(rawValue: 2)
        public static let shift = Modifiers(rawValue: 4)
        public static let command = Modifiers(rawValue: 8)

        /// Symbols in the order Apple uses in menus.
        public var symbols: String {
            [(Modifiers.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
                .filter { contains($0.0) }.map(\.1).joined()
        }
    }

    /// Virtual key code, which identifies the physical key.
    public var keyCode: Int
    public var modifiers: Modifiers

    public init(keyCode: Int, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Without ⌃, ⌥ or ⌘ the shortcut would take over normal typing. Function keys are fine on their own.
    public func isSafe(isFunctionKey: Bool) -> Bool {
        isFunctionKey || !modifiers.isDisjoint(with: [.control, .option, .command])
    }
}
