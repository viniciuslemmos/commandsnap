import CoreGraphics
import Testing
@testable import CommandSnapCore

private let bounds = CGRect(x: -1000, y: 0, width: 1000, height: 800)
private let start = CGRect(x: -800, y: 200, width: 400, height: 200)

@Test func freeSelectionFollowsThePointer() {
    let corner = Geometry.resize(start, handle: .init(x: 1, y: 1), to: CGPoint(x: -300, y: 500), ratio: nil, in: bounds)
    #expect(corner == CGRect(x: -800, y: 200, width: 500, height: 300))
    let side = Geometry.resize(start, handle: .init(x: -1, y: 0), to: CGPoint(x: -900, y: 700), ratio: nil, in: bounds)
    #expect(side == CGRect(x: -900, y: 200, width: 500, height: 200))
    // Past the opposite side, it flips instead of breaking.
    let flipped = Geometry.resize(start, handle: .init(x: 1, y: 0), to: CGPoint(x: -900, y: 0), ratio: nil, in: bounds)
    #expect(flipped == CGRect(x: -900, y: 200, width: 100, height: 200))
}

@Test(arguments: SelectionHandle.all, AspectRatio.allCases.compactMap(\.value))
func lockedSelectionKeepsItsProportionsInsideTheScreen(handle: SelectionHandle, ratio: CGFloat) {
    let rect = Geometry.fit(start, ratio: ratio)
    for point in [CGPoint(x: -990, y: 790), CGPoint(x: -10, y: 5), CGPoint(x: -600, y: 420), CGPoint(x: 500, y: -900)] {
        let result = Geometry.resize(rect, handle: handle, to: point, ratio: ratio, in: bounds)
        #expect(abs(result.width - result.height * ratio) < 0.001)
        #expect(bounds.insetBy(dx: -0.001, dy: -0.001).contains(result))
    }
    let same = Geometry.resize(rect, handle: handle, to: handle.position(in: rect), ratio: ratio, in: bounds)
    #expect(abs(same.minX - rect.minX) < 0.001 && abs(same.maxY - rect.maxY) < 0.001)
}

@Test func typedSizesStayOnTheScreen() {
    #expect(Geometry.resize(start, to: CGSize(width: 200, height: 100), in: bounds) == CGRect(x: -700, y: 250, width: 200, height: 100))
    #expect(Geometry.resize(start, to: CGSize(width: 5000, height: 300), in: bounds) == CGRect(x: -1000, y: 150, width: 1000, height: 300))
    #expect(Geometry.keep(CGRect(x: -100, y: 750, width: 300, height: 100), in: bounds) == CGRect(x: -300, y: 700, width: 300, height: 100))
}

@Test func carriesASelectionToASmallerScreen() {
    let small = CGRect(x: -1000, y: 0, width: 1000, height: 600)
    // Fits: only kept inside.
    let area = Geometry.carry(CGRect(x: -100, y: 100, width: 300, height: 200), heldAt: CGPoint(x: -50, y: 150), into: small)
    #expect(area == CGRect(x: -300, y: 100, width: 300, height: 200))
    // Too large: smaller, with the same proportions.
    let large = Geometry.carry(CGRect(x: -500, y: 0, width: 2000, height: 1000), heldAt: CGPoint(x: -10, y: 300), into: small)
    #expect(large.size == CGSize(width: 1000, height: 500))
    #expect(small.contains(large))
}
