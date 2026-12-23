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
