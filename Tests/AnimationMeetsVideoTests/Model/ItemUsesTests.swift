import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

@Suite struct ItemUsesTests {
    private static func s(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }

    private static func media(_ name: String = "Clip") -> MediaClip {
        MediaClip(
            name: name, kind: .video, url: nil, duration: s(5),
            frameRate: 24, colorSpace: .rec709, codecName: "Stub"
        )
    }

    private static func addTimeline(_ name: String, to project: inout EditingProject) -> UUID {
        project.addTimeline(name: name, frameSize: CGSize(width: 1920, height: 1080), frameRate: 24, colorSpace: .rec709)
    }

    /// A matte wipe's video is used by it: removing it was never asked
    /// about, and pasting the clip elsewhere left it behind (F84).
    @MainActor @Test func aMatteWipesVideoIsUsed() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let shot = Self.media("Shot"), matte = Self.media("Smoke")
        project.addMedia(matte)
        let placed = project.importClip(shot, intoTimeline: main)
        let clipID = try #require(placed).clipID
        project.editClip(clipID, in: main) {
            $0.transitionIn = ClipTransition(kind: .matteWipe, duration: Self.s(1))
            $0.transitionIn?.options.matte = .clip(matte.id)
        }
        let uses = project.uses(of: .media(matte.id))
        #expect(uses.map(\.matteOf) == [.leading])
        #expect(uses.first?.isClip == false && uses.first?.isEffectInput == false)
        #expect(project.isUsed(.media(matte.id)))
        // Its first frame is what is read.
        #expect(project.uses(of: .media(matte.id), within: CMTimeRange(start: Self.s(1), end: Self.s(2))).isEmpty)
        #expect(RemovalRequest.message(subject: "It", object: "it", uses: uses, in: project, action: "Remove").contains("the matte wipe using it use noise"))

        let bundle = try #require(project.clipBundle(clipID, in: main))
        #expect(Set(bundle.sources.media.map(\.id)) == [shot.id, matte.id])

        // Another kind keeps the setting and doesn't use it.
        var other = project
        other.editClip(clipID, in: main) { $0.transitionIn?.kind = .wipe }
        #expect(!other.isUsed(.media(matte.id)))

        project.removeMedia([matte.id])
        #expect(project.clipAndLayer(clipID, in: main)?.clip.transitionIn?.options.matte == .noise)
        #expect(project.clipAndLayer(clipID, in: main)?.clip.transitionIn?.kind == .matteWipe)
    }

    /// A clip of the asset and an effect taking it as its input each count,
    /// with the clip's place on its timeline; a range counts only what
    /// plays some of it.
    @Test func findsEveryUseOfAnAsset() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let shot = Self.media("Shot"), matte = Self.media("Matte")
        project.addMedia(matte)
        let placed = project.importClip(shot, intoTimeline: main)
        let clipID = try #require(placed).clipID
        var effect = Effect(kind: .matte)
        effect.input = EffectInput(source: .asset(matte.id), offset: Self.s(3))
        project.editClip(clipID, in: main) { $0.effects = [effect] }

        let ofShot = project.uses(of: .media(shot.id))
        #expect(ofShot.count == 1)
        #expect(ofShot.first?.timelineID == main && ofShot.first?.clipID == clipID && ofShot.first?.isEffectInput == false)
        #expect(ofShot.first?.start == .zero && ofShot.first?.duration.seconds == 5)

        let ofMatte = project.uses(of: .media(matte.id))
        #expect(ofMatte.map(\.effectID) == [effect.id])
        // Used through a clip and through an input alike; a timeline nothing
        // embeds isn't.
        #expect(project.isUsed(.media(shot.id)))
        #expect(project.isUsed(.media(matte.id)))
        #expect(!project.isUsed(.timeline(main)))
        // The matte plays from 3 s, so a range before that holds no use.
        #expect(project.uses(of: .media(matte.id), within: CMTimeRange(start: .zero, end: Self.s(2))).isEmpty)
        #expect(project.uses(of: .media(matte.id), within: CMTimeRange(start: Self.s(4), end: Self.s(5))).count == 1)
    }

    /// Removing an asset deletes its clips (their layer stays) and takes it
    /// off the effects using it; other media stays.
    @Test func removingMediaTakesItsUsesWithIt() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let shot = Self.media("Shot"), matte = Self.media("Matte"), other = Self.media("Other")
        project.addMedia(matte)
        let placedShot = project.importClip(shot, intoTimeline: main)
        let placedOther = project.importClip(other, intoTimeline: main)
        let shotLayer = try #require(placedShot).layerID
        let otherClip = try #require(placedOther).clipID
        var effect = Effect(kind: .matte)
        effect.input = EffectInput(source: .asset(matte.id))
        project.editClip(otherClip, in: main) { $0.effects = [effect] }

        let removed = project.removeMedia([shot.id, matte.id])
        #expect(Set(removed) == [shot.id, matte.id])
        #expect(project.clips.map(\.id) == [other.id])
        #expect(project.timeline(id: main)?.layer(id: shotLayer)?.clips.isEmpty == true)
        let kept = try #require(project.clipAndLayer(otherClip, in: main)?.clip)
        #expect(kept.effects.first?.input == nil)
        #expect(!project.isUsed(.media(matte.id)))
    }

    /// Any timeline but the main one can go, and the clips embedding it and
    /// inputs taking it go with it; what it embedded stays.
    @Test func deletingATimelineTakesItsUsesWithIt() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let scene = Self.addTimeline("Scene", to: &project)
        let inner = Self.addTimeline("Inner", to: &project)
        let input = Self.addTimeline("Input", to: &project)
        _ = project.importClip(Self.media(), intoTimeline: inner)
        _ = project.importClip(Self.media(), intoTimeline: input)
        let nested = project.embedTimeline(inner, intoTimeline: scene)
        let embedded = project.embedTimeline(scene, intoTimeline: main)
        let host = try #require(embedded)
        #expect(nested != nil)
        var effect = Effect(kind: .matte)
        effect.input = EffectInput(source: .timeline(input))
        project.editClip(host.clipID, in: main) { $0.effects = [effect] }
        #expect(project.uses(of: .timeline(scene)).count == 1)
        #expect(project.uses(of: .timeline(input)).map(\.effectID) == [effect.id])

        #expect(!project.canDeleteTimeline(main))
        let deleted = project.deleteTimelines([main, scene, input])
        #expect(Set(deleted) == [scene, input])
        #expect(project.timeline(id: main)?.layers.allSatisfy(\.clips.isEmpty) == true)
        #expect(project.timeline(id: inner) != nil)
        #expect(project.timelines.map(\.id) == [main, inner])
    }
}
