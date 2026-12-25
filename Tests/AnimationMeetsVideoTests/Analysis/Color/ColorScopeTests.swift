import CoreGraphics
import CoreVideo
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The Color Designer's scopes, on pictures whose colors are known.
@Suite struct ColorScopeTests {
    private func sample(_ color: (Int, Int) -> SIMD3<Float>, width: Int = 32, height: Int = 18) -> ColorSample {
        ColorSample(width: width, height: height, colors: (0..<(width * height)).map { index in
            let color = color(index % width, index / width)
            return SIMD4(color.x, color.y, color.z, 1)
        })
    }

    /// Where a trace has anything, with how much.
    private func marks(_ trace: ScopeTrace) -> [(x: Int, y: Int, alpha: UInt8)] {
        (0..<(trace.width * trace.height)).compactMap { index in
            let alpha = trace.pixels[index * 4 + 3]
            return alpha > 0 ? (index % trace.width, index / trace.width, alpha) : nil
        }
    }

    @Test func aWaveformHasEachColumnAtItsBrightness() {
        // Black on the left, white on the right.
        let trace = ScopeTrace(sample { x, _ in SIMD3(repeating: x < 16 ? 0 : 1) }, on: .waveform, in: .rec709)
        let marks = self.marks(trace)
        #expect(marks.count == 32)
        #expect(marks.allSatisfy { $0.y == ($0.x < 16 ? ScopeTrace.levels - 1 : 0) })
    }

    @Test func aParadeSetsTheChannelsSideBySide() {
        let trace = ScopeTrace(sample { _, _ in SIMD3(1, 0.5, 0) }, on: .parade, in: .rec709)
        for mark in marks(trace) {
            let level = [0, 64, 127][mark.x / 32]
            #expect(abs(mark.y - level) <= 1, "column \(mark.x) at \(mark.y)")
        }
    }

    @Test func grayIsInTheMiddleOfTheVectorscopeAndRedWhereItIsMarked() {
        let middle = ScopeTrace.vectorSize / 2
        let gray = marks(ScopeTrace(sample { _, _ in SIMD3(repeating: 0.4) }, on: .vectorscope, in: .rec709))
        #expect(gray.count == 1 && gray.allSatisfy { abs($0.x - middle) <= 1 && abs($0.y - middle) <= 1 })
        let red = marks(ScopeTrace(sample { _, _ in SIMD3(0.75, 0, 0) }, on: .vectorscope, in: .rec709))
        let place = ScopeTrace.place(ColorDifference(.rec709).chroma(0.75, 0, 0))
        #expect(place.x < 0.5 && place.y < 0.2)
        #expect(red.allSatisfy { abs(CGFloat($0.x) - place.x * CGFloat(ScopeTrace.vectorSize)) <= 1 && abs(CGFloat($0.y) - place.y * CGFloat(ScopeTrace.vectorSize)) <= 1 })
        #expect(red.count == 1)
    }

    @Test func aHistogramCountsEachChannel() {
        let trace = ScopeTrace(sample { x, _ in SIMD3(x < 24 ? 0.25 : 0.75, 0.5, 0.5) }, on: .histogram, in: .rec709)
        #expect(trace.bins.count == 3 && trace.image == nil)
        #expect(trace.bins[1][64] == 1)
        #expect(trace.bins[0][32] > trace.bins[0][95] && trace.bins[0][95] > 0)
    }

    @Test func theSummarySaysHowFarItGoesAndWhichWayItLeans() throws {
        let gray = try #require(ColorSummary(sample { x, _ in SIMD3(repeating: Float(x) / 31) }, in: .rec709))
        #expect(gray.darkest < 0.05 && gray.brightest > 0.95 && gray.cast == nil)
        #expect(try #require(ColorSummary(sample { _, _ in SIMD3(0.3, 0.3, 0.6) }, in: .rec709)).cast == "blue")
        #expect(ColorSummary(ColorSample(width: 1, height: 1, colors: [.zero]), in: .rec709) == nil)
    }

    /// A viewer's frame is read the right way up, its colors as they are.
    @Test func aFrameIsReadUprightAndUnchanged() throws {
        var harness = CompositorHarness(size: CGSize(width: 32, height: 16))
        try harness.addPicture(track: 1) { x, y in SIMD4(y < 0.5 ? 0.8 : 0.2, x < 0.5 ? 0.1 : 0.6, 0.3, 1) }
        let buffer = try #require(harness.pictures[1])
        let read = ColorSample(buffer, width: 8)
        #expect(read.width == 8 && read.height == 4)
        func near(_ color: SIMD4<Float>?, _ r: Float, _ g: Float) -> Bool {
            guard let color else { return false }
            return abs(color.x - r) < 0.01 && abs(color.y - g) < 0.01 && abs(color.z - 0.3) < 0.01
        }
        #expect(near(read.colors[0], 0.8, 0.1) && near(read.colors[7], 0.8, 0.6))
        #expect(near(read.colors[24], 0.2, 0.1) && near(read.colors[31], 0.2, 0.6))
        #expect(near(ColorSample.color(at: CGPoint(x: 0.9, y: 0.1), of: buffer), 0.8, 0.6))
        #expect(near(ColorSample.color(at: CGPoint(x: 0.1, y: 0.95), of: buffer), 0.2, 0.1))
        #expect(ColorSample.color(at: CGPoint(x: 1.2, y: 0.5), of: buffer) == nil)
    }

    @Test func aPickAveragesTheColorAroundIt() throws {
        // Blue, green, red, alpha: orange but for a clear corner.
        let pixels = (0..<(20 * 10)).flatMap { index -> [UInt8] in index % 20 < 5 ? [0, 0, 0, 0] : [51, 102, 204, 255] }
        let picture = SubjectPicture(width: 20, height: 10, pixels: pixels)
        let color = try #require(picture.color(at: CGPoint(x: 0.6, y: 0.5)))
        #expect(abs(color.x - 0.8) < 0.01 && abs(color.y - 0.4) < 0.01 && abs(color.z - 0.2) < 0.01)
        #expect(picture.color(at: CGPoint(x: 0.05, y: 0.5)) == nil)
        #expect(picture.color(at: CGPoint(x: -0.1, y: 0.5)) == nil)
    }
}
