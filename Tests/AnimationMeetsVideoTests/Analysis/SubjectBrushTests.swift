import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The Subject Mask brush (docs/subject-mask.md, "The brush"): what a
/// stroke covers, what it settles, its size and when [ and ] change it.
struct SubjectBrushTests {
    /// A stroke covers what is within its radius of the line through its
    /// points, the ends rounded; a single point is a dab.
    @Test func aStrokeCoversWhatIsWithinItsRadius() {
        let stroke = SubjectStroke(points: [SIMD2(0.25, 0.5), SIMD2(0.75, 0.5)], radius: 0.1)
        let covered = Set(stroke.pixels(width: 100, height: 100))
        func at(_ x: Int, _ y: Int) -> Bool { covered.contains(y * 100 + x) }
        #expect(at(50, 50) && at(50, 58) && !at(50, 62), "beside the line")
        #expect(at(18, 50) && !at(13, 50), "round the first end")
        #expect(at(82, 50) && !at(87, 50), "round the last end")
        let dab = Set(SubjectStroke(points: [SIMD2(0.5, 0.5)], radius: 0.05).pixels(width: 100, height: 100))
        #expect(dab.contains(50 * 100 + 50) && dab.contains(50 * 100 + 53) && !dab.contains(50 * 100 + 57))
        // The radius is of the frame's height, so a wide frame's dab is round.
        let wide = Set(SubjectStroke(points: [SIMD2(0.5, 0.5)], radius: 0.1).pixels(width: 200, height: 100))
        #expect(wide.contains(50 * 200 + 108) && !wide.contains(50 * 200 + 112))
    }

    /// Brushing out settles what it covers as the background, brushing in
    /// as the subject, the later winning where they meet; the rest is left
    /// to the engine.
    @Test func aStrokeSettlesWhatItCovers() {
        let picture = SubjectPicture(width: 100, height: 100, pixels: [UInt8](repeating: 128, count: 100 * 100 * 4))
        let out = SubjectEdit(x: 0.2, y: 0.5, kind: .brushOut, stroke: SubjectStroke(points: [SIMD2(0.2, 0.5), SIMD2(0.6, 0.5)], radius: 0.05))
        let back = SubjectEdit(x: 0.6, y: 0.5, kind: .brushIn, stroke: SubjectStroke(points: [SIMD2(0.6, 0.5)], radius: 0.05))
        let labels = SubjectFixing.labels([out, back], picture: picture, lines: InkSnap.lines(of: picture))
        #expect(labels[50 * 100 + 30] == InkSnap.background)
        #expect(labels[50 * 100 + 60] == InkSnap.subject)
        #expect(labels[10 * 100 + 10] == InkSnap.unknown)
    }

    /// ] makes the brush a quarter larger, and at least a pixel; [ undoes
    /// it; both stop at the ends of its sizes.
    @Test func theSizeKeysStepThroughSizes() {
        #expect(SubjectBrush.larger(than: 40) == 50)
        #expect(SubjectBrush.smaller(than: 50) == 40)
        #expect(SubjectBrush.larger(than: 2) == 3)
        #expect(SubjectBrush.smaller(than: 3) == 2)
        #expect(SubjectBrush.smaller(than: 2) == 2)
        #expect(SubjectBrush.larger(than: 400) == 400)
        #expect(SubjectBrush.held(.nan) == SubjectBrush.defaultSize)
    }

    /// [ and ] are the brush's only with the brush picked and the viewer
    /// the active panel; with the timeline active they work the loop.
    @Test func theBrushTakesTheSizeKeysOnlyInTheActiveViewer() {
        #expect(SubjectBrushOverlay.takesSizeKeys(tool: .brush, activePanel: .viewer))
        #expect(!SubjectBrushOverlay.takesSizeKeys(tool: .brush, activePanel: .timeline))
        #expect(!SubjectBrushOverlay.takesSizeKeys(tool: .brush, activePanel: .sidePanel))
        #expect(!SubjectBrushOverlay.takesSizeKeys(tool: .arrow, activePanel: .viewer))
        #expect(!SubjectBrushOverlay.takesSizeKeys(tool: .pen, activePanel: .viewer))
        // A viewer in a window of its own, with no panels.
        #expect(SubjectBrushOverlay.takesSizeKeys(tool: .brush, activePanel: nil))
    }

    /// A stroke is named in the fixes' text by a digest of its points, so a
    /// changed stroke makes its scene again and a long one keeps it short.
    @Test func aStrokeIsNamedByItsPoints() {
        let asset = UUID()
        func fix(_ points: [SIMD2<Double>]) -> SubjectFix {
            SubjectFix(assetID: asset, frame: 3, x: points[0].x, y: points[0].y, kind: .brushOut, stroke: SubjectStroke(points: points, radius: 0.02))
        }
        let one = fix([SIMD2(0.1, 0.2), SIMD2(0.3, 0.4)]), other = fix([SIMD2(0.1, 0.2), SIMD2(0.3, 0.5)])
        #expect(SubjectFix.text([one]) == SubjectFix.text([fix([SIMD2(0.1, 0.2), SIMD2(0.3, 0.4)])]))
        #expect(SubjectFix.text([one]) != SubjectFix.text([other]))
        let long = fix((0..<500).map { SIMD2(Double($0) / 500, 0.5) })
        #expect(SubjectFix.text([long]).count < 60)
    }
}
