import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The project's shapes in the browser's Assets tab, and copies of them put
/// in a pattern and on a timeline (docs/browser.md, "Shapes").
@Suite struct PlacedShapesTests {
    @Test func aShapeOnATimelineGoesInAPattern() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.ellipse, to: main)
        let ellipse = try #require(added)
        project.editClip(ellipse.clipID, in: main) { clip in
            var cut = Effect(kind: .rectangle)
            cut.combining = .subtract
            clip.effects.append(cut)
            clip.anchorPoint = AnimatedValue(Vector2(x: 12, y: 0))
        }
        let made = project.addNewPattern(like: main)
        let pattern = try #require(made)
        let shapes = project.placedShapes(activeIn: pattern)
        #expect(shapes.map(\.clipID) == [ellipse.clipID])
        #expect(shapes.first?.name == "Rectangle, Ellipse")

        let placed = project.addCopy(ofShapes: ellipse.clipID, in: main, to: pattern, from: .zero, beside: nil)
        let copy = try #require(placed.flatMap { project.clipAndLayer($0.clipID, in: pattern)?.clip })
        #expect(copy.effects.map(\.kind) == [.ellipse, .rectangle])
        #expect(copy.effects[1].combining == .subtract)
        #expect(copy.anchorPoint.value.x == 12)
        // All of the pattern, as any art in it.
        #expect(copy.startOffset == .zero && copy.endOffset == project.timeline(id: pattern)?.duration)
        // A copy left as it was isn't listed beside its original; one
        // changed is.
        #expect(project.placedShapes(activeIn: pattern).count == 1)
        project.editEffect(copy.effects[0].id, ofClip: copy.id, in: pattern) { $0.enabled = false }
        #expect(project.placedShapes(activeIn: pattern).map(\.clipID) == [ellipse.clipID, copy.id])
        #expect(project.clipAndLayer(ellipse.clipID, in: main)?.clip.effects[0].enabled == true)
    }

    @Test func aShapeDraggedToATimelineLandsWhereItIsDropped() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.star, to: main)
        let star = try #require(added)
        let later = CMTime(value: 10, timescale: 1)
        let onLayer = project.dropCopy(ofShapes: star.clipID, in: main, to: main, onLayer: star.layerID, at: later)
        #expect(onLayer?.layerID == star.layerID)
        #expect(onLayer.flatMap { project.clipAndLayer($0.clipID, in: main)?.clip.startOffset } == later)
        let layers = project.timeline(id: main)?.layers.count ?? 0
        let onNew = project.dropCopy(ofShapes: star.clipID, in: main, to: main, onLayer: nil, at: .zero)
        #expect(onNew != nil && project.timeline(id: main)?.layers.count == layers + 1)

        let payload = ShapeDragPayload(timelineID: main, clipID: star.clipID)
        #expect(ShapeDragPayload(url: payload.url) == payload)
        #expect(ClipDropPayload(url: payload.url).shape == payload)
        #expect(ClipDropPayload(url: payload.url).generator == nil)
        #expect(ShapeDragPayload(url: GeneratorDragPayload(kind: .star).url) == nil)
    }
}
