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
        // The copy isn't listed beside its original, changed or not.
        #expect(project.placedShapes(activeIn: pattern).count == 1)
        project.editEffect(copy.effects[0].id, ofClip: copy.id, in: pattern) { $0.enabled = false }
        #expect(project.placedShapes(activeIn: pattern).map(\.clipID) == [ellipse.clipID])
        #expect(project.clipAndLayer(ellipse.clipID, in: main)?.clip.effects[0].enabled == true)
    }

    /// Copies and halves are one shape with what they came from, for as long
    /// as any is there, but for text that says something else.
    @Test func editedCopiesAreOneShape() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.ellipse, to: main), title = project.addShapeLayer(.text, to: main)
        let ellipse = try #require(added).clipID, text = try #require(title).clipID
        #expect(project.placedShapes(activeIn: main).count == 2)
        let copied = project.duplicateClip(ellipse, in: main)
        let again = try #require(copied), copiedAgain = project.duplicateClip(again, in: main)
        let third = try #require(copiedAgain)
        for (id, layers) in [(again, 1), (third, 2)] {
            project.editClip(id, in: main) { clip in
                clip.effects += (0..<layers).map { _ in Effect(kind: .rectangle) }
            }
        }
        #expect(Set(project.placedShapes(activeIn: main).map(\.clipID)) == [ellipse, text])
        project.deleteClips([ellipse], in: main)
        #expect(project.placedShapes(activeIn: main).count == 2)

        let copiedText = project.duplicateClip(text, in: main)
        let other = try #require(copiedText)
        #expect(project.placedShapes(activeIn: main).count == 2)
        project.editClip(other, in: main) { $0.effects[0].text?.string = "Something else" }
        #expect(project.placedShapes(activeIn: main).count == 3)
    }

    /// A duplicate is listed beside what it is like, moves nothing, and is
    /// what its own copies are listed with.
    @Test func aDuplicateIsAShapeOfItsOwn() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.star, to: main)
        let star = try #require(added)
        let before = try #require(project.clipAndLayer(star.clipID, in: main)?.clip)
        let made = project.duplicateShapes(star.clipID, in: main)
        let copy = try #require(made)
        let layers = try #require(project.timeline(id: main)?.layers)
        #expect(layers.map(\.id) == [copy.layerID, star.layerID])
        #expect(project.clipAndLayer(star.clipID, in: main)?.clip == before)
        let clip = try #require(project.clipAndLayer(copy.clipID, in: main)?.clip)
        #expect(clip.startOffset == before.startOffset && clip.endOffset == before.endOffset)
        #expect(Set(project.placedShapes(activeIn: main).map(\.clipID)) == [star.clipID, copy.clipID])

        project.duplicateClip(copy.clipID, in: main)
        project.duplicateClip(star.clipID, in: main)
        #expect(Set(project.placedShapes(activeIn: main).map(\.clipID)) == [star.clipID, copy.clipID])
    }

    @Test func aStillOrSoundIsListedAgainAndAVideoIsNot() throws {
        var project = EditingProject.empty
        let still = MediaClip(
            name: "Sky", kind: .image, url: URL(filePath: "/sky.png"), duration: MediaClip.stillLength, frameRate: 0, colorSpace: .rec709, codecName: "PNG"
        )
        var video = still
        video.id = UUID()
        video.kind = .video
        project.addMedia(still)
        project.addMedia(video)
        let before = project
        let made = project.duplicateMedia(still.id), none = project.duplicateMedia(video.id)
        let copy = try #require(made)
        #expect(none == nil)
        #expect(project.clips.map(\.id) == [still.id, copy, video.id])
        #expect(project.clips[1].name == "Sky Copy" && project.clips[1].url == still.url)
        #expect(ProjectChange.step(from: before, to: project)?.name == "Duplicate sky.png")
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
