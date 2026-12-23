import CoreGraphics

/// Splits large images where there is the least detail, so cuts fall between lines and columns of text.
public enum ImageTiler {
    /// Rectangles in pixels with a top-left origin: top to bottom, then left to right.
    public static func tiles(of image: CGImage, maxWidth: Int, maxHeight: Int) -> [CGRect] {
        guard image.width > maxWidth || image.height > maxHeight, let pixels = Pixels(image) else {
            return [CGRect(x: 0, y: 0, width: image.width, height: image.height)]
        }
        let rows = split(0..<image.height, limit: maxHeight) { pixels.detail(inRow: $0) }
        return rows.flatMap { row in
            split(0..<image.width, limit: maxWidth) { pixels.detail(inColumn: $0, rows: row) }.map { column in
                CGRect(x: column.lowerBound, y: row.lowerBound, width: column.count, height: row.count)
            }
        }
    }

    /// Cuts `range` into parts no longer than `limit`, in the middle of the emptiest stretch of each second half.
    static func split(_ range: Range<Int>, limit: Int, detail: (Int) -> Int) -> [Range<Int>] {
        var parts: [Range<Int>] = []
        var start = range.lowerBound
        while range.upperBound - start > limit {
            let candidates = (start + limit / 2)..<(start + limit)
            let values = candidates.map(detail)
            let lowest = values.min() ?? 0
            var best = 0..<0
            var index = 0
            while index < values.count {
                guard values[index] == lowest else { index += 1; continue }
                let first = index
                while index < values.count, values[index] == lowest { index += 1 }
                if index - first >= best.count { best = first..<index }
            }
            let cut = max(candidates.lowerBound + (best.lowerBound + best.upperBound) / 2, start + 1)
            parts.append(start..<cut)
            start = cut
        }
        parts.append(start..<range.upperBound)
        return parts
    }

    /// Grayscale copy, to measure how much neighboring pixels differ.
    private struct Pixels {
        let width: Int
        let values: [UInt8]

        init?(_ image: CGImage) {
            let width = image.width, height = image.height
            var values = [UInt8](repeating: 0, count: width * height)
            let drawn = values.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
                ) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard drawn else { return nil }
            self.width = width
            self.values = values
        }

        func detail(inRow row: Int) -> Int {
            let start = row * width
            return (start + 1..<start + width).reduce(0) { $0 + difference($1, $1 - 1) }
        }

        func detail(inColumn column: Int, rows: Range<Int>) -> Int {
            rows.dropFirst().reduce(0) { $0 + difference($1 * width + column, ($1 - 1) * width + column) }
        }

        /// Ignores tiny variations, such as gradients and compression noise.
        private func difference(_ a: Int, _ b: Int) -> Int {
            let value = abs(Int(values[a]) - Int(values[b]))
            return value > 8 ? value : 0
        }
    }
}
