import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Points the pen draws on the cell's edge: their images on its other edges,
/// and handles that move together (docs/pattern-designer.md, "Joins").
struct PatternPenEdgeTests {
    private static let toFrame = CGAffineTransform(translationX: 320, y: 180)

    private static func plane(_ layout: PatternLayout, stagger: Double = 0) -> PatternPlane {
        var cell = PatternCell(width: 100, height: 60, size: 80)
        cell.stagger = stagger
        return PatternPlane(geometry: PatternGeometry(layout, cell), center: CGPoint(x: 320, y: 180))
    }

    private static func path(_ point: CGPoint, in tangent: CGVector = .zero, out: CGVector = .zero) -> FreePath {
        FreePath(vertices: [FreePath.Vertex(point, in: tangent, out: out)], closed: false)
    }

    @Test func onAGridItIsStraightAcross() throws {
        let plane = Self.plane(.grid)
        let images = plane.edgeImages(of: Self.path(CGPoint(x: -50, y: 7), in: CGVector(dx: -10, dy: 4), out: CGVector(dx: 10, dy: -4)), toFrame: Self.toFrame)
        #expect(images.count == 1)
        let image = try #require(images.first)
        #expect((image.place - CGPoint(x: 370, y: 187)).length < 1e-9)
        #expect(image.outEnd.map { ($0 - CGPoint(x: 380, y: 183)).length < 1e-9 } == true)
        #expect(image.inEnd.map { ($0 - CGPoint(x: 360, y: 191)).length < 1e-9 } == true)
        // A corner is on two edges, so there are three more of it; inside
        // the cell there is none.
        #expect(plane.edgeImages(of: Self.path(CGPoint(x: -50, y: -30)), toFrame: Self.toFrame).count == 3)
        #expect(plane.edgeImages(of: Self.path(CGPoint(x: -49, y: 7)), toFrame: Self.toFrame).isEmpty)
        // Nor one where the path has a point already.
        var both = Self.path(CGPoint(x: -50, y: 7))
        both.vertices.append(FreePath.Vertex(CGPoint(x: 50, y: 7)))
        #expect(plane.edgeImages(of: both, toFrame: Self.toFrame).isEmpty)
    }

    /// Whatever the layout, an image is on the edge, and has the point it is
    /// of as an image in turn.
    @Test(arguments: PatternLayout.allCases) func everyLayoutHasItsOwn(_ layout: PatternLayout) {
        let plane = Self.plane(layout), corners = plane.geometry.corners
        for i in corners.indices {
            let next = corners[(i + 1) % corners.count]
            let place = corners[i] + (next - corners[i]) * 0.37
            for image in plane.edgeImages(of: Self.path(place), toFrame: Self.toFrame) {
                let at = image.place.applying(Self.toFrame.inverted())
                #expect(abs(plane.geometry.depth(of: at)) < 0.01, "\(layout)")
                let back = plane.edgeImages(of: Self.path(at), toFrame: Self.toFrame)
                #expect(back.contains { ($0.place - place.applying(Self.toFrame)).length < 0.01 }, "\(layout) side \(i)")
            }
        }
    }

    /// A Kaleidoscope's edges are mirrors, so a point on one is its own image.
    @Test func amirrorHasNoOther() {
        let plane = Self.plane(.kaleidoscope), corners = plane.geometry.corners
        for i in corners.indices {
            let place = corners[i] + (corners[(i + 1) % corners.count] - corners[i]) * 0.37
            #expect(plane.edgeImages(of: Self.path(place), toFrame: Self.toFrame).isEmpty)
        }
    }

    // MARK: Drawing

    /// The pen in a pattern of 300 by 200 pixels, pressing as the canvas does.
    private struct Rig {
        var project: EditingProject
        let id: UUID
        var state = PenState()

        init(_ layout: PatternLayout = .grid) {
            (project, id) = PatternMeasuringTests.project([[PatternFixture.solid(CGSize(width: 40, height: 40))]], layout: layout) {
                $0.cell.setNumbers(.cellSize, [300, 200], at: .zero)
            }
        }

        var setting: PenTool.Setting { PenTool.Setting(timelineID: id, time: .zero) }
        var plane: PatternPlane? { project.timeline(id: id)?.patternPlane(at: .zero) }
        var located: PathHandles.Located? { PenTool.current(state, in: project, setting)?.located }
        var vertices: [FreePath.Vertex] { located?.path.vertices ?? [] }

        var context: HandleContext? {
            guard let target = state.target, let clip = project.clipAndLayer(target.clipID, in: id)?.clip, let frame = project.timeline(id: id)?.frameSize else { return nil }
            return HandleContext(clip: clip, sourceTime: .zero, frameSize: frame, pictureRect: .zero, selectedEffectID: target.effectID, plane: plane)
        }

        mutating func press(_ action: PenTool.Action = .place, at: CGPoint, to: CGPoint? = nil, option: Bool = false, caught: Bool = false) throws {
            let begun = try PenTool.begin(action, on: state.target, state: state, in: project, setting).get()
            var stroke = PenTool.Stroke(action: action, at: at, option: option)
            if let to {
                stroke.dragged = true
                stroke.move(to: to)
            }
            var outcome = PenTool.step(begun, stroke, setting)
            if caught { outcome?.joinPlaced(begun.target, setting, plane: plane, dragged: to != nil) }
            guard let outcome else { return }
            (project, state) = (outcome.project, outcome.state)
        }

        mutating func drag(_ part: PathHandles.Part, by change: CGVector) throws {
            let target = try #require(state.target), context = try #require(context), set = PathHandles(effectID: target.effectID)
            let vertex = vertices[part.vertex], located = try #require(located)
            let start: CGPoint
            switch part {
            case .vertex: start = located.frame(vertex.point)
            case .tangent(_, .in): start = located.frame(vertex.inHandle)
            case .tangent(_, .out): start = located.frame(vertex.outHandle)
            }
            var drag = HandleDrag(handle: part.handle, start: start)
            drag.move(to: start + change, about: nil, holdingWithin: 0)
            let edit = try #require(set.edit(drag, context))
            let clip = edit.applied(to: context.clip)
            project.editClip(target.clipID, in: id) { $0 = clip }
        }
    }

    private func same(_ a: CGVector, _ b: CGVector) -> Bool { abs(a.dx - b.dx) < 1e-6 && abs(a.dy - b.dy) < 1e-6 }

    /// A wave from edge to edge: its end has its start's handles, whichever
    /// of them is dragged.
    @Test func bothEndsOfAWaveMoveTogether() throws {
        var rig = Rig()
        try rig.press(at: CGPoint(x: -150, y: 10), to: CGPoint(x: -120, y: -20), caught: true)
        try rig.press(at: CGPoint(x: 0, y: 40))
        try rig.press(at: CGPoint(x: 150, y: 10), caught: true)
        #expect(rig.vertices.count == 3)
        #expect(same(rig.vertices[2].outTangent, CGVector(dx: 30, dy: -30)) && same(rig.vertices[2].inTangent, CGVector(dx: -30, dy: 30)))
        #expect(rig.located?.control.linkedPoints(with: 0) == [0, 2])
        for (part, change) in [
            (PathHandles.Part.tangent(2, .in), CGVector(dx: -12, dy: 5)), (.tangent(0, .out), CGVector(dx: 9, dy: 21)), (.vertex(2), CGVector(dx: 0, dy: 14)),
        ] {
            let before = rig.vertices
            try rig.drag(part, by: change)
            let now = rig.vertices
            #expect(now != before)
            #expect(same(now[0].inTangent, now[2].inTangent) && same(now[0].outTangent, now[2].outTangent), "\(part)")
            #expect(same(now[2].point - now[0].point, CGVector(dx: 300, dy: 0)))
            #expect(rig.located?.path.kind(of: 0) == .ease && now[1] == before[1])
        }
        // In the numbers kept too, so a Join released leaves it as it looks.
        let raw = try #require(rig.located?.control.freePath(at: .zero))
        #expect(same(raw.vertices[2].inTangent, rig.vertices[2].inTangent))
    }

    /// Handles pulled from the second point are the first's from then on.
    @Test func aDragFromTheImageSetsBoth() throws {
        var rig = Rig()
        try rig.press(at: CGPoint(x: -150, y: 10), caught: true)
        try rig.press(at: CGPoint(x: 150, y: 10), to: CGPoint(x: 170, y: 26), caught: true)
        #expect(same(rig.vertices[0].outTangent, CGVector(dx: 20, dy: 16)) && same(rig.vertices[0].inTangent, CGVector(dx: -20, dy: -16)))
    }

    /// Option moves a handle alone, and the two part.
    @Test func optionPartsThem() throws {
        var rig = Rig()
        try rig.press(at: CGPoint(x: -150, y: 10), to: CGPoint(x: -120, y: -20), caught: true)
        try rig.press(at: CGPoint(x: 150, y: 10), caught: true)
        let before = rig.vertices
        try rig.press(.moveTangent(1, .out), at: CGPoint(x: 180, y: -20), to: CGPoint(x: 150, y: 60), option: true)
        #expect(rig.vertices[0] == before[0])
        #expect(same(rig.vertices[1].outTangent, CGVector(dx: 0, dy: 50)) && same(rig.vertices[1].inTangent, before[1].inTangent))
        // The point is still held where it was.
        #expect(rig.located?.control.isJoined(1) == true && rig.located?.control.linkedPoints(with: 1) == [1])
        // And back, by the menu's action.
        let context = try #require(rig.context), target = try #require(rig.state.target)
        let actions = PathHandles(effectID: target.effectID).keyTargets(context)[1].actions
        let link = try #require(actions.first { $0.name == "Link Handles" }?.edit(context))
        rig.project.editClip(target.clipID, in: rig.id) { $0 = link.applied(to: context.clip) }
        #expect(same(rig.vertices[1].outTangent, before[0].outTangent))
    }

    /// ⇧Return's: the image of the point on the edge, turned as the layout
    /// turns it.
    @Test(arguments: [PatternLayout.grid, .pinwheel, .halfTurn]) func thePointIsPlacedByAKey(_ layout: PatternLayout) throws {
        var rig = Rig(layout)
        let corners = try #require(rig.plane).geometry.corners
        // Exactly on an edge, which not every layout has at whole pixels.
        let place = corners[0] + (corners[1] - corners[0]) * 0.25
        let begun = try PenTool.begin(.place, on: nil, state: rig.state, in: rig.project, rig.setting).get()
        var stroke = PenTool.Stroke(action: .place, at: place)
        stroke.caught = place - PenTool.wholePixels(place)
        stroke.dragged = true
        stroke.move(to: place + CGVector(dx: 12, dy: 20))
        let drawn = try #require(PenTool.step(begun, stroke, rig.setting))
        (rig.project, rig.state) = (drawn.project, drawn.state)
        let first = try #require(rig.located), plane = try #require(rig.plane)
        let image = try #require(plane.edgeImages(of: first.path, toFrame: first.toFrame).first)
        let outcome = try #require(PenTool.placeImage(of: 0, rig.state, in: rig.project, rig.setting))
        (rig.project, rig.state) = (outcome.project, outcome.state)
        let located = try #require(rig.located), added = located.path.vertices[1]
        #expect((located.frame(added.point) - image.place).length < 1e-6)
        #expect((located.frame(added.outHandle) - (image.outEnd ?? .zero)).length < 1e-6)
        #expect(located.control.linkedPoints(with: 0) == [0, 1])
        #expect(outcome.picked == 1)
    }

    @Test func theLinkIsSavedAndLeftOutWhenThereIsNone() throws {
        var rig = Rig()
        try rig.press(at: CGPoint(x: -150, y: 10), to: CGPoint(x: -120, y: -20), caught: true)
        try rig.press(at: CGPoint(x: 150, y: 10), caught: true)
        var control = try #require(rig.located?.control)
        let entry = try JSONDecoder().decode(ProjectFile.ControlEntry.self, from: JSONEncoder().encode(ProjectFile.ControlEntry(control)))
        #expect(entry.control(in: .path) == control)
        control.linkHandles(of: 0, false)
        #expect(ProjectFile.ControlEntry(control).joins?.first?.handles == nil)
    }
}
