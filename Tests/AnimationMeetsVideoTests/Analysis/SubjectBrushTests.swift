import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The Subject Mask brush (docs/subject-mask.md, "The brush"): what a
/// stroke covers, what it settles, its size and when [ and ] change it.
struct SubjectBrushTests {
    /// The brush adds to the mask unless ⊖ is picked, and Option turns
    /// whichever is picked the other way while held.
    @MainActor
    @Test func itAddsUnlessToldOtherwiseAndOptionTurnsIt() {
        let state = ViewerCanvasState()
        #expect(state.brushMode == .add)
        #expect(state.brushPaints == .add)
        #expect(state.brushPaints.kind == .brushIn)
        state.isBrushFlipped = true
        #expect(state.brushPaints == .remove)
        #expect(state.brushPaints.kind == .brushOut)
        state.brushMode = .remove
        #expect(state.brushPaints == .add)
        state.isBrushFlipped = false
        #expect(state.brushPaints == .remove)
    }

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

    /// A 540-square frame of flat gray with drawn figures: discs of skin
    /// at `centers`, `radius` across, each in a black outline 2 px thick.
    private func drawing(_ centers: [SIMD2<Double>], radius: Double = 60) -> SubjectPicture {
        let size = 540
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let p = SIMD2(Double(x) + 0.5, Double(y) + 0.5)
                let d = centers.map { (($0 - p) * ($0 - p)).sum().squareRoot() }.min() ?? .infinity
                // Blue, green, red.
                let bgr: (UInt8, UInt8, UInt8) = d < radius - 2 ? (150, 180, 230) : d < radius ? (10, 10, 10) : (190, 190, 190)
                let i = (y * size + x) * 4
                pixels[i] = bgr.0
                pixels[i + 1] = bgr.1
                pixels[i + 2] = bgr.2
                pixels[i + 3] = 255
            }
        }
        return SubjectPicture(width: size, height: size, pixels: pixels)
    }

    private func label(_ kind: SubjectEdit.Kind, _ points: [SIMD2<Double>], radius: Double, on picture: SubjectPicture) -> [UInt8] {
        let stroke = SubjectStroke(points: points.map { $0 / 540 }, radius: radius / 540)
        let edit = SubjectEdit(x: stroke.points[0].x, y: stroke.points[0].y, kind: kind, stroke: stroke)
        return SubjectFixing.labels([edit], picture: picture, lines: InkSnap.lines(of: picture))
    }

    /// Painting in a figure roughly takes it whole, out to and with its
    /// outline, though the stroke stops short of it; what the stroke's
    /// rim reaches across the outline is left to the engine.
    @Test func paintingInTakesTheFigureUpToItsLines() {
        let picture = drawing([SIMD2(270, 270)])
        // Across the disc, its rim over the outline on the right.
        let labels = label(.brushIn, [SIMD2(230, 270), SIMD2(300, 270)], radius: 36, on: picture)
        func at(_ x: Int, _ y: Int) -> UInt8 { labels[y * 540 + x] }
        #expect(at(270, 270) == InkSnap.subject)
        #expect(at(270, 220) == InkSnap.subject, "inside, past the stroke")
        #expect(at(270, 211) == InkSnap.subject, "the outline")
        #expect(at(333, 270) == InkSnap.unknown, "the rim's reach past the outline")
        #expect(at(270, 150) == InkSnap.unknown)
    }

    /// Painting out the background beside a figure leaves the figure,
    /// and its outline, though the stroke's rim went over them; the
    /// background is taken only where covered, as it runs on.
    @Test func paintingOutStopsAtTheFiguresLines() {
        let picture = drawing([SIMD2(270, 270)])
        let labels = label(.brushOut, [SIMD2(360, 200), SIMD2(360, 340)], radius: 40, on: picture)
        func at(_ x: Int, _ y: Int) -> UInt8 { labels[y * 540 + x] }
        #expect(at(360, 270) == InkSnap.background)
        #expect(at(326, 270) == InkSnap.unknown, "the figure under the rim")
        #expect(at(329, 270) == InkSnap.unknown, "its outline")
        #expect(at(360, 120) == InkSnap.unknown, "background past the stroke")
    }

    /// A stroke whose middle crosses two figures takes both, and the
    /// background it crosses between them, but not past the stroke.
    @Test func aStrokeAcrossTwoFiguresTakesBoth() {
        let picture = drawing([SIMD2(170, 270), SIMD2(370, 270)], radius: 70)
        let labels = label(.brushIn, [SIMD2(130, 270), SIMD2(410, 270)], radius: 45, on: picture)
        func at(_ x: Int, _ y: Int) -> UInt8 { labels[y * 540 + x] }
        #expect(at(170, 220) == InkSnap.subject)
        #expect(at(370, 220) == InkSnap.subject)
        #expect(at(270, 270) == InkSnap.subject, "between them")
        #expect(at(270, 330) == InkSnap.unknown, "between them, past the stroke")
    }

    /// A stroke's rules are part of what names its fixes, for the store
    /// and renders, so a change to them makes those again; a click's
    /// name doesn't carry them.
    @Test func strokesNameTheirRules() {
        let id = UUID()
        let click = SubjectFix(assetID: id, frame: 1, x: 0.5, y: 0.5, kind: .remove)
        let stroke = SubjectFix(assetID: id, frame: 1, x: 0.5, y: 0.5, kind: .brushIn, stroke: SubjectStroke(points: [SIMD2(0.5, 0.5)], radius: 0.1))
        #expect(SubjectFix.text([stroke]).hasSuffix("/r\(SubjectFixing.brushRules)"))
        #expect(!SubjectFix.text([click]).contains("/r"))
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
