import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Where a drawn shape goes and what it is (docs/shape-designer.md,
/// "Drawing shapes"), and what a drag catches on in the shapes there are.
@Suite struct ShapeDrawingTests {
    private func values(_ shape: Effect?, _ kind: ControlKind) -> [Double] { shape?.control(kind)?.values(at: .zero) ?? [] }

    private func aim(
        _ kind: EffectKind, in project: EditingProject = .empty, _ selection: TimelineSelection? = nil, locked: Set<UUID> = []
    ) throws -> ShapeDrawing.Aim {
        try #require(ShapeDrawing.aim(
            kind, in: project, PenTool.Setting(timelineID: project.rootTimelineID, time: .zero, selection: selection, locked: locked)
        ))
    }

    @Test(arguments: ShapeDrawing.kinds) func aShapeIsDrawnFromCornerToCorner(_ kind: EffectKind) throws {
        let aim = try self.aim(kind), middle = aim.center
        let shape = try #require(ShapeDrawing.shape(
            aim, from: CGPoint(x: middle.x + 100, y: middle.y + 20), to: CGPoint(x: middle.x, y: middle.y + 80), square: false, fromMiddle: false
        ))
        #expect(shape.kind == kind)
        if kind == .rectangle || kind == .ellipse {
            #expect(values(shape, .shapeSize) == [100, 60])
            #expect(values(shape, .shapePosition) == [50, 50])
            #expect(ShapeDrawing.readout(shape) == "100 \u{00D7} 60")
        } else {
            // As wide as it is high, by the longer side.
            #expect(values(shape, .radius) == [50])
            #expect(ShapeDrawing.readout(shape) == "Radius 50")
        }
        #expect(ShapeDrawing.outline(shape, aim) != nil)
    }

    @Test func shiftKeepsItSquareAndOptionDrawsFromTheMiddle() throws {
        let aim = try self.aim(.rectangle), from = aim.center, to = CGPoint(x: from.x + 40, y: from.y + 100)
        let square = ShapeDrawing.shape(aim, from: from, to: to, square: true, fromMiddle: false)
        #expect(values(square, .shapeSize) == [100, 100])
        let middle = ShapeDrawing.shape(aim, from: from, to: to, square: false, fromMiddle: true)
        #expect(values(middle, .shapeSize) == [80, 200] && values(middle, .shapePosition) == [0, 0])
        #expect(ShapeDrawing.shape(aim, from: from, to: from, square: false, fromMiddle: false) == nil)
    }

    @Test func itGoesOnALayerOfItsOwnOrInTheShapeClipPicked() throws {
        var project = EditingProject.empty
        let id = project.rootTimelineID
        #expect(try self.aim(.star, in: project).project.timeline(id: id)?.layers.count == 1)
        let added = project.addShapeLayer(.rectangle, to: id)
        let first = try #require(added)
        let selection = TimelineSelection(timelineID: id, layerID: first.layerID, timelineClipID: first.clipID)
        let within = try self.aim(.star, in: project, selection)
        #expect(within.made.clipID == first.clipID)
        let clip = try #require(within.project.clipAndLayer(first.clipID, in: id)).clip
        #expect(clip.effects.map(\.kind) == [.rectangle, .star] && clip.effects.last?.id == within.made.effectID)
        // A locked one is left alone.
        let beside = try self.aim(.star, in: project, selection, locked: [first.clipID])
        #expect(beside.made.clipID != first.clipID && beside.project.timeline(id: id)?.layers.count == 2)
    }

    // MARK: Snapping

    private func context(_ effects: [Effect], selected: UUID?) -> HandleContext {
        var clip = TimelineClip(source: .graphic, startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 10, timescale: 1))
        clip.effects = effects
        let frame = CGSize(width: 1000, height: 1000)
        return HandleContext(clip: clip, sourceTime: .zero, frameSize: frame, pictureRect: CGRect(origin: .zero, size: frame), selectedEffectID: selected)
    }

    private func path(_ places: [(Double, Double)]) -> Effect {
        var effect = Effect(kind: .path)
        effect.changeControl(.path) { $0.setPath(FreePath(vertices: places.map { .init(CGPoint(x: $0.0, y: $0.1)) }, closed: true), at: .zero) }
        return effect
    }

    @Test func aDragCatchesOnTheOtherShapesCentersEdgesAndPoints() throws {
        var box = Effect(kind: .rectangle)
        box.changeControl(.shapeSize) { $0.number = AnimatedValue(ComponentValue(values: [200, 100])) }
        let triangle = path([(0, 0), (100, 0), (50, 80)])
        let around = self.context([box, triangle], selected: box.id)
        let targets = ShapeSnapTargets.shapes(around, excluding: box.id)
        let points = targets.filter { $0.normal == nil }.map(\.place)
        for place in [CGPoint(x: 500, y: 500), CGPoint(x: 600, y: 500), CGPoint(x: 550, y: 580), CGPoint(x: 550, y: 540)] {
            #expect(points.contains(place), "\(place) isn't among \(points)")
        }
        #expect(targets.contains { $0.normal != nil })
        #expect(ShapeSnapTargets.shapes(around, excluding: triangle.id).filter { $0.normal == nil }.contains { $0.place == CGPoint(x: 600, y: 550) })
    }

    @Test func aPointLinesUpWithTheOthersOfItsPath() throws {
        let triangle = path([(0, 0), (100, 0), (50, 80)])
        let located = try #require(PathHandles.locate(triangle.id, context([triangle], selected: triangle.id)))
        let targets = ShapeSnapTargets.points(of: located, moving: [2])
        #expect(targets.count == 6)
        #expect(targets.filter { $0.normal == nil }.map(\.name) == ["Point 1", "Point 2"])
        #expect(targets.contains { $0.name == "In Line with Point 2" && $0.place.x == 600 })
    }
}
