import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Which frame Add Freeze Frame takes, and the still it adds to the
/// assets (`EditingProject.addFreezeFrame`).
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

    @Test func theStillIsAddedToTheAssetsAlone() throws {
        var (project, _, first, _) = try Self.twoClips()
        let tl = project.rootTimelineID, timelines = project.timelines
        let target = try #require(project.freezeFrameTarget(in: tl, at: Self.seconds(1), selected: []))
        #expect(target.clipID == first)
        #expect(target.sourceTime == Self.seconds(1))
        let still = Self.still()
        let added = project.addFreezeFrame(still, of: target)
        #expect(added)
        #expect(project.mediaClip(id: still.id)?.frozenFrom?.assetID == target.assetID)
        #expect(project.timelines == timelines)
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
        project.addFreezeFrame(still, of: target)
        let kept = try #require(project.mediaClip(id: still.id))
        #expect(kept.frozenFrom == FrozenFrame(assetID: assetID, time: Self.seconds(1)))
        // Frame 24, two later in the realigned file.
        #expect(project.frozenFrame(of: kept, rate: 30)?.frame == 26)

        var other = Self.still()
        other.url = URL(filePath: "/other.png")
        project.replaceMedia(id: still.id, with: other, offset: .zero)
        #expect(project.mediaClip(id: still.id)?.frozenFrom == nil)
        #expect(project.mediaClip(id: still.id)?.isFreezeFrame == false)
    }

    /// One plain clip gives its file's own frame; with anything over it or
    /// done to it, all the timeline shows is kept.
    @Test func whatIsKeptIsWhatShows() throws {
        let (plain, layer, first, second) = try Self.twoClips()
        let tl = plain.rootTimelineID, at = Self.seconds(1)
        func keeps(_ project: EditingProject, at time: CMTime = at) -> FreezeFrameSource? { project.freezeFrameSource(in: tl, at: time) }
        func isFootage(_ source: FreezeFrameSource?) -> Bool { if case .footage = source { true } else { false } }
        #expect(isFootage(keeps(plain)))
        // Between the clips, and past them, nothing shows.
        #expect(keeps(plain, at: CMTime(value: 9, timescale: 2)) == nil)
        #expect(keeps(plain, at: Self.seconds(7)) == nil)

        var covered = plain
        let over = covered.importClip(Self.still(), intoTimeline: tl)
        let still = try #require(over)
        #expect(keeps(covered) == .timeline(tl, time: at))
        covered.editClip(still.clipID, in: tl) { $0.enabled = false }
        #expect(isFootage(keeps(covered)))
        covered.updateLayer(layer, in: tl) { $0.isHidden = true }
        #expect(keeps(covered) == nil)

        var effected = plain
        effected.editClip(first, in: tl) { $0.effects = [Effect(kind: .transform)] }
        #expect(keeps(effected) == .timeline(tl, time: at))
        effected.editClip(first, in: tl) { $0.effects[0].enabled = false }
        #expect(isFootage(keeps(effected)))
        effected.editClip(second, in: tl) { $0.effects = [Effect(kind: .transform)] }
        #expect(isFootage(keeps(effected)))
    }

    /// Every iteration of a looped clip shows its footage again, and a
    /// freeze frame is of the frame showing, down to loops of one frame.
    @Test(arguments: [24, 6, 1]) func aLoopedClipFreezesInAnyIteration(length: Int64) throws {
        var project = EditingProject.empty
        let tl = project.rootTimelineID
        let made = project.importClip(Self.video(), intoTimeline: tl)
        let placed = try #require(made)
        func frames(_ value: Int64) -> CMTime { CMTime(value: value, timescale: 24) }
        project.trimClipEnd(placed.clipID, in: tl, layer: placed.layerID, to: frames(length))
        project.loopClip(placed.clipID, in: tl, layer: placed.layerID, edge: .trailing, to: frames(length * 5))
        let clip = try #require(project.clipAndLayer(placed.clipID, in: tl)?.clip)
        #expect(clip.loop != nil)
        for frame in 0..<length * 5 {
            guard case .footage(let target) = project.freezeFrameSource(in: tl, at: frames(frame)) else {
                Issue.record("nothing to freeze at frame \(frame)")
                return
            }
            #expect(target.shownTime == frames(frame % length), "frame \(frame)")
            let alone = project.freezeFrameSource(ofClip: placed.clipID, in: tl, at: frames(frame))
            #expect(alone == .footage(target))
        }
    }

    /// A clip's own menu keeps that clip, whatever is over it.
    @Test func aClipsOwnMenuKeepsItAlone() throws {
        var (project, _, first, _) = try Self.twoClips()
        let tl = project.rootTimelineID, at = Self.seconds(1)
        let over = project.importClip(Self.video("over"), intoTimeline: tl)
        let top = try #require(over)
        project.editClip(first, in: tl) { $0.effects = [Effect(kind: .transform)] }
        guard case .footage(let target) = project.freezeFrameSource(ofClip: first, in: tl, at: at) else {
            Issue.record("no footage")
            return
        }
        #expect(target.clipID == first)
        #expect(project.freezeFrameSource(ofClip: first, in: tl, at: Self.seconds(6)) == nil)

        let nesting = project.nestClips([top.clipID], in: tl, named: "Inside")
        let made = try #require(nesting)
        let nested = made.timelineID
        let clip = try #require(project.clipAndLayer(made.clipID, in: tl)?.clip)
        #expect(project.canFreeze(clip))
        #expect(project.freezeFrameSource(ofClip: clip.id, in: tl, at: at) == .timeline(nested, time: at, overNothing: true))
        // A still is one already.
        #expect(!project.canFreeze(TimelineClip(source: .media(Self.still().id), startOffset: .zero, trimStart: .zero, trimEnd: at)))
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

    @Test func aVideoGoneSinceTheFrameWasReadChangesNothing() throws {
        var (project, _, _, _) = try Self.twoClips()
        let tl = project.rootTimelineID
        let target = try #require(project.freezeFrameTarget(in: tl, at: Self.seconds(1), selected: []))
        project.timelines[0].layers = []
        project.clips.removeAll { $0.id == target.assetID }
        let before = project
        let added = project.addFreezeFrame(Self.still(), of: target)
        #expect(!added)
        #expect(project == before)
    }

    @Test func undoNamesIt() throws {
        var (project, _, _, _) = try Self.twoClips()
        let before = project
        let target = try #require(project.freezeFrameTarget(in: project.rootTimelineID, at: Self.seconds(1), selected: []))
        project.addFreezeFrame(Self.still(), of: target)
        let name = ProjectChange.step(from: before, to: project)?.name ?? ""
        #expect(name.hasPrefix("Add Freeze Frame of"), "\(name)")
    }
}
