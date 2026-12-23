import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Joins: points of a path held to a pattern's lines and to their own images
/// (docs/pattern-designer.md, "Joins").
struct PatternJoinTests {
    private static let frame = CGSize(width: 640, height: 360)
    private static let center = CGPoint(x: 320, y: 180)
    private static let toFrame = CGAffineTransform(translationX: 320, y: 180)

    private func plane(_ layout: PatternLayout, _ cell: PatternCell = PatternCell(width: 100, height: 60, size: 80), at center: CGPoint = center) -> PatternPlane {
        PatternPlane(geometry: PatternGeometry(layout, cell), center: center)
    }

    private func control(_ points: [CGPoint], closed: Bool = true) -> EffectControl {
        var control = EffectControl(kind: .path)
        control.setPath(FreePath(vertices: points.map { FreePath.Vertex($0) }, closed: closed), at: .zero)
        return control
    }

    /// The layouts' mirror lines and turning points, as places in the frame.
    private func mirrors(_ plane: PatternPlane) -> [(instance: PatternInstance, point: CGPoint, direction: CGVector)] {
        plane.geometry.symmetries().compactMap {
            guard case .mirror(let point, let direction) = $0.symmetry else { return nil }
            return ($0.instance, CGPoint(x: point.x + plane.center.x, y: point.y + plane.center.y), direction)
        }
    }

    private func distance(_ point: CGPoint, from line: (instance: PatternInstance, point: CGPoint, direction: CGVector)) -> Double {
        let from = point - line.point
        return abs(Double(from.dx * line.direction.dy - from.dy * line.direction.dx))
    }

    /// In every layout, a point put on a line or a turning point is found
    /// there, and stays on it as the cell changes size, by the shortest way.
    @Test(arguments: PatternLayout.allCases) func aPointStaysOnWhatItIsJoinedTo(_ layout: PatternLayout) throws {
        let plane = plane(layout), larger = self.plane(layout, PatternCell(width: 140, height: 90, size: 117), at: CGPoint(x: 330, y: 171))
        for (_, symmetry) in plane.geometry.symmetries() {
            let place: CGPoint
            switch symmetry {
            case .turn(let center, _): place = center
            // Off the middle, where other lines are likelier to cross.
            case .mirror(let point, let direction): place = point + direction * 3.21
            default: continue
            }
            var control = control([place, CGPoint(x: 11, y: 7), CGPoint(x: -9, y: 13)])
            let path = control.freePath(at: .zero)
            let met = plane.met([0], of: path, [], toFrame: Self.toFrame)
            control.join(met, count: 3)
            #expect(control.isJoined(0) && !control.isJoined(1), "\(symmetry)")
            let there = plane.joining(control.freePath(at: .zero), control.joins, toFrame: Self.toFrame)
            #expect((there.vertices[0].point - place).length < 0.01)
            let moved = larger.joining(control.freePath(at: .zero), control.joins, toFrame: Self.toFrame)
            let at = moved.vertices[0].point.applying(Self.toFrame)
            for join in control.joins {
                let image = try #require(larger.move(join.instance))
                #expect((at.applying(image) - at).length < 1e-9, "\(symmetry)")
            }
            #expect(moved.vertices[1].point == path.vertices[1].point)
        }
    }

    @Test func twoCrossingLinesHoldAPointWhereTheyCross() throws {
        // Three mirrors round a triangle.
        let plane = plane(.kaleidoscope), lines = mirrors(plane)
        #expect(lines.count >= 2)
        let (a, b) = (lines[0], lines[1])
        var control = control([.zero, CGPoint(x: 5, y: 0), CGPoint(x: 0, y: 5)])
        control.join([PatternMeeting(point: 0, instance: a.instance), PatternMeeting(point: 0, instance: b.instance)], count: 3)
        let at = plane.joining(control.freePath(at: .zero), control.joins, toFrame: Self.toFrame).vertices[0].point.applying(Self.toFrame)
        #expect(distance(at, from: a) < 1e-9 && distance(at, from: b) < 1e-9)
        // A third is only a snap.
        let path = plane.joining(control.freePath(at: .zero), control.joins, toFrame: Self.toFrame)
        #expect(plane.met([0], of: path, control.joins, toFrame: Self.toFrame).isEmpty)
    }

    /// A side that is another's image takes its curve along, whichever
    /// way round it runs.
    @Test func aStretchIsItsSourcesImage() throws {
        let plane = plane(.grid), right = PatternInstance(move: 0, across: 1, down: 0)
        // The left side bulges; the right one is its image a cell across.
        var control = control([CGPoint(x: -50, y: -30), CGPoint(x: 44, y: -25), CGPoint(x: 60, y: 30), CGPoint(x: -50, y: 30)])
        var path = control.freePath(at: .zero)
        path.vertices[3].outTangent = CGVector(dx: 12, dy: -10)
        path.vertices[0].inTangent = CGVector(dx: -8, dy: 14)
        control.setPath(path, at: .zero)
        control.join([PatternMeeting(point: 1, instance: right, source: .own(0)), PatternMeeting(point: 2, instance: right, source: .own(3))], count: 4)
        let joined = plane.joining(control.freePath(at: .zero), control.joins, toFrame: Self.toFrame)
        #expect((joined.vertices[1].point - CGPoint(x: 50, y: -30)).length < 1e-9)
        #expect((joined.vertices[2].point - CGPoint(x: 50, y: 30)).length < 1e-9)
        let out = joined.vertices[1].outTangent, back = joined.vertices[2].inTangent
        #expect(abs(out.dx + 8) < 1e-9 && abs(out.dy - 14) < 1e-9)
        #expect(abs(back.dx - 12) < 1e-9 && abs(back.dy + 10) < 1e-9)
    }

    @Test func itsOwnImagesPlaceIsFound() {
        let plane = plane(.grid)
        let path = control([CGPoint(x: -50, y: -30), CGPoint(x: 50, y: -30), CGPoint(x: 3, y: 30)]).freePath(at: .zero)
        let met = plane.met([1], of: path, [], toFrame: Self.toFrame)
        #expect(met.count == 1 && met[0].source == .own(0))
        // Not the other way round as well.
        var held = control(path.vertices.map(\.point))
        held.join(met, count: 3)
        #expect(plane.met([0], of: held.freePath(at: .zero), held.joins, toFrame: Self.toFrame).isEmpty)
    }

    /// IDs outlast adding, removing and turning round the points.
    @Test func joinsFollowTheirPoints() {
        var control = control([.zero, CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 10), CGPoint(x: 0, y: 10)])
        let line = PatternInstance(move: 1, across: 0, down: 0)
        control.join([PatternMeeting(point: 2, instance: line), PatternMeeting(point: 3, instance: PatternInstance(move: 0, across: 1, down: 0), source: .own(0))], count: 4)
        control.mapPath { $0.split(segment: 0, at: 0.5) }
        #expect(control.isJoined(3) && control.isJoined(4) && !control.isJoined(1) && control.pointIDs.count == 5)
        control.mapPath { $0.remove(1) }
        #expect(control.isJoined(2) && control.isJoined(3))
        control.mapPath { $0 = PenTool.reversed($0) }
        #expect(control.isJoined(0) && control.isJoined(1))
        // The source goes, and what was its image is let go of.
        control.mapPath { $0.remove(3) }
        #expect(!control.isJoined(0) && control.isJoined(1) && control.joins.count == 1)
        control.releaseJoins(of: [1])
        #expect(control.joins.isEmpty && control.pointIDs.count == 3)
    }

    /// Its keyframes move it, and the Join has the last word.
    @Test func aKeyframedPointStaysOnItsLine() throws {
        let plane = plane(.kaleidoscope), line = mirrors(plane)[0]
        var effect = PatternFixture.path([.zero, CGPoint(x: 20, y: 0), CGPoint(x: 0, y: 20)])
        effect.changeControl(.path) { control in
            control.number.setAnimated(true, at: .zero)
            var path = control.freePath(at: .zero)
            path.vertices[0].point = CGPoint(x: 9, y: -14)
            control.setPath(path, at: CMTime(value: 1, timescale: 1))
            control.join([PatternMeeting(point: 0, instance: line.instance)], count: 3)
        }
        let turned = PatternFixture.transform(position: CGVector(dx: 6, dy: 3), rotation: 25)
        for at in [0.0, 0.4, 1] {
            let time = CMTime(seconds: at, preferredTimescale: 600), stack = [effect, turned]
            let joined = stack.joined(in: plane, anchorPoint: AnimatedValue(.zero), at: time, center: Self.center)
            let matrix = try #require(StackFolding.placement(after: 0, effects: stack, anchorPoint: AnimatedValue(.zero), at: time, center: Self.center))
            let path = try #require(joined[0].control(.path)).freePath(at: time)
            let place = path.vertices[0].point.applying(Self.toFrame.concatenating(matrix))
            #expect(distance(place, from: line) < 1e-9)
            #expect(path.vertices[1].point == CGPoint(x: 20, y: 0))
        }
    }

    // MARK: In a project

    private func joinedProject() -> (project: EditingProject, id: UUID, clip: UUID) {
        var effect = PatternFixture.path([CGPoint(x: -50, y: -30), CGPoint(x: 50, y: -30), CGPoint(x: 0, y: 30)])
        effect.changeControl(.path) { $0.join([PatternMeeting(point: 1, instance: PatternInstance(move: 0, across: 1, down: 0), source: .own(0))], count: 3) }
        let (project, id) = PatternMeasuringTests.project([[effect]]) { $0.cell.setNumbers(.cellSize, [100, 60], at: .zero) }
        return (project, id, project.timeline(id: id)!.layers[0].clips[0].id)
    }

    @Test func aSplitKeepsThemAndACopyDoesNot() {
        var (project, id, clip) = joinedProject()
        let original = project.timeline(id: id)!.layers[0].clips[0]
        #expect(original.duplicated().effects.allSatisfy { !$0.hasJoins })
        project.updateTimeline(id) { $0.layers[0].clips.splitClip(clip, at: CMTime(value: 1, timescale: 2)) }
        #expect(project.timeline(id: id)?.joinedPointCount == 2)
        // The whole pattern's copy is the same picture.
        let copy = project.duplicateTimeline(id)
        #expect(copy.flatMap { project.timeline(id: $0)?.joinedPointCount } == 2)
    }

    @Test func anotherLayoutLetsGo() {
        var (project, id, _) = joinedProject()
        project.editPattern(id) { $0.cell.setNumbers(.cellSize, [120, 60], at: .zero) }
        #expect(project.timeline(id: id)?.joinedPointCount == 1)
        project.editPattern(id) { $0.layout = .hexagon }
        #expect(project.timeline(id: id)?.joinedPointCount == 0)
    }

    @Test func theyAreSaved() throws {
        let effect = joinedProject().project.timelines.last!.layers[0].clips[0].effects[0]
        let control = try #require(effect.control(.path))
        let entry = try JSONDecoder().decode(ProjectFile.ControlEntry.self, from: JSONEncoder().encode(ProjectFile.ControlEntry(control)))
        #expect(entry.control(in: .path) == control)
    }

    // MARK: Whole pieces

    /// A whole shape, or a whole clip, that meets a line is held to it: it
    /// stays as the cell and its own size change, slides under a drag, and
    /// comes away with snapping lifted.
    @Test(arguments: [false, true], [PatternLayout.kaleidoscope, .halfTurn]) func aWholePieceIsHeld(shape: Bool, layout: PatternLayout) throws {
        let effect = PatternFixture.effect(.rectangle, [.shapeSize: [30, 20], .shapePosition: [4, 3]])
        let (project, id) = PatternMeasuringTests.project([[effect]], layout: layout)
        let timeline = try #require(project.timeline(id: id)), plane = try #require(timeline.patternPlane(at: .zero))
        var clip = timeline.layers[0].clips[0]
        let set: any ViewerHandleSet = shape ? ShapeHandles(effectID: effect.id) : TransformHandles()
        let handle = shape ? ShapeHandles.Part.center.handle : HandleID.move
        var added: Effect?
        func context() -> HandleContext {
            HandleContext(
                clip: clip, sourceTime: .zero, frameSize: timeline.frameSize,
                pictureRect: TransformHandles.pictureRect(of: clip, in: project, frameSize: timeline.frameSize, pictureSize: nil, at: .zero),
                selectedEffectID: shape ? effect.id : nil, newTransform: added, plane: plane
            )
        }
        func corners(_ clip: TimelineClip) -> [CGPoint] {
            var now = context()
            now.clip = now.held(clip)
            return set.snapFeatures(handle, now).filter { $0.normal == nil }.map(\.place)
        }
        func drag(by change: CGVector, lifted: Bool = false) {
            added = TransformHandles.newTransform(for: clip)
            let start = corners(clip)[8]
            var drag = HandleDrag(handle: handle, start: start)
            drag.move(to: start + change, about: nil, holdingWithin: 0)
            var snap = SnapDrag(
                targets: PatternSnapTargets.gather(plane, art: [], dragging: clip.id, moving: [], path: nil) { _ in nil },
                images: PatternSnapTargets.images(plane), reach: 5
            )
            if lifted { snap.setCommand(true) }
            if let edit = snap.edit(drag, context(), by: set).edit { clip = edit.applied(to: clip) }
        }
        // Its top left corner to a line, or to the point the layout turns
        // about, but for two pixels.
        let goal: CGPoint
        if layout == .kaleidoscope {
            goal = mirrors(plane)[0].point + mirrors(plane)[0].direction * 5.3
        } else {
            goal = try #require(plane.geometry.symmetries().compactMap { one -> CGPoint? in
                if case .turn(let center, _) = one.symmetry { CGPoint(x: center.x + plane.center.x, y: center.y + plane.center.y) } else { nil }
            }.first)
        }
        drag(by: goal + CGVector(dx: 1.5, dy: 1) - corners(clip)[0])
        #expect(clip.joinCount > 0, "\(clip.effects.map(\.kind))")
        func isHeld(_ clip: TimelineClip, in plane: PatternPlane) -> Bool {
            var now = context()
            now.plane = plane
            now.clip = now.held(clip)
            return !plane.meetings(set.snapFeatures(handle, now).filter { $0.normal == nil }.map(\.place)).isEmpty
        }
        #expect(isHeld(clip, in: plane))
        // The lines move, and it with them.
        let larger = PatternPlane(geometry: PatternGeometry(layout, PatternCell(width: 143, height: 97, size: 131)), center: CGPoint(x: 311, y: 190))
        #expect(isHeld(clip, in: larger))
        // Pulled with snapping on it goes no farther than it can.
        drag(by: CGVector(dx: 31, dy: 44))
        #expect(isHeld(clip, in: plane) && clip.joinCount > 0)
        if shape {
            // Its corner is held, whatever its size.
            var grown = clip
            grown.effects[0].changeControl(.shapeSize) { $0.number = AnimatedValue(ComponentValue(values: [60, 44])) }
            #expect(isHeld(grown, in: plane))
        }
        let control = try #require(clip.effects.flatMap(\.controls).first { !$0.holds.isEmpty })
        let entry = try JSONDecoder().decode(ProjectFile.ControlEntry.self, from: JSONEncoder().encode(ProjectFile.ControlEntry(control)))
        #expect(entry.control(in: shape ? .rectangle : .transform)?.holds == control.holds)
        #expect(clip.duplicated().effects.allSatisfy { !$0.hasJoins })
        drag(by: CGVector(dx: 31, dy: 44), lifted: true)
        #expect(clip.joinCount == 0)
    }

    // MARK: Snapping

    @Test func snappingLooksAtTheLinesAndTheNeighbors() throws {
        let (project, id, _) = joinedProject()
        let timeline = try #require(project.timeline(id: id)), clip = timeline.layers[0].clips[0]
        let plane = try #require(timeline.patternPlane(at: .zero))
        let context = HandleContext(clip: clip, sourceTime: .zero, frameSize: timeline.frameSize, pictureRect: .zero, plane: plane)
        let located = try #require(PathHandles.locate(clip.effects[0].id, context))
        let targets = PatternSnapTargets.gather(plane, art: [], dragging: clip.id, moving: [2], path: located) { _ in nil }
        // Point 1 in the instance to the right is where point 2 is.
        #expect(targets.contains { $0.name == "Point 1, next instance" && ($0.place - CGPoint(x: 370, y: 150)).length < 1e-9 })
        #expect(!targets.contains { $0.name.hasPrefix("Point 3") })
        #expect(targets.contains { $0.name == "Side of the Cell" })
    }

    /// A drag that catches on a line makes a Join, one along it keeps it, and
    /// one with snapping lifted lets go.
    @Test func aDragJoinsAndReleases() throws {
        let effect = PatternFixture.path([.zero, CGPoint(x: 30, y: 0), CGPoint(x: 0, y: 25)])
        let (project, id) = PatternMeasuringTests.project([[effect]], layout: .kaleidoscope)
        let timeline = try #require(project.timeline(id: id)), plane = try #require(timeline.patternPlane(at: .zero))
        var clip = timeline.layers[0].clips[0]
        let line = mirrors(plane)[0], near = line.point + line.direction * 7.3
        let set = PathHandles(effectID: effect.id)
        func context() -> HandleContext {
            HandleContext(clip: clip, sourceTime: .zero, frameSize: timeline.frameSize, pictureRect: .zero, selectedEffectID: effect.id, plane: plane)
        }
        func place() -> CGPoint { PathHandles.locate(effect.id, context()).map { $0.frame($0.path.vertices[0].point) } ?? .zero }
        func drag(to end: CGPoint, lifted: Bool = false) throws {
            let start = place()
            var drag = HandleDrag(handle: PathHandles.Part.vertex(0).handle, start: start)
            drag.move(to: end, about: nil, holdingWithin: 0)
            let located = PathHandles.locate(effect.id, context())
            var snap = SnapDrag(
                targets: PatternSnapTargets.gather(plane, art: [], dragging: clip.id, moving: [0], path: located) { _ in nil },
                images: PatternSnapTargets.images(plane), reach: 6
            )
            if lifted { snap.setCommand(true) }
            let (edit, _) = snap.edit(drag, context(), by: set)
            if let edit { clip = edit.applied(to: clip) }
        }
        try drag(to: near + CGVector(dx: -line.direction.dy, dy: line.direction.dx) * 3)
        #expect(clip.effects[0].hasJoins)
        #expect(distance(place(), from: line) < 0.01)
        // Pulled off it with snapping on it only slides.
        let slid = near + line.direction * 11 + CGVector(dx: -line.direction.dy, dy: line.direction.dx) * 40
        try drag(to: slid)
        #expect(clip.effects[0].hasJoins && distance(place(), from: line) < 1e-6)
        // The arrows too.
        let nudged = try #require(set.nudge(PathHandles.Part.vertex(0).handle, .down, step: .large, context()))
        clip = nudged.applied(to: clip)
        #expect(clip.effects[0].hasJoins && distance(place(), from: line) < 1e-6)
        try drag(to: slid, lifted: true)
        #expect(!clip.effects[0].hasJoins)
        #expect((place() - slid).length < 1)
    }
}
