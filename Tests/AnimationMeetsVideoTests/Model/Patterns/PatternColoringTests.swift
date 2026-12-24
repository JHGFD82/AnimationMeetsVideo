import CoreGraphics
import CoreMedia
import Foundation
import simd
import Testing
@testable import AnimationMeetsVideo

/// Which instance has which coloring, and what a coloring makes of a color
/// (docs/pattern-designer.md, "Alternating colors").
@Suite struct PatternColoringTests {
    static let changes = [
        ColorChange.none,
        ColorChange(hue: 120, saturation: 80, tint: [0.2, 0.9, 0.4], amount: 30, brightness: 70),
        ColorChange(hue: 0, saturation: 0, tint: [1, 1, 1], amount: 0, brightness: 40),
    ]

    /// The layouts where two can't keep every neighbor different: those
    /// where three cells meet, each beside both others.
    private static let needThree: Set<String> = [
        "Brick", "Half Drop", "Leaning", "Hexagon", "Half Turn", "Hexagon Half Turn", "Three Turn", "Three Turn and Mirror",
    ]

    @Test(arguments: PatternSeamTests.settings) func neighborsDifferWhereTheyCan(_ setting: PatternSeamTests.Setting) {
        let geometry = setting.fixture.geometry
        let two = geometry.hasAlikeNeighbors(ColoringMap(2, on: geometry)), three = geometry.hasAlikeNeighbors(ColoringMap(3, on: geometry))
        #expect(two == Self.needThree.contains(setting.name))
        #expect(!three)
        #expect(geometry.hasAlikeNeighbors(.one))
    }

    /// Every coloring is somewhere, and a slide does the same to all the
    /// instances, so the pattern repeats.
    @Test(arguments: PatternSeamTests.settings, [2, 3]) func theColoringsRepeat(_ setting: PatternSeamTests.Setting, count: Int) {
        let geometry = setting.fixture.geometry, map = ColoringMap(count, on: geometry)
        #expect(map.coloring(of: .home) == 0)
        var used: Set<Int> = []
        for move in geometry.moves.indices {
            for across in -3...3 {
                for down in -3...3 {
                    let instance = PatternInstance(move: move, across: across, down: down), coloring = map.coloring(of: instance)
                    used.insert(coloring)
                    let far = PatternInstance(move: move, across: across + count, down: down - 2 * count)
                    #expect(map.coloring(of: far) == coloring)
                    #expect(map.isKept(across: across, down: down) == (map.coloring(of: PatternInstance(move: move, across: across, down: down)) == map.moves[move][0]))
                }
            }
        }
        #expect(used == Set(0..<count))
        // The colored pattern's own strides are whole ones that keep it, and
        // go round no more periods than there are colorings.
        let long = geometry.strides(keeping: map)
        for slide in [long.0, long.1] {
            let strides = geometry.inStrides(slide)
            #expect(abs(strides.across - strides.across.rounded()) < 1e-6 && abs(strides.down - strides.down.rounded()) < 1e-6)
            #expect(map.isKept(across: Int(strides.across.rounded()), down: Int(strides.down.rounded())))
        }
        let (a, b) = (geometry.strides.0, geometry.strides.1)
        let periods = abs(Double(long.0.dx * long.1.dy - long.0.dy * long.1.dx)) / abs(Double(a.dx * b.dy - a.dy * b.dx))
        #expect(abs(periods - (map.across == [Int](0..<count) && map.down == [Int](0..<count) ? 1 : Double(count))) < 1e-6)
    }

    /// With two, every turn and flip that keeps the pattern keeps or swaps
    /// the colorings throughout.
    @Test(arguments: PatternSeamTests.settings.filter { $0.name != "Three Turn" && $0.name != "Three Turn and Mirror" })
    func twoFollowTheSymmetry(_ setting: PatternSeamTests.Setting) throws {
        let geometry = setting.fixture.geometry, map = ColoringMap(2, on: geometry)
        for i in geometry.moves.indices {
            for j in geometry.moves.indices {
                let one = PatternInstance(move: i, across: 1, down: 0), other = PatternInstance(move: j, across: 0, down: 1)
                let made = try #require(geometry.instance(made: geometry.move(one).concatenating(geometry.move(other))))
                #expect(map.coloring(of: made) == (map.coloring(of: one) + map.coloring(of: other)) % 2)
            }
        }
    }

    @Test func aGridOfTwoIsACheckerboard() {
        let geometry = PatternGeometry(.grid, PatternCell(width: 80, height: 50)), map = ColoringMap(2, on: geometry)
        for across in -2...2 {
            for down in -2...2 {
                #expect(map.coloring(of: PatternInstance(move: 0, across: across, down: down)) == abs(across + down) % 2)
            }
        }
    }

    /// A Stagger or a Lean that is animated doesn't make the instances
    /// change places with two, nor with three while it keeps its side.
    @Test func aMovingStaggerKeepsTheColorings() {
        func map(_ count: Int, _ stagger: Double) -> ColoringMap {
            ColoringMap(count, on: PatternGeometry(.grid, PatternCell(width: 80, height: 50, stagger: stagger, lean: 20 * stagger)))
        }
        #expect(Set([-0.6, -0.2, 0, 0.3, 0.8].map { map(2, $0).down[0] }).count == 1)
        #expect(Set([0, 0.3, 0.8].map { map(3, $0).down[0] }).count == 1)
        for stagger in [-0.8, -0.5, -0.1, 0, 0.1, 0.5, 0.9] {
            let geometry = PatternGeometry(.grid, PatternCell(width: 80, height: 50, stagger: stagger))
            #expect(!geometry.hasAlikeNeighbors(ColoringMap(3, on: geometry)), "\(stagger)")
        }
    }

    // MARK: Colors

    @Test func aChangeOfNothingIsNothing() {
        let none = ColorChange(hue: 0, saturation: 100, tint: [0.3, 0.1, 0.9], amount: 0, brightness: 100)
        for (made, given) in zip(none.applied(to: [0.8, 0.4, 0.2, 0.5]), [0.8, 0.4, 0.2, 0.5]) { #expect(abs(made - given) < 1e-9) }
    }

    @Test func eachPartDoesItsOwn() {
        func made(_ color: [Double], hue: Double = 0, saturation: Double = 100, tint: [Double] = [1, 0, 0], amount: Double = 0, brightness: Double = 100) -> [Double] {
            ColorChange(hue: hue, saturation: saturation, tint: tint, amount: amount, brightness: brightness).applied(to: color)
        }
        func near(_ a: [Double], _ b: [Double], _ by: Double = 1e-3) -> Bool { a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < by } }
        #expect(near(made([0.8, 0.4, 0.2], brightness: 50), [0.4, 0.2, 0.1]))
        let gray = 0.2126 * 0.8 + 0.7152 * 0.4 + 0.0722 * 0.2
        #expect(near(made([0.8, 0.4, 0.2], saturation: 0), [gray, gray, gray]))
        // All of a tint: white becomes it, and black stays.
        #expect(near(made([1, 1, 1], tint: [0.2, 0.5, 0.9], amount: 100), [0.2, 0.5, 0.9]))
        #expect(near(made([0, 0, 0], tint: [0.2, 0.5, 0.9], amount: 100), [0, 0, 0]))
        // A hue turned leaves grays, and a whole turn everything.
        #expect(near(made([0.5, 0.5, 0.5], hue: 77), [0.5, 0.5, 0.5]))
        #expect(near(made([0.8, 0.4, 0.2], hue: 360), [0.8, 0.4, 0.2]))
        let turned = made([0.6, 0.3, 0.3], hue: 120)
        #expect(turned[1] > turned[0] && turned[1] > turned[2])
        #expect(near(made([0.9, 0.9, 0.9, 0.5], brightness: 200), [1, 1, 1, 0.5]))
    }

    /// Switched off a Tint does nothing, and see-through it does less.
    @Test func aTintCanBeOffOrFaint() {
        var cell = Effect(kind: .patternCell)
        cell.changeControl(.colorings) { $0.choice = ColoringCount.two.rawValue }
        PatternSetupTests.set(.secondTint, [1, 0, 0, 0.5], in: &cell)
        PatternSetupTests.set(.secondTintAmount, [60], in: &cell)
        PatternSetupTests.set(.secondBrightness, [100], in: &cell)
        func second() -> ColorChange { ResolvedPattern(layout: .grid, cell: cell, at: .zero).colorings[1] }
        #expect(second() == ColorChange(hue: 0, saturation: 100, tint: [1, 0, 0], amount: 30, brightness: 100))
        cell.changeControl(.secondTint) { $0.enabled = false }
        #expect(second() == ColorChange(hue: 0, saturation: 100, tint: [1, 0, 0], amount: 0, brightness: 100))
    }

    // MARK: The project

    private func project(_ count: ColoringCount) throws -> (EditingProject, UUID) {
        var project = EditingProject.empty
        let made = project.addNewPattern(like: project.rootTimelineID)
        let id = try #require(made)
        project.start(id, with: .dots)
        project.editPattern(id) { $0.cell.changeControl(.colorings) { $0.choice = count.rawValue } }
        return (project, id)
    }

    // MARK: Palettes

    /// Picked, a palette is the one shown, with as many colorings as the
    /// layout needs or as there were.
    @Test(arguments: PatternPalette.allCases) func aPaletteIsPicked(_ palette: PatternPalette) throws {
        var (project, id) = try project(.one)
        #expect(project.timeline(id: id)?.pattern?.palette == nil)
        project.editPattern(id) { $0.paint(palette) }
        var setup = try #require(project.timeline(id: id)?.pattern)
        #expect(setup.coloringCount == .two && setup.palette == palette)
        #expect(setup.resolved(at: .zero).colorings == [.none, palette.looks[0].change])
        // Going over to three stays in it.
        setup.cell.changeControl(.colorings) { $0.choice = ColoringCount.three.rawValue }
        #expect(setup.palette == palette)
        #expect(setup.resolved(at: .zero).colorings == [.none] + palette.looks.map(\.change))
        #expect(ProjectFile.PatternEntry(setup).pattern.palette == palette)

        project.editPattern(id) { $0.cell.changeControl(.colorings) { $0.choice = ColoringCount.one.rawValue }; $0.arrange(.brick); $0.paint(palette) }
        #expect(project.timeline(id: id)?.pattern?.coloringCount == .three)
    }

    /// Its colorings differ from each other, and from the art's.
    @Test(arguments: PatternPalette.allCases) func aPalettesColorsDiffer(_ palette: PatternPalette) {
        #expect(palette.looks.count == ControlKind.coloringControls.count)
        let made = [PatternStarter.paper] + palette.looks.map { $0.change.applied(to: PatternStarter.paper) }
        for i in made.indices {
            for j in made.indices where j > i { #expect(zip(made[i], made[j]).contains { abs($0 - $1) > 0.08 }, "\(i) \(j)") }
        }
    }

    /// Changed by hand or animated, it is one's own; a palette picked then
    /// takes the place of both.
    @Test func aPaletteTakesThePlaceOfOnesOwn() throws {
        var (project, id) = try project(.one)
        project.editPattern(id) { $0.paint(.ocean) }
        func palette() -> PatternPalette? { project.timeline(id: id)?.pattern?.palette }
        // What isn't in use doesn't count.
        project.editPattern(id) { PatternSetupTests.set(.thirdHue, [10], in: &$0.cell) }
        #expect(palette() == .ocean)
        project.editPattern(id) { PatternSetupTests.set(.secondHue, [10], in: &$0.cell) }
        #expect(palette() == nil)
        project.editPattern(id) { $0.paint(.ocean) }
        project.editPattern(id) { $0.cell.changeControl(.secondHue) { $0.number.setAnimated(true, at: .zero) } }
        #expect(palette() == nil)
        project.editPattern(id) { $0.paint(.triad) }
        #expect(palette() == .triad && project.timeline(id: id)?.pattern?.cell.control(.secondHue)?.isAnimated == false)
        // Alternating without one having been picked is only darker.
        var plain = PatternSetup()
        plain.cell.changeControl(.colorings) { $0.choice = ColoringCount.three.rawValue }
        #expect(plain.palette == .shades)
    }

    /// A scroll ends where the colors have come round as well.
    @Test func aLoopComesRoundInColorToo() throws {
        for (count, times) in [(ColoringCount.one, 1.0), (.two, 2), (.three, 3)] {
            var (project, id) = try project(count)
            let isSet = project.setLoop(.right, onPattern: id)
            #expect(isSet)
            let pattern = try #require(project.timeline(id: id)?.pattern), last = try #require(pattern.cell.control(.offsetPosition)?.number.keyframes.last)
            #expect(abs(last.value.values[0] - times * pattern.resolved(at: .zero).cell.width) < 1e-6)
        }
    }

    /// Contents a whole stride along look as they did: two cells of a
    /// checkerboard, the way the stride goes.
    @Test func aStrideOfContentsBringsTheColorsRound() async throws {
        for (count, times) in [(ColoringCount.one, 1.0), (.two, 2), (.three, 3)] {
            var (project, id) = try project(count)
            let embedded = project.embedTimeline(id, intoTimeline: project.rootTimelineID)
            let clip = try #require(embedded).clipID, width = try #require(project.timeline(id: id)?.pattern).resolved(at: .zero).cell.width
            let next = try await PatternSetupTests.placed(CGPoint(x: times * width, y: 0), project)
            project.editClip(clip, in: project.rootTimelineID) { clip in
                clip.effects[0].changeControl(.contentsUnits) { $0.choice = ContentsUnits.strides.rawValue }
                PatternSetupTests.set(.contentsPosition, [1, 0], in: &clip.effects[0])
            }
            let moved = try await PatternSetupTests.placed(.zero, project)
            #expect(abs(moved.x - next.x) < 1e-6 && abs(moved.y - next.y) < 1e-6)
        }
    }

    /// Saved only once they are used, so a project without them opens in a
    /// version that has none; read again the same.
    @Test func theyAreSavedOnceUsed() throws {
        let (plain, id) = try project(.one)
        let setup = try #require(plain.timeline(id: id)?.pattern)
        let entry = ProjectFile.PatternEntry(setup)
        let text = String(decoding: try JSONEncoder().encode(entry), as: UTF8.self)
        #expect(!text.contains("coloring") && !text.contains("second"))
        #expect(entry.pattern == entry.pattern)
        #expect(entry.pattern.resolved(at: .zero) == setup.resolved(at: .zero))
        #expect(entry.pattern.cell.controls.map(\.kind) == setup.cell.controls.map(\.kind))

        var used = setup
        used.cell.changeControl(.colorings) { $0.choice = ColoringCount.three.rawValue }
        PatternSetupTests.set(.secondHue, [90], in: &used.cell)
        #expect(ProjectFile.PatternEntry(used).pattern == used)
        // Turned off, what was set is kept.
        used.cell.changeControl(.colorings) { $0.choice = ColoringCount.one.rawValue }
        #expect(ProjectFile.PatternEntry(used).pattern == used)
        #expect(used.resolved(at: .zero).colorings == [.none])
    }

    /// Art over a neighbor of another coloring is told apart from art over
    /// one of its own, unless its layer keeps its colors.
    @Test func overlapsOfTwoColoringsAreFoundApart() {
        var cell = Effect(kind: .patternCell)
        PatternSetupTests.set(.cellSize, [100, 100], in: &cell)
        cell.changeControl(.colorings) { $0.choice = ColoringCount.two.rawValue }
        let layer = UUID()
        var measure = PatternMeasure(
            time: .zero, pattern: ResolvedPattern(layout: .grid, cell: cell, at: .zero),
            art: [ArtOutline(layerID: layer, path: CGPath(ellipseIn: CGRect(x: 135, y: 30, width: 130, height: 60), transform: nil))],
            cutLayers: [], frameSize: CGSize(width: 400, height: 120)
        )
        var faults = measure.faults()
        #expect(faults.overlaps.isEmpty && faults.mixedOverlaps.count == 2 && !faults.isClean)
        measure.plainLayers = [layer]
        faults = measure.faults()
        #expect(faults.overlaps.count == 2 && faults.mixedOverlaps.isEmpty)
    }
}
