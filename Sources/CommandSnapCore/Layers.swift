import Foundation

extension CaptureDocument {
    public enum LayerMove: Sendable, CaseIterable {
        case toFront, forward, backward, toBack
    }

    /// Annotations from bottom to top. Unless rearranged, added images and blur go below the others,
    /// with spotlights in between: they darken the capture, not what is drawn on it.
    public var layers: [Annotation] {
        var remaining = annotations
        var result: [Annotation] = []
        for id in layerOrder ?? [] {
            if let index = remaining.firstIndex(where: { $0.id == id }) { result.append(remaining.remove(at: index)) }
        }
        // Created after the last change to the order.
        for annotation in remaining {
            if annotation.isPicture {
                result.insert(annotation, at: (result.lastIndex(where: \.isPicture) ?? -1) + 1)
            } else if annotation.kind == .spotlight {
                let last = result.lastIndex { $0.isPicture || $0.kind == .spotlight } ?? -1
                result.insert(annotation, at: last + 1)
            } else {
                result.append(annotation)
            }
        }
        return result
    }

    /// Whether the move would change anything.
    public func canMove(_ id: UUID, _ move: LayerMove) -> Bool {
        switch move {
        case .toFront, .forward: layers.last.map { $0.id != id } ?? false
        case .toBack, .backward: layers.first.map { $0.id != id } ?? false
        }
    }

    public mutating func move(_ id: UUID, _ move: LayerMove) {
        var order = layers.map(\.id)
        guard let index = order.firstIndex(of: id) else { return }
        order.remove(at: index)
        let target = switch move {
        case .toFront: order.count
        case .forward: min(index + 1, order.count)
        case .backward: max(index - 1, 0)
        case .toBack: 0
        }
        order.insert(id, at: target)
        layerOrder = order
    }

    /// Number shown by each numbering annotation.
    public var stepNumbers: [UUID: Int] {
        let steps = annotations.filter { $0.kind == .step }
        return Dictionary(uniqueKeysWithValues: zip(steps.map(\.id), 1...))
    }
}

extension Annotation {
    /// Covers everything below it.
    var isPicture: Bool { kind == .image || kind == .blur }
}
