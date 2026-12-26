import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Where Add Freeze Frame puts the still it makes, and what it keeps of
/// the clip (`EditingProject.insertFreezeFrame`).
@Suite struct FreezeFrameTests {
    private static func seconds(_ value: Int64) -> CMTime { CMTime(value: value, timescale: 1) }

    private static func video(_ name: String = "m", seconds: Int64 = 4) -> MediaClip {
        MediaClip(
            name: name, kind: .video, url: nil, duration: CMTime(value: seconds, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
    }

    private static func still() -> MediaClip {
        MediaClip(
            name: "m Freeze", kind: .image, url: nil, duration: MediaClip.stillLength,
            frameRate: 0, colorSpace: .rec709, codecName: "PNG"
        )
    }

    /// A 4 s clip at 0, and a 2 s clip of another video at 5 s on the same layer.
    private static func twoClips() throws -> (EditingProject, layer: UUID, first: UUID, second: UUID) {
        var project = EditingProject.empty
        let tl = project.rootTimelineID
        let made1 = project.importClip(video(), intoTimeline: tl)
        let placed = try #require(made1)
        let other = video("n", seconds: 2)
        project.addMedia(other)
        let made = project.addPieces(
            [MediaPiece(assetID: other.id, start: .zero, end: seconds(2))], intoLayer: placed.layerID, in: tl, at: seconds(5)
        )
        let added = try #require(made)
        return (project, placed.layerID, placed.clipID, added[0])
    }

    private static func clips(_ project: EditingProject, _ layer: UUID) -> [TimelineClip] {
        project.timeline(id: project.rootTimelineID)?.layer(id: layer)?.clips ?? []
    }

    @Test func splitsTheClipAndPushesTheRestLater() throws {
        var (project, layer, first, second) = try Self.twoClips()
        let tl = project.rootTimelineID
        let target = try #require(project.freezeFrameTarget(in: tl, at: Self.seconds(1), selected: []))
        #expect(target.clipID == first)
        #expect(target.sourceTime == Self.seconds(1))
        let still = Self.still()
        let made2 = project.insertFreezeFrame(still, for: target, in: tl)
        let freezeID = try #require(made2)

        #expect(project.mediaClip(id: still.id) != nil)
        let clips = Self.clips(project, layer)
        #expect(clips.count == 4)
        // Before: 0–1 s of the footage; the freeze 1–3 s; the rest of the
        // footage 3–6 s; the clip after moved from 5 s to 7 s.
        #expect(clips[0].startOffset == .zero)
        #expect(clips[0].endOffset == Self.seconds(1))
        #expect(clips[1].id == freezeID)
        #expect(clips[1].source == .media(still.id))
        #expect(clips[1].startOffset == Self.seconds(1))
        #expect(clips[1].endOffset == Self.seconds(3))
        #expect(clips[2].startOffset == Self.seconds(3))
        #expect(clips[2].trimStart == Self.seconds(1))
        #expect(clips[2].endOffset == Self.seconds(6))
        #expect(clips[3].id == second)
        #expect(clips[3].startOffset == Self.seconds(7))
    }

    @Test func onTheClipsFirstFrameItGoesBeforeTheWholeClip() throws {
        var (project, layer, first, _) = try Self.twoClips()
        let tl = project.rootTimelineID
        let target = try #require(project.freezeFrameTarget(in: tl, at: .zero, selected: []))
        project.insertFreezeFrame(Self.still(), for: target, in: tl)
        let clips = Self.clips(project, layer)
        #expect(clips.count == 3)
        #expect(clips[0].startOffset == .zero)
        #expect(clips[0].endOffset == Self.seconds(2))
        #expect(clips[1].id == first)
        #expect(clips[1].startOffset == Self.seconds(2))
        #expect(clips[1].trimStart == .zero)
    }

    @Test func lastsWholeFramesOnAnNTSCTimeline() throws {
        var (project, layer, _, _) = try Self.twoClips()
        let tl = project.rootTimelineID
        project.timelines[0].frameRate = 29.97
        let frame = CMTime(value: 1001 * 30, timescale: 30000)
        let target = try #require(project.freezeFrameTarget(in: tl, at: frame, selected: []))
        let made3 = project.insertFreezeFrame(Self.still(), for: target, in: tl)
        let id = try #require(made3)
        let freeze = try #require(Self.clips(project, layer).first(id: id))
        // 2 s is 59.94 frames: it lasts 60.
        #expect(freeze.placedDuration == CMTime(value: 1001 * 60, timescale: 30000))
    }

    /// The still knows which frame of the video it is, until it is another
    /// picture.
    @Test func theStillIsKnownByItsFrameUntilReplaced() throws {
        var (project, _, first, _) = try Self.twoClips()
        let tl = project.rootTimelineID
        let source = try #require(project.clipAndLayer(first, in: tl)?.clip)
        guard case .media(let assetID) = source.source else { return }
        let index = try #require(project.clips.firstIndex { $0.id == assetID })
        project.clips[index].url = URL(filePath: "/m.mov")
        project.clips[index].alignmentOffset = CMTime(value: 2, timescale: 24)
        let target = try #require(project.freezeFrameTarget(in: tl, at: Self.seconds(1), selected: []))
        var still = Self.still()
        still.url = URL(filePath: "/freeze.png")
        project.insertFreezeFrame(still, for: target, in: tl)
        let kept = try #require(project.mediaClip(id: still.id))
        #expect(kept.frozenFrom == FrozenFrame(assetID: assetID, time: Self.seconds(1)))
        // Frame 24, two later in the realigned file.
        #expect(project.frozenFrame(of: kept, rate: 30)?.frame == 26)

        var other = Self.still()
        other.url = URL(filePath: "/other.png")
        project.replaceMedia(id: still.id, with: other, offset: .zero)
        #expect(project.mediaClip(id: still.id)?.frozenFrom == nil)
    }

    @Test func picksTheSelectedClipElseTheTopmost() throws {
        var project = EditingProject.empty
        let tl = project.rootTimelineID
        let made4 = project.importClip(Self.video("lower"), intoTimeline: tl)
        let lower = try #require(made4)
        let made5 = project.importClip(Self.video("upper"), intoTimeline: tl)
        let upper = try #require(made5)
        #expect(project.freezeFrameTarget(in: tl, at: Self.seconds(1), selected: [])?.clipID == upper.clipID)
        #expect(project.freezeFrameTarget(in: tl, at: Self.seconds(1), selected: [lower.clipID])?.clipID == lower.clipID)
        // A locked clip is passed over; one selected but locked gives none.
        #expect(project.freezeFrameTarget(in: tl, at: Self.seconds(1), selected: [], locked: [upper.clipID])?.clipID == lower.clipID)
        #expect(project.freezeFrameTarget(in: tl, at: Self.seconds(1), selected: [upper.clipID], locked: [upper.clipID]) == nil)
        // Past every clip's end there is nothing to freeze.
        #expect(project.freezeFrameTarget(in: tl, at: Self.seconds(4), selected: []) == nil)
    }

    @Test func soundAndStillsCantBeFrozen() throws {
        var project = EditingProject.empty
        let tl = project.rootTimelineID
        var audio = Self.video("song")
        audio.kind = .audio
        let made6 = project.importClip(audio, intoTimeline: tl)
        _ = try #require(made6)
        let made7 = project.importClip(Self.still(), intoTimeline: tl)
        _ = try #require(made7)
        #expect(project.freezeFrameTarget(in: tl, at: Self.seconds(1), selected: []) == nil)
    }

    @Test func aBackwardsClipFreezesTheFrameItShows() throws {
        var project = EditingProject.empty
        let tl = project.rootTimelineID
        let made8 = project.importClip(Self.video(), intoTimeline: tl)
        let placed = try #require(made8)
        project.editTime(ofClip: placed.clipID, in: tl, layer: placed.layerID) { $0.setReversed(true) }
        let target = try #require(project.freezeFrameTarget(in: tl, at: Self.seconds(1), selected: []))
        let clip = try #require(Self.clips(project, placed.layerID).first)
        let frame = project.timelines[0].frameDuration
        #expect(target.sourceTime == clip.shownSourceTime(atTimelineTime: Self.seconds(1), frame: frame))
        // Backwards from 4 s, a second in shows the frame below 3 s.
        #expect(target.sourceTime == CMTimeSubtract(Self.seconds(3), frame))
    }

    @Test func keepsTheLookHeldAtThatMoment() throws {
        var (project, layer, first, _) = try Self.twoClips()
        let tl = project.rootTimelineID
        var effect = Effect(kind: .transform, controls: [])
        var rotation = EffectControl(kind: .rotation)
        rotation.number = AnimatedValue(ComponentValue(values: [0]))
        rotation.number.setAnimated(true, at: .zero)
        rotation.number.set(ComponentValue(values: [0]), at: .zero)
        rotation.number.set(ComponentValue(values: [100]), at: Self.seconds(2))
        effect.controls.append(rotation)
        project.editClip(first, in: tl) {
            $0.effects = [effect]
            $0.color = BarColor(0xD03D3D)
            $0.volume = AnimatedValue(-6)
        }
        let target = try #require(project.freezeFrameTarget(in: tl, at: Self.seconds(1), selected: []))
        let made9 = project.insertFreezeFrame(Self.still(), for: target, in: tl)
        let id = try #require(made9)
        let freeze = try #require(Self.clips(project, layer).first(id: id))
        let held = try #require(freeze.effects.first?.controls.first?.number)
        #expect(held.keyframes.isEmpty)
        #expect(held.value.values == [50])
        #expect(freeze.color == BarColor(0xD03D3D))
        // A still has no sound, so none of the clip's comes with it.
        #expect(freeze.volume == AnimatedValue(0))
        #expect(freeze.transitionIn == nil && freeze.transitionOut == nil)
    }

    @Test func aClipGoneSinceTheFrameWasReadChangesNothing() throws {
        var (project, layer, first, _) = try Self.twoClips()
        let tl = project.rootTimelineID
        let target = try #require(project.freezeFrameTarget(in: tl, at: Self.seconds(1), selected: []))
        project.deleteClip(first, in: tl, layer: layer)
        let before = project
        let still = Self.still()
        let inserted = project.insertFreezeFrame(still, for: target, in: tl)
        #expect(inserted == nil)
        #expect(project == before)
    }

    @Test func undoNamesIt() throws {
        var (project, _, _, _) = try Self.twoClips()
        let tl = project.rootTimelineID
        let before = project
        let target = try #require(project.freezeFrameTarget(in: tl, at: Self.seconds(1), selected: []))
        project.insertFreezeFrame(Self.still(), for: target, in: tl)
        let name = ProjectChange.step(from: before, to: project)?.name ?? ""
        #expect(name.hasPrefix("Add Freeze Frame to"))

        var atStart = before
        let first = try #require(atStart.freezeFrameTarget(in: tl, at: .zero, selected: []))
        atStart.insertFreezeFrame(Self.still(), for: first, in: tl)
        #expect(ProjectChange.step(from: before, to: atStart)?.name == "Add Freeze Frame")
    }
}
