import AppKit
import CommandSnapCore
import Observation

/// What the editor was last set to, so the next capture opens the same way.
struct EditorStyle: Codable, Equatable {
    static let defaultLineWidth = 5.0
    static let defaultBlurIntensity = 0.5

    var tool = EditorTool.arrow
    var colorHex = "#FF3B30"
    var arrowStyle = Annotation.ArrowStyle.straight
    var cornerStyle = Annotation.CornerStyle.square
    /// Optional so styles saved by earlier versions still open.
    var imageCornerStyle: Annotation.CornerStyle?
    /// Each kind has its own, since it also sets the size of text and numbering.
    private var lineWidths: [String: Double] = [:]
    var fillStyle: Annotation.FillStyle?
    var textStyle: Annotation.TextStyle?
    var fillOpacity: Double?
    var blurStyle: Annotation.BlurStyle?
    var spotlightDimming: Double?
    var blurIntensity: Double?
    private var backdrop: Backdrop?
    /// Colors of the kinds that don't share the same one. A red highlighter or cover is rarely wanted.
    private var ownColors: [String: String]?

    private static let defaultOwnColors = [Annotation.Kind.highlighter: "#FFCC00", .blur: "#000000"]

    /// See also `Preferences.addsBackdrop`.
    var lastBackdrop: Backdrop {
        get { backdrop ?? Backdrop(colors: Backdrop.gradients[0]) }
        set { backdrop = newValue }
    }

    subscript(color kind: Annotation.Kind) -> String {
        get { Self.defaultOwnColors[kind].map { ownColors?[kind.rawValue] ?? $0 } ?? colorHex }
        set {
            if Self.defaultOwnColors[kind] == nil {
                colorHex = newValue
            } else {
                ownColors = (ownColors ?? [:]).merging([kind.rawValue: newValue]) { $1 }
            }
        }
    }

    subscript(lineWidth kind: Annotation.Kind) -> Double {
        get { lineWidths[kind.rawValue] ?? Self.defaultLineWidth }
        set { lineWidths[kind.rawValue] = newValue }
    }
}

/// Where thumbnails show up, always at the bottom.
enum ThumbnailSide: String, CaseIterable {
    case left, right
}

enum ThumbnailSize: String, CaseIterable {
    case regular, large

    var width: CGFloat { self == .regular ? 264 : 352 }
}

/// Area captured last, to repeat it.
struct LastArea: Codable, Equatable {
    /// In global Core Graphics coordinates.
    var region: Rect
    var displayID: CGDirectDisplayID

    /// `nil` if the display was disconnected or rearranged.
    var screen: NSScreen? {
        NSScreen.screens.first { $0.displayID == displayID && CGDisplayBounds(displayID).contains(region.cgRect) }
    }
}

/// User settings, stored in `UserDefaults`.
@Observable
final class Preferences {
    static let shared = Preferences()
    static let defaultSaveFolder = URL.picturesDirectory.appending(path: "CommandSnap", directoryHint: .isDirectory)
    /// In seconds. 0 keeps thumbnails until the user closes them.
    static let thumbnailTimeouts = [0, 5, 10, 30, 60]
    static let historyLimits = [10, 50, 100, 250, 500]

    private(set) var shortcuts: [CaptureCommand: Shortcut] = [:]
    /// Commands whose shortcut couldn't be registered, usually because another app uses it.
    var unavailable: Set<CaptureCommand> = []
    var saveFolder: URL {
        didSet { defaults.set(saveFolder == Self.defaultSaveFolder ? nil : saveFolder.path, forKey: Key.saveFolder) }
    }
    /// Of the images saved to the folder.
    var imageFormat: ImageFormat { didSet { defaults.set(imageFormat.rawValue, forKey: Key.imageFormat) } }
    /// From 0 to 1.
    var jpegQuality: Double { didSet { defaults.set(jpegQuality, forKey: Key.jpegQuality) } }
    var thumbnailSide: ThumbnailSide { didSet { defaults.set(thumbnailSide.rawValue, forKey: Key.thumbnailSide) } }
    var thumbnailSize: ThumbnailSize { didSet { defaults.set(thumbnailSize.rawValue, forKey: Key.thumbnailSize) } }
    var thumbnailTimeout: Int { didSet { defaults.set(thumbnailTimeout, forKey: Key.thumbnailTimeout) } }
    @ObservationIgnored var editorStyle: EditorStyle {
        didSet { if editorStyle != oldValue { defaults.set(try? JSONEncoder().encode(editorStyle), forKey: Key.editorStyle) } }
    }
    /// While choosing an area.
    var showsCrosshair: Bool { didSet { defaults.set(showsCrosshair, forKey: Key.showsCrosshair) } }
    var showsMagnifier: Bool { didSet { defaults.set(showsMagnifier, forKey: Key.showsMagnifier) } }
    var freezesScreen: Bool { didSet { defaults.set(freezesScreen, forKey: Key.freezesScreen) } }
    /// New captures get the last background used in the editor.
    var addsBackdrop: Bool { didSet { defaults.set(addsBackdrop, forKey: Key.addsBackdrop) } }
    var addsWindowShadow: Bool { didSet { defaults.set(addsWindowShadow, forKey: Key.addsWindowShadow) } }
    @ObservationIgnored var lastArea: LastArea? {
        didSet { defaults.set(lastArea.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.lastArea) }
    }
    @ObservationIgnored var selectionRatio: AspectRatio {
        didSet { defaults.set(selectionRatio.rawValue, forKey: Key.selectionRatio) }
    }
    /// In seconds.
    @ObservationIgnored var captureDelay: Int { didSet { defaults.set(captureDelay, forKey: Key.captureDelay) } }
    var historyLimit: Int { didSet { defaults.set(historyLimit, forKey: Key.historyLimit) } }

    @ObservationIgnored var onShortcutsChange: (() -> Void)?
    @ObservationIgnored private let defaults: UserDefaults

    private enum Key {
        static let saveFolder = "saveFolder"
        static let historyLimit = "historyLimit"
        static let imageFormat = "imageFormat"
        static let jpegQuality = "jpegQuality"
        static let thumbnailSide = "thumbnailSide"
        static let thumbnailSize = "thumbnailSize"
        static let thumbnailTimeout = "thumbnailTimeout"
        static let showsCrosshair = "showsCrosshair"
        static let showsMagnifier = "showsMagnifier"
        static let freezesScreen = "freezesScreen"
        static let addsBackdrop = "addsBackdrop"
        static let addsWindowShadow = "addsWindowShadow"
        static let lastArea = "lastArea"
        static let selectionRatio = "selectionRatio"
        static let captureDelay = "captureDelay"
        static let editorStyle = "editorStyle"
        static func shortcut(_ command: CaptureCommand) -> String { "shortcut.\(command.rawValue)" }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        saveFolder = defaults.string(forKey: Key.saveFolder)
            .map { URL(filePath: $0, directoryHint: .isDirectory) } ?? Self.defaultSaveFolder
        imageFormat = defaults.string(forKey: Key.imageFormat).flatMap(ImageFormat.init) ?? .png
        jpegQuality = min(max(defaults.object(forKey: Key.jpegQuality) as? Double ?? 0.85, 0.3), 1)
        thumbnailSide = defaults.string(forKey: Key.thumbnailSide).flatMap(ThumbnailSide.init) ?? .left
        thumbnailSize = defaults.string(forKey: Key.thumbnailSize).flatMap(ThumbnailSize.init) ?? .regular
        let timeout = defaults.integer(forKey: Key.thumbnailTimeout)
        thumbnailTimeout = Self.thumbnailTimeouts.contains(timeout) ? timeout : 0
        showsCrosshair = defaults.bool(forKey: Key.showsCrosshair)
        showsMagnifier = defaults.bool(forKey: Key.showsMagnifier)
        freezesScreen = defaults.bool(forKey: Key.freezesScreen)
        addsBackdrop = defaults.bool(forKey: Key.addsBackdrop)
        addsWindowShadow = defaults.bool(forKey: Key.addsWindowShadow)
        lastArea = defaults.data(forKey: Key.lastArea).flatMap { try? JSONDecoder().decode(LastArea.self, from: $0) }
        selectionRatio = defaults.string(forKey: Key.selectionRatio).flatMap(AspectRatio.init) ?? .free
        let delay = defaults.integer(forKey: Key.captureDelay)
        captureDelay = CaptureOptions.delays.contains(delay) ? delay : 0
        editorStyle = defaults.data(forKey: Key.editorStyle)
            .flatMap { try? JSONDecoder().decode(EditorStyle.self, from: $0) } ?? EditorStyle()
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

    func backdrop(forNew kind: CaptureKind) -> Backdrop? {
        if addsBackdrop { return editorStyle.lastBackdrop }
        return kind == .window && addsWindowShadow ? .windowShadow : nil
    }

    var hasDefaultShortcuts: Bool { CaptureCommand.allCases.allSatisfy { shortcuts[$0] == $0.defaultShortcut } }

    func command(using shortcut: Shortcut) -> CaptureCommand? {
        CaptureCommand.allCases.first { shortcuts[$0] == shortcut }
    }
}
