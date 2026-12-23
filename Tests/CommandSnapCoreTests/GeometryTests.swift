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

@Test func stackingAvoidsObstaclesAndStartsNewColumns() {
    func stack(_ count: Int, avoiding obstacles: [CGRect] = []) -> [CGPoint] {
        Geometry.stack(
            count, size: CGSize(width: 100, height: 50), in: CGRect(x: 0, y: 0, width: 400, height: 200),
            margin: 10, spacing: 5, avoiding: obstacles
        )
    }
    #expect(stack(2) == [CGPoint(x: 10, y: 10), CGPoint(x: 10, y: 65)])
    #expect(stack(4).last == CGPoint(x: 115, y: 10))
    // The obstacle covers the first place, so the stack starts above it.
    #expect(stack(1, avoiding: [CGRect(x: 20, y: 20, width: 100, height: 50)]) == [CGPoint(x: 10, y: 75)])
    #expect(stack(1, avoiding: [CGRect(x: 300, y: 10, width: 100, height: 50)]) == [CGPoint(x: 10, y: 10)])
    // Never gets stuck, even with no room left.
    #expect(stack(20, avoiding: [CGRect(x: 0, y: 0, width: 400, height: 200)]).count == 20)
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
