import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Points of one path held to those of another (docs/pattern-designer.md,
/// "Joins").
struct PatternOtherPathTests {
    private static let right = PatternInstance(move: 0, across: 1, down: 0)

    /// Two triangles in a Grid of 200 by 100 pixels, each on a layer of its
    /// own or both in one clip, the second scaled and turned with its clip:
    /// its first point is where the first's is, a cell to the right.
    private struct Rig {
        var project: EditingProject
        let id: UUID
        let first: UUID, second: UUID

        init(together: Bool = false, layout: PatternLayout = .grid) {
            let a = PatternFixture.path([CGPoint(x: -100, y: 10), CGPoint(x: -40, y: -20), CGPoint(x: -40, y: 30)])
            let b = PatternFixture.path([CGPoint(x: 100, y: 10), CGPoint(x: 40, y: 30), CGPoint(x: 40, y: -20)])
            (first, second) = (a.id, b.id)
            let turned = PatternFixture.transform(position: CGVector(dx: 5, dy: 3), scale: CGSize(width: 50, height: 80), rotation: 30)
            (project, id) = PatternMeasuringTests.project(together ? [[a, b]] : [[a], [b, turned]], layout: layout) {
                $0.cell.setNumbers(.cellSize, [200, 100], at: .zero)
            }
            if !together {
                // Under its Transform, for its first point to be there still.
                let goal = CGPoint(x: 420, y: 190)
                if let located = located(second), let place = located.toPath(goal) {
                    var path = located.path
                    path.vertices[0].point = place
                    project.editEffect(second, ofClip: clip(second)!.id, in: id) { $0.changeControl(.path) { $0.setPath(path, at: .zero) } }
                }
            }
        }

        func clip(_ effect: UUID) -> TimelineClip? {
            project.timeline(id: id)?.layers.flatMap(\.clips).first { $0.effects.contains { $0.id == effect } }
        }

        func context(_ effect: UUID) -> HandleContext? {
            guard let clip = clip(effect), let timeline = project.timeline(id: id) else { return nil }
            return HandleContext(
                clip: clip, sourceTime: .zero, frameSize: timeline.frameSize, pictureRect: .zero, selectedEffectID: effect, plane: timeline.patternPlane(at: .zero)
            )
        }

        func located(_ effect: UUID) -> PathHandles.Located? { context(effect).flatMap { PathHandles.locate(effect, $0) } }

        /// Its points in the frame's pixels, tangents too.
        func places(_ effect: UUID) -> [FreePath.Vertex] { located(effect).map { $0.path.applying($0.toFrame).vertices } ?? [] }

        /// A drag of a handle as the viewer makes one.
        mutating func drag(_ part: PathHandles.Part, of effect: UUID, by change: CGVector, snapping: Bool = true) throws {
            let context = try #require(context(effect)), located = try #require(located(effect)), plane = try #require(context.plane)
            let vertex = located.path.vertices[part.vertex]
            let start: CGPoint
            switch part {
            case .vertex: start = located.frame(vertex.point)
            case .tangent(_, .in): start = located.frame(vertex.inHandle)
            case .tangent(_, .out): start = located.frame(vertex.outHandle)
            }
            var drag = HandleDrag(handle: part.handle, start: start)
            drag.move(to: start + change, about: nil, holdingWithin: 0)
            var snap = SnapDrag(
                targets: PatternSnapTargets.gather(plane, art: [], dragging: context.clip.id, moving: [part.vertex], path: located) { _ in nil },
                images: PatternSnapTargets.images(plane), reach: 4
            )
            if !snapping { snap.setCommand(true) }
            let result = snap.edit(drag, context, by: PathHandles(effectID: effect))
            let edit = try #require(result.edit)
            let edited = edit.applied(to: context.clip)
            project.editHandledClip(context, to: edited, in: id) { $0 = edited }
        }

        /// Joins the second's first point to the first's, by a drag off it
        /// and one back to within the snap's reach.
        mutating func join() throws {
            try drag(.vertex(0), of: second, by: CGVector(dx: 0, dy: 15))
            try drag(.vertex(0), of: second, by: CGVector(dx: 1, dy: -14))
        }

        func joins(_ effect: UUID) -> [PatternJoin] { clip(effect)?.effects.first { $0.id == effect }?.control(.path)?.joins ?? [] }

        /// Where the drawing puts a path's points, as it is built.
        func drawn(_ effect: UUID, at time: CMTime = .zero) -> [CGPoint] {
            guard let timeline = project.timeline(id: id), let clip = clip(effect) else { return [] }
            let center = CGPoint(x: 320, y: 180)
            var stack = ClipStack(clip: clip, center: center, shift: .zero)
            stack.lattice = PatternLattice(timeline, paths: timeline.pathClips(for: clip).map { ClipStack(clip: $0, center: center, shift: .zero) })
            return Self.points(stack, at: time)
        }

        static func points(_ stack: ClipStack, at time: CMTime = .zero) -> [CGPoint] {
            var points: [CGPoint] = []
            for case .shape(let shape) in stack.resolve(atRoot: time).steps {
                shape.path.applyWithBlock { element in
                    if element.pointee.type == .moveToPoint || element.pointee.type == .addLineToPoint { points.append(element.pointee.points[0]) }
                }
            }
            return points
        }
    }

    private func near(_ a: CGPoint, _ b: CGPoint, _ off: Double = 1e-4) -> Bool { (a - b).length < off }

    @Test(arguments: [false, true]) func aDragJoinsTwoPathsAndEitherMovesBoth(together: Bool) throws {
        var rig = Rig(together: together)
        try rig.join()
        let join = try #require(rig.joins(rig.second).first)
        #expect(join.path == rig.first && join.instance == Self.right && rig.joins(rig.first).isEmpty)
        func isMet() -> Bool { near(rig.places(rig.second)[0].point, rig.places(rig.first)[0].point + CGVector(dx: 200, dy: 0)) }
        #expect(isMet())
        // The one it is held to.
        let was = rig.places(rig.second)
        try rig.drag(.vertex(0), of: rig.first, by: CGVector(dx: 12, dy: 21))
        #expect(isMet() && near(rig.places(rig.first)[0].point, CGPoint(x: 232, y: 211), 0.02))
        #expect(near(rig.places(rig.second)[1].point, was[1].point) && near(rig.places(rig.second)[2].point, was[2].point))
        // And the one held.
        let others = rig.places(rig.first)
        try rig.drag(.vertex(0), of: rig.second, by: CGVector(dx: -30, dy: -16))
        #expect(isMet() && near(rig.places(rig.first)[0].point, CGPoint(x: 202, y: 195), 1))
        #expect(near(rig.places(rig.first)[1].point, others[1].point) && rig.places(rig.first)[0].id == join.source)
        // Snapping lifted lets go, and the other stays.
        let left = rig.places(rig.first)
        try rig.drag(.vertex(0), of: rig.second, by: CGVector(dx: 25, dy: 25), snapping: false)
        #expect(rig.joins(rig.second).isEmpty && rig.places(rig.first) == left && !isMet())
    }

    /// Each has a point held to the other's, so neither can be worked out
    /// before the other.
    @Test func twoPathsCanHoldEachOther() throws {
        var rig = Rig(together: true)
        try rig.join()
        // The first's second point to the second's, across the other way.
        let goal = rig.places(rig.second)[1].point + CGVector(dx: -200, dy: 0), from = rig.places(rig.first)[1].point
        try rig.drag(.vertex(1), of: rig.first, by: goal + CGVector(dx: 1, dy: 1) - from)
        #expect(rig.joins(rig.first).map(\.path) == [rig.second])
        try rig.drag(.vertex(0), of: rig.first, by: CGVector(dx: 7, dy: 9))
        try rig.drag(.vertex(1), of: rig.second, by: CGVector(dx: -6, dy: 11))
        let a = rig.places(rig.first), b = rig.places(rig.second)
        #expect(near(b[0].point, a[0].point + CGVector(dx: 200, dy: 0)) && near(a[1].point, b[1].point + CGVector(dx: -200, dy: 0)))
        // A point is never held to what is held to it.
        let context = try #require(rig.context(rig.first)), located = try #require(rig.located(rig.first))
        let met = context.plane?.met([0], of: located.path, located.control.joins, toFrame: located.toFrame, own: rig.first)
        #expect(met?.isEmpty == true)
    }

    // MARK: Drawing

    /// The drawing has the held point where the handles do, in a frame drawn
    /// again from new values too, and changes while the other path does.
    @Test(arguments: [false, true]) func theDrawingFollowsTheOther(together: Bool) throws {
        var rig = Rig(together: together)
        try rig.join()
        if !together {
            // Before the Transform's step, which the handles count in.
            let path = try #require(rig.located(rig.second)).path.vertices[0].point
            #expect(near(rig.drawn(rig.second)[0], path + CGVector(dx: 320, dy: 180)))
        }
        let timeline = try #require(rig.project.timeline(id: rig.id)), clip = try #require(rig.clip(rig.second))
        let center = CGPoint(x: 320, y: 180)
        var stack = ClipStack(clip: clip, center: center, shift: .zero)
        stack.lattice = PatternLattice(timeline, paths: timeline.pathClips(for: clip).map { ClipStack(clip: $0, center: center, shift: .zero) })
        let drawn = DrawClip(content: .graphic, stack: stack, range: CMTimeRange(start: .zero, duration: PatternMeasuringTests.second), owner: clip.id)
        let before = Rig.points(stack)
        try rig.drag(.vertex(0), of: rig.first, by: CGVector(dx: 0, dy: 20))
        let clips = Dictionary([rig.clip(rig.first)!, rig.clip(rig.second)!].map { ($0.id, $0) }) { a, _ in a }
        let again = try #require(drawn.withValues(from: clips))
        #expect(Rig.points(again.stack) != before && Rig.points(again.stack) == rig.drawn(rig.second))
        // One built before the Join can't be drawn from values alone.
        var bare = drawn
        bare.stack.lattice = PatternLattice(timeline)
        #expect(bare.withValues(from: clips) == nil || together)
        // The other's keyframes are its own changes.
        #expect(stack.changingRanges.isEmpty)
        let other = try #require(rig.clip(rig.first))
        rig.project.editEffect(rig.first, ofClip: other.id, in: rig.id) { effect in
            effect.changeControl(.path) { control in
                control.number = AnimatedValue(control.number.value, keyframes: [Keyframe(time: .zero, value: control.number.value)])
                var path = control.freePath(at: .zero)
                path.vertices[0].point.y += 25
                control.setPath(path, at: CMTime(value: 1, timescale: 2))
            }
        }
        let moved = try #require(drawn.withValues(from: Dictionary(uniqueKeysWithValues: [(other.id, rig.clip(rig.first)!)])))
        if !together { #expect(moved.stack.changingRanges.count == 1 && moved.stack.animatedRanges.count == 1) }
        let half = CMTime(value: 1, timescale: 2)
        #expect(rig.drawn(rig.second, at: half) != rig.drawn(rig.second))
    }

    // MARK: Handles

    /// The pen's point on another path's image takes its handles, and either
    /// path's handle then moves both.
    @Test func thePenRunsOnFromAnotherPath() throws {
        var (project, id) = PatternMeasuringTests.project([[PatternFixture.solid(CGSize(width: 9, height: 9))]]) { $0.cell.setNumbers(.cellSize, [200, 100], at: .zero) }
        let setting = PenTool.Setting(timelineID: id, time: .zero)
        func press(_ state: inout PenState, at: CGPoint, to: CGPoint? = nil, caught: Bool = false) throws {
            let begun = try PenTool.begin(.place, on: state.target, state: state, in: project, setting).get()
            var stroke = PenTool.Stroke(action: .place, at: at, option: false)
            if let to {
                stroke.dragged = true
                stroke.move(to: to)
            }
            var outcome = PenTool.step(begun, stroke, setting)
            if caught { outcome?.joinPlaced(begun.target, setting, plane: project.timeline(id: id)?.patternPlane(at: .zero), dragged: to != nil) }
            outcome?.carryPaths(begun.target, from: begun.project, setting)
            guard let outcome else { return }
            (project, state) = (outcome.project, outcome.state)
        }
        func vertices(_ state: PenState) throws -> [FreePath.Vertex] {
            let target = try #require(state.target), located = try #require(PenTool.locate(target, in: project, setting))
            return located.path.applying(located.toFrame).vertices
        }
        var one = PenState()
        try press(&one, at: CGPoint(x: 0, y: 0))
        try press(&one, at: CGPoint(x: 100, y: 10), to: CGPoint(x: 125, y: 25))
        for drags in [false, true] {
            var two = PenState()
            try press(&two, at: CGPoint(x: -100, y: 10), to: drags ? CGPoint(x: -80, y: -14) : nil, caught: true)
            let target = try #require(two.target), other = try #require(one.target)
            #expect(target.effectID != other.effectID)
            let control = project.clipAndLayer(target.clipID, in: id)?.clip.effects.first { $0.id == target.effectID }?.control(.path)
            #expect(control?.joins.first?.path == other.effectID && control?.joins.first?.linksHandles == true)
            func isSame() throws -> Bool {
                let a = try vertices(one)[1], b = try vertices(two)[0]
                return hypot(a.outTangent.dx - b.outTangent.dx, a.outTangent.dy - b.outTangent.dy) < 1e-4
                    && hypot(a.inTangent.dx - b.inTangent.dx, a.inTangent.dy - b.inTangent.dy) < 1e-4 && near(a.point, b.point + CGVector(dx: 200, dy: 0))
            }
            let out = try vertices(one)[1].outTangent
            #expect(try isSame())
            #expect(drags ? out == CGVector(dx: 20, dy: -24) : out == CGVector(dx: 25, dy: 15))
            // The held one's handle, as an arrow's drag.
            let clip = try #require(project.clipAndLayer(target.clipID, in: id)?.clip)
            let context = try #require(PenTool.context(target, in: project, setting)), start = try vertices(two)[0]
            var drag = HandleDrag(handle: PathHandles.Part.tangent(0, .out).handle, start: start.outHandle)
            drag.move(to: start.outHandle + CGVector(dx: 9, dy: 4), about: nil, holdingWithin: 0)
            let edited = try #require(PathHandles(effectID: target.effectID).edit(drag, context)).applied(to: clip)
            project.editHandledClip(context, to: edited, in: id) { $0 = edited }
            #expect(try isSame())
            let now = try vertices(one)[1].outTangent
            #expect(abs(now.dx - out.dx - 9) < 1e-4 && abs(now.dy - out.dy - 4) < 1e-4, "\(now) \(out)")
        }
    }

    // MARK: Keeping them

    @Test func theyAreSavedAndCopied() throws {
        var rig = Rig()
        try rig.join()
        for id in [rig.first, rig.second] {
            let control = try #require(rig.clip(id)?.effects.first { $0.id == id }?.control(.path))
            #expect(control.pointIDs.count == 3)
            let entry = try JSONDecoder().decode(ProjectFile.ControlEntry.self, from: JSONEncoder().encode(ProjectFile.ControlEntry(control)))
            #expect(entry.control(in: .path) == control)
        }
        // A copy's go by its own paths.
        let copied = rig.project.duplicateTimeline(rig.id)
        let copy = try #require(copied.flatMap { rig.project.timeline(id: $0) })
        let paths = copy.layers.flatMap(\.clips).flatMap(\.effects).filter { $0.kind == .path }
        #expect(paths.count == 2 && paths[0].id != rig.first && paths[1].control(.path)?.joins.map(\.path) == [paths[0].id])
        let other = try #require(rig.project.timeline(id: rig.id)).duplicated()
        let two = other.layers.flatMap(\.clips).flatMap(\.effects).filter { $0.kind == .path }
        #expect(two[1].control(.path)?.joins.map(\.path) == [two[0].id])
        #expect(rig.clip(rig.second)?.duplicated().effects.allSatisfy { !$0.hasJoins && $0.controls.allSatisfy(\.pointIDs.isEmpty) } == true)
    }

    /// With the other gone the point is where its own path has it.
    @Test func withoutTheOtherItIsWhereItWas() throws {
        var rig = Rig()
        try rig.join()
        let place = rig.places(rig.second)[0].point, drawn = rig.drawn(rig.second)
        rig.project.updateTimeline(rig.id) { $0.layers.removeFirst() }
        #expect(near(rig.places(rig.second)[0].point, place))
        let now = rig.drawn(rig.second)
        #expect(!now.isEmpty && zip(now, drawn).allSatisfy { near($0, $1) })
    }
}
