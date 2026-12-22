import CoreGraphics
import Foundation
import Testing
@testable import AnimationMeetsVideo

extension PatternGeometry: CustomTestStringConvertible {
    public var testDescription: String { "\(layout) \(cell.staggerAxis) \(cell.width)" }
}

/// Where a pattern's instances are, for every layout.
@Suite struct PatternGeometryTests {
    /// A cell with uneven values for whatever the layout leaves free.
    static func uneven(_ layout: PatternLayout, axis: PatternCell.StaggerAxis = .rows) -> PatternGeometry {
        PatternGeometry(layout, PatternCell(width: 97.3, height: 61.7, stagger: 0.31, staggerAxis: axis, lean: 17, point: 0.19, size: 83.1))
    }

    /// Every layout at uneven and at plain settings.
    static let all: [PatternGeometry] = PatternLayout.allCases.flatMap { layout -> [PatternGeometry] in
        let plain = PatternGeometry(layout, PatternCell(width: 100, height: 60, size: 80))
        guard layout == .grid || layout == .halfTurn else { return [uneven(layout), plain] }
        return [uneven(layout), uneven(layout, axis: .columns), plain]
    } + [
        PatternGeometry(.hexagon, PatternCell(width: 90, height: 70, point: 0)), PatternGeometry(.hexagon, PatternCell(width: 90, height: 70, point: 0.5)),
        PatternGeometry(.hexagonHalfTurn, PatternCell(width: 90, height: 70, point: 0.5)),
    ]

    private func close(_ a: CGPoint, _ b: CGPoint, _ near: Double = 1e-6) -> Bool { (a - b).length < near }

    // MARK: The plane is filled

    /// Each point is in one cell: never in two, never in none.
    @Test(arguments: all) func everyPointIsInOneCell(_ geometry: PatternGeometry) {
        var random = SeededGenerator(state: 11)
        let radius = geometry.cellRadius
        for _ in 0..<1000 {
            let point = CGPoint(x: Double.random(in: -900...900, using: &random), y: Double.random(in: -900...900, using: &random))
            // All near instances, whatever `instance(at:)` looks at.
            let near = geometry.instances(touching: CGRect(x: point.x, y: point.y, width: 0.001, height: 0.001), art: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius))
            let having = near.filter { geometry.depth(of: point.applying(geometry.move($0).inverted())) > 1e-6 }
            let touching = near.filter { geometry.depth(of: point.applying(geometry.move($0).inverted())) > -1e-6 }
            #expect(having.count <= 1 && !touching.isEmpty, "\(geometry.layout) at \(point): \(having.count), \(touching.count)")
            #expect(touching.contains(geometry.instance(at: point)))
        }
    }

    /// The area of a period is that of its cells, as many as the group has
    /// moves.
    @Test(arguments: all) func aPeriodHoldsAsManyCellsAsItHasMoves(_ geometry: PatternGeometry) {
        let (u, v) = geometry.strides
        let period = abs(Double(u.dx * v.dy - u.dy * v.dx))
        #expect(abs(period / geometry.cellArea - Double(geometry.moves.count)) < 1e-9)
        let orders = ["p1": 1, "p2": 2, "pm": 2, "pg": 2, "cm": 2, "pmm": 4, "pmg": 4, "pgg": 4, "cmm": 4, "p4": 4, "p4m": 8, "p4g": 8, "p3": 3, "p3m1": 6, "p31m": 6, "p6": 6, "p6m": 12]
        #expect(geometry.moves.count == orders[geometry.layout.group])
    }

    /// Points made to lie on edges and corners belong to one instance too,
    /// and which it is doesn't depend on where in the pattern they are.
    @Test(arguments: all) func edgesAndCornersHaveOneOwner(_ geometry: PatternGeometry) {
        for index in geometry.corners.indices {
            let a = geometry.corners[index], b = geometry.corners[(index + 1) % geometry.corners.count]
            for t in [0, 0.25, 0.5, 0.9] {
                let point = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                let owner = geometry.instance(at: point)
                #expect(geometry.depth(of: point.applying(geometry.move(owner).inverted())) > -1e-6)
                let there = geometry.instance(at: point + geometry.slide(across: 3, down: -5))
                #expect(there == PatternInstance(move: owner.move, across: owner.across + 3, down: owner.down - 5))
            }
        }
    }

    // MARK: The symmetry is the one named

    /// The instances are carried onto one another by every move of every
    /// one of them: they are a group.
    @Test(arguments: all) func itsMovesAreAGroup(_ geometry: PatternGeometry) {
        for a in geometry.neighbors.prefix(12) {
            for b in geometry.neighbors.prefix(12) {
                let both = geometry.move(a).concatenating(geometry.move(b))
                let spot = CGPoint(x: geometry.cellRadius * 0.05, y: geometry.cellRadius * 0.03)
                let c = geometry.instance(at: spot.applying(both)), move = geometry.move(c)
                #expect([CGPoint.zero, CGPoint(x: 10, y: 0), CGPoint(x: 0, y: 10)].allSatisfy { close($0.applying(move), $0.applying(both)) })
            }
        }
    }

    /// Which of the 17 a pattern has, by the usual questions: its highest
    /// turn, whether it has mirrors, and where its turning points and
    /// glides lie to them.
    private func group(of geometry: PatternGeometry) -> String {
        let r = geometry.cellRadius * 3
        let symmetries = geometry.instances(touching: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r), art: geometry.cellBox)
            .map { PlaneSymmetry(geometry.move($0)) }
        var turns: [(center: CGPoint, order: Int)] = [], mirrors: [(CGPoint, CGVector)] = [], glides: [(CGPoint, CGVector)] = []
        for symmetry in symmetries {
            switch symmetry {
            case .none, .slide: break
            case .turn(let center, let angle): turns.append((center, Int((2 * .pi / abs(angle)).rounded())))
            case .mirror(let point, let direction): mirrors.append((point, direction))
            case .glide(let point, let direction, _): glides.append((point, direction))
            }
        }
        func isOn(_ p: CGPoint, _ line: (CGPoint, CGVector)) -> Bool { abs((p.x - line.0.x) * line.1.dy - (p.y - line.0.y) * line.1.dx) < 1e-6 }
        func isAlong(_ a: CGVector, _ b: CGVector) -> Bool { abs(a.dx * b.dy - a.dy * b.dx) < 1e-6 }
        let order = turns.map(\.order).max() ?? 1
        /// Turning points of the highest order near the middle all lie on
        /// mirrors.
        let near = turns.filter { $0.order == order && ($0.center - .zero).length < geometry.cellRadius * 1.5 }
        let onMirrors = near.allSatisfy { turn in mirrors.contains { isOn(turn.center, $0) } }
        let crossing = mirrors.contains { !isAlong($0.1, mirrors[0].1) }
        let bareGlide = glides.contains { glide in !mirrors.contains { isAlong($0.1, glide.1) && isOn(glide.0, $0) } }
        switch order {
        case 1: return mirrors.isEmpty ? (glides.isEmpty ? "p1" : "pg") : (bareGlide ? "cm" : "pm")
        case 2: return mirrors.isEmpty ? (glides.isEmpty ? "p2" : "pgg") : (!crossing ? "pmg" : onMirrors ? "pmm" : "cmm")
        case 3: return mirrors.isEmpty ? "p3" : (onMirrors ? "p3m1" : "p31m")
        case 4: return mirrors.isEmpty ? "p4" : (onMirrors ? "p4m" : "p4g")
        default: return mirrors.isEmpty ? "p6" : "p6m"
        }
    }

    @Test(arguments: all) func itHasTheSymmetryNamed(_ geometry: PatternGeometry) {
        #expect(group(of: geometry) == geometry.layout.group, "\(geometry.layout)")
    }

    @Test func the17AreAllThere() {
        #expect(Set(PatternLayout.allCases.map(\.group)).count == 17)
        #expect(Set(PatternLayout.allCases.map(\.name)).count == PatternLayout.allCases.count)
    }

    /// A cell holds one instance, so no turning point or mirror lies inside.
    @Test(arguments: all) func nothingTurnsOrMirrorsInsideACell(_ geometry: PatternGeometry) {
        for (instance, symmetry) in geometry.symmetries() {
            #expect(symmetry == PlaneSymmetry(geometry.move(instance), tolerance: 1e-6 * max(geometry.cellRadius, 1)))
            switch symmetry {
            case .turn(let center, _): #expect(abs(geometry.depth(of: center)) < 1e-6)
            case .mirror(let point, let direction):
                let sides = geometry.corners.map { ($0.x - point.x) * direction.dy - ($0.y - point.y) * direction.dx }
                #expect(sides.allSatisfy { $0 < 1e-6 } || sides.allSatisfy { $0 > -1e-6 })
            default: break
            }
        }
    }

    @Test func aFewSymmetriesAreWhereTheyShouldBe() {
        func count(_ layout: PatternLayout, _ is: (PlaneSymmetry) -> Bool) -> Int {
            PatternGeometry(layout, PatternCell(width: 100, height: 60, size: 80)).symmetries().filter { `is`($0.symmetry) }.count
        }
        let isMirror: (PlaneSymmetry) -> Bool = { if case .mirror = $0 { true } else { false } }
        #expect(count(.grid) { _ in true } == 0)
        #expect(count(.mirror, isMirror) == 2)
        #expect(count(.doubleMirror, isMirror) == 4)
        #expect(count(.threeMirrors, isMirror) == 3)
        #expect(count(.kaleidoscope, isMirror) == 3)
        #expect(count(.quarterMirror, isMirror) == 2)
        // Pinwheel turns by quarters at two corners and by halves at two.
        #expect(count(.pinwheel) { if case .turn(_, let angle) = $0 { abs(abs(angle) - .pi / 2) < 1e-9 } else { false } } == 2)
        #expect(count(.pinwheel) { if case .turn(_, let angle) = $0 { abs(abs(angle) - .pi) < 1e-9 } else { false } } == 2)
    }

    // MARK: Cells and strides

    @Test func theStridesAreAsWritten() {
        let cell = PatternCell(width: 100, height: 60, stagger: 0.5, lean: 0, point: 0.25, size: 80)
        func strides(_ layout: PatternLayout, _ change: (inout PatternCell) -> Void = { _ in }) -> [Double] {
            var cell = cell
            change(&cell)
            let (u, v) = PatternGeometry(layout, cell).strides
            return [u.dx, u.dy, v.dx, v.dy].map { ($0 * 1e6).rounded() / 1e6 }
        }
        #expect(strides(.grid) == [100, 0, 50, 60])
        #expect(strides(.grid) { $0.staggerAxis = .columns } == [100, 30, 0, 60])
        #expect(strides(.halfTurn) == [100, 0, 50, 120])
        #expect(strides(.hexagon) == [100, 0, 50, 45])
        #expect(strides(.hexagonHalfTurn) == [100, 0, 0, 90])
        #expect(strides(.mirror) == [200, 0, 0, 60])
        #expect(strides(.glide) == [100, 0, 0, 120])
        #expect(strides(.pinwheel) == [160, 0, 0, 160])
        for (layout, length) in [(PatternLayout.threeTurn, 240.0), (.sixTurn, 80 * 3.0.squareRoot()), (.triangleMirror, 80 * 3.0.squareRoot()), (.threeTurnAndMirror, 80), (.kaleidoscope, 160)] {
            let (u, v) = PatternGeometry(layout, cell).strides
            #expect(abs(u.length - length) < 1e-9 && abs(v.length - length) < 1e-9)
            #expect(abs(Double(u.dx * v.dx + u.dy * v.dy) / (length * length) - 0.5) < 1e-9)
        }
    }

    /// 30° of Lean with the matching height is a cell with 60° corners, and
    /// Grid the lattice of the hexagonal layouts.
    @Test func aLeanOfThirtyDegreesIsTheHexagonalLattice() {
        let (u, v) = PatternGeometry(.grid, PatternCell(width: 100, height: 50 * 3.0.squareRoot(), lean: 30)).strides
        #expect(abs(v.length - 100) < 1e-9 && abs(Double(u.dx * v.dx + u.dy * v.dy) - 5000) < 1e-6)
    }

    @Test func theHomeCellIsCenteredAndNarrowWhereItIsNarrow() {
        for geometry in Self.all {
            #expect(abs(geometry.corners.map(\.x).reduce(0, +)) < 1e-6 && abs(geometry.corners.map(\.y).reduce(0, +)) < 1e-6)
            #expect(PatternGeometry.signedArea(geometry.corners) > 0)
        }
        #expect(abs(PatternGeometry(.grid, PatternCell(width: 100, height: 60)).narrowestWidth - 60) < 1e-9)
        #expect(abs(PatternGeometry(.sixTurn, PatternCell(size: 80)).narrowestWidth - 40 * 3.0.squareRoot()) < 1e-9)
        #expect(abs(PatternGeometry(.threeTurn, PatternCell(size: 80)).narrowestWidth - 80 * 3.0.squareRoot()) < 1e-9)
    }

    @Test func gridKnowsItsOtherNames() {
        var cell = PatternCell()
        for style in GridStyle.allCases {
            style.apply(to: &cell)
            #expect(GridStyle.matching(cell) == style)
        }
        cell.stagger = 0.4
        #expect(GridStyle.matching(cell) == .grid)
    }

    /// Whatever is typed or keyframed, a cell that leaves no gaps comes of
    /// it.
    @Test func numbersOutOfRangeAreLimited() {
        let wild = PatternCell(width: -5, height: .nan, stagger: 40, lean: 120, point: 3, size: .infinity)
        for layout in PatternLayout.allCases {
            let geometry = PatternGeometry(layout, wild)
            #expect(geometry.cellArea > 0 && geometry.corners.allSatisfy { $0.x.isFinite && $0.y.isFinite })
        }
    }

    /// The two sides of a shared edge have the same points once each cell
    /// has its neighbors' corners.
    @Test(arguments: all) func sharedEdgesHaveTheSamePoints(_ geometry: PatternGeometry) {
        let outline = geometry.outline
        for neighbor in geometry.neighbors {
            let theirs = outline.map { $0.applying(geometry.move(neighbor)) }
            for point in theirs where abs(geometry.depth(of: point)) < 1e-6 {
                #expect(outline.contains { close($0, point) }, "\(geometry.layout)")
            }
        }
        #expect(abs(PatternGeometry.signedArea(outline) - geometry.cellArea) < 1e-6)
    }

    @Test func brickCornersAreOnItsNeighborsSides() {
        var cell = PatternCell(width: 100, height: 60)
        GridStyle.brick.apply(to: &cell)
        #expect(PatternGeometry(.grid, cell).outline.count == 6)
        #expect(PatternGeometry(.grid, PatternCell(width: 100, height: 60)).outline.count == 4)
    }

    // MARK: Which instances

    /// None that touches is left out, turned, scaled and slid.
    @Test(arguments: all) func theInstancesTouchingARectangleAreAllGiven(_ geometry: PatternGeometry) {
        var random = SeededGenerator(state: 3)
        let art = geometry.cellBox.insetBy(dx: -12, dy: -7).offsetBy(dx: 20, dy: 5)
        let placement = CGAffineTransform(rotationAngle: 0.7).scaledBy(x: 0.8, y: 1.3).translatedBy(x: 41.3, y: -17.9)
        let rect = CGRect(x: 30, y: -40, width: 260, height: 170)
        let given = geometry.instances(touching: rect, art: art, placedBy: placement)
        #expect(given == given.sorted() && Set(given).count == given.count)
        let all = Set(given)
        for _ in 0..<300 {
            let spot = CGPoint(x: Double.random(in: rect.minX...rect.maxX, using: &random), y: Double.random(in: rect.minY...rect.maxY, using: &random))
            let there = spot.applying(placement.inverted())
            // Anything whose art has the spot, looked for much farther out.
            for instance in geometry.instances(touching: CGRect(x: there.x - 200, y: there.y - 200, width: 400, height: 400), art: art)
            where art.contains(there.applying(geometry.move(instance).inverted())) {
                #expect(all.contains(instance))
            }
        }
        let guess = geometry.instanceCount(touching: rect, art: art, placedBy: placement)
        #expect(guess > Double(given.count) * 0.4 && guess < Double(given.count) * 2.5)
    }

    // MARK: Joins

    @Test func aPointIsBroughtToWhereItIsItsOwnImage() throws {
        let geometry = PatternGeometry(.doubleMirror, PatternCell(width: 100, height: 60))
        let right = geometry.move(PatternInstance(move: 1, across: 0, down: 0)), below = geometry.move(PatternInstance(move: 2, across: 0, down: 0))
        let start = CGPoint(x: 47, y: 12)
        let one = try #require(PlaneSymmetry.joined(start, underEach: [right]))
        #expect(close(one, CGPoint(x: 50, y: 12)) && one.applying(right) == one)
        #expect(close(try #require(PlaneSymmetry.joined(start, underEach: [right, below])), CGPoint(x: 50, y: 30)))
        // The mirror on the other side is alongside: no such place.
        let left = geometry.move(PatternInstance(move: 1, across: -1, down: 0))
        #expect(PlaneSymmetry.joined(start, underEach: [right, left]) == nil)
        #expect(PlaneSymmetry.joined(start, underEach: [geometry.move(PatternInstance(move: 0, across: 1, down: 0))]) == nil)
        let glide = PatternGeometry(.glide, PatternCell(width: 100, height: 60)).moves[1]
        #expect(PlaneSymmetry.joined(start, underEach: [glide]) == nil)
        let turn = PatternGeometry(.sixTurn, PatternCell(size: 80)).moves[1]
        let center = try #require(PlaneSymmetry.joined(start, underEach: [turn]))
        #expect(close(center.applying(turn), center, 1e-9))
        #expect(PlaneSymmetry.joined(start, underEach: [turn, right]) == nil)
    }

    // MARK: Tiles

    private func blob(_ box: CGRect) -> CGPath { CGPath(roundedRect: box, cornerWidth: box.width / 3, cornerHeight: box.height / 3, transform: nil) }

    /// A tile has its cell's area, while no art overlaps, wherever the art
    /// pushes it.
    @Test func aTileHasItsCellsArea() {
        for layout in [PatternLayout.grid, .hexagon, .halfTurn, .glide, .doubleGlide, .pinwheel, .threeTurn, .sixTurn] {
            let geometry = Self.uneven(layout)
            // Over a side, clear of its corners and its middle, which may
            // be a turning point.
            let a = geometry.corners[0], b = geometry.corners[1]
            let spot = CGPoint(x: a.x + (b.x - a.x) * 0.28, y: a.y + (b.y - a.y) * 0.28)
            let art = blob(CGRect(x: spot.x - 7, y: spot.y - 6, width: 14, height: 12))
            #expect(geometry.overlaps(art: art).isEmpty, "\(layout)")
            let tile = geometry.tile(art: art)
            #expect(abs(PatternGeometry.area(tile) - geometry.cellArea) < geometry.cellArea * 1e-3, "\(layout)")
            #expect(tile.contains(CGPoint(x: spot.x, y: spot.y - 5)))
        }
    }

    /// Art can cross a glide axis, but not a mirror line, nor a turning
    /// point unless it is the same after the turn.
    @Test func artMayCrossAGlideAxisButNotAMirror() {
        let cell = PatternCell(width: 100, height: 60)
        let onAxis = blob(CGRect(x: -20, y: -10, width: 45, height: 20))
        #expect(PatternGeometry(.glide, cell).overlaps(art: onAxis).isEmpty)
        let onMirror = blob(CGRect(x: 40, y: -10, width: 22, height: 20))
        #expect(PatternGeometry(.mirror, cell).overlaps(art: onMirror) == [PatternInstance(move: 1, across: 0, down: 0)])
        let halfTurn = PatternGeometry(.halfTurn, cell)
        let round = CGPath(ellipseIn: CGRect(x: -8, y: 22, width: 16, height: 16), transform: nil)
        #expect(halfTurn.overlaps(art: round).isEmpty)
        let off = CGPath(ellipseIn: CGRect(x: -3, y: 22, width: 16, height: 16), transform: nil)
        #expect(halfTurn.overlaps(art: off).count == 1)
        // Its own slide counts.
        #expect(PatternGeometry(.grid, cell).overlaps(art: blob(CGRect(x: -60, y: -10, width: 120, height: 20))).count == 2)
    }

    @Test func anAreaLeavesOutHoles() {
        let path = CGMutablePath()
        path.addRect(CGRect(x: 0, y: 0, width: 10, height: 10))
        path.addRect(CGRect(x: 5, y: 5, width: 10, height: 10))
        #expect(abs(PatternGeometry.area(path) - 175) < 1e-6)
        let ring = CGPath(rect: CGRect(x: 0, y: 0, width: 10, height: 10), transform: nil)
            .subtracting(CGPath(rect: CGRect(x: 2, y: 2, width: 4, height: 4), transform: nil))
        #expect(abs(PatternGeometry.area(ring) - 84) < 1e-6)
    }

    // MARK: Colorings

    @Test func oneColoringIsEverywhere() {
        #expect(ColoringMap.one.coloring(of: PatternInstance(move: 3, across: -7, down: 12)) == 0)
    }

    /// Two on Grid and three on Hexagon, each neighbor of another coloring,
    /// and the same rule from every instance.
    @Test func aColoringFollowsItsRule() {
        let board = ColoringMap(count: 2, moves: [[0, 1]], across: [1, 0], down: [1, 0])
        let three = ColoringMap(count: 3, moves: [[0, 1, 2]], across: [1, 2, 0], down: [2, 0, 1])
        for across in -4...4 {
            for down in -4...4 {
                let here = PatternInstance(move: 0, across: across, down: down)
                #expect(board.coloring(of: here) == abs(across + down) % 2)
                for neighbor in PatternGeometry(.hexagon, PatternCell(width: 90, height: 80)).neighbors {
                    let there = PatternInstance(move: 0, across: across + neighbor.across, down: down + neighbor.down)
                    #expect(three.coloring(of: here) != three.coloring(of: there))
                }
            }
        }
    }
}
