import CoreGraphics
import Foundation

extension Annotation {
    /// Alças de ajuste. Nas formas retangulares, os quatro cantos; nas linhas, as duas pontas.
    public enum Handle: Sendable, CaseIterable {
        case start, end, startXEndY, endXStartY
    }

    public var handles: [Handle] {
        switch kind {
        case .arrow, .line: [.start, .end]
        case .rectangle, .ellipse, .blur: Handle.allCases
        case .text, .step: []
        }
    }

    public func position(of handle: Handle) -> CGPoint {
        switch handle {
        case .start: start.cgPoint
        case .end: end.cgPoint
        case .startXEndY: CGPoint(x: start.x, y: end.y)
        case .endXStartY: CGPoint(x: end.x, y: start.y)
        }
    }

    public mutating func move(_ handle: Handle, to point: CGPoint) {
        switch handle {
        case .start: start = Point(point)
        case .end: end = Point(point)
        case .startXEndY: start.x = point.x; end.y = point.y
        case .endXStartY: end.x = point.x; start.y = point.y
        }
    }

    public mutating func translate(by offset: CGSize) {
        start = Point(x: start.x + offset.width, y: start.y + offset.height)
        end = Point(x: end.x + offset.width, y: end.y + offset.height)
    }

    /// Retângulo entre `start` e `end`.
    public var rect: CGRect { Geometry.rect(from: start.cgPoint, to: end.cgPoint) }

    public var fontSize: Double { lineWidth * 4 + 4 }
    public var stepRadius: Double { lineWidth * 2 + 6 }

    /// Área ocupada na imagem, sem contar a espessura do traço.
    public var bounds: CGRect {
        switch kind {
        case .text:
            CGRect(origin: start.cgPoint, size: AnnotationRenderer.textSize(text ?? "", fontSize: fontSize))
        case .step:
            CGRect(x: start.x, y: start.y, width: 0, height: 0).insetBy(dx: -stepRadius, dy: -stepRadius)
        default:
            rect
        }
    }

    /// Anotação sob o ponto. Traços têm preferência sobre o interior das formas,
    /// para que uma moldura não bloqueie o que está dentro dela.
    public static func hitTest(_ annotations: [Annotation], at point: CGPoint, tolerance: Double) -> Annotation? {
        annotations.last { $0.isStroke(at: point, tolerance: tolerance) }
            ?? annotations.last { $0.bounds.contains(point) && $0.kind != .arrow && $0.kind != .line }
    }

    private func isStroke(at point: CGPoint, tolerance: Double) -> Bool {
        let reach = tolerance + lineWidth / 2
        switch kind {
        case .arrow, .line:
            return Self.distance(from: point, toSegment: start.cgPoint, end.cgPoint) <= reach
        case .rectangle, .ellipse:
            let inner = rect.insetBy(dx: reach, dy: reach)
            return rect.insetBy(dx: -reach, dy: -reach).contains(point) && (inner.isNull || !inner.contains(point))
        case .text, .step:
            return bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        case .blur:
            return false
        }
    }

    private static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> Double {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared, 0), 1)
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    /// Com Shift: linhas em múltiplos de 45°, formas com lados iguais.
    public static func constrain(_ point: CGPoint, from origin: CGPoint, kind: Kind) -> CGPoint {
        let dx = point.x - origin.x, dy = point.y - origin.y
        switch kind {
        case .arrow, .line:
            let step = Double.pi / 4
            let angle = (atan2(dy, dx) / step).rounded() * step
            let length = hypot(dx, dy)
            return CGPoint(x: origin.x + cos(angle) * length, y: origin.y + sin(angle) * length)
        default:
            let side = max(abs(dx), abs(dy))
            return CGPoint(x: origin.x + (dx < 0 ? -side : side), y: origin.y + (dy < 0 ? -side : side))
        }
    }
}
