import CoreGraphics

/// Joins captures of the same area, taken while its content scrolls, into a single long image.
///
/// Each capture is compared with the previous one to find how far the content moved. Parts that stay still,
/// such as fixed headers and footers, appear only once.
public struct ScrollStitcher {
    public enum Progress: Sendable, Equatable {
        /// Nothing scrolled since the last capture.
        case still
        case moved
        /// The content moved too far to be matched. Scrolling back a little recovers it.
        case lost
        /// The image reached the largest size allowed.
        case full
    }

    private enum Axis { case vertical, horizontal }

    /// Brightness of a capture as lines across the scrolling direction, each reduced to a few averages.
    private struct Lines {
        static let maximumBins = 96
        let count: Int
        let bins: Int
        let values: [UInt8]

        func difference(_ line: Int, _ other: Lines, _ otherLine: Int) -> Int {
            var largest = 0
            for bin in 0..<bins {
                largest = max(largest, abs(Int(values[line * bins + bin]) - Int(other.values[otherLine * bins + bin])))
            }
            return largest
        }
    }

    private struct Movement {
        /// Positive when the content moved up or to the left.
        var distance: Int
        /// Lines at the start and end that didn't change.
        var still: (start: Int, end: Int)
    }

    /// In pixels. About 240 MB while being put together.
    private let maximumPixels: Int
    private var axis: Axis?
    /// The last capture that could be placed.
    private var reference: [Axis: Lines] = [:]
    private var size = CGSize.zero
    private var strips: [CGImage] = []
    /// Where the current capture starts, from the start of the first one.
    private var position = 0
    /// Where the strips end.
    private var covered = 0
    /// Fixed lines at the end of the area.
    private var footer = Int.max
    /// The capture that shows the furthest content, for the part after the strips.
    private var furthest: (image: CGImage, position: Int)?

    public init(maximumPixels: Int = 60_000_000) { self.maximumPixels = maximumPixels }

    /// Size of the image so far, in pixels.
    public var currentSize: CGSize {
        guard let furthest, let axis else { return size }
        let length = CGFloat(furthest.position)
        return axis == .vertical
            ? CGSize(width: size.width, height: size.height + length)
            : CGSize(width: size.width + length, height: size.height)
    }

    /// All captures must have the same size.
    public mutating func add(_ image: CGImage) -> Progress {
        guard furthest != nil else {
            size = CGSize(width: image.width, height: image.height)
            reference = Self.lines(of: image, axes: [.vertical, .horizontal])
            furthest = (image, 0)
            return .still
        }
        guard image.width == Int(size.width), image.height == Int(size.height) else { return .lost }
        let axes = axis.map { [$0] } ?? [.vertical, .horizontal]
        let lines = Self.lines(of: image, axes: axes)
        var lost = false
        for axis in axes {
            guard let old = reference[axis], let new = lines[axis] else { continue }
            switch Self.compare(old, new) {
            case .same:
                // Something may have changed in place, such as a blinking cursor.
                reference = lines
                if furthest?.position == position { furthest?.image = image }
                return .still
            case .animated:
                // Keeps the reference, in case the content did move behind the animation.
                return .still
            case .moved(let movement):
                guard let progress = place(image, movement, axis: axis, length: new.count) else { return .lost }
                reference = lines
                return progress
            case .unrelated:
                lost = true
            }
        }
        return lost ? .lost : .still
    }

    /// The very edge of a capture may show a shadow, a fade or half a pixel of something else.
    /// It would be repeated at every joint, so the next capture is used there instead.
    private static func margin(_ length: Int) -> Int { min(24, length / 20) }

    /// Returns `nil` if part of the content would be missing.
    private mutating func place(_ image: CGImage, _ movement: Movement, axis: Axis, length: Int) -> Progress? {
        if self.axis == nil {
            // Content before the start can't be placed, so the direction is only set by scrolling forward.
            guard movement.distance > 0, let first = furthest?.image else { return .still }
            footer = max(movement.still.end, Self.margin(length))
            covered = length - footer
            guard covered - movement.distance >= movement.still.start,
                  let strip = Self.copy(first, 0..<covered, axis)
            else { return nil }
            self.axis = axis
            strips = [strip]
        }
        let newPosition = position + movement.distance
        let newFooter = min(footer, max(movement.still.end, Self.margin(length)))
        let end = newPosition + length - newFooter
        if end > covered {
            let start = covered - newPosition
            guard start >= movement.still.start, let strip = Self.copy(image, start..<(length - newFooter), axis) else {
                return nil
            }
            strips.append(strip)
            covered = end
            furthest = (image, newPosition)
        }
        position = newPosition
        footer = newFooter
        return Int(currentSize.width * currentSize.height) >= maximumPixels ? .full : .moved
    }

    /// The image put together, or the capture itself if nothing scrolled.
    public func makeImage() -> CGImage? {
        guard let furthest else { return nil }
        guard let axis else { return furthest.image }
        let length = axis == .vertical ? furthest.image.height : furthest.image.width
        var parts = strips
        let rest = (covered - furthest.position)..<length
        if !rest.isEmpty, let strip = Self.copy(furthest.image, rest, axis) { parts.append(strip) }

        let total = parts.reduce(0) { $0 + (axis == .vertical ? $1.height : $1.width) }
        let width = axis == .vertical ? furthest.image.width : total
        let height = axis == .vertical ? total : furthest.image.height
        guard let context = Self.context(width: width, height: height, like: furthest.image) else { return nil }
        context.setBlendMode(.copy)
        var offset = 0
        for part in parts {
            let origin = axis == .vertical ? CGPoint(x: 0, y: height - offset - part.height) : CGPoint(x: offset, y: 0)
            context.draw(part, in: CGRect(origin: origin, size: CGSize(width: part.width, height: part.height)))
            offset += axis == .vertical ? part.height : part.width
        }
        return context.makeImage()
    }

    // MARK: - Comparing captures

    private enum Comparison {
        case same, animated, unrelated
        case moved(Movement)
    }

    private static func compare(_ old: Lines, _ new: Lines) -> Comparison {
        let count = new.count
        guard let first = (0..<count).first(where: { new.difference($0, old, $0) > 3 }),
              let last = (0..<count).last(where: { new.difference($0, old, $0) > 3 })
        else { return .same }
        let band = first..<(last + 1)
        // Too small to be scrolling: a blinking cursor or a spinner.
        guard band.count >= 24 else { return .same }

        // Margins and fixed sidebars say nothing about the movement.
        let bins = (0..<new.bins).filter { bin in
            band.contains { abs(Int(new.values[$0 * new.bins + bin]) - Int(old.values[$0 * new.bins + bin])) > 3 }
        }

        let smallestOverlap = max(24, band.count / 8)
        let farthest = band.count - smallestOverlap
        guard farthest > 0 else { return .same }

        // A quick look at every distance, then a careful one at the most promising. Blank stretches match anywhere,
        // so distances that only compare those are left out.
        let detail = detailSums(new, bins: bins)
        let enough = (detail[band.upperBound] - detail[band.lowerBound]) / 20
        let lineStep = max(1, band.count / 96)
        let candidates = (-farthest...farthest)
            .filter { distance in
                let lines = overlap(band, distance)
                return distance != 0 && detail[lines.upperBound] - detail[lines.lowerBound] > enough
            }
            .map { ($0, score(old, new, band, $0, lineStep: lineStep, bins: bins)) }
            .sorted { $0.1 < $1.1 }.prefix(48)
            .compactMap { match(old, new, band, $0.0, bins: bins) }
        if let lowest = candidates.map(\.score).min() {
            // Identical rows match at several distances: the shortest is the most likely.
            let best = candidates.filter { $0.score <= lowest * 1.1 + 0.02 }
                .min { (abs($0.distance), -$0.distance) < (abs($1.distance), -$1.distance) }!
            // An incomplete match is fine beside a video, but may also be a coincidence, if little of the content
            // is in both captures, or rows that are only alike, which match at several distances.
            let isDoubtful = !best.isComplete && (
                overlap(band, best.distance).count * 2 < band.count
                    || candidates.contains { abs($0.distance - best.distance) > 4 }
            )
            let unmoved = score(old, new, band, 0, lineStep: 1, bins: bins)
            if best.score < unmoved * 0.7, !isDoubtful {
                return .moved(Movement(distance: best.distance, still: (first, count - last - 1)))
            }
        }
        // Most of the area is the same: a video or an animation, not scrolling.
        return candidates.isEmpty && bins.count * 3 < new.bins ? .animated : .unrelated
    }

    /// Lines of the new capture that were also visible in the old one.
    private static func overlap(_ band: Range<Int>, _ distance: Int) -> Range<Int> {
        distance >= 0 ? band.lowerBound..<(band.upperBound - distance) : (band.lowerBound - distance)..<band.upperBound
    }

    /// How much changes from line to line, added up to each line.
    private static func detailSums(_ lines: Lines, bins: [Int]) -> [Int] {
        var sums = [0, 0]
        sums.reserveCapacity(lines.count + 1)
        for line in 1..<lines.count {
            var detail = 0
            for bin in bins {
                detail += abs(Int(lines.values[line * lines.bins + bin]) - Int(lines.values[(line - 1) * lines.bins + bin]))
            }
            sums.append(sums[line] + detail)
        }
        return sums
    }

    /// Average difference if the content moved by this distance. It compares how much each line changes from the
    /// one before, which highlighting a row under the pointer hardly affects. Each column counts up to a limit:
    /// a video or an animation beside the content must not hide the match.
    private static func score(
        _ old: Lines, _ new: Lines, _ band: Range<Int>, _ distance: Int, lineStep: Int, bins: [Int]
    ) -> Double {
        var totals = [Int](repeating: 0, count: bins.count)
        var samples = 0
        let lines = overlap(band, distance)
        old.values.withUnsafeBufferPointer { a in
            new.values.withUnsafeBufferPointer { b in
                for line in stride(from: lines.lowerBound + 1, to: lines.upperBound, by: lineStep) {
                    let i = (line + distance) * old.bins, j = line * new.bins
                    for (index, bin) in bins.enumerated() {
                        let oldStep = Int(a[i + bin]) - Int(a[i + bin - old.bins])
                        let newStep = Int(b[j + bin]) - Int(b[j + bin - new.bins])
                        totals[index] += min(abs(oldStep - newStep), 40)
                    }
                    samples += 1
                }
            }
        }
        guard samples > 0, !bins.isEmpty else { return .infinity }
        return Double(totals.reduce(0) { $0 + min($1, 8 * samples) }) / Double(samples * bins.count)
    }

    private struct Match {
        var distance: Int
        var score: Double
        /// Whether nearly every line matches in every column with some content. Not all of them:
        /// the row under the pointer may be highlighted.
        var isComplete: Bool
    }

    /// A wrong match would ruin the image without anyone noticing: when in doubt, there is none.
    private static func match(_ old: Lines, _ new: Lines, _ band: Range<Int>, _ distance: Int, bins: [Int]) -> Match? {
        let lines = overlap(band, distance)
        var informative = 0, matching = 0, exact = 0
        for bin in bins {
            var detail = 0, difference = 0, differentLines = 0
            for line in lines.dropFirst() {
                let i = line * new.bins + bin, j = (line + distance) * new.bins + bin
                let step = Int(new.values[i]) - Int(new.values[i - new.bins])
                let change = abs(step - (Int(old.values[j]) - Int(old.values[j - new.bins])))
                detail += abs(step)
                difference += min(change, 40)
                if change > 3 { differentLines += 1 }
            }
            guard detail > lines.count else { continue }
            informative += 1
            if difference * 4 < detail { matching += 1 }
            if differentLines * 12 < lines.count { exact += 1 }
        }
        guard informative >= 3, matching * 5 >= informative * 3 else { return nil }
        return Match(
            distance: distance,
            score: score(old, new, band, distance, lineStep: 1, bins: bins),
            isComplete: exact == informative
        )
    }

    // MARK: - Pixels

    private static func lines(of image: CGImage, axes: [Axis]) -> [Axis: Lines] {
        let width = image.width, height = image.height
        guard let context = context(width: width, height: height, like: image) else { return [:] }
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return [:] }
        let bytesPerRow = context.bytesPerRow
        var result: [Axis: Lines] = [:]
        for axis in axes {
            let isVertical = axis == .vertical
            let count = isVertical ? height : width, across = isVertical ? width : height
            let bins = min(Lines.maximumBins, across)
            var sums = [Int32](repeating: 0, count: count * bins)
            let binOf = (0..<across).map { $0 * bins / across }
            var sizes = [Int32](repeating: 0, count: bins)
            binOf.forEach { sizes[$0] += 1 }
            sums.withUnsafeMutableBufferPointer { sums in
                binOf.withUnsafeBufferPointer { binOf in
                    // Row by row either way, which is how the pixels are stored. Green is closest to brightness.
                    for y in 0..<height {
                        var pixel = data + y * bytesPerRow + 1
                        for x in 0..<width {
                            sums[isVertical ? y * bins + binOf[x] : x * bins + binOf[y]] += Int32(pixel.pointee)
                            pixel += 4
                        }
                    }
                }
            }
            result[axis] = Lines(count: count, bins: bins, values: sums.indices.map { UInt8(sums[$0] / sizes[$0 % bins]) })
        }
        return result
    }

    /// Copies part of a capture, so the rest of it can be released.
    private static func copy(_ image: CGImage, _ range: Range<Int>, _ axis: Axis) -> CGImage? {
        guard !range.isEmpty else { return nil }
        let rect = axis == .vertical
            ? CGRect(x: 0, y: range.lowerBound, width: image.width, height: range.count)
            : CGRect(x: range.lowerBound, y: 0, width: range.count, height: image.height)
        guard let part = image.cropping(to: rect),
              let context = context(width: part.width, height: part.height, like: image)
        else { return nil }
        context.setBlendMode(.copy)
        context.draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
        return context.makeImage()
    }

    private static func context(width: Int, height: Int, like image: CGImage) -> CGContext? {
        AnnotationRenderer.makeContext(width: width, height: height, like: image)
    }
}
