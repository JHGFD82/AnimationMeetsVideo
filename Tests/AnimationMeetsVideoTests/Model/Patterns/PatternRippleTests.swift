import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The waves that cross a pattern, without drawing them
/// (docs/pattern-ripples.md).
@Suite struct PatternRippleTests {
    /// A ripple that changes everything a ripple can, in part.
    static func ripple(_ source: RippleSource = .point, waves: Double = 1, _ more: [ControlKind: [Double]] = [:]) -> Effect {
        var ripple = Effect(kind: .patternRipple)
        ripple.changeControl(.rippleFrom) { $0.choice = source.rawValue }
        let values: [ControlKind: [Double]] = [
            .rippleWaves: [waves], .rippleLength: [430], .ripplePoint: [70, -40], .rippleAngle: [25], .rippleScale: [150], .rippleTurn: [30],
            .rippleMove: [12, 5], .rippleOpacity: [40], .rippleBrightness: [50],
        ]
        for (kind, value) in values.merging(more, uniquingKeysWith: { $1 }) { PatternSetupTests.set(kind, value, in: &ripple) }
        return ripple
    }

    /// A pattern of one shape, a second long.
    private func made(_ ripples: [Effect] = []) throws -> (project: EditingProject, id: UUID) {
        var project = EditingProject.empty
        let made = project.addNewPattern(like: project.rootTimelineID)
        let id = try #require(made)
        project.start(id, with: .dots)
        let frame = try #require(project.timeline(id: id)?.frameDuration)
        project.setLength(ofPattern: id, to: CMTimeMultiply(frame, multiplier: 24))
        project.editPattern(id) { $0.ripples = ripples }
        return (project, id)
    }

    /// Where instances are in a frame, turned how, in which color, and what
    /// is made of each: all there is to its picture.
    private func picture(_ pattern: Timeline, at time: CMTime) throws -> Set<[Int]> {
        let setup = try #require(pattern.pattern)
        let resolved = setup.resolved(at: time), geometry = resolved.geometry, coloring = resolved.coloring
        let ripples = setup.resolvedRipples(at: time, duration: pattern.waveDuration)
        // Only whole in the middle, away from the edge of those looked at.
        let shown = CGRect(x: -500, y: -500, width: 1000, height: 1000)
        return Set(geometry.instances(touching: shown.insetBy(dx: -900, dy: -900), art: geometry.cellBox, placedBy: resolved.offset).compactMap { instance -> [Int]? in
            let place = geometry.move(instance).concatenating(resolved.offset)
            guard shown.contains(geometry.cellMiddle.applying(place)) else { return nil }
            let change = ripples.change(of: instance, in: geometry, offset: resolved.offset, center: resolved.center)
            let numbers = [place.a, place.b, place.c, place.d, place.tx, place.ty].map(Double.init)
                + [change.scale, change.turn, Double(change.move.dx), Double(change.move.dy), change.opacity]
                + (0..<3).map { change.color.matrix[$0][$0] }
            return numbers.map { Int(($0 * 100).rounded()) } + [coloring.coloring(of: instance)]
        })
    }

    /// Numbers a hundredth apart may round to two sides, so an instance may
    /// be a step off.
    private func isAlike(_ a: Set<[Int]>, _ b: Set<[Int]>) -> Bool {
        a.count == b.count && a.subtracting(b).allSatisfy { one in b.contains { zip(one, $0).allSatisfy { abs($0 - $1) <= 1 } } }
    }

    // MARK: Loops

    /// A pattern that ripples as it scrolls or turns ends as it began, in
    /// every layout, with several ripples at once.
    @Test(arguments: PatternLayout.allCases, [RippleSource.point, .direction]) func aRipplingLoopEndsAsItBegan(_ layout: PatternLayout, source: RippleSource) throws {
        for loop in [PatternLoop.right, .up, .clockwise] {
            var (project, id) = try made([Self.ripple(source, waves: 2), Self.ripple(.point, waves: -1, [.rippleWidth: [60], .rippleLength: [300]])])
            project.editPattern(id) { $0.layout = layout; $0.cell.changeControl(.colorings) { $0.choice = ColoringCount.three.rawValue } }
            // Colors go round with a turn only where the layout's do.
            if loop == .clockwise { project.editPattern(id) { $0.cell.changeControl(.colorings) { $0.choice = ColoringCount.one.rawValue } } }
            let isSet = project.setLoop(loop, onPattern: id)
            #expect(isSet)
            let pattern = try #require(project.timeline(id: id))
            let first = try picture(pattern, at: .zero), last = try picture(pattern, at: pattern.duration)
            #expect(!first.isEmpty)
            #expect(isAlike(first, last), "\(layout) \(loop)")
            let middle = try picture(pattern, at: CMTimeMultiplyByRatio(pattern.duration, multiplier: 1, divisor: 4))
            #expect(!isAlike(first, middle), "\(layout) \(loop)")
        }
    }

    /// Random loops by itself, being each instance's own, but not with a
    /// scroll, which puts another in its place.
    @Test func randomLoopsWithoutAScroll() throws {
        var (project, id) = try made([Self.ripple(.random)])
        var pattern = try #require(project.timeline(id: id))
        #expect(try isAlike(picture(pattern, at: .zero), picture(pattern, at: pattern.duration)))
        project.setLoop(.right, onPattern: id)
        pattern = try #require(project.timeline(id: id))
        #expect(try !isAlike(picture(pattern, at: .zero), picture(pattern, at: pattern.duration)))
    }

    // MARK: The wave

    @Test func theWaveRestsBetweenAndTopsInTheMiddle() {
        var ripple = PatternRipple()
        ripple.length = 100
        ripple.width = 0.5
        func strength(_ x: Double) -> Double { ripple.strength(at: CGPoint(x: x, y: 0), of: .home) }
        #expect(strength(0) == 0 && strength(50) == 0 && strength(75) == 0 && strength(100) == 0)
        #expect(abs(strength(25) - 1) < 1e-12 && abs(strength(125) - 1) < 1e-12)
        #expect(abs(strength(12.5) - 0.5) < 1e-12)
        // It goes outward: a quarter on, the top is a quarter farther.
        ripple.phase = 0.25
        #expect(abs(strength(50) - 1) < 1e-12)
        ripple.amount = 0.3
        #expect(abs(strength(50) - 0.3) < 1e-12)
        // Straight waves go by one direction alone.
        ripple.source = .direction
        ripple.angle = 90
        #expect(abs(ripple.strength(at: CGPoint(x: 900, y: 50), of: .home) - 0.3) < 1e-9)
    }

    /// The numbers of a Random are spread out, and those of two differ.
    /// Fixed, since a project has to look the same on every Mac.
    @Test func randomMomentsAreSpreadAndFixed() {
        let instances = (0..<30).flatMap { a in (0..<30).map { PatternInstance(move: 0, across: a - 15, down: $0 - 15) } }
        let moments = instances.map { PatternRipple.moment(of: $0, order: 0) }
        for tenth in 0..<10 {
            let count = moments.count { Int($0 * 10) == tenth }
            #expect(count > 50 && count < 140, "\(tenth): \(count)")
        }
        let others = instances.map { PatternRipple.moment(of: $0, order: 1) }
        #expect(zip(moments, others).allSatisfy { $0 != $1 })
        // Worked out apart from the app.
        #expect(PatternRipple.moment(of: PatternInstance(move: 1, across: 2, down: -3), order: 0) == 0.09462246568970112)
    }

    // MARK: The change

    /// An instance at rest isn't touched, to the bit.
    @Test func noStrengthIsNoChange() {
        var change = InstanceChange(scale: 1.7, turn: 12, move: CGVector(dx: 3, dy: 4), opacity: 0.2)
        change.color = ColorChange(hue: 30, saturation: 50, tint: [1, 0, 0], amount: 20, brightness: 90)
        #expect(change.part(0) == .none && InstanceChange.none.matrix(about: CGPoint(x: 5, y: 6)).isIdentity)
        #expect(change.part(1) == change)
        let half = change.part(0.5)
        #expect(half.scale == 1.35 && half.turn == 6 && half.opacity == 0.6)
        // Its middle goes only where Move takes it.
        let middle = CGPoint(x: 20, y: -30), moved = middle.applying(change.matrix(about: middle))
        #expect(abs(moved.x - 23) < 1e-9 && abs(moved.y + 26) < 1e-9)
        // One that sets nothing has no rounding in its colors.
        #expect(PatternRipple(Effect(kind: .patternRipple), at: .zero, duration: nil)?.change == InstanceChange.none)
    }

    @Test func severalWorkTogether() {
        let a = InstanceChange(scale: 2, turn: 10, move: CGVector(dx: 1, dy: 0), opacity: 0.5)
        let b = InstanceChange(scale: 1.5, turn: -4, move: CGVector(dx: 0, dy: 2), opacity: 0.5)
        #expect(a.followed(by: b) == InstanceChange(scale: 3, turn: 6, move: CGVector(dx: 1, dy: 2), opacity: 0.25))
        #expect(a.followed(by: a).followed(by: a).scale == InstanceChange.largestScale)
        #expect(a.followed(by: .none) == a && InstanceChange.none.followed(by: a) == a)
    }

    // MARK: Still

    /// Waves move without a keyframe, so a pattern of shapes with them is
    /// no longer held as one picture.
    @Test func movingWavesArentStill() throws {
        func isStill(_ ripple: Effect) throws -> Bool {
            let (project, id) = try made([ripple])
            let pattern = try #require(project.timeline(id: id))
            #expect(project.isStillAtRest(pattern))
            return project.isStill(pattern)
        }
        #expect(try !isStill(Self.ripple()))
        #expect(try isStill(Self.ripple(waves: 0)))
        // Less than half a wave is none.
        #expect(try isStill(Self.ripple(waves: 0.4)))
        var ripple = Self.ripple()
        ripple.enabled = false
        #expect(try isStill(ripple))
        ripple = Self.ripple(waves: 0)
        ripple.changeControl(.rippleShift) { $0.number.setAnimated(true, at: .zero) }
        #expect(try !isStill(ripple))

        // One of a single frame has nowhere for them to go.
        var (project, id) = try made([Self.ripple()])
        let frame = try #require(project.timeline(id: id)?.frameDuration)
        project.setLength(ofPattern: id, to: frame)
        let pattern = try #require(project.timeline(id: id))
        #expect(project.isStill(pattern) && pattern.waveDuration == nil)
    }

    /// The viewer and renders see the waves: they are in what is drawn at
    /// each moment, and it comes round.
    @Test func whatIsDrawnFollowsTheWaves() throws {
        let (project, id) = try made([Self.ripple()])
        let pattern = try #require(project.timeline(id: id)), cell = try #require(pattern.cellClip)
        let stack = ClipStack(clip: cell, center: .zero, shift: .zero, frameDuration: pattern.frameDuration)
        var plan = PatternPlan(layout: .grid, cell: stack, frameSize: pattern.frameSize, outerFrame: pattern.frameSize, cutLayers: [])
        plan.waveDuration = pattern.waveDuration
        func drawn(_ time: CMTime) -> PatternDraw { plan.drawn(atRoot: time, in: ClipStack(clip: cell, center: .zero, shift: .zero)) }
        #expect(drawn(.zero).ripples.count == 1)
        #expect(drawn(.zero).keyText != drawn(pattern.frameDuration).keyText)
        #expect(drawn(.zero).keyText == drawn(pattern.duration).keyText)
        #expect(plan.animatedRanges.contains { $0.containsTime(pattern.frameDuration) })
        // Nor does adding one build the viewer's item again, but for the
        // pattern no longer being still.
        var other = project
        other.editPattern(id) { $0.ripples.append(Self.ripple(.random)) }
        #expect(StructureKey(project: other) == StructureKey(project: project))
        #expect(CompositionKey(project: other) != CompositionKey(project: project))
        other.editPattern(id) { $0.ripples = [] }
        #expect(StructureKey(project: other) != StructureKey(project: project))
    }

    // MARK: Edited and saved

    @Test func ripplesAreSaved() throws {
        var (project, id) = try made()
        func data(_ project: EditingProject) throws -> String {
            let setup = try #require(project.timeline(id: id)?.pattern)
            return String(decoding: try JSONEncoder().encode(ProjectFile.PatternEntry(setup)), as: UTF8.self)
        }
        #expect(try !data(project).contains("ripple"))
        var second = Self.ripple(.random, waves: -3)
        second.enabled = false
        second.changeControl(.rippleScale) { $0.number.setAnimated(true, at: .zero) }
        project.editPattern(id) { $0.ripples = [Self.ripple(), second] }
        let setup = try #require(project.timeline(id: id)?.pattern)
        let saved = try JSONEncoder().encode(ProjectFile.PatternEntry(setup))
        #expect(try JSONDecoder().decode(ProjectFile.PatternEntry.self, from: saved).pattern == setup)
    }

    /// Its numbers are keyframed as the cell's are, by which of the ripples
    /// they are, and the last keyframe goes with the pattern's end.
    @Test func itsNumbersAreKeyframed() throws {
        let ripples = [Self.ripple(), Self.ripple(.random)]
        var (project, id) = try made(ripples)
        let key = ParameterKey(timelineID: id, parameter: .patternRipple(.rippleAmount, rippleID: ripples[1].id))
        let end = try #require(project.timeline(id: id)?.duration), frame = try #require(project.timeline(id: id)?.frameDuration)
        project.editComponents(of: key) {
            $0 = AnimatedValue(ComponentValue(values: [0]), keyframes: [
                Keyframe(time: .zero, value: ComponentValue(values: [0])), Keyframe(time: end, value: ComponentValue(values: [80])),
            ])
        }
        #expect(project.components(of: key)?.keyframes.count == 2)
        #expect(project.timeline(id: id)?.pattern?.ripples[0].control(.rippleAmount)?.isAnimated == false)
        #expect(project.timeline(id: id)?.hasKeyframes == true && project.timeAxis(of: key) != nil)
        #expect(project.parameterTitle(of: key).hasSuffix("Ripple \u{B7} Amount"))
        let longer = CMTimeMultiply(frame, multiplier: 48)
        project.setLength(ofPattern: id, to: longer)
        #expect(project.components(of: key)?.keyframes.last?.time == longer)
    }

    /// A copy of the pattern has ripples of its own.
    @Test func aCopyHasItsOwn() throws {
        let (project, id) = try made([Self.ripple()])
        let pattern = try #require(project.timeline(id: id)), copy = pattern.duplicated()
        #expect(copy.pattern?.ripples.count == 1 && copy.pattern?.ripples[0].id != pattern.pattern?.ripples[0].id)
    }
}
