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

    /// A duplicate is listed beside what it is like, goes where it is asked
    /// for rather than over the original, moves nothing, and is what its own
    /// copies are listed with.
    @Test func aDuplicateIsAShapeOfItsOwn() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.star, to: main)
        let star = try #require(added)
        project.editClip(star.clipID, in: main) { $0.trimEnd = CMTime(value: 2, timescale: 1) }
        let before = try #require(project.clipAndLayer(star.clipID, in: main)?.clip)
        let there = CMTime(value: 10, timescale: 1)
        let made = project.duplicateShapes(star.clipID, in: main, to: main, from: there, beside: star.clipID)
        let copy = try #require(made)
        #expect(project.clipAndLayer(star.clipID, in: main)?.clip == before)
        let clip = try #require(project.clipAndLayer(copy.clipID, in: main)?.clip)
        #expect(clip.startOffset == there)
        #expect(clip.placedDuration == before.placedDuration)
        #expect(Set(project.placedShapes(activeIn: main).map(\.clipID)) == [star.clipID, copy.clipID])

        project.duplicateClip(copy.clipID, in: main)
        project.duplicateClip(star.clipID, in: main)
        #expect(Set(project.placedShapes(activeIn: main).map(\.clipID)) == [star.clipID, copy.clipID])
    }

    /// What skimming a shape draws: its clip where it is, no other picture,
    /// and the sound around it.
    @Test func aShapeIsShownAloneWithTheSoundAroundIt() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        func clip(_ media: MediaClip, at start: Int64) -> TimelineClip {
            TimelineClip(source: .media(media.id), startOffset: CMTime(value: start, timescale: 1), trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1))
        }
        var loud = MediaClip(
            name: "Loud", kind: .video, url: nil, duration: CMTime(value: 4, timescale: 1), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        var silent = loud
        silent.id = UUID()
        loud.hasAudio = true
        silent.hasAudio = false
        project.addMedia(loud)
        project.addMedia(silent)
        let added = project.addShapeLayer(.star, to: main)
        let star = try #require(added)
        project.editClip(star.clipID, in: main) { clip in
            clip.startOffset = CMTime(value: 1, timescale: 1)
            clip.transitionIn = ClipTransition(kind: .crossDissolve, duration: CMTime(value: 1, timescale: 1))
            clip.enabled = false
        }
        let near = clip(loud, at: 0), quiet = clip(silent, at: 0), far = clip(loud, at: 600)
        project.updateTimeline(main) { timeline in
            timeline.layers.append(TimelineLayer(kind: .video, clips: [near, far]))
            timeline.layers.append(TimelineLayer(kind: .video, clips: [quiet]))
        }

        let alone = try #require(project.showingAlone(star.clipID, in: main))
        let clips = try #require(alone.timeline(id: main)).layers.flatMap(\.clips)
        #expect(Set(clips.map(\.id)) == [star.clipID, near.id])
        #expect(clips.first { $0.id == near.id }?.streams == .audio)
        let shown = try #require(clips.first { $0.id == star.clipID })
        #expect(shown.enabled && shown.transitionIn == nil)
        #expect(shown.startOffset == CMTime(value: 1, timescale: 1))
        #expect(project.showingAlone(UUID(), in: main) == nil)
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

    /// Each type of object is listed apart.
    @Test func shapesAreListedByType() throws {
        func type(_ kinds: EffectKind...) -> ShapeAssetType { .of(kinds.map { Effect(kind: $0) }) }
        #expect(type(.ellipse) == .shapes && type(.text) == .text)
        #expect(type(.waveform) == .waveforms && type(.svg) == .drawings)
        // Text over a shape is one design, and looks change nothing.
        #expect(type(.rectangle, .text) == .shapes)
        #expect(type(.text, .matte) == .text)
    }

    /// Deleting one takes its copies too, wherever they are, and leaves the
    /// layers and every other shape.
    @Test func deletingAShapeDeletesItsCopies() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let first = project.addShapeLayer(.ellipse, to: main), second = project.addShapeLayer(.star, to: main)
        let ellipse = try #require(first), star = try #require(second)
        let made = project.addNewPattern(like: main)
        let pattern = try #require(made)
        let placed = project.addCopy(ofShapes: ellipse.clipID, in: main, to: pattern, from: .zero, beside: nil)
        let copy = try #require(placed)

        let shape = try #require(project.placedShapes(activeIn: main).first { $0.clipID == ellipse.clipID })
        let item = UsedItem.shape(shape.family)
        #expect(project.isUsed(item))
        #expect(Set(project.uses(of: item).map(\.timelineID)) == [main, pattern])
        let layers = project.timeline(id: main)?.layers.count

        let deleted = project.deleteShapes(shape.family)
        #expect(deleted == [ellipse.clipID, copy.clipID])
        #expect(!project.isUsed(item) && project.uses(of: item).isEmpty)
        #expect(project.placedShapes(activeIn: main).map(\.clipID) == [star.clipID])
        #expect(project.timeline(id: main)?.layers.count == layers)
    }

    /// Text that says something else is another text, with uses of its own.
    @Test func aReworkedTextIsNotUsedWithItsOriginal() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.text, to: main)
        let text = try #require(added).clipID
        let copied = project.duplicateClip(text, in: main)
        let copy = try #require(copied)
        let effect = try #require(project.clipAndLayer(copy, in: main)?.clip.effects.first { $0.kind == .text }?.id)
        project.editEffect(effect, ofClip: copy, in: main) { $0.text?.string = "Another" }
        let shape = try #require(project.placedShapes(activeIn: main).first { $0.clipID == text })
        #expect(project.uses(of: .shape(shape.family)).count == 1)
        project.deleteShapes(shape.family)
        #expect(project.placedShapes(activeIn: main).map(\.clipID) == [copy])
    }
}
