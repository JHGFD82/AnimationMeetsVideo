import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Snapping in the plane, from features and targets to a correction.
@Suite struct SpatialSnappingTests {
    private func point(_ x: Double, _ y: Double, _ name: String = "") -> SnapFeature { .point(CGPoint(x: x, y: y), name: name) }
    private func line(_ a: (Double, Double), _ b: (Double, Double), _ name: String = "") -> SnapFeature {
        .line(from: CGPoint(x: a.0, y: a.1), to: CGPoint(x: b.0, y: b.1), name: name)
    }

    private func close(_ v: CGVector?, _ x: Double, _ y: Double) -> Bool {
        v.map { abs($0.dx - x) < 1e-6 && abs($0.dy - y) < 1e-6 } ?? false
    }

    @Test func aPointCatchesOnAPointStraightAndOnALineSquareToIt() {
        let moving = [MovingFeature(feature: point(0, 0))]
        #expect(close(SpatialSnapping.snap(moving, to: [point(3, 4)], reach: 5)?.correction, 3, 4))
        #expect(SpatialSnapping.snap(moving, to: [point(3, 4.1)], reach: 5) == nil)
        #expect(close(SpatialSnapping.snap(moving, to: [line((5, -100), (5, 100))], reach: 5)?.correction, 5, 0))
        #expect(SpatialSnapping.snap(moving, to: [line((5.1, -100), (5.1, 100))], reach: 5) == nil)
        // At an angle.
        #expect(close(SpatialSnapping.snap(moving, to: [line((-10, 14), (14, -10))], reach: 5)?.correction, 2, 2))
    }

    @Test func aPointWinsOverANearerLine() {
        let moving = [MovingFeature(feature: point(0, 0))]
        let snap = SpatialSnapping.snap(moving, to: [line((1, -9), (1, 9), "line"), point(-4, 0, "point")], reach: 5)
        #expect(close(snap?.correction, -4, 0))
        #expect(snap?.marks.map(\.name) == ["point"])
    }

    @Test func twoLinesThatCrossMakeAPoint() {
        let moving = [MovingFeature(feature: point(0, 0))]
        let level = line((-50, 4), (50, 4), "level"), upright = line((3, -50), (3, 50), "upright")
        let snap = SpatialSnapping.snap(moving, to: [level, upright], reach: 5)
        #expect(close(snap?.correction, 3, 4))
        #expect(snap?.marks.count == 2)
        // Two along each other don't.
        #expect(close(SpatialSnapping.snap(moving, to: [level, line((-50, -3), (50, -3))], reach: 5)?.correction, 0, -3))
        // Two places of the box, one on each line.
        let two = [MovingFeature(feature: point(0, 0)), MovingFeature(feature: point(100, 0))]
        #expect(close(SpatialSnapping.snap(two, to: [level, line((102, -50), (102, 50))], reach: 5)?.correction, 2, 4))
    }

    /// An edge at an angle catches points only along itself; a level one
    /// all the way across.
    @Test func anEdgeAtAnAngleEndsWhereItEnds() {
        let slanted = line((0, 0), (10, 10))
        #expect(SpatialSnapping.snap([MovingFeature(feature: point(6, 5))], to: [slanted], reach: 5) != nil)
        #expect(SpatialSnapping.snap([MovingFeature(feature: point(16, 15))], to: [slanted], reach: 5) == nil)
        #expect(SpatialSnapping.snap([MovingFeature(feature: point(16, 1))], to: [line((0, 0), (10, 0))], reach: 5) != nil)
    }

    @Test func anEdgeMeetsOnlyWhatItIsAlong() {
        let edge = [MovingFeature(feature: line((0, 0), (10, 10)))]
        #expect(close(SpatialSnapping.snap(edge, to: [line((102, 98), (200, 196))], reach: 5)?.correction, 2, -2))
        #expect(SpatialSnapping.snap(edge, to: [line((0, 7), (10, 7))], reach: 5) == nil)
        #expect(SpatialSnapping.snap(edge, to: [point(6, 6)], reach: 5) == nil)
    }

    /// A drag that moves things only along a line, or at a rate of their
    /// own, is brought as far as that takes.
    @Test func aHeldDragMeetsWhatItsLineRunsThrough() {
        let along = CGVector(dx: 0.5, dy: 0.5)
        let moving = [MovingFeature(feature: point(0, 0), across: along, down: along)]
        let onto = SpatialSnapping.snap(moving, to: [line((2, -9), (2, 9))], reach: 5)
        #expect(close(onto?.correction, 2, 2))
        #expect(close(SpatialSnapping.snap(moving, to: [point(3, 3)], reach: 9)?.correction, 3, 3))
        #expect(SpatialSnapping.snap(moving, to: [point(3, 2)], reach: 9) == nil)
        // An edge the drag doesn't move meets nothing.
        #expect(SpatialSnapping.snap([MovingFeature(feature: point(0, 0), across: .zero, down: .zero)], to: [point(0, 0)], reach: 9) == nil)
        // Half the pointer's rate: twice the drag, measured as dragged.
        let half = [MovingFeature(feature: point(0, 0), across: CGVector(dx: 0.5, dy: 0), down: CGVector(dx: 0, dy: 0.5))]
        #expect(close(SpatialSnapping.snap(half, to: [point(2, 0)], reach: 5)?.correction, 4, 0))
        #expect(SpatialSnapping.snap(half, to: [point(3, 0)], reach: 5) == nil)
    }

    // MARK: The art's own images

    private static func turn(_ degrees: Double, about c: CGPoint) -> CGAffineTransform {
        CGAffineTransform(translationX: -c.x, y: -c.y).concatenating(CGAffineTransform(rotationAngle: degrees * .pi / 180))
            .concatenating(CGAffineTransform(translationX: c.x, y: c.y))
    }
    /// A flip across the line x = `at`, slid `by` along it.
    private static func flip(at x: Double, by y: Double = 0) -> CGAffineTransform {
        CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 2 * x, ty: y)
    }

    @Test(arguments: [180.0, 120, 90, 60]) func aPlaceMeetsItsImageUnderATurnAtOnePoint(_ degrees: Double) throws {
        let g = Self.turn(degrees, about: CGPoint(x: 100, y: 50))
        let snap = SpatialSnapping.snap([MovingFeature(feature: point(97, 52))], to: [], images: [SnapImage(move: g, name: "next instance")], reach: 5)
        // A point on the middle of the turn is its own image.
        #expect(close(try #require(snap).correction, 3, -2))
        #expect(snap?.joined.count == 1)
        // Two different places: found where they do meet.
        let f = point(60, 40), h = point(60, 40).place, to = h.applying(g)
        let other = CGPoint(x: to.x + 2, y: to.y - 1)
        let pair = [MovingFeature(feature: .point(other, name: "f")), MovingFeature(feature: f)]
        let met = try #require(SpatialSnapping.snap(pair, to: [], images: [SnapImage(move: g, name: "")], reach: 20))
        let d = met.correction, join = try #require(met.joined.first)
        let one = pair[join.moving].place(after: d), two = pair[join.of].place(after: d).applying(g)
        #expect(hypot(one.x - two.x, one.y - two.y) < 1e-6)
    }

    @Test func aPlaceMeetsItsImageAtAMirrorAlongALineAndNeverAcrossAGlide() {
        let moving = [MovingFeature(feature: point(97, 20))]
        let mirror = SpatialSnapping.snap(moving, to: [], images: [SnapImage(move: Self.flip(at: 100), name: "")], reach: 5)
        #expect(close(mirror?.correction, 3, 0))
        #expect(SpatialSnapping.snap(moving, to: [], images: [SnapImage(move: Self.flip(at: 100, by: 30), name: "")], reach: 50) == nil)
        // Two places 30 apart along it do meet across the glide.
        let two = [MovingFeature(feature: point(97, 20)), MovingFeature(feature: point(97, 50))]
        let glide = SpatialSnapping.snap(two, to: [], images: [SnapImage(move: Self.flip(at: 100, by: 30), name: "")], reach: 5)
        #expect(close(glide?.correction, 3, 0))
        #expect(glide?.joined.first.map { $0.moving == 1 && $0.of == 0 } == true)
    }

    @Test func theArtAndItsSlidImageNeverComeNearer() {
        let slide = SnapImage(move: CGAffineTransform(translationX: 3, y: 0), name: "")
        #expect(SpatialSnapping.snap([MovingFeature(feature: point(0, 0))], to: [], images: [slide], reach: 50) == nil)
    }

    /// Resizing moves one edge against the other, which then meets the
    /// slid image of the one that stays.
    @Test func anEdgeResizedMeetsTheSlidImageOfTheOther() throws {
        let slide = SnapImage(move: CGAffineTransform(translationX: 100, y: 0), name: "next instance")
        let left = MovingFeature(feature: line((0, 0), (0, 50), "Left Edge"), across: .zero, down: .zero)
        let right = MovingFeature(feature: line((97, 0), (97, 50), "Right Edge"))
        let snap = try #require(SpatialSnapping.snap([left, right], to: [], images: [slide], reach: 5))
        #expect(close(snap.correction, 3, 0))
        #expect(snap.marks.first?.name == "Left Edge, next instance")
        #expect(snap.joined.first.map { $0 == (1, 0, 0) } == true)
    }

    /// Of a target and an own image as near, the image, which makes a Join.
    @Test func theArtsOwnImageWinsATie() {
        let g = Self.turn(180, about: .zero)
        let snap = SpatialSnapping.snap([MovingFeature(feature: point(2, 0))], to: [point(0, 0, "other")], images: [SnapImage(move: g, name: "")], reach: 5)
        #expect(snap?.joined.count == 1)
    }

    /// Whatever is found does meet, for places, moves and rates at random.
    @Test func whatIsCaughtMeets() {
        var random = SeededGenerator(state: 5)
        func number(_ range: ClosedRange<Double>) -> Double { Double.random(in: range, using: &random) }
        var found = 0
        for _ in 0..<3000 {
            let moving = (0..<3).map { _ in
                MovingFeature(
                    feature: point(number(-20...20), number(-20...20)),
                    across: CGVector(dx: number(-1...1), dy: number(-1...1)), down: CGVector(dx: number(-1...1), dy: number(-1...1))
                )
            }
            let g = Self.turn(number(0...360), about: CGPoint(x: number(-20...20), y: number(-20...20)))
            let targets = [point(number(-20...20), number(-20...20)), line((number(-20...20), -30), (number(-20...20), 30))]
            guard let snap = SpatialSnapping.snap(moving, to: targets, images: [SnapImage(move: g, name: "")], reach: 6) else { continue }
            found += 1
            let d = snap.correction
            if let join = snap.joined.first {
                let one = moving[join.moving].place(after: d), two = moving[join.of].place(after: d).applying(g)
                #expect(hypot(one.x - two.x, one.y - two.y) < 1e-5)
            } else {
                let on = moving.contains { feature in
                    let p = feature.place(after: d)
                    return targets.contains { target in
                        let gap = p - target.place
                        return target.normal.map { abs(gap.dx * $0.dx + gap.dy * $0.dy) < 1e-5 } ?? (gap.length < 1e-5)
                    }
                }
                #expect(on)
            }
        }
        #expect(found > 1000)
    }
}

/// Drags of the handles, brought onto what they catch on.
@Suite struct SnapDragTests {
    private let frame = CGSize(width: 1920, height: 1080)

    private func rectangle(_ size: [Double], at position: [Double] = [0, 0]) -> Effect {
        var effect = Effect(kind: .rectangle)
        effect.changeControl(.shapeSize) { $0.linked = false; $0.number = AnimatedValue(ComponentValue(values: size)) }
        effect.changeControl(.shapePosition) { $0.number = AnimatedValue(ComponentValue(values: position)) }
        return effect
    }

    private func transform(position: [Double] = [0, 0], scale: [Double] = [100, 100], rotation: Double = 0) -> Effect {
        var effect = Effect(kind: .transform)
        effect.changeControl(.position) { $0.number = AnimatedValue(ComponentValue(values: position)) }
        effect.changeControl(.scale) { $0.number = AnimatedValue(ComponentValue(values: scale)) }
        effect.changeControl(.rotation) { $0.number = AnimatedValue(ComponentValue(values: [rotation])) }
        return effect
    }

    private func context(_ effects: [Effect], selected: UUID? = nil) -> HandleContext {
        var clip = TimelineClip(source: .graphic, startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 10, timescale: 1))
        clip.effects = effects
        let rect = TransformHandles.pictureRect(of: clip, in: .empty, frameSize: frame, pictureSize: nil, at: .zero)
        return HandleContext(
            clip: clip, sourceTime: .zero, frameSize: frame, pictureRect: rect, selectedEffectID: selected,
            newTransform: TransformHandles.newTransform(for: clip)
        )
    }

    private func drag(_ handle: HandleID, from start: CGPoint, by d: CGVector, shift: Bool = false) -> HandleDrag {
        var drag = HandleDrag(handle: handle, start: start, shift: shift)
        drag.now = start + d
        return drag
    }

    private func guide(x: Double) -> SnapFeature { TimelineGuide(axis: .vertical, position: x).snapTarget(in: frame) }
    private func guide(y: Double) -> SnapFeature { TimelineGuide(axis: .horizontal, position: y).snapTarget(in: frame) }

    private func corners(_ clip: TimelineClip, _ context: HandleContext) -> [CGPoint] {
        TransformHandles.corners(TransformHandles.fold(clip, context), context.pictureRect)
    }

    @Test func aMoveLandsOnAGuideBetweenPixelsAndKeepsTheOtherWhole() throws {
        let c = context([rectangle([400, 200])])
        // Its left edge is at 760; the guide at 820.25.
        let snap = SnapDrag(targets: [guide(x: 820.25)], reach: 8)
        let (edit, marks) = snap.edit(drag(.move, from: c.center, by: CGVector(dx: 57.3, dy: 21.4)), c, by: TransformHandles())
        let clip = try #require(edit).applied(to: c.clip)
        let box = corners(clip, c)
        #expect(abs(box[0].x - 820.25) < 1e-4)
        #expect(abs(box[0].y - (440 + 21)) < 1e-6)
        #expect(marks.map(\.name) == ["Guide"])
        #expect(clip.effects.count == 2)
    }

    @Test func outOfReachItGoesInWholePixels() throws {
        let c = context([rectangle([400, 200])])
        let snap = SnapDrag(targets: [guide(x: 820.25)], reach: 8)
        let (edit, marks) = snap.edit(drag(.move, from: c.center, by: CGVector(dx: 45.3, dy: 0)), c, by: TransformHandles())
        #expect(abs(corners(try #require(edit).applied(to: c.clip), c)[0].x - 805) < 1e-6)
        #expect(marks.isEmpty)
    }

    /// Shift keeps a move to one axis, which snapping doesn't take it off.
    @Test func shiftKeepsTheAxis() throws {
        let c = context([rectangle([400, 200])])
        let snap = SnapDrag(targets: [guide(x: 820), guide(y: 444)], reach: 8)
        let (edit, _) = snap.edit(drag(.move, from: c.center, by: CGVector(dx: 57, dy: 3), shift: true), c, by: TransformHandles())
        let box = corners(try #require(edit).applied(to: c.clip), c)
        #expect(abs(box[0].x - 820) < 1e-4 && abs(box[0].y - 440) < 1e-6)
    }

    /// A proportional scale stays proportional, on a turned, unevenly
    /// scaled clip too, and the corner lands on the line.
    @Test(arguments: [0.0, 27]) func aScaleStaysProportional(_ rotation: Double) throws {
        let c = context([rectangle([400, 200]), transform(position: [30, -20], scale: [120, 80], rotation: rotation)])
        let corner = corners(c.clip, c)[2]
        let pulled = drag(.scale(.bottomRight), from: corner, by: CGVector(dx: 37, dy: 18))
        let free = try #require(TransformHandles().edit(pulled, c)).applied(to: c.clip)
        let line = Double(corners(free, c)[2].x) + 3.3
        let (edit, marks) = SnapDrag(targets: [guide(x: line)], reach: 8).edit(pulled, c, by: TransformHandles())
        let clip = try #require(edit).applied(to: c.clip)
        #expect(abs(corners(clip, c)[2].x - line) < 1e-3)
        #expect(marks.count == 1)
        let scale = try #require(clip.effects.last?.control(.scale)?.values(at: .zero))
        // As near as a scale in tenths of a percent keeps it.
        #expect(abs(scale[0] / scale[1] - 1.5) < 2e-3)
    }

    /// A shape's size grows from its middle: its right edge goes to the
    /// guide, and its left as far the other way.
    @Test func aResizedShapesEdgeLandsOnAGuide() throws {
        let shape = rectangle([400, 200])
        let c = context([shape], selected: shape.id)
        let set = ShapeHandles(effectID: shape.id)
        let (edit, _) = SnapDrag(targets: [guide(x: 1200.5)], reach: 8)
            .edit(drag(ShapeHandles.Part.width.handle, from: CGPoint(x: 1160, y: 540), by: CGVector(dx: 38, dy: 5)), c, by: set)
        let size = try #require(edit?.applied(to: c.clip).effect(id: shape.id)?.control(.shapeSize)?.values(at: .zero))
        #expect(abs(size[0] - 481) < 1e-4 && size[1] == 200)
    }

    @Test func aPathsPointLandsOnACornerAndThoseWithItGoAsFar() throws {
        var path = Effect(kind: .path)
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100)]
        path.changeControl(.path) { $0.setPath(FreePath(vertices: points.map { FreePath.Vertex($0) }, closed: true), at: .zero) }
        var c = context([path], selected: path.id)
        c.picked = PathHandles.Part.vertex(0).handle
        c.pickedPoints = [0, 1]
        let (edit, marks) = SnapDrag(targets: [.point(CGPoint(x: 980.5, y: 560.5), name: "Corner")], reach: 8)
            .edit(drag(PathHandles.Part.vertex(0).handle, from: c.center, by: CGVector(dx: 17, dy: 18)), c, by: PathHandles(effectID: path.id))
        let moved = try #require(edit?.applied(to: c.clip).effect(id: path.id)?.control(.path)?.freePath(at: .zero))
        #expect(moved.vertices.map(\.point) == [CGPoint(x: 20.5, y: 20.5), CGPoint(x: 120.5, y: 20.5), CGPoint(x: 100, y: 100)])
        #expect(marks.map(\.name) == ["Corner"])
    }

    @Test func optionAndTheLoupeCatchOnNothing() {
        let c = context([rectangle([400, 200])])
        let snap = SnapDrag(targets: [guide(x: 762)], reach: 8)
        for isFine in [true, false] {
            var d = drag(.move, from: c.center, by: CGVector(dx: 1, dy: 0))
            d.fine = isFine
            d.option = !isFine
            #expect(snap.edit(d, c, by: TransformHandles()).marks.isEmpty)
        }
    }

    /// Command lifts it when pressed during a drag; held since the press it
    /// means something else until it is let go.
    @Test func commandLiftsItWhileHeld() {
        var fresh = SnapDrag(targets: [], reach: 8)
        #expect(fresh.setCommand(true) && fresh.isLifted)
        #expect(fresh.setCommand(false) && !fresh.isLifted)
        var held = SnapDrag(targets: [], reach: 8, commandHeld: true)
        #expect(!held.setCommand(true) && !held.isLifted)
        #expect(!held.setCommand(false) && !held.isLifted)
        #expect(held.setCommand(true) && held.isLifted)
    }

    @Test func theTargetsAreTheFrameGuidesAndOtherVisibleLayers() throws {
        var project = EditingProject.empty
        let id = project.rootTimelineID
        let first = project.addShapeLayer(.rectangle, to: id), second = project.addShapeLayer(.ellipse, to: id)
        let mine = try #require(first), other = try #require(second)
        project.setGuide(TimelineGuide(axis: .vertical, position: 300), in: id)
        func names(_ project: EditingProject, guides: Bool = true, visible: CGRect = CGRect(x: -100, y: -100, width: 4000, height: 4000)) -> Set<String> {
            Set(ViewerSnapTargets.gather(
                in: project, timelineID: id, at: .zero, excluding: mine.clipID, guides: guides, visible: visible, near: .zero, pictureSize: { _ in nil }
            ).map(\.name))
        }
        let otherEdge = "Left Edge of \(project.clipName(other.clipID, in: id))"
        #expect(names(project).isSuperset(of: ["Guide", "Left Edge of Frame", "Center of Frame", otherEdge]))
        #expect(!names(project, guides: false).contains("Guide"))
        #expect(!names(project).contains("Left Edge of \(project.clipName(mine.clipID, in: id))") || project.clipName(mine.clipID, in: id) == project.clipName(other.clipID, in: id))
        // Only what is in view.
        #expect(names(project, visible: CGRect(x: 310, y: 10, width: 20, height: 20)).isDisjoint(with: ["Guide", "Left Edge of Frame"]))
        // A layer switched off isn't there.
        project.editClip(other.clipID, in: id) { $0.enabled = false }
        #expect(!names(project).contains(otherEdge))
    }

    @Test func guidesAreSavedWithTheTimeline() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-guides-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var project = EditingProject.empty
        let id = project.rootTimelineID
        let guides = [TimelineGuide(axis: .vertical, position: 120.25), TimelineGuide(axis: .horizontal, position: -40)]
        for guide in guides { project.setGuide(guide, in: id) }
        let url = folder.appending(path: "Guides.amv")
        try await ProjectStore.save(project, to: url)
        let loaded = try await ProjectStore.load(from: url)
        #expect(loaded.project.timeline(id: id)?.guides == guides)
    }

    @Test func aGuideMovesInPlaceAndGoes() {
        var project = EditingProject.empty
        let id = project.rootTimelineID
        var guide = TimelineGuide(axis: .vertical, position: 10)
        project.setGuide(guide, in: id)
        guide.position = 20
        project.setGuide(guide, in: id)
        #expect(project.timeline(id: id)?.guides == [guide])
        guide.position = .nan
        project.setGuide(guide, in: id)
        #expect(project.timeline(id: id)?.guides.first?.position == 20)
        project.deleteGuide(guide.id, in: id)
        #expect(project.timeline(id: id)?.guides.isEmpty == true)
    }
}
