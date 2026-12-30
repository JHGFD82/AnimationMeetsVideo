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
        // It is a shape of its own, listed beside the original.
        #expect(project.placedShapes(activeIn: pattern).map(\.clipID) == [ellipse.clipID, copy.id])
        project.editEffect(copy.effects[0].id, ofClip: copy.id, in: pattern) { $0.enabled = false }
        #expect(project.clipAndLayer(ellipse.clipID, in: main)?.clip.effects[0].enabled == true)
    }

    /// However it is made, a copy is listed as a shape of its own, alike or
    /// not, and what a shape is cut into is still the one shape.
    @Test func everyCopyIsAShapeOfItsOwn() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.star, to: main)
        let star = try #require(added)
        project.editClip(star.clipID, in: main) { $0.trimEnd = CMTime(value: 2, timescale: 1) }
        func listed() -> Int { project.placedShapes(activeIn: main).count }
        #expect(listed() == 1)
        let copied = project.duplicateClip(star.clipID, in: main)
        let copy = try #require(copied)
        #expect(listed() == 2)
        project.duplicateClip(copy, in: main)
        #expect(listed() == 3)
        let bundle = try #require(project.clipBundle(copy, in: main))
        project.paste(bundle, in: main, onto: nil, at: CMTime(value: 30, timescale: 1))
        #expect(listed() == 4)
        project.dropCopy(ofShapes: star.clipID, in: main, to: main, onLayer: nil, at: .zero)
        #expect(listed() == 5)
        let there = CMTime(value: 60, timescale: 1)
        let made = project.addCopy(ofShapes: star.clipID, in: main, to: main, from: there, beside: star.clipID)
        let last = try #require(made.flatMap { project.clipAndLayer($0.clipID, in: main)?.clip })
        #expect(listed() == 6)
        // Where it was asked for, and as long as the original.
        #expect(last.startOffset == there && last.placedDuration == CMTime(value: 2, timescale: 1))

        // Cut, it is one shape still, by whichever piece is left.
        project.updateTimeline(main) { timeline in
            guard let layer = timeline.layers.firstIndex(where: { $0.clips.contains { $0.id == last.id } }) else { return }
            timeline.layers[layer].clips.splitClip(last.id, at: CMTime(value: 1, timescale: 1))
        }
        #expect(listed() == 6)
        // So is a copy of the layer, and the pieces copied aren't the original's.
        let pieces = try #require(project.timeline(id: main)?.layers.first { $0.clips.contains { $0.splitFrom == last.id } }).clips
        let copies = pieces.duplicated()
        #expect(Set(copies.compactMap(\.shapeFamily)).count == Set(pieces.compactMap(\.shapeFamily)).count)
        #expect(Set(copies.compactMap(\.shapeFamily)).isDisjoint(with: pieces.compactMap(\.shapeFamily)))
    }

    /// Changing a copy leaves the original as it was, and the other way
    /// round, on a timeline and in a pattern, through every write.
    @MainActor @Test func aCopyAndItsOriginalChangeApart() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.text, to: main)
        let text = try #require(added).clipID
        let made = project.addNewPattern(like: main)
        let pattern = try #require(made)
        let beside = project.duplicateClip(text, in: main)
        let within = project.addCopy(ofShapes: text, in: main, to: pattern, from: .zero, beside: nil)
        let places = [(main, text), (main, try #require(beside)), (pattern, try #require(within).clipID)]
        let state = ProjectState(project)
        func effects(_ place: (UUID, UUID)) -> [Effect]? { state.value.clipAndLayer(place.1, in: place.0)?.clip.effects }
        func change(_ place: (UUID, UUID), _ words: String) {
            state.value.editClip(place.1, in: place.0) { clip in
                clip.effects[0].text?.string = words
                clip.effects.append(Effect(kind: .rectangle))
            }
        }
        for (index, place) in places.enumerated() {
            let others = places.indices.filter { $0 != index }, before = others.map { effects(places[$0]) }
            change(place, "Changed \(index)")
            state.beginHold()
            state.hold { change(place, "Held \(index)") }
            state.letGo()
            #expect(effects(place)?.first?.text?.string == "Held \(index)")
            #expect(others.map { effects(places[$0]) } == before)
        }
    }

    /// A copy that starts with the original hides it, which is said.
    @Test func aCopyRightOverItsOriginalIsKnown() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.star, to: main)
        let star = try #require(added).clipID
        let over = project.addCopy(ofShapes: star, in: main, to: main, from: .zero, beside: star)
        let later = project.addCopy(ofShapes: star, in: main, to: main, from: CMTime(value: 9, timescale: 1), beside: star)
        #expect(project.isRightOver(try #require(over).clipID, star, in: main))
        #expect(!project.isRightOver(try #require(later).clipID, star, in: main))
        #expect(!project.isRightOver(star, star, in: main))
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

    /// Deleting one leaves its copies, wherever they are, the layers and
    /// every other shape, and takes all it was cut into.
    @Test func deletingAShapeLeavesItsCopies() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let first = project.addShapeLayer(.ellipse, to: main), second = project.addShapeLayer(.star, to: main)
        let ellipse = try #require(first), star = try #require(second)
        let made = project.addNewPattern(like: main)
        let pattern = try #require(made)
        let placed = project.addCopy(ofShapes: ellipse.clipID, in: main, to: pattern, from: .zero, beside: nil)
        let copy = try #require(placed)
        project.updateTimeline(main) { timeline in
            guard let layer = timeline.layers.firstIndex(where: { $0.id == ellipse.layerID }) else { return }
            timeline.layers[layer].clips.splitClip(ellipse.clipID, at: CMTime(value: 1, timescale: 1))
        }

        let shape = try #require(project.placedShapes(activeIn: main).first { $0.family.original == ellipse.clipID })
        let item = UsedItem.shape(shape.family)
        #expect(project.isUsed(item))
        #expect(project.uses(of: item).map(\.timelineID) == [main, main])
        let layers = project.timeline(id: main)?.layers.count

        let deleted = project.deleteShapes(shape.family)
        #expect(deleted.count == 2)
        #expect(!project.isUsed(item) && project.uses(of: item).isEmpty)
        #expect(Set(project.placedShapes(activeIn: main).map(\.clipID)) == [star.clipID, copy.clipID])
        #expect(project.timeline(id: main)?.layers.count == layers)
    }
}
