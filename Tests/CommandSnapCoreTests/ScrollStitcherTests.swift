import CoreGraphics
import Foundation
import Testing
@testable import CommandSnapCore

/// Something that looks like a page: lines of “text” of different lengths, with blank space between them.
private struct Page {
    let width: Int, height: Int
    var pixels: [UInt8]

    init(width: Int, height: Int, seed: UInt64 = 7, blank: Range<Int>? = nil) {
        self.width = width
        self.height = height
        pixels = [UInt8](repeating: 250, count: width * height)
        var state = seed
        func random(_ limit: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33) % limit
        }
        for top in stride(from: 6, to: height - 10, by: 16) where blank?.contains(top) != true {
            var x = 10
            let end = width / 3 + random(width / 2)
            while x < end {
                let word = 6 + random(24), shade = UInt8(20 + random(90))
                for y in top..<(top + 8) { for column in x..<min(x + word, width - 6) where (column + y) % 3 != 0 { pixels[y * width + column] = shade } }
                x += word + 5
            }
        }
    }

    func at(_ x: Int, _ y: Int) -> UInt8 { pixels[y * width + x] }
}

private func image(_ width: Int, _ height: Int, _ shade: (Int, Int) -> UInt8) throws -> CGImage {
    var bytes = [UInt8](repeating: 255, count: width * height * 4)
    for y in 0..<height { for x in 0..<width {
        let value = shade(x, y), i = (y * width + x) * 4
        bytes[i] = value; bytes[i + 1] = value; bytes[i + 2] = value
    } }
    let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
    return try #require(CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
    ))
}

private func shades(_ image: CGImage) throws -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    try bytes.withUnsafeMutableBytes {
        try #require(CGContext(
            data: $0.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )).draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return stride(from: 1, to: bytes.count, by: 4).map { bytes[$0] }
}

private let page = Page(width: 160, height: 900)
private let view = 200

/// The visible part of the page at each position.
private func frame(_ offset: Int, of page: Page = page) throws -> CGImage {
    try image(page.width, view) { page.at($0, $1 + offset) }
}

@Test func scrollingRebuildsThePageExactly() throws {
    var stitcher = ScrollStitcher()
    for offset in [0, 0, 13, 40, 40, 120, 121, 230, 390, 520, 640, 700, 700] {
        #expect(stitcher.add(try frame(offset)) != .lost, "lost at \(offset)")
    }
    let result = try #require(stitcher.makeImage())
    #expect(result.width == 160 && result.height == 900)
    #expect(stitcher.currentSize == CGSize(width: 160, height: 900))
    #expect(try shades(result) == page.pixels)
}

@Test func scrollingBackDoesNotRepeatContent() throws {
    var stitcher = ScrollStitcher()
    for offset in [0, 90, 180, 60, 0, 100, 250, 300, 210] { #expect(stitcher.add(try frame(offset)) != .lost) }
    let result = try #require(stitcher.makeImage())
    #expect(try shades(result) == Array(page.pixels[..<(500 * 160)]))
}

@Test func fixedHeaderAndFooterAppearOnce() throws {
    let bars = Page(width: 160, height: 60, seed: 99)
    func screen(_ offset: Int) throws -> CGImage {
        try image(160, view) { x, y in
            if y < 30 { return bars.at(x, y) / 2 }
            if y >= 180 { return bars.at(x, y - 150) / 2 }
            return page.at(x, y - 30 + offset)
        }
    }
    var stitcher = ScrollStitcher()
    for offset in [0, 50, 130, 200, 310, 400] { #expect(stitcher.add(try screen(offset)) == (offset == 0 ? .still : .moved)) }
    let result = try #require(stitcher.makeImage())
    #expect(result.height == 600)
    var expected: [UInt8] = []
    for y in 0..<600 {
        for x in 0..<160 {
            if y < 30 {
                expected.append(bars.at(x, y) / 2)
            } else if y >= 580 {
                expected.append(bars.at(x, y - 550) / 2)
            } else {
                expected.append(page.at(x, y - 30))
            }
        }
    }
    #expect(try shades(result) == expected)
}

/// Something faint over the edge of the area must not show up at the joints.
@Test func edgesAreNotUsedAtTheJoints() throws {
    var stitcher = ScrollStitcher()
    for offset in stride(from: 0, through: 700, by: 50) {
        _ = stitcher.add(try image(160, view) { x, y in
            let value = page.at(x, y + offset)
            let faded = (Int(value) * 3 + 110) / 4
            return y >= view - 2 ? UInt8(faded) : value
        })
    }
    let result = try shades(try #require(stitcher.makeImage()))
    #expect(result.count == page.pixels.count)
    // Only the end of the last capture has nothing to replace it.
    #expect(result.dropLast(2 * 160) == page.pixels.dropLast(2 * 160))
}

@Test func goingTooFastIsReportedAndRecovered() throws {
    var stitcher = ScrollStitcher()
    _ = stitcher.add(try frame(0))
    #expect(stitcher.add(try frame(60)) == .moved)
    #expect(stitcher.add(try frame(500)) == .lost)
    #expect(stitcher.add(try frame(150)) == .moved)
    #expect(stitcher.add(try frame(280)) == .moved)
    #expect(try shades(try #require(stitcher.makeImage())) == Array(page.pixels[..<(480 * 160)]))
}

/// A wrong match is worse than none: whatever the jump, the result is right or it is reported.
@Test func jumpsAreNeverPlacedWrong() throws {
    for jump in stride(from: 5, through: 690, by: 23) {
        var stitcher = ScrollStitcher()
        _ = stitcher.add(try frame(0))
        if stitcher.add(try frame(jump)) == .moved {
            #expect(stitcher.currentSize.height == CGFloat(view + jump), "jump of \(jump)")
        } else {
            #expect(jump > 150, "jump of \(jump) should have matched")
        }
    }
}

/// Rows that are all alike except for a few digits, like a table or a list of orders.
@Test(arguments: [false, true]) func similarRowsAreNotConfused(highlightsRowUnderPointer: Bool) throws {
    let numbers = Page(width: 160, height: 900, seed: 21)
    func shade(_ x: Int, _ y: Int) -> UInt8 {
        let row = y % 18
        if row == 17 { return 215 }
        guard (5..<13).contains(row) else { return 250 }
        // The same words in every row, and a narrow column that changes.
        if (10..<30).contains(x) { return numbers.at(x, y / 18 * 16 + 6 + row - 5) }
        let isWord = (40..<130).contains(x) && x % 23 < 15
        return isWord && (x + row) % 3 != 0 ? 60 : 250
    }
    func screen(_ offset: Int) throws -> CGImage {
        try image(160, view) { x, y in
            let value: UInt8 = shade(x, y + offset)
            let isUnderPointer = (y + offset) / 18 == (100 + offset) / 18
            return highlightsRowUnderPointer && isUnderPointer ? value - 14 : value
        }
    }
    for jump in [7, 18, 36, 61, 90, 126, 154, 230, 315, 320, 375, 400] {
        var stitcher = ScrollStitcher()
        _ = stitcher.add(try screen(0))
        if stitcher.add(try screen(jump)) == .moved {
            #expect(stitcher.currentSize.height == CGFloat(view + jump), "jump of \(jump)")
        } else {
            #expect(jump > 130, "jump of \(jump) should have matched")
        }
    }
}

@Test func blankStretchesAreKept() throws {
    let sparse = Page(width: 160, height: 900, blank: 300..<420)
    var stitcher = ScrollStitcher()
    for offset in stride(from: 0, through: 700, by: 35) { #expect(stitcher.add(try frame(offset, of: sparse)) != .lost, "lost at \(offset)") }
    #expect(try shades(try #require(stitcher.makeImage())) == sparse.pixels)
}

@Test func animationsAreNotMistakenForScrolling() throws {
    func screen(_ offset: Int, _ tick: Int) throws -> CGImage {
        // A “video” in a corner that changes completely every time.
        try image(160, view) { x, y in
            guard x >= 120, (60..<100).contains(y) else { return page.at(x, y + offset) }
            var noise: Int = x &* 73_856_093
            noise ^= y &* 19_349_663
            noise ^= tick &* 83_492_791
            return UInt8(truncatingIfNeeded: noise >> 7)
        }
    }
    var stitcher = ScrollStitcher()
    for tick in 0..<4 { #expect(stitcher.add(try screen(0, tick)) == .still) }
    #expect(stitcher.makeImage()?.height == view)
    #expect(stitcher.add(try screen(70, 5)) == .moved)
    #expect(stitcher.add(try screen(150, 6)) == .moved)
    #expect(stitcher.makeImage()?.height == view + 150)
}

@Test func fixedSidebarDoesNotHideTheMovement() throws {
    let sidebar = Page(width: 80, height: view, seed: 5)
    func screen(_ offset: Int) throws -> CGImage {
        try image(240, view) { x, y in x < 80 ? sidebar.at(x, y) : page.at(x - 80, y + offset) }
    }
    var stitcher = ScrollStitcher()
    for offset in [0, 30, 100, 220, 300] { #expect(stitcher.add(try screen(offset)) != .lost) }
    #expect(stitcher.makeImage()?.height == view + 300)
}

@Test func sidewaysScrollingWorksToo() throws {
    let wide = Page(width: 160, height: 900)
    var stitcher = ScrollStitcher()
    for offset in [0, 45, 130, 260, 400] {
        #expect(stitcher.add(try image(view, 160) { x, y in wide.at(y, x + offset) }) != .lost)
    }
    let result = try #require(stitcher.makeImage())
    #expect(result.width == 600 && result.height == 160)
    let expected = (0..<160).flatMap { y in (0..<600).map { wide.at(y, $0) } }
    #expect(try shades(result) == expected)
}

@Test func stitchingStopsAtTheLargestSize() throws {
    var stitcher = ScrollStitcher(maximumPixels: 160 * 400)
    _ = stitcher.add(try frame(0))
    #expect(stitcher.add(try frame(100)) == .moved)
    #expect(stitcher.add(try frame(220)) == .full)
    #expect(stitcher.makeImage()?.height == 420)
}
