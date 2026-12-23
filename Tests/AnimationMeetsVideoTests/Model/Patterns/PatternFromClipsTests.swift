import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// New Pattern from Clips (docs/pattern-designer.md, "The designer").
struct PatternFromClipsTests {
    private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 24) }

    /// An adjustment over a star from 3 s, over footage with sound from 2 s
    /// that crossfades into more of it.
    private func fixture() -> (EditingProject, adjustment: UUID, star: UUID, first: UUID, second: UUID) {
        var project = EditingProject.empty
        project.timelines[0].frameSize = CGSize(width: 1280, height: 720)
        let main = project.rootTimelineID
        let media = MediaClip(name: "Reel", kind: .video, url: URL(filePath: "/tmp/reel.mov"), duration: seconds(60), frameRate: 24, colorSpace: .rec709, codecName: "avc1", hasAudio: true)
        project.clips.append(media)
        var first = TimelineClip(source: .media(media.id), startOffset: seconds(2), trimStart: seconds(10), trimEnd: seconds(14))
        first.effects = [PatternFixture.transform(position: CGVector(dx: 40, dy: -20))]
        first.transitionIn = ClipTransition(kind: .crossfade, duration: seconds(0.5))
        var second = TimelineClip(source: .media(media.id), startOffset: seconds(6), trimStart: seconds(30), trimEnd: seconds(32))
        second.transitionIn = ClipTransition(kind: .crossfade, duration: seconds(1), lead: seconds(0.5))
        project.timelines[0].layers = [TimelineLayer(kind: .video, clips: [first, second])]
        let star = project.addShapeLayer(.star, to: main, from: seconds(3))!.clipID
        var adjustment = TimelineClip(source: .adjustment, startOffset: seconds(3), trimStart: .zero, trimEnd: seconds(2))
        adjustment.reach = project.timelines[0].layers[1].id
        var layer = TimelineLayer(kind: .video, clips: [adjustment])
        layer.isAdjustment = true
        project.timelines[0].layers.insert(layer, at: 0)
        return (project, adjustment.id, star, first.id, second.id)
    }

    @Test func copiesKeepTheirTimesTransformsAndTransitions() throws {
        var (project, adjustment, star, first, second) = fixture()
        let before = project
        let made = project.newPattern(from: [adjustment, star, first, second], in: project.rootTimelineID)
        let pattern = try #require(project.timeline(id: made ?? UUID()))
        #expect(pattern.isPattern && pattern.frameSize == CGSize(width: 1280, height: 720) && pattern.frameRate == project.timelines[0].frameRate)
        #expect(pattern.layers.map { $0.clips.map(\.startOffset.seconds) } == [[1], [1], [0, 4]])
        #expect(pattern.layers.map(\.cellReach) == [.overhangs, .overhangs, .cutToCell])
        #expect(pattern.layers[0].isAdjustment && pattern.layers[0].clips[0].reach == pattern.layers[2].id)
        let footage = pattern.layers[2].clips
        #expect(footage[0].trimStart == seconds(10) && footage[0].placedDuration == seconds(4))
        #expect(footage[0].effects[0].control(.position)?.number == before.timelines[0].layers[2].clips[0].effects[0].control(.position)?.number)
        #expect(footage[0].transitionIn != nil && footage[1].transitionIn == before.timelines[0].layers[2].clips[1].transitionIn)
        #expect(footage.allSatisfy { $0.streams == .video })
        // Separate from then on, and the originals as they were.
        let ids = Set(before.timelines[0].layers.flatMap(\.clips).flatMap { [$0.id] + $0.effects.map(\.id) })
        #expect(ids.isDisjoint(with: pattern.layers.flatMap(\.clips).flatMap { [$0.id] + $0.effects.map(\.id) }))
        #expect(project.timelines[0] == before.timelines[0])
    }

    @Test func whatPointsAtSomethingLeftBehindIsDropped() throws {
        var (project, adjustment, _, _, second) = fixture()
        let made = project.newPattern(from: [adjustment, second], in: project.rootTimelineID)
        let layers = try #require(project.timeline(id: made ?? UUID())?.layers)
        #expect(layers.count == 2)
        // Its crossfade was from the clip that stayed.
        #expect(layers[1].clips[0].transitionIn == nil)
        #expect(layers[0].clips[0].reach == layers[1].id)
        #expect(layers.map { $0.clips[0].startOffset.seconds } == [0, 3])
    }

    @Test func hidingTheOriginalsKeepsTheirSound() throws {
        var (project, _, star, first, second) = fixture()
        let made = project.newPattern(from: [star, first], in: project.rootTimelineID, hidingOriginals: true)
        #expect(made != nil)
        let main = project.timelines[0]
        func clip(_ id: UUID) -> TimelineClip? { main.layers.flatMap(\.clips).first { $0.id == id } }
        #expect(clip(star)?.enabled == false && clip(first)?.enabled == false && clip(second)?.enabled == true)
        let sound = main.layers.filter { $0.kind == .sound }.flatMap(\.clips)
        #expect(sound.count == 1 && sound[0].streams == .audio && sound[0].startOffset == seconds(2) && sound[0].enabled)
    }

    @Test func soundAloneMakesNone() {
        var (project, _, _, first, _) = fixture()
        project.editClip(first, in: project.rootTimelineID) { $0.streams = .audio }
        let before = project
        let made = project.newPattern(from: [first], in: project.rootTimelineID)
        #expect(made == nil && project == before)
    }
}
