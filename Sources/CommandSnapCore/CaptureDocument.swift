import CoreGraphics
import Foundation

/// Retângulo em pontos, com origem no canto superior esquerdo.
/// Tipo próprio para que o JSON não dependa do formato do `CGRect`.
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
    case area, window, screen
}

/// Aplicativo e janela de onde veio a captura.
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
    /// Região capturada, em coordenadas globais da tela.
    public var region: Rect
    /// Pixels por ponto (2 em telas Retina).
    public var scale: Double
    public var source: CaptureSource?

    public init(kind: CaptureKind, capturedAt: Date, region: Rect, scale: Double, source: CaptureSource?) {
        self.kind = kind
        self.capturedAt = capturedAt
        self.region = region
        self.scale = scale
        self.source = source
    }
}

/// Anotação guardada separadamente da imagem, para continuar editável.
public struct Annotation: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case arrow, line, rectangle, ellipse, text, step, blur
    }

    public var id: UUID
    public var kind: Kind
    /// Em pontos da imagem original (pixels ÷ escala), com origem no canto superior esquerdo.
    /// Texto usa `start` como canto superior esquerdo; numeração, como centro.
    public var start: Point
    public var end: Point
    public var text: String?
    public var colorHex: String
    /// Espessura do traço. Também define o tamanho do texto e da numeração.
    public var lineWidth: Double

    public init(
        id: UUID = UUID(),
        kind: Kind,
        start: Point,
        end: Point,
        text: String? = nil,
        colorHex: String = "#FF3B30",
        lineWidth: Double = 4
    ) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
        self.text = text
        self.colorHex = colorHex
        self.lineWidth = lineWidth
    }
}

/// Uma captura completa: imagem original intocada, contexto e anotações.
public struct CaptureDocument: Codable, Sendable, Equatable, Identifiable {
    public static let currentFormatVersion = 1

    public var formatVersion: Int
    public var id: UUID
    public var imageFileName: String
    public var metadata: CaptureMetadata
    public var annotations: [Annotation]
    /// Recorte em pontos da imagem original. `nil` mostra a imagem inteira.
    public var crop: Rect?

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
