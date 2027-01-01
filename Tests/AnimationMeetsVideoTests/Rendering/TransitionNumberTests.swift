import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The numbers set on transitions (`TransitionNumber`), as they are kept
/// and as they draw.
@Suite struct TransitionNumberTests {
    private static let kinds = TransitionKind.allCases.filter { !$0.numbers.isEmpty }
    private let samples = TransitionSamples.pair()

    private static func options(_ kind: TransitionKind, _ numbers: [TransitionNumber: Double] = [:]) -> TransitionOptions {
        var options = kind.defaultOptions
        for (number, value) in numbers { options.set(number, to: value, on: kind) }
        return options
    }

    private func pixels(_ kind: TransitionKind, _ options: TransitionOptions, _ progress: Double, at edge: TransitionEdge = .leading) -> [UInt8] {
        TransitionPreview.picture(kind, options, at: edge, progress: progress, of: samples).pixels
    }

    /// How far apart two pictures are on average, of 255.
    private func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 255 }
        return zip(a, b).reduce(0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(a.count)
    }

    // MARK: Kept

    @Test func aDefaultIsWithinItsRangeAndIsNotKept() {
        for kind in Self.kinds {
            for number in kind.numbers {
                let standard = kind.standard(number)
                #expect(number.clamped(standard) == standard, "\(kind) \(number)")
                var options = Self.options(kind, [number: number.range.upperBound])
                options.set(number, to: standard, on: kind)
                #expect(options == kind.defaultOptions, "\(kind) \(number)")
            }
        }
    }

    @Test func aNumberIsHeldToItsRange() {
        #expect(TransitionNumber.noise.clamped(3) == 1)
        #expect(TransitionNumber.seed.clamped(12.6) == 13)
        #expect(TransitionNumber.noise.clamped(.nan) == nil)
        let zero = TransitionNumber.tilt.clamped(-0.0)
        #expect(zero?.sign == .plus)
    }

    /// Renders are kept by the key, so each number has to be in it.
    @Test func everyNumberTellsRendersApart() {
        for kind in Self.kinds {
            let plain = TransitionFrame.optionsKey(kind.defaultOptions)
            #expect(!plain.contains("="))
            let keys = kind.numbers.map { TransitionFrame.optionsKey(Self.options(kind, [$0: $0.other(than: kind.standard($0))])) }
            #expect(Set(keys + [plain]).count == keys.count + 1, "\(kind)")
        }
    }

    @Test func anotherKindKeepsTheNumbersBothHave() {
        let spin = ClipTransition(kind: .spin, duration: CMTime(value: 1, timescale: 1), options: Self.options(.spin, [.overshoot: 0.4, .turns: 2]))
        let zoom = TransitionKind.zoom.options(replacing: spin)
        #expect(zoom.numbers == [.overshoot: 0.4, .turns: 2])
        #expect(TransitionKind.pixelate.options(replacing: spin).numbers.isEmpty)
    }

    // MARK: Drawn

    /// Whatever is set, a transition starts on the picture before and ends
    /// on the one after, on a way in and a way out.
    @Test(arguments: kinds) func itStillGoesFromOnePictureToTheOther(kind: TransitionKind) {
        let before = pixels(.crossDissolve, TransitionOptions(), 0), after = pixels(.crossDissolve, TransitionOptions(), 1)
        for number in kind.numbers {
            for value in [number.range.lowerBound, number.range.upperBound] {
                let options = Self.options(kind, [number: value])
                for edge in [TransitionEdge.leading, .trailing] {
                    #expect(difference(pixels(kind, options, 0, at: edge), before) < 0.5, "\(kind) \(number) \(value) \(edge) at its start")
                    #expect(difference(pixels(kind, options, 1, at: edge), after) < 0.5, "\(kind) \(number) \(value) \(edge) at its end")
                }
            }
        }
    }

    /// Each number does something, somewhere along the way.
    @Test(arguments: kinds) func everyNumberChangesThePicture(kind: TransitionKind) {
        // What the numbers work on, where the defaults leave it out.
        var base = Self.options(kind, kind == .glitch ? [.colorSplit: 1] : [:])
        // A circle looks the same however it is turned.
        base.shape = .star
        // Only a gradient across the frame has an angle. Where footage
        // starts needs a video read (`MatteMapsTests`).
        if kind == .speedLines { (base.fill, base.gradientRun) = (.gradient, .across) }
        for number in kind.numbers where number != .footageStart {
            var changed = base
            changed.set(number, to: number.other(than: base.value(number, on: kind)), on: kind)
            let most = stride(from: 0.1, to: 0.95, by: 0.08).map { difference(pixels(kind, base, $0), pixels(kind, changed, $0)) }.max() ?? 0
            #expect(most > 0.02, "\(kind) \(number)")
        }
    }

    @Test func aZoomGrowsFromItsCenter() {
        var options = Self.options(.zoom, [.fade: 0])
        options.center = CGPoint(x: 0.2, y: 0.25)
        let picture = TransitionPreview.picture(.zoom, options, at: .leading, progress: 0.3, of: samples)
        let before = pixels(.crossDissolve, TransitionOptions(), 0)
        func changed(_ x: Double, _ y: Double) -> Bool {
            let at = (Int(y * Double(picture.height)) * picture.width + Int(x * Double(picture.width))) * 4
            return (0..<3).contains { abs(Int(picture.pixels[at + $0]) - Int(before[at + $0])) > 40 }
        }
        #expect(changed(0.2, 0.25))
        #expect(changed(0.4, 0.4))
        #expect(!changed(0.8, 0.8))
        #expect(!changed(0.5, 0.5))
    }

    /// A zoom is drawn on the clip alone, or from both pictures once it
    /// blurs or moves the other: the clip is in the same place either way.
    @Test func aZoomDrawnFromBothPicturesIsWhereItWas() {
        for edge in [TransitionEdge.leading, .trailing] {
            for turns in [0, 0.3, -1.5] {
                var options = Self.options(.zoom, [.turns: turns, .overshoot: 0.5, .startSize: 0.2])
                options.center = CGPoint(x: 0.3, y: 0.7)
                var both = options
                both.set(.beforeZoom, to: 0.0001, on: .zoom)
                #expect(!TransitionKind.zoom.drawsTwoPictures(with: options))
                #expect(TransitionKind.zoom.drawsTwoPictures(with: both))
                #expect(difference(pixels(.zoom, options, 0.6, at: edge), pixels(.zoom, both, 0.6, at: edge)) < 2, "\(edge) \(turns)")
            }
        }
    }

    @Test func aSeedGivesTheSamePatternEachTime() {
        for kind in Self.kinds where kind.numbers.contains(.seed) {
            let one = Self.options(kind, [.seed: 41]), other = Self.options(kind, [.seed: 42])
            #expect(pixels(kind, one, 0.4) == pixels(kind, one, 0.4), "\(kind)")
            #expect(difference(pixels(kind, one, 0.4), pixels(kind, other, 0.4)) > 0.1, "\(kind)")
        }
    }
}

private extension TransitionNumber {
    /// A value well away from `value`; a whole turn away is no other angle.
    func other(than value: Double) -> Double {
        if unit == .degrees { return value + 45 }
        return value == range.upperBound ? range.lowerBound : range.upperBound
    }
}
