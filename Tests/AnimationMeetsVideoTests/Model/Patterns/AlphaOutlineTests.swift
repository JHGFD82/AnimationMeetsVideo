import CoreGraphics
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Outlines found from a picture's alpha.
struct AlphaOutlineTests {
    private func rings(_ width: Int, _ height: Int, _ alpha: (Double, Double) -> Double) -> [[CGPoint]] {
        var pixels = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height { for x in 0..<width { pixels[y * width + x] = UInt8((alpha(Double(x) + 0.5, Double(y) + 0.5) * 255).rounded().clamped(between: 0, and: 255)) } }
        return pixels.withUnsafeBufferPointer { AlphaOutline.rings($0, width: width, height: height) }
    }

    @Test func aSmoothedCircleIsWhereItsEdgeIs() throws {
        let found = rings(120, 100) { x, y in 20.5 - hypot(x - 61.3, y - 40.7) }
        #expect(found.count == 1)
        let ring = try #require(found.first)
        #expect(ring.allSatisfy { abs(hypot(Double($0.x) - 61.3, Double($0.y) - 40.7) - 20) < 0.1 })
        #expect(abs(abs(PatternGeometry.signedArea(ring)) - .pi * 400) < 8 && ring.count < 80)
    }

    /// To the picture's own edge, and round a hole the other way.
    @Test func holesRunTheOtherWay() throws {
        let found = rings(40, 30) { x, y in hypot(x - 20, y - 15) > 8 ? 1 : 0 }
        let areas = found.map(PatternGeometry.signedArea).sorted()
        #expect(found.count == 2)
        let small = try #require(areas.min { abs($0) < abs($1) }), large = try #require(areas.max { abs($0) < abs($1) })
        #expect(small * large < 0 && abs(abs(large) - 1200) < 25 && abs(abs(small) - .pi * 64) < 8)
    }

    @Test func aSoftEdgeIsCutInItsMiddleAndDustIsLeftOut() throws {
        let soft = try #require(rings(100, 20) { x, _ in (x - 30) / 40 }.first)
        #expect(abs((soft.map(\.x).min() ?? 0) - 50) < 0.3)
        #expect(rings(20, 20) { x, y in Int(x) == 5 && Int(y) == 5 ? 1 : 0 }.isEmpty)
    }
}
