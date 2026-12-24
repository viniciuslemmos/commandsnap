import CoreGraphics
import Testing
@testable import CommandSnapCore

@Test func fittingShrinksButNeverEnlarges() {
    let limit = CGSize(width: 600, height: 400)
    #expect(Geometry.fit(CGSize(width: 300, height: 100), within: limit) == CGSize(width: 300, height: 100))
    #expect(Geometry.fit(CGSize(width: 1200, height: 400), within: limit) == CGSize(width: 600, height: 200))
    #expect(Geometry.fit(CGSize(width: 400, height: 1600), within: limit) == CGSize(width: 100, height: 400))
}

@Test func resizingKeepsThePointInPlace() {
    let rect = CGRect(x: 100, y: 200, width: 400, height: 200)
    #expect(Geometry.resize(rect, to: CGSize(width: 800, height: 400), around: CGPoint(x: 100, y: 200)) == CGRect(x: 100, y: 200, width: 800, height: 400))
    #expect(Geometry.resize(rect, to: CGSize(width: 200, height: 100), around: CGPoint(x: 300, y: 300)) == CGRect(x: 200, y: 250, width: 200, height: 100))
}

@Test func columnAvoidsObstaclesAndShrinksToFit() {
    func column(_ height: CGFloat, avoiding obstacles: [CGRect] = []) -> CGRect {
        Geometry.column(
            CGSize(width: 100, height: height), in: CGRect(x: 0, y: 0, width: 400, height: 220),
            margin: 10, spacing: 5, avoiding: obstacles
        )
    }
    #expect(column(50) == CGRect(x: 10, y: 10, width: 100, height: 50))
    #expect(column(900) == CGRect(x: 10, y: 10, width: 100, height: 200))
    let bottom = CGRect(x: 20, y: 10, width: 100, height: 40)
    #expect(column(50, avoiding: [bottom]) == CGRect(x: 10, y: 55, width: 100, height: 50))
    #expect(column(900, avoiding: [bottom]) == CGRect(x: 10, y: 55, width: 100, height: 155))
    #expect(column(50, avoiding: [CGRect(x: 20, y: 100, width: 100, height: 40)]).minY == 10)
    #expect(column(50, avoiding: [CGRect(x: 300, y: 10, width: 100, height: 50)]).minY == 10)
    // Too little room left in the first column.
    #expect(column(900, avoiding: [CGRect(x: 0, y: 70, width: 100, height: 80)]).minX == 115)
    // Never disappears, even with no room anywhere.
    #expect(column(900, avoiding: [CGRect(x: 0, y: 0, width: 400, height: 220)]).height == 200)
}

@Test func movingKeepsTheDistanceFromTheNearestEdges() {
    let old = CGRect(x: 0, y: 0, width: 1000, height: 800), new = CGRect(x: 1000, y: 100, width: 600, height: 400)
    let size = CGSize(width: 100, height: 50)
    func move(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        Geometry.move(CGRect(origin: CGPoint(x: x, y: y), size: size), from: old, to: new).origin
    }
    #expect(move(20, 30) == CGPoint(x: 1020, y: 130))
    #expect(move(880, 740) == CGPoint(x: 1480, y: 440))
    // Too far from the edge for the smaller area: stays inside it.
    #expect(new.contains(CGRect(origin: move(449, 374), size: size)))
}
