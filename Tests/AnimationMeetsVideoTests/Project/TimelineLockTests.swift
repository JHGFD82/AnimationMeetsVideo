import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// A timeline locked to one window (`ProjectState.TimelineLock`), as the
/// Pattern Designer has its pattern.
@MainActor
struct TimelineLockTests {
    private let window = UUID(), other = UUID()

    private func fixture() -> (state: ProjectState, pattern: UUID, media: UUID, key: UUID) {
        var (project, pattern) = PatternSetupTests.project()
        let media = MediaClip(name: "Reel", kind: .video, url: URL(filePath: "/tmp/reel.mov"), duration: CMTime(value: 5, timescale: 1), frameRate: 24, colorSpace: .rec709, codecName: "avc1", hasAudio: true)
        project.clips.append(media)
        let state = ProjectState(project)
        state.onRefused = { _ in }
        let key = state.lock(timeline: pattern, for: window, keeping: [media.id])
        return (state, pattern, media.id, key)
    }

    @Test func onlyItsWindowEditsIt() {
        let (state, pattern, _, key) = fixture()
        var refused: [ProjectState.Refusal] = []
        state.onRefused = { refused.append($0) }
        state[from: other].renameTimeline(pattern, to: "Theirs")
        state.value.renameTimeline(pattern, to: "A script's")
        state[from: other].updateTimelineSettings(pattern, name: "Pattern", frameSize: CGSize(width: 1920, height: 1080), frameRate: 60, colorSpace: .rec709)
        #expect(refused == Array(repeating: .lockedTimeline(pattern), count: 3))
        #expect(state.value.timeline(id: pattern)?.name == "Pattern")
        state[from: window].renameTimeline(pattern, to: "Mine")
        #expect(state.value.timeline(id: pattern)?.name == "Mine")
        state.unlock(key)
        state[from: other].renameTimeline(pattern, to: "Theirs")
        #expect(state.value.timeline(id: pattern)?.name == "Theirs")
        #expect(refused.count == 3)
    }

    @Test func nobodyDeletesItOrWhatItUses() {
        let (state, pattern, media, _) = fixture()
        for writer in [window, other] {
            state[from: writer].deleteTimelines([pattern])
            state[from: writer].clips.removeAll { $0.id == media }
            let index = state.value.clips.firstIndex { $0.id == media }!
            state[from: writer].clips[index].duration = CMTime(value: 1, timescale: 1)
        }
        #expect(state.value.timeline(id: pattern) != nil)
        #expect(state.value.mediaClip(id: media)?.duration == CMTime(value: 5, timescale: 1))
    }

    @Test func theRestStaysEditable() {
        let (state, pattern, media, _) = fixture()
        state[from: other].name = "Renamed"
        _ = state[from: other].addShapeLayer(.star, to: state.value.rootTimelineID)
        #expect(state.value.name == "Renamed")
        #expect(state.value.timelines[0].layers.count == 1)
        // A file found again in another folder is the same media.
        let index = state.value.clips.firstIndex { $0.id == media }!
        state[from: other].clips[index].url = URL(filePath: "/tmp/elsewhere/reel.mov")
        #expect(state.value.mediaClip(id: media)?.url?.path == "/tmp/elsewhere/reel.mov")
        var changed = state.value
        changed.renameTimeline(pattern, to: "No")
        #expect(!state.allows(changed, from: other) && !state.allows(changed))
        #expect(state.allows(changed, from: window))
    }

    @Test func whyIsSaidByName() {
        let (state, pattern, media, _) = fixture()
        #expect(TimelineLockRefusal.message(.lockedTimeline(pattern), in: state.value).contains("\u{201C}Pattern\u{201D} is open"))
        #expect(TimelineLockRefusal.message(.keptItem(media), in: state.value).contains("\u{201C}Reel\u{201D} is used"))
    }
}
