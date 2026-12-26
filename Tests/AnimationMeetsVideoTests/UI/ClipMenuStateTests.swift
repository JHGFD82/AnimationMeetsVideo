import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// What the Clip menu shows of the clips selected.
@MainActor @Suite struct ClipMenuStateTests {
    private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }

    /// A project with a clip of a video with sound, one of a song, and a
    /// text on layers of their own.
    private func fixture() throws -> (project: EditingProject, video: UUID, song: UUID, text: UUID) {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let film = MediaClip(name: "Film", kind: .video, url: nil, duration: seconds(10), frameRate: 24, colorSpace: .rec709, codecName: "H.264", hasAudio: true)
        let song = MediaClip(name: "Song", kind: .audio, url: nil, duration: seconds(10), frameRate: 0, colorSpace: .rec709, codecName: "AAC", hasAudio: true)
        let video = project.importClip(film, intoTimeline: main)
        let sound = project.importClip(song, intoTimeline: main)
        let text = project.addShapeLayer(.text, to: main)
        return (project, try #require(video).clipID, try #require(sound).clipID, try #require(text).clipID)
    }

    private func state(_ project: EditingProject, _ clips: UUID..., locked: Set<UUID> = []) -> ClipMenuState? {
        .make(clips: Set(clips), in: project.rootTimelineID, of: project, locked: locked)
    }

    @Test func thereIsNoneWithoutAClipThatMayChange() throws {
        let (project, video, song, _) = try fixture()
        #expect(ClipMenuState.make(clips: [], in: project.rootTimelineID, of: project) == nil)
        #expect(state(project, UUID()) == nil)
        #expect(state(project, video, song, locked: [song]) == nil)
        #expect(state(project, video, locked: [song]) != nil)
    }

    @Test func eachKindOfClipOffersWhatItHas() throws {
        let (project, video, song, text) = try fixture()
        let film = try #require(state(project, video))
        #expect(film.hasSpeed && film.hasFrames && film.playsSound && film.canMakePattern && film.footage != nil)
        let sound = try #require(state(project, song))
        #expect(sound.hasSpeed && sound.playsSound && !sound.hasFrames && !sound.canMakePattern)
        let words = try #require(state(project, text))
        #expect(!words.hasSpeed && !words.hasFrames && !words.playsSound && words.canMakePattern && words.footage == nil)
        // Show in Clips Browser picks one.
        #expect(try #require(state(project, video, song)).footage == nil)
    }

    @Test func clipsThatDifferCheckNothing() throws {
        var (project, video, song, _) = try fixture()
        let main = project.rootTimelineID
        #expect(state(project, video, song)?.speed == 100)
        project.editClip(video, in: main) {
            $0.time.speed = AnimatedValue(50)
            $0.soundMuted = true
            $0.color = BarColor.presetRows[0][0].color
        }
        #expect(state(project, video)?.speed == 50)
        let both = try #require(state(project, video, song))
        #expect(both.speed == nil && !both.hasSpeedRamp)
        #expect(both.hasMixedColors && both.color == nil)
        // One still sounds, so the item mutes both.
        #expect(!both.isMuted)
        #expect(state(project, video)?.isMuted == true)
    }

    @Test func aLoopAndTheShutterShow() throws {
        var (project, video, _, _) = try fixture()
        let before = try #require(state(project, video))
        #expect(!before.hasLoop && !before.hasMotionBlur && !before.hasTrails)
        project.editClip(video, in: project.rootTimelineID) {
            $0.loop = ClipLoop(start: .zero, length: seconds(2))
            $0.shutter.motionBlur = MotionBlur()
        }
        let after = try #require(state(project, video))
        #expect(after.hasLoop && after.hasMotionBlur && !after.hasTrails)
    }

    /// An edit the menu shows nothing of leaves the menu bar alone.
    @Test func actionsCompareByWhatTheyShow() throws {
        let (project, video, _, _) = try fixture()
        func actions(_ project: EditingProject, designs: Bool = true) throws -> ClipActions {
            ClipActions(
                timelineID: project.rootTimelineID, state: try #require(state(project, video)), edit: { _, _ in }, editTime: { _, _ in },
                pickColor: { _ in }, moveAcrossLayers: { _, _ in }, detachAudio: { _ in }, breakApartLoops: { _ in }, removeLoops: { _ in },
                nest: { _ in }, makePattern: designs ? { _, _ in } : nil
            )
        }
        var moved = project
        moved.editClip(video, in: project.rootTimelineID) { $0.startOffset = seconds(1) }
        #expect(try actions(moved) == actions(project))
        var slowed = project
        slowed.editClip(video, in: project.rootTimelineID) { $0.time.speed = AnimatedValue(50) }
        #expect(try actions(slowed) != actions(project))
        #expect(try actions(project, designs: false) != actions(project))
    }
}
