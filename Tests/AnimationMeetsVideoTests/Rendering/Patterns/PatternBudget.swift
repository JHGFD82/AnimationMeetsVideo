import CoreGraphics
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// How long a frame of a pattern takes, against the budget
/// docs/pattern-designer.md sets on an M4 Pro: one cut layer and one
/// overhanging layer of paths, 1,000 instances of 200 points, in 8 ms at
/// 1080p and 12 ms at 4K. Run alone, in a release build:
///
///     PATTERN_BUDGET=1 swift test -c release -Xswiftc -enable-testing \
///         --filter PatternBudget
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["PATTERN_BUDGET"] != nil)) struct PatternBudget {
    /// A ring of `count` points with a wavy edge.
    private func wavy(_ size: CGSize, _ count: Int) -> [CGPoint] {
        (0..<count).map { index in
            let angle = Double(index) / Double(count) * 2 * .pi, out = 1 + 0.08 * sin(9 * angle)
            return CGPoint(x: size.width / 2 * out * cos(angle), y: size.height / 2 * out * sin(angle))
        }
    }

    /// The middle of the times of 15 frames, scrolling, in milliseconds.
    private func milliseconds(_ fixture: PatternFixture) throws -> Double {
        var fixture = fixture
        let first = fixture.pattern.offset
        let times = try fixture.drawingTimes(18) { fixture, frame in
            fixture.pattern.offset = first.concatenating(CGAffineTransform(translationX: Double(frame) * 1.37, y: Double(frame) * 0.71))
        }.map { $0 * 1000 }
        return times.dropFirst(3).sorted()[7]
    }

    private func fixture(_ size: CGSize, instances: Double, points: Int, footage: Bool = false) throws -> PatternFixture {
        let area = size.width * size.height / instances
        let width = (area * 1.5).squareRoot(), height = width / 1.2
        var fixture = PatternFixture(.hexagon, PatternCell(width: width, height: height), size: size)
        fixture.addShape([PatternFixture.path(wavy(CGSize(width: width, height: height * 0.8), points))], cut: false)
        if footage {
            try fixture.addFootage(CGSize(width: 1920, height: 1080), over: fixture.geometry.cellBox, cut: true) { x, y in SIMD4(Float(x), Float(y), 0.5, 1) }
        } else {
            fixture.addShape([PatternFixture.path(wavy(CGSize(width: width * 1.6, height: height * 1.6), points), [0.1, 0.6, 0.9, 1])], cut: true)
        }
        fixture.pattern.offset = CGAffineTransform(rotationAngle: 0.13)
        return fixture
    }

    @Test(arguments: [(CGSize(width: 1920, height: 1080), 8.0), (CGSize(width: 3840, height: 2160), 12.0)])
    func aThousandInstancesKeepToTheBudget(size: CGSize, budget: Double) throws {
        let time = try milliseconds(try fixture(size, instances: 1000, points: 200))
        print("PATTERN \(Int(size.height))p, 1,000 of 200 points, cut and overhanging: \(time) ms of \(budget)")
        #expect(time <= budget)
    }

    @Test func otherTimes() throws {
        for size in [CGSize(width: 1920, height: 1080), CGSize(width: 3840, height: 2160)] {
            for instances in [100.0, 1000, 10_000] {
                for footage in [false, true] {
                    let time = try milliseconds(try fixture(size, instances: instances, points: 200, footage: footage))
                    print("PATTERN \(Int(size.height))p, \(Int(instances)) instances, \(footage ? "cut footage" : "cut paths"): \(time) ms")
                }
            }
        }
    }

    /// With colorings, or a ripple of color, the paths have a color pass as
    /// well.
    @Test func withColorings() throws {
        for size in [CGSize(width: 1920, height: 1080), CGSize(width: 3840, height: 2160)] {
            for footage in [false, true] {
                var fixture = try fixture(size, instances: 1000, points: 200, footage: footage)
                fixture.pattern.colorings = PatternColoringTests.changes
                print("PATTERN \(Int(size.height))p, 1000 instances, three colorings, \(footage ? "cut footage" : "cut paths"): \(try milliseconds(fixture)) ms")
                fixture.pattern.colorings = [.none]
                var ripple = PatternRipple()
                ripple.change.color = PatternColoringTests.changes[1]
                fixture.pattern.ripples = [ripple]
                print("PATTERN \(Int(size.height))p, 1000 instances, rippling color, \(footage ? "cut footage" : "cut paths"): \(try milliseconds(fixture)) ms")
                fixture.pattern.ripples[0].change.opacity = 0
                print("PATTERN \(Int(size.height))p, 1000 instances, rippling color and Opacity, \(footage ? "cut footage" : "cut paths"): \(try milliseconds(fixture)) ms")
                fixture.pattern.ripples = [PatternRipple()]
                fixture.pattern.ripples[0].change.scale = 1.5
                print("PATTERN \(Int(size.height))p, 1000 instances, swelling, \(footage ? "cut footage" : "cut paths"): \(try milliseconds(fixture)) ms")
                fixture.pattern.ripples[0].change.turn = 60
                fixture.pattern.ripples[0].change.color = PatternColoringTests.changes[1]
                print("PATTERN \(Int(size.height))p, 1000 instances, swelling, turning and coloring, \(footage ? "cut footage" : "cut paths"): \(try milliseconds(fixture)) ms")
            }
        }
    }
}
