import CoreGraphics
import CoreMedia
import Foundation
import simd
import Testing
@testable import AnimationMeetsVideo

/// Where the art covers the plane, a pattern is opaque at every pixel
/// (docs/pattern-designer.md, "No seams").
@Suite(.serialized) struct PatternSeamTests {
    struct Setting: CustomTestStringConvertible, Sendable {
        var name: String
        var layout: PatternLayout
        var cell: PatternCell
        var testDescription: String { name }

        var fixture: PatternFixture { PatternFixture(layout, cell) }
    }

    static let settings: [Setting] = [
        Setting(name: "Grid", layout: .grid, cell: PatternCell(width: 83.7, height: 51.3)),
        Setting(name: "Brick", layout: .grid, cell: PatternCell(width: 83.7, height: 51.3, stagger: 0.5)),
        Setting(name: "Half Drop", layout: .grid, cell: PatternCell(width: 83.7, height: 51.3, stagger: 0.5, staggerAxis: .columns)),
        Setting(name: "Leaning", layout: .grid, cell: PatternCell(width: 83.7, height: 51.3, stagger: 0.31, lean: 23)),
        Setting(name: "Hexagon", layout: .hexagon, cell: PatternCell(width: 83.7, height: 71.3, point: 0.27)),
    ] + PatternLayout.allCases.filter { $0 != .grid && $0 != .hexagon }.map {
        Setting(name: $0.name, layout: $0, cell: PatternCell(width: 83.7, height: 61.3, stagger: 0.31, lean: 17, point: 0.27, size: 71.7))
    }

    /// Every pixel is opaque, in one flat color if `color` is given.
    private func check(_ fixture: PatternFixture, _ about: String, color: SIMD4<Float>? = nil, quality: Double = 1) throws {
        let drawn = try fixture.draw(quality: quality)
        #expect(drawn.leastAlpha == 1 && drawn.greatestAlpha == 1, "\(about): \(drawn.leastAlpha)...\(drawn.greatestAlpha)")
        guard let color else { return }
        let off = drawn.pixels.reduce(Float(0)) { max($0, simd_reduce_max(simd_abs($1 - color))) }
        #expect(off < 0.0005, "\(about): off by \(off)")
    }

    private func rectangle(around cell: CGRect, by more: Double = 0) -> CGSize {
        CGSize(width: 2 * max(-cell.minX, cell.maxX) + more, height: 2 * max(-cell.minY, cell.maxY) + more)
    }

    /// The plainest case, a Solid the size of its cell or running past it.
    @Test(arguments: settings) func aCutSolidIsWhole(_ setting: Setting) throws {
        for (index, move) in PatternFixture.moves(12, seed: 5).enumerated() {
            for more in [0.0, 30] {
                var fixture = setting.fixture
                fixture.addShape([PatternFixture.solid(rectangle(around: fixture.geometry.cellBox, by: more))], cut: true)
                fixture.pattern.offset = move
                try check(fixture, "\(index) \(more)", color: SIMD4(0.8, 0.4, 0.2, 1))
            }
        }
    }

    /// A shape that ends on the cell's own edges, whole: a puzzle piece
    /// meeting itself.
    @Test(arguments: settings) func artTheShapeOfItsCellMeetsItself(_ setting: Setting) throws {
        for (index, move) in PatternFixture.moves(12, seed: 6).enumerated() {
            for cut in [false, true] {
                var fixture = setting.fixture
                fixture.addShape([PatternFixture.path(fixture.geometry.corners)], cut: cut)
                fixture.pattern.offset = move
                try check(fixture, "\(index) \(cut)", color: SIMD4(0.8, 0.4, 0.2, 1))
            }
        }
    }

    /// A piece drawn by hand whose far sides are its near ones' images: a
    /// Join puts them edge to edge, and no seam shows.
    @Test(arguments: [0.0, 0.31]) func joinedSidesMeet(stagger: Double) throws {
        let cell = PatternCell(width: 83.7, height: 51.3, stagger: stagger), w = 41.85, h = 25.65
        let across = PatternInstance(move: 0, across: 1, down: 0), down = PatternInstance(move: 0, across: 0, down: 1)
        let plane = PatternPlane(geometry: PatternGeometry(.grid, cell), center: CGPoint(x: 160, y: 90))
        let (first, second) = plane.geometry.strides
        // Top left, along the top, top right, down the right, bottom right,
        // along the bottom, bottom left, up the left.
        let top = CGPoint(x: -3, y: -h - 9), left = CGPoint(x: -w + 11, y: 4), corner = CGPoint(x: -w, y: -h)
        var control = EffectControl(kind: .path)
        control.setPath(FreePath(vertices: [corner, top, corner + first, left + first + CGVector(dx: 9, dy: -5), corner + first + second,
                                            top + second + CGVector(dx: -4, dy: 6), corner + second, left].map { FreePath.Vertex($0) }, closed: true), at: .zero)
        control.join([
            PatternMeeting(point: 3, instance: across, source: .own(7)), PatternMeeting(point: 5, instance: down, source: .own(1)),
            PatternMeeting(point: 2, instance: across, source: .own(0)), PatternMeeting(point: 6, instance: down, source: .own(0)),
            PatternMeeting(point: 4, instance: across, source: .own(6)),
        ], count: 8)
        let path = plane.joining(control.freePath(at: .zero), control.joins, toFrame: CGAffineTransform(translationX: 160, y: 90))
        for (index, move) in PatternFixture.moves(12, seed: 8).enumerated() {
            var fixture = PatternFixture(.grid, cell)
            fixture.addShape([PatternFixture.path(path.vertices.map(\.point))], cut: false)
            fixture.pattern.offset = move
            try check(fixture, "\(index)", color: SIMD4(0.8, 0.4, 0.2, 1))
        }
    }

    /// Several paints, whose edges cross the cell's: circles over a
    /// background, a stroke, and a gradient.
    @Test(arguments: settings) func severalPaintsLeaveNoSeam(_ setting: Setting) throws {
        for (index, move) in PatternFixture.moves(8, seed: 7).enumerated() {
            for cut in [false, true] {
                var fixture = setting.fixture
                var ellipse = PatternFixture.ellipse(CGSize(width: 70, height: 66), at: CGPoint(x: 21, y: 9))
                ellipse.controls[ellipse.controls.firstIndex { $0.kind == .stroke }!].enabled = true
                ellipse.controls[ellipse.controls.firstIndex { $0.kind == .strokeWidth }!].number = AnimatedValue(ComponentValue(values: [9]))
                fixture.addShape([PatternFixture.path(fixture.geometry.corners), ellipse], cut: cut)
                fixture.pattern.offset = move
                try check(fixture, "\(index) \(cut)")
            }
        }
    }

    /// Opaque paints say themselves what they cover where no pixel is covered
    /// in part. The same shapes in one color are filled as one everywhere, and
    /// cover the same to the bit: art with gaps, art over the whole plane, and
    /// art that covers some of the picture's blocks and not others. Only a
    /// pixel covered by 1 part in 255 may have no color of its own to show.
    @Test(arguments: settings) func paintsCoverWhatTheirShapesDo(_ setting: Setting) throws {
        let color = [0.8, 0.4, 0.2, 1.0], other = [0.1, 0.1, 0.1, 1.0]
        func rings(_ sizes: [Double], _ inner: [Double]) -> [Effect] {
            sizes.enumerated().map {
                PatternFixture.ellipse(CGSize(width: $1, height: $1), at: CGPoint(x: 11, y: -7), $0.isMultiple(of: 2) ? color : inner)
            }
        }
        for (index, move) in PatternFixture.moves(4, seed: 31).enumerated() {
            for sizes in [[40.0, 20], [90, 60, 30], [240, 200, 120, 60]] {
                let drawn = try [other, color].map { inner in
                    var fixture = setting.fixture
                    fixture.addShape(rings(sizes, inner), cut: false)
                    fixture.pattern.offset = move
                    return try fixture.draw()
                }
                let off = zip(drawn[0].pixels, drawn[1].pixels).count { $0.w != $1.w && !($0.w == 0 && $1.w < 0.004) }
                #expect(off == 0, "\(index) \(sizes): \(off) pixels")
                #expect(drawn[0].pixels != drawn[1].pixels, "\(index) \(sizes): one color")
            }
        }
    }

    /// Footage and stills: cut from a larger picture, and one that ends on
    /// the cell's edge.
    @Test(arguments: settings) func footageIsWhole(_ setting: Setting) throws {
        for (index, move) in PatternFixture.moves(8, seed: 8).enumerated() {
            var fixture = setting.fixture
            let cell = fixture.geometry.cellBox
            try fixture.addFootage(CGSize(width: 90, height: 60), over: cell.insetBy(dx: index % 2 == 0 ? 0 : -14, dy: index % 2 == 0 ? 0 : -9), cut: true) { _, _ in
                SIMD4(0.3, 0.7, 0.5, 1)
            }
            fixture.pattern.offset = move
            try check(fixture, "\(index)", color: SIMD4(0.3, 0.7, 0.5, 1))
        }
    }

    /// Footage the size of its cell that isn't cut.
    @Test func footageOverhangingFromEdgeToEdgeIsWhole() throws {
        for (index, move) in PatternFixture.moves(8, seed: 9).enumerated() {
            for stagger in [0, 0.5] {
                var fixture = PatternFixture(.grid, PatternCell(width: 83.7, height: 51.3, stagger: stagger))
                try fixture.addFootage(CGSize(width: 90, height: 60), over: fixture.geometry.cellBox, cut: false) { _, _ in SIMD4(0.3, 0.7, 0.5, 1) }
                fixture.pattern.offset = move
                try check(fixture, "\(index) \(stagger)", color: SIMD4(0.3, 0.7, 0.5, 1))
            }
        }
    }

    /// Art that takes pixels to draw: a Solid and footage the size of the
    /// cell, each with a look.
    @Test(arguments: [false, true]) func artDrawnAsAPictureFirstIsWhole(cut: Bool) throws {
        let sepia = Effect(kind: .init(package: "sepia"))
        for (index, move) in PatternFixture.moves(8, seed: 10).enumerated() {
            var fixture = PatternFixture(.grid, PatternCell(width: 83.7, height: 51.3, stagger: 0.5))
            fixture.pattern.offset = move
            var footage = fixture
            fixture.addShape([PatternFixture.solid(fixture.geometry.cellBox.size), sepia], cut: cut)
            try check(fixture, "shape \(index)")
            try footage.addFootage(CGSize(width: 90, height: 60), over: footage.geometry.cellBox, effects: [sepia], cut: cut) { _, _ in SIMD4(0.3, 0.7, 0.5, 1) }
            try check(footage, "footage \(index)")
        }
    }

    /// Scrolling slowly, through every fraction of a pixel.
    @Test(arguments: settings) func aSlowScrollShowsNothing(_ setting: Setting) throws {
        for step in 0..<20 {
            var fixture = setting.fixture
            fixture.addShape([PatternFixture.solid(rectangle(around: fixture.geometry.cellBox))], cut: true)
            fixture.pattern.contents = CGAffineTransform(translationX: Double(step) * 0.0631, y: Double(step) * -0.0417)
            try check(fixture, "\(step)", color: SIMD4(0.8, 0.4, 0.2, 1))
        }
    }

    @Test(arguments: [0.5, 0.25]) func itIsWholeAtLowerQuality(quality: Double) throws {
        for setting in Self.settings {
            for (index, move) in PatternFixture.moves(4, seed: 12, sizes: 0.8...2).enumerated() {
                var fixture = setting.fixture
                fixture.addShape([PatternFixture.path(fixture.geometry.corners)], cut: false)
                try fixture.addFootage(CGSize(width: 90, height: 60), over: fixture.geometry.cellBox, cut: true) { x, y in SIMD4(Float(x), Float(y), 0.5, 1) }
                fixture.pattern.offset = move
                try check(fixture, "\(setting.name) \(index)", quality: quality)
            }
        }
    }

    /// Inside a nested timeline that is itself scaled and turned, and in
    /// one drawn at its own frame.
    @Test(arguments: [true, false]) func itIsWholeInANestedTimeline(pushes: Bool) throws {
        for (index, setting) in Self.settings.enumerated() {
            var fixture = setting.fixture
            fixture.addShape([PatternFixture.solid(rectangle(around: fixture.geometry.cellBox))], cut: true)
            fixture.pattern.offset = PatternFixture.moves(Self.settings.count, seed: 13)[index]
            let outer = CompositorHarness.group(
                [fixture.clip], effects: [PatternFixture.transform(scale: CGSize(width: 260, height: 260), rotation: 17)], frame: fixture.size,
                pushesTransforms: pushes
            )
            let drawn = try fixture.draw([outer])
            #expect(drawn.leastAlpha == 1, "\(setting.name)")
        }
    }

    /// The clip's own moves join the geometry.
    @Test func theClipsMovesKeepItWhole() throws {
        for setting in Self.settings {
            var fixture = setting.fixture
            fixture.addShape([PatternFixture.solid(rectangle(around: fixture.geometry.cellBox))], cut: true)
            fixture.effects = [PatternFixture.transform(position: CGVector(dx: 3.3, dy: -2.1), scale: CGSize(width: 237, height: 231), rotation: 31)]
            try check(fixture, setting.name, color: SIMD4(0.8, 0.4, 0.2, 1))
        }
    }

    // MARK: What is drawn, and where

    /// A cut background never covers a neighbor's overhanging art, and an
    /// overhanging layer's later instance is over the earlier.
    @Test func layersAreDrawnOneByOne() throws {
        var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 45))
        // Over the cell's right edge, by its middle.
        fixture.addShape([PatternFixture.ellipse(CGSize(width: 30, height: 30), at: CGPoint(x: 40, y: 0))], cut: false)
        fixture.addShape([PatternFixture.solid(CGSize(width: 80, height: 45))], cut: true)
        let drawn = try fixture.draw()
        for x in [200 - 12, 200, 200 + 12, 120, 40] { #expect(close(drawn[x, 90], SIMD4(0.1, 0.6, 0.9, 1)), "\(x)") }
        #expect(close(drawn[160, 90], SIMD4(0.8, 0.4, 0.2, 1)))
        // The same as footage, which is laid over by the GPU.
        var footage = PatternFixture(.grid, PatternCell(width: 80, height: 45))
        try footage.addFootage(CGSize(width: 30, height: 30), over: CGRect(x: 25, y: -15, width: 30, height: 30), cut: false) { _, _ in SIMD4(0.1, 0.6, 0.9, 1) }
        footage.addShape([PatternFixture.solid(CGSize(width: 80, height: 45))], cut: true)
        let second = try footage.draw()
        for x in [200 - 12, 200, 200 + 12, 120, 40] { #expect(close(second[x, 90], SIMD4(0.1, 0.6, 0.9, 1)), "\(x)") }
        #expect(close(second[160, 90], SIMD4(0.8, 0.4, 0.2, 1)))
    }

    /// One file on two layers is drawn as each has it, though Core Image
    /// reads the same picture for both.
    @Test func oneFileOnTwoLayersIsTwoPictures() throws {
        var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 60))
        try fixture.addFootage(CGSize(width: 20, height: 20), over: CGRect(x: -40, y: -30, width: 20, height: 60), cut: true) { _, _ in SIMD4(1, 0, 0, 1) }
        var second = fixture.clips[0]
        second.layerID = UUID()
        guard case .media(var media) = second.content else { return }
        media.base = media.base.concatenating(CGAffineTransform(translationX: 50, y: 0))
        second.content = .media(media)
        fixture.clips.append(second)
        let drawn = try fixture.draw()
        #expect(drawn[130, 90].w == 1 && drawn[180, 90].w == 1 && drawn[150, 90].w == 0)
    }

    /// Art overlapping its own image: the instance further on wins, by paths
    /// and by pictures.
    @Test func theLaterInstanceWins() throws {
        let cell = PatternCell(width: 40, height: 180)
        // Twice the cell's width, red then blue: only the last drawn shows
        // whole, so each cell has a neighbor's red over its own blue.
        var shapes = PatternFixture(.grid, cell)
        shapes.addShape([
            PatternFixture.solid(CGSize(width: 40, height: 180), at: CGPoint(x: -20, y: 0), [1, 0, 0, 1]),
            PatternFixture.solid(CGSize(width: 40, height: 180), at: CGPoint(x: 20, y: 0), [0, 0, 1, 1]),
        ], cut: false)
        var footage = PatternFixture(.grid, cell)
        try footage.addFootage(CGSize(width: 80, height: 180), over: CGRect(x: -40, y: -90, width: 80, height: 180), cut: false) { x, _ in
            x < 0.5 ? SIMD4(1, 0, 0, 1) : SIMD4(0, 0, 1, 1)
        }
        for drawn in [try shapes.draw(), try footage.draw()] {
            for x in stride(from: 10, to: 310, by: 20) where x % 40 != 0 {
                #expect(close(drawn[x, 90], SIMD4(1, 0, 0, 1)), "\(x): \(drawn[x, 90])")
            }
        }
    }

    /// Footage is the right way up in every instance, and shapes and
    /// footage agree on where things are.
    @Test func footageIsWhereShapesAre() throws {
        let cell = PatternCell(width: 80, height: 60, stagger: 0.5)
        for turn in [0, 0.4] {
            var footage = PatternFixture(.grid, cell)
            try footage.addFootage(CGSize(width: 80, height: 60), over: CGRect(x: -40, y: -30, width: 80, height: 60), cut: true) { x, y in
                x < 0.25 && y < 0.5 ? SIMD4(1, 1, 0, 1) : SIMD4(0, 0, 0.5, 1)
            }
            var shapes = PatternFixture(.grid, cell)
            shapes.addShape([
                PatternFixture.solid(CGSize(width: 80, height: 60), [0, 0, 0.5, 1]),
                PatternFixture.solid(CGSize(width: 20, height: 30), at: CGPoint(x: -30, y: -15), [1, 1, 0, 1]),
            ], cut: true)
            footage.pattern.offset = CGAffineTransform(rotationAngle: turn)
            shapes.pattern.offset = footage.pattern.offset
            let a = try footage.draw(), b = try shapes.draw()
            let far = zip(a.pixels, b.pixels).filter { simd_reduce_max(simd_abs($0 - $1)) > 0.45 }.count
            #expect(far < a.pixels.count / 100, "\(far)")
        }
    }

    /// Art lies in each instance as the layout's own move for it says, on
    /// every layout: turned, flipped and in its place.
    @Test(arguments: settings) func everyInstanceLiesAsItsMoveSays(_ setting: Setting) throws {
        var fixture = setting.fixture
        let reach = fixture.geometry.narrowestWidth
        // Three spots no turn or flip swaps.
        let spots: [(CGPoint, SIMD4<Float>)] = [
            (CGPoint(x: -0.18 * reach, y: -0.05 * reach), [1, 0, 0, 1]), (CGPoint(x: 0.1 * reach, y: -0.16 * reach), [0, 1, 0, 1]),
            (CGPoint(x: 0.04 * reach, y: 0.17 * reach), [0, 0, 1, 1]),
        ]
        fixture.addShape(spots.map { PatternFixture.ellipse(CGSize(width: 0.13 * reach, height: 0.13 * reach), at: $0.0, [Double($0.1.x), Double($0.1.y), Double($0.1.z), 1]) }, cut: false)
        let drawn = try fixture.draw()
        let geometry = fixture.geometry, frame = CGRect(x: 6, y: 6, width: Double(drawn.width) - 12, height: Double(drawn.height) - 12)
        let toFrame = CGAffineTransform(translationX: Double(drawn.width) / 2, y: Double(drawn.height) / 2)
        var seen: Set<Int> = []
        for instance in geometry.instances(touching: frame, art: geometry.cellBox, placedBy: toFrame) {
            for (spot, color) in spots {
                let point = spot.applying(geometry.move(instance)).applying(toFrame)
                guard frame.contains(point) else { continue }
                seen.insert(instance.move)
                #expect(close(drawn[Int(point.x), Int(point.y)], color), "\(instance) \(spot)")
            }
        }
        #expect(seen.count == geometry.moves.count)
    }

    /// Graded, a pattern's art keeps to its edges, and a fade is of the
    /// whole art.
    @Test func fadesAndGradesApplyToTheWholeArt() throws {
        for cut in [false, true] {
            var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 60, stagger: 0.5))
            fixture.addShape([
                PatternFixture.solid(CGSize(width: 80, height: 60)), PatternFixture.solid(CGSize(width: 40, height: 60), [0, 1, 0, 1]),
                PatternFixture.transform(opacity: 50),
            ], cut: cut)
            let drawn = try fixture.draw()
            #expect(drawn.leastAlpha == 0.5 && drawn.greatestAlpha == 0.5)
            #expect(close(drawn[160, 90], SIMD4(0, 0.5, 0, 0.5)))
        }
    }

    /// A see-through color, and a gradient, whole or see-through in part,
    /// have no seam where they meet themselves, and keep their own alpha.
    @Test(arguments: [false, true]) func gradientsAndSeeThroughPaintsHaveNoSeam(cut: Bool) throws {
        for (index, move) in PatternFixture.moves(6, seed: 21).enumerated() {
            for kind in [GradientKind.linear, .radial, .angular, nil] {
                for alpha in [1, 0.5] {
                    var fixture = PatternFixture(.hexagon, PatternCell(width: 83.7, height: 71.3, point: 0.27))
                    var piece = PatternFixture.path(fixture.geometry.corners, [1, 0, 0, alpha])
                    if let kind {
                        let fill = piece.controls.firstIndex { $0.kind == .fill }!
                        piece.controls[fill].setPaint(kind)
                        piece.controls[fill].editGradientEverywhere { gradient in
                            var gradient = gradient
                            for stop in gradient.stops.indices { gradient.stops[stop].color = [stop == 0 ? 1 : 0, 0, stop == 0 ? 0 : 1, alpha] }
                            return gradient
                        }
                    }
                    fixture.addShape([piece], cut: cut)
                    fixture.pattern.offset = move
                    let drawn = try fixture.draw()
                    let about = "\(index) \(String(describing: kind)) \(alpha): \(drawn.leastAlpha)...\(drawn.greatestAlpha)"
                    if alpha == 1 {
                        #expect(drawn.leastAlpha == 1 && drawn.greatestAlpha == 1, "\(about)")
                    } else {
                        #expect(abs(drawn.leastAlpha - 0.5) < 0.002 && abs(drawn.greatestAlpha - 0.5) < 0.002, "\(about)")
                    }
                }
            }
        }
    }

    // MARK: Bounds, fit and small cells

    @Test func itFillsItsBoundsAndNoMore() throws {
        var fixture = PatternFixture(.hexagon, PatternCell(width: 30, height: 26))
        fixture.addShape([PatternFixture.path(fixture.geometry.corners)], cut: false)
        fixture.pattern.bounds = CGSize(width: 101, height: 60)
        let drawn = try fixture.draw()
        // 109.5...210.5 across: half a pixel at each side.
        #expect(drawn[108, 90].w == 0 && abs(drawn[109, 90].w - 0.5) < 0.01 && drawn[110, 90].w == 1)
        #expect(drawn[209, 90].w == 1 && abs(drawn[210, 90].w - 0.5) < 0.01 && drawn[211, 90].w == 0)
        #expect(drawn[160, 59].w == 0 && drawn[160, 60].w == 1 && drawn[160, 119].w == 1 && drawn[160, 120].w == 0)
    }

    @Test func itIsFittedToTheFrameItIsIn() throws {
        #expect(PatternDraw.fit(CGSize(width: 1920, height: 1080), in: CGSize(width: 3840, height: 2160)) == 2)
        #expect(PatternDraw.fit(CGSize(width: 1920, height: 1080), in: CGSize(width: 1080, height: 1080)) == 0.5625)
        var fixture = PatternFixture(.grid, PatternCell(width: 40, height: 40))
        fixture.addShape([PatternFixture.solid(CGSize(width: 20, height: 40), at: CGPoint(x: -10, y: 0))], cut: true)
        fixture.pattern.fit = 2
        let drawn = try fixture.draw()
        // The home cell is 80 across, about the middle.
        #expect(drawn[121, 90].w == 1 && drawn[159, 90].w == 1 && drawn[161, 90].w == 0 && drawn[199, 90].w == 0 && drawn[201, 90].w == 1)
    }

    /// From 8 pixels to 4 it fades into its average, and there is no jump
    /// on the way, at any quality.
    @Test func smallCellsFadeIntoTheirAverage() throws {
        func drawn(_ scale: Double, quality: Double = 1) throws -> PatternFixture.Drawn {
            var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 80, stagger: 0.5), size: CGSize(width: 160, height: 90))
            fixture.addShape([PatternFixture.solid(CGSize(width: 40, height: 80), at: CGPoint(x: -20, y: 0), [1, 0, 0, 1])], cut: true)
            fixture.addShape([PatternFixture.solid(CGSize(width: 80, height: 80), [0, 0, 1, 1])], cut: true)
            fixture.pattern.offset = CGAffineTransform(scaleX: scale, y: scale)
            return try fixture.draw(quality: quality)
        }
        let flat = try drawn(0.049)
        #expect(flat.pixels.allSatisfy { simd_reduce_max(simd_abs($0 - SIMD4(0.5, 0, 0.5, 1))) < 0.002 })
        var last: PatternFixture.Drawn?
        for scale in stride(from: 0.104, through: 0.046, by: -0.002) {
            let now = try drawn(scale)
            #expect(now.leastAlpha == 1 && now.greatestAlpha == 1, "\(scale)")
            // How far from flat: it only ever gets nearer, a little at a time.
            func spread(_ drawn: PatternFixture.Drawn) -> Float { drawn.pixels.map(\.x).max()! - drawn.pixels.map(\.x).min()! }
            if let last { #expect(spread(now) <= spread(last) + 0.12 && spread(now) >= spread(last) - 0.2, "\(scale)") }
            last = now
        }
        // Flat at full size is flat at half.
        #expect(try drawn(0.049, quality: 0.5).pixels.allSatisfy { simd_reduce_max(simd_abs($0 - SIMD4(0.5, 0, 0.5, 1))) < 0.002 })
        let half = try drawn(0.09, quality: 0.5)
        #expect(half.pixels.map(\.x).max()! - half.pixels.map(\.x).min()! > 0.1)
    }

    /// Drawn over by later stages, it stays where it was, to the bit.
    @Test func laterStagesLeaveItAsItIs() throws {
        var fixture = PatternFixture(.hexagon, PatternCell(width: 61.3, height: 47.7))
        fixture.addShape([PatternFixture.ellipse(CGSize(width: 40, height: 31), at: CGPoint(x: 13, y: 4))], cut: false)
        let alone = try fixture.draw()
        fixture.effects = [PatternFixture.effect(.color, [.exposure: [0.0001]])]
        let graded = try fixture.draw()
        #expect(zip(alone.pixels, graded.pixels).allSatisfy { $0.w == $1.w })
    }
}
