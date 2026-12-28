import CoreGraphics
import Foundation

/// Rectangle in points, with a top-left origin.
/// A dedicated type, so the JSON doesn't depend on how `CGRect` is encoded.
public struct Rect: Codable, Sendable, Equatable {
    public var x, y, width, height: Double

    public init(_ rect: CGRect) {
        x = rect.minX
        y = rect.minY
        width = rect.width
        height = rect.height
    }

    public var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

public struct Point: Codable, Sendable, Equatable {
    public var x, y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public init(_ point: CGPoint) { self.init(x: point.x, y: point.y) }
    public var cgPoint: CGPoint { CGPoint(x: x, y: y) }
}

public enum CaptureKind: String, Codable, Sendable {
    case area, window, screen, scrolling
    /// An image the user opened, not a capture.
    case file
    /// A movie. The image is its first frame.
    case recording
}

/// What the history needs to know about a movie.
public struct RecordingInfo: Codable, Sendable, Equatable {
    /// Of the user's copy. The history keeps the original, as it was recorded.
    public var format: RecordingFormat
    /// Of what was kept, in seconds.
    public var duration: Double
    /// What was kept after trimming, in seconds; `nil` for everything.
    public var start, end: Double?
    /// The user's copy, and a bookmark that finds it even if it is moved or renamed.
    public var path: String
    public var bookmark: Data?

    public init(format: RecordingFormat, duration: Double, range: ClosedRange<Double>? = nil, file: URL) {
        self.format = format
        self.duration = duration
        path = file.path
        self.range = range
        self.file = file
    }

    public var range: ClosedRange<Double>? {
        get {
            guard let start, let end, start < end else { return nil }
            return start...end
        }
        set { (start, end) = (newValue?.lowerBound, newValue?.upperBound) }
    }

    /// It may no longer exist.
    public var file: URL {
        get {
            var isStale = false
            return bookmark.flatMap { try? URL(resolvingBookmarkData: $0, options: .withoutUI, bookmarkDataIsStale: &isStale) }
                ?? URL(fileURLWithPath: path)
        }
        set {
            path = newValue.path
            bookmark = try? newValue.bookmarkData()
        }
    }
}

/// App and window the capture came from.
public struct CaptureSource: Codable, Sendable, Equatable {
    public var appName: String
    public var bundleIdentifier: String?
    public var appVersion: String?
    public var windowTitle: String?
    public var windowFrame: Rect?

    public init(
        appName: String,
        bundleIdentifier: String? = nil,
        appVersion: String? = nil,
        windowTitle: String? = nil,
        windowFrame: Rect? = nil
    ) {
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.appVersion = appVersion
        self.windowTitle = windowTitle
        self.windowFrame = windowFrame
    }
}

public struct CaptureMetadata: Codable, Sendable, Equatable {
    public var kind: CaptureKind
    public var capturedAt: Date
    /// Captured region, in global screen coordinates.
    public var region: Rect
    /// Pixels per point (2 on Retina displays).
    public var scale: Double
    public var source: CaptureSource?
    /// Name of the file, for an image the user opened.
    public var fileName: String?

    public init(
        kind: CaptureKind, capturedAt: Date, region: Rect, scale: Double, source: CaptureSource?, fileName: String? = nil
    ) {
        self.kind = kind
        self.capturedAt = capturedAt
        self.region = region
        self.scale = scale
        self.source = source
        self.fileName = fileName
    }

    /// Where the image came from: a file or an app.
    public var origin: String? { fileName ?? source?.appName }
}

/// Annotation stored separately from the image, so it stays editable.
public struct Annotation: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case arrow, line, rectangle, ellipse, text, step, blur, image, pencil, highlighter, spotlight
    }

    public enum FillStyle: String, Codable, Sendable, CaseIterable {
        case outline, tinted, solid
    }

    public static let defaultFillOpacity = 0.25

    public enum BlurStyle: String, Codable, Sendable, CaseIterable {
        case soft, pixelated
        /// Covers everything with the color.
        case solid
    }

    public enum TextStyle: String, Codable, Sendable, CaseIterable {
        case plain
        /// With a contrasting line around the letters, legible over anything.
        case outlined
        /// Over a box of the chosen color.
        case filled
        /// In the chosen color, over a white or black box.
        case card
        case serif, monospaced, handwritten
    }

    public enum ArrowStyle: String, Codable, Sendable, CaseIterable {
        case straight, double, curved, tapered
    }

    public enum CornerStyle: String, Codable, Sendable, CaseIterable {
        case square, rounded
    }

    public var id: UUID
    public var kind: Kind
    /// In points of the image (pixels ÷ scale), with a top-left origin.
    /// Text uses `start` as its top-left corner; numbering uses it as the center.
    public var start: Point
    public var end: Point
    public var text: String?
    public var colorHex: String
    /// Line thickness. Also sets the size of text and numbering.
    public var lineWidth: Double
    /// Only used by arrows. `nil` means straight.
    public var arrowStyle: ArrowStyle?
    /// How far a curved arrow bends sideways, as a fraction of its length. Negative bends the other way.
    public var bend: Double?
    /// Only used by rectangles, spotlights and images. `nil` means square.
    public var cornerStyle: CornerStyle?
    /// File of an added image, inside the capture's folder.
    public var imageName: String?
    /// Only used by rectangles and ellipses. `nil` means outline.
    public var fillStyle: FillStyle?
    /// Opacity of a tinted fill, from 0 to 1. `nil` means `defaultFillOpacity`.
    public var fillOpacity: Double?
    /// Only used by blur. `nil` means soft.
    public var blurStyle: BlurStyle?
    /// Size of the blocks that make up the blur, from 0 to 1. `nil` adapts it to the area.
    public var blurIntensity: Double?
    /// Path of a freehand drawing. `start` and `end` are its ends.
    public var points: [Point]?
    /// Only used by text. `nil` means plain.
    public var textStyle: TextStyle?
    /// How an added image is turned.
    public var orientation: Orientation?

    public init(
        id: UUID = UUID(),
        kind: Kind,
        start: Point,
        end: Point,
        text: String? = nil,
        colorHex: String = "#FF3B30",
        lineWidth: Double = 4,
        arrowStyle: ArrowStyle? = nil,
        bend: Double? = nil,
        cornerStyle: CornerStyle? = nil,
        imageName: String? = nil,
        fillStyle: FillStyle? = nil,
        fillOpacity: Double? = nil,
        blurStyle: BlurStyle? = nil,
        blurIntensity: Double? = nil,
        points: [Point]? = nil,
        textStyle: TextStyle? = nil
    ) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
        self.text = text
        self.colorHex = colorHex
        self.lineWidth = lineWidth
        self.arrowStyle = arrowStyle
        self.bend = bend
        self.cornerStyle = cornerStyle
        self.imageName = imageName
        self.fillStyle = fillStyle
        self.fillOpacity = fillOpacity
        self.blurStyle = blurStyle
        self.blurIntensity = blurIntensity
        self.points = points
        self.textStyle = textStyle
    }
}

/// A complete capture: untouched original image, context and annotations.
public struct CaptureDocument: Codable, Sendable, Equatable, Identifiable {
    public static let currentFormatVersion = 1
    public static let defaultSpotlightDimming = 0.6

    public var formatVersion: Int
    public var id: UUID
    public var imageFileName: String
    public var metadata: CaptureMetadata
    /// In the order they were created, which is also the order of the numbering.
    public var annotations: [Annotation]
    /// From bottom to top, once the user rearranges them. See `layers`.
    public var layerOrder: [UUID]?
    /// Crop in points of the image, already turned. `nil` shows the whole image.
    public var crop: Rect?
    /// How the original image is turned. Annotations and crop are relative to the turned image.
    public var orientation: Orientation?
    /// How much spotlights darken what is around them, from 0 to 1. One value, since they share the same darkness.
    /// `nil` means `defaultSpotlightDimming`.
    public var spotlightDimming: Double?
    /// Size of the final image, relative to the original. `nil` keeps it.
    public var resizeFactor: Double?
    /// Background, margins, corners and shadow around the image. `nil` leaves it as captured.
    public var backdrop: Backdrop?
    /// Only for recordings.
    public var recording: RecordingInfo?

    public init(
        id: UUID = UUID(),
        imageFileName: String,
        metadata: CaptureMetadata,
        annotations: [Annotation] = [],
        crop: Rect? = nil
    ) {
        formatVersion = Self.currentFormatVersion
        self.id = id
        self.imageFileName = imageFileName
        self.metadata = metadata
        self.annotations = annotations
        self.crop = crop
    }
}
