import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Text and the shapes as generators: clips of their own, never effects
/// in a footage clip's stack (see docs/graphic-layers.md).
@Suite struct GeneratorTests {
    private func second(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }

    /// A project with ten seconds of footage on one video layer.
    private func footage() -> (project: EditingProject, layerID: UUID, clipID: UUID) {
        var project = EditingProject.empty
        let media = MediaClip(
            name: "m", kind: .video, url: nil, duration: second(10), frameRate: 24,
            colorSpace: .rec709, codecName: "ProRes 422", hasAudio: true
        )
        let placed = project.importClip(media, intoTimeline: project.rootTimelineID)!
        return (project, placed.layerID, placed.clipID)
    }

    @Test @MainActor func theGeneratorsAreTextThenTheShapesAndOnlyTheWaveformIsInTheEffectsLibrary() {
        #expect(EffectKind.generators == [.text, .solid, .rectangle, .ellipse, .polygon, .star, .path, .waveform])
        let library = EffectsListPanel.kinds
        // A Waveform is a generator and an effect alike.
        #expect(library.filter(\.drawsShape) == [.waveform])
        // What works on text and shapes in their clip's stack stays.
        #expect(library.contains(.stroke))
        #expect(library.contains(.textAnimator))
        #expect(library.contains(.textBehavior))
    }

    @Test func aShapeOrTextGoesOnlyIntoAGraphicClip() throws {
        var (project, _, clipID) = footage()
        let t = project.rootTimelineID
        let added1 = project.addEffect(.rectangle, toClip: clipID, in: t)
        #expect(added1 == nil)
        let added2 = project.addEffect(.text, toClip: clipID, in: t)
        #expect(added2 == nil)
        let added3 = project.addEffect(.color, toClip: clipID, in: t)
        #expect(added3 != nil)
        let added4 = project.addEffect(.waveform, toClip: clipID, in: t)
        #expect(added4 != nil)

        let shapeMade = project.addShapeLayer(.rectangle, to: t)

        let shape = try #require(shapeMade)
        // Text joins a shape clip below the shape, to follow its path, and
        // a Stroke strokes them.
        let added5 = project.addEffect(.text, toClip: shape.clipID, in: t)
        #expect(added5 != nil)
        let added6 = project.addEffect(.stroke, toClip: shape.clipID, in: t)
        #expect(added6 != nil)
        let clip = try #require(project.clipAndLayer(shape.clipID, in: t)?.clip)
        #expect(clip.effects.map(\.kind) == [.rectangle, .text, .stroke])
    }

    @Test func pastingOntoFootageLeavesTheShapesBehind() throws {
        var (project, _, clipID) = footage()
        let t = project.rootTimelineID
        let shapeMade = project.addShapeLayer(.star, to: t)
        let shape = try #require(shapeMade)
        project.addEffect(.color, toClip: shape.clipID, in: t)
        let bundle = try #require(project.bundle(ofEffects: nil, fromClip: shape.clipID, in: t))

        let pasted = project.paste(bundle, ontoClip: clipID, in: t)
        #expect(pasted.count == 1)
        #expect(project.clipAndLayer(clipID, in: t)?.clip.effects.map(\.kind) == [.color])

        // Onto another shape clip, all of it comes along.
        let otherMade = project.addShapeLayer(.ellipse, to: t)
        let other = try #require(otherMade)
        project.paste(bundle, ontoClip: other.clipID, in: t)
        #expect(project.clipAndLayer(other.clipID, in: t)?.clip.effects.map(\.kind) == [.ellipse, .star, .color])
    }

    @Test func aGeneratorStartsALayerAtTheTop() throws {
        var (project, footageLayer, _) = footage()
        let t = project.rootTimelineID
        let created = project.addShapeLayer(.text, to: t, from: second(2))
        let made = try #require(created)
        let layers = try #require(project.timeline(id: t)?.layers)
        #expect(layers.map(\.id) == [made.layerID, footageLayer])
        let clip = try #require(project.clipAndLayer(made.clipID, in: t)?.clip)
        #expect(clip.source == .graphic)
        #expect(clip.startOffset == second(2))
        #expect(clip.effects.map(\.kind) == [.text])
        // Only generators make one.
        let notAGenerator = project.addShapeLayer(.color, to: t)
        #expect(notAGenerator == nil)
    }

    @Test func aGeneratorDroppedOnALayerLandsAsAMovedClipWould() throws {
        var (project, footageLayer, footageClip) = footage()
        let t = project.rootTimelineID

        // Past the footage's end: on the layer, where it was dropped.
        let afterMade = project.addGenerator(.ellipse, to: t, onLayer: footageLayer, at: second(12))
        let after = try #require(afterMade)
        #expect(after.layerID == footageLayer)
        #expect(project.clipAndLayer(after.clipID, in: t)?.clip.startOffset == second(12))

        // Inside the footage, nearer its start: at its start, and the
        // footage moves right to make room.
        let beforeMade = project.addGenerator(.rectangle, to: t, onLayer: footageLayer, at: second(1))
        let before = try #require(beforeMade)
        let placed = try #require(project.clipAndLayer(before.clipID, in: t)?.clip)
        #expect(placed.startOffset == .zero)
        let pushed = try #require(project.clipAndLayer(footageClip, in: t)?.clip)
        #expect(pushed.startOffset >= placed.endOffset)
        let clips = try #require(project.timeline(id: t)?.layers.first(id: footageLayer)?.clips)
        #expect(clips.first?.id == before.clipID)
        #expect(clips.count == 3)
    }

    @Test func aLayerThatCantTakeOneGetsANewLayerAboveIt() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let adjustmentMade = project.addAdjustmentLayer(to: t, from: .zero)
        let adjustment = try #require(adjustmentMade)
        let created = project.addGenerator(.star, to: t, onLayer: adjustment.layerID, at: second(1))
        let made = try #require(created)
        #expect(made.layerID != adjustment.layerID)
        let layers = try #require(project.timeline(id: t)?.layers)
        let madeIndex = try #require(layers.firstIndex(id: made.layerID))
        let adjustmentIndex = try #require(layers.firstIndex(id: adjustment.layerID))
        #expect(madeIndex < adjustmentIndex)
    }

    @Test func aGeneratorDragCarriesOnlyAGenerator() {
        let payload = GeneratorDragPayload(kind: .text)
        #expect(GeneratorDragPayload(url: payload.url)?.kind == .text)
        #expect(GeneratorDragPayload(url: URL(string: "amv-generator:color")!) == nil)
        // An effect drag isn't one, nor is a generator an effect drag.
        #expect(GeneratorDragPayload(url: URL(string: "amv-effect:rectangle")!) == nil)
        #expect(EffectDragPayload(url: payload.url) == nil)
    }

    // MARK: Beside the selected clip

    @Test func aNewObjectGoesOnTheSelectedClipsLayer() throws {
        var (project, layerID, clipID) = footage()
        let t = project.rootTimelineID
        let added = project.addNewObject(.text, to: t, from: second(12), beside: clipID)
        let made = try #require(added)
        #expect(made.layerID == layerID && !made.isOnNewLayer)
        let clip = try #require(project.clipAndLayer(made.clipID, in: t)?.clip)
        #expect(clip.startOffset == second(12) && clip.placedDuration == second(5))
        // Right at the end of a clip is past it.
        let next = project.addNewObject(.star, to: t, from: second(17), beside: clipID)
        #expect(next?.layerID == layerID)
        #expect(project.timeline(id: t)?.layers.count == 1)
    }

    /// Between two clips it ends where the next begins, and moves nothing.
    @Test func itIsCutShortByTheNextClip() throws {
        var (project, layerID, clipID) = footage()
        let t = project.rootTimelineID
        let later = project.addNewObject(.ellipse, to: t, from: second(12), beside: clipID)
        let laterID = try #require(later).clipID
        let between = project.addNewObject(.text, to: t, from: second(10), beside: clipID, leastSeconds: 1)
        let made = try #require(between)
        #expect(made.layerID == layerID)
        let clip = try #require(project.clipAndLayer(made.clipID, in: t)?.clip)
        #expect(clip.startOffset == second(10) && clip.endOffset == second(12))
        #expect(project.clipAndLayer(laterID, in: t)?.clip.startOffset == second(12))
        #expect(project.timeline(id: t)?.layers.first?.clips.map(\.id) == [clipID, made.clipID, laterID])
    }

    @Test func itGetsALayerOfItsOwnOverAClipOrWhereItWouldBeTooShort() throws {
        let (project, footageLayer, clipID) = footage()
        let t = project.rootTimelineID
        /// The layers after one more is added, and the clip's length.
        func adding(at start: Double, beside: UUID?, least: Double = 0, to project: EditingProject) throws -> (layers: [UUID], made: EditingProject.NewObject, seconds: Double) {
            var project = project
            let added = project.addNewObject(.text, to: t, from: second(start), beside: beside, leastSeconds: least)
            let made = try #require(added)
            return (
                try #require(project.timeline(id: t)?.layers.map(\.id)), made, project.clipAndLayer(made.clipID, in: t)?.clip.placedDuration.seconds ?? 0
            )
        }
        // The playhead on a clip, and nothing selected.
        for (start, beside) in [(4.0, clipID), (12, nil)] as [(Double, UUID?)] {
            let over = try adding(at: start, beside: beside, to: project)
            #expect(over.made.isOnNewLayer && over.layers == [over.made.layerID, footageLayer] && over.seconds == 5)
        }
        // A gap of one second, where a bar must last two to be seen.
        var gapped = project
        gapped.addNewObject(.star, to: t, from: second(11), beside: clipID)
        let short = try adding(at: 10, beside: clipID, least: 2, to: gapped)
        #expect(short.made.isOnNewLayer && short.layers == [short.made.layerID, footageLayer] && short.seconds == 5)
        let fits = try adding(at: 10, beside: clipID, least: 1, to: gapped)
        #expect(!fits.made.isOnNewLayer && fits.seconds == 1)
        // Zoomed so far out that even all of one is too short.
        let far = try adding(at: 12, beside: clipID, least: 6, to: project)
        #expect(far.made.isOnNewLayer)
    }

    /// Layers from the top: one free, one that masks the next, one hidden,
    /// one busy under the playhead, and the footage's.
    @Test func withNoRoomItGoesOnTheNextLayerUpThatHasSome() throws {
        var (project, footageLayer, clipID) = footage()
        let t = project.rootTimelineID
        func add(_ at: Double, to project: inout EditingProject) throws -> UUID {
            let made = project.addShapeLayer(.star, to: t, from: second(at))
            return try #require(made).layerID
        }
        let busy = try add(4, to: &project)
        let hidden = try add(30, to: &project)
        project.setLayerHidden(true, hidden, in: t)
        let masked = try add(30, to: &project)
        let mask = try add(30, to: &project)
        project.setMaskSource(.layer(mask), ofLayer: masked, in: t)
        #expect(project.timeline(id: t)?.maskLayer(of: masked)?.id == mask)
        let free = try add(30, to: &project)

        let added = project.addNewObject(.text, to: t, from: second(5), beside: clipID)
        let made = try #require(added)
        #expect(made.layerID == free && !made.isOnNewLayer)
        #expect(![footageLayer, busy, hidden, masked, mask].contains(made.layerID))

        // Every layer up from it taken there: a new one, at the top.
        let again = project.addNewObject(.text, to: t, from: second(5), beside: clipID)
        #expect(again?.isOnNewLayer == true)
        #expect(project.timeline(id: t)?.layers.first?.id == again?.layerID)

        // Never one below the layer it starts from.
        var below = project
        let lone = below.addNewObject(.text, to: t, from: second(20), beside: try #require(again).clipID)
        #expect(lone?.layerID == again?.layerID)
    }

    @Test func aLayerSelectedByItsNameIsTheCurrentOne() throws {
        var (project, footageLayer, _) = footage()
        let t = project.rootTimelineID
        let added = project.addNewObject(.text, to: t, from: second(12), beside: nil, onLayer: footageLayer)
        #expect(added?.layerID == footageLayer)
    }

    @Test func itNeverGoesOnALayerThatCantTakeIt() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let adjustmentMade = project.addAdjustmentLayer(to: t, from: .zero)
        let adjustment = try #require(adjustmentMade)
        let end = try #require(project.clipAndLayer(adjustment.clipID, in: t)?.clip.endOffset)
        let added = project.addNewObject(.star, to: t, from: end, beside: adjustment.clipID)
        #expect(added?.isOnNewLayer == true)
    }
}
