import AppKit
import CommandSnapCore
import Observation

/// User settings, stored in `UserDefaults`.
@Observable
final class Preferences {
    static let shared = Preferences()
    static let defaultSaveFolder = URL.picturesDirectory.appending(path: "CommandSnap", directoryHint: .isDirectory)
    static let historyLimits = [10, 50, 100, 250, 500]

    private(set) var shortcuts: [CaptureCommand: Shortcut] = [:]
    /// Commands whose shortcut couldn't be registered, usually because another app uses it.
    var unavailable: Set<CaptureCommand> = []
    var saveFolder: URL {
        didSet { defaults.set(saveFolder == Self.defaultSaveFolder ? nil : saveFolder.path, forKey: Key.saveFolder) }
    }
    var historyLimit: Int { didSet { defaults.set(historyLimit, forKey: Key.historyLimit) } }

    @ObservationIgnored var onShortcutsChange: (() -> Void)?
    @ObservationIgnored private let defaults: UserDefaults

    private enum Key {
        static let saveFolder = "saveFolder"
        static let historyLimit = "historyLimit"
        static func shortcut(_ command: CaptureCommand) -> String { "shortcut.\(command.rawValue)" }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        saveFolder = defaults.string(forKey: Key.saveFolder)
            .map { URL(filePath: $0, directoryHint: .isDirectory) } ?? Self.defaultSaveFolder
        let limit = defaults.integer(forKey: Key.historyLimit)
        historyLimit = Self.historyLimits.contains(limit) ? limit : 100
        for command in CaptureCommand.allCases {
            // Empty data means the user removed the shortcut.
            if let data = defaults.data(forKey: Key.shortcut(command)) {
                shortcuts[command] = try? JSONDecoder().decode(Shortcut.self, from: data)
            }
        }
        // A default never takes over a combination the user already chose for another command.
        for command in CaptureCommand.allCases where defaults.data(forKey: Key.shortcut(command)) == nil {
            if self.command(using: command.defaultShortcut) == nil { shortcuts[command] = command.defaultShortcut }
        }
    }

    func setShortcut(_ shortcut: Shortcut?, for command: CaptureCommand) {
        shortcuts[command] = shortcut
        defaults.set(shortcut.flatMap { try? JSONEncoder().encode($0) } ?? Data(), forKey: Key.shortcut(command))
        onShortcutsChange?()
    }

    func restoreDefaultShortcuts() {
        for command in CaptureCommand.allCases {
            shortcuts[command] = command.defaultShortcut
            defaults.removeObject(forKey: Key.shortcut(command))
        }
        onShortcutsChange?()
    }

    var hasDefaultShortcuts: Bool { CaptureCommand.allCases.allSatisfy { shortcuts[$0] == $0.defaultShortcut } }

    func command(using shortcut: Shortcut) -> CaptureCommand? {
        CaptureCommand.allCases.first { shortcuts[$0] == shortcut }
    }
}
