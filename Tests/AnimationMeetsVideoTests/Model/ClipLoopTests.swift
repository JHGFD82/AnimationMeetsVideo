import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Looped clips: how their source time, which runs on, falls in the part
/// they repeat (docs/clip-loop.md).
@MainActor @Suite struct ClipLoopTests {
    private func time(_ value: Int64, _ scale: Int32 = 24) -> CMTime { CMTime(value: value, timescale: scale) }

    /// Frames 10 to 20 of the source, repeated.
    private var loop: ClipLoop { ClipLoop(start: time(10), length: time(10)) }

    /// A looped clip of a file 100 frames long, or of a one-second animation.
    private func make(_ start: Int64, _ end: Int64, codec: String = "H.264", loop: ClipLoop? = nil) -> (EditingProject, TimelineClip, MediaClip) {
        var project = EditingProject.empty
        project.timelines[0].frameRate = 24
        let media = MediaClip(
            name: "Loop", kind: .video, duration: time(codec == "GIF" ? 24 : 100), frameRate: 24, colorSpace: .rec709, codecName: codec
        )
        project.addMedia(media)
        var clip = TimelineClip(source: .media(media.id), startOffset: time(48), trimStart: time(start), trimEnd: time(end))
        clip.loop = loop ?? self.loop
        project.timelines[0].layers = [TimelineLayer(customName: nil, kind: .video, clips: [clip])]
        return (project, clip, media)
    }

    @Test func momentsRepeatThePart() {
        let fold = loop.fold
        #expect(fold.time(time(10)) == time(10))
        #expect(fold.time(time(19)) == time(19))
        #expect(fold.time(time(20)) == time(10))
        #expect(fold.time(time(47)) == time(17))
        // Drawn out before its start, it goes on backwards.
        #expect(fold.time(time(9)) == time(19))
        #expect(fold.time(time(-3)) == time(17))
        // A hair before a restart, as rounding leaves it, is the restart.
        #expect(fold.time(CMTime(value: 833_333_332, timescale: 1_000_000_000)) == time(10))
        #expect(fold.start(ofRound: 0) == time(10) && fold.start(ofRound: 3) == time(40))
    }

    @Test func stretchesCoverTheClipInOrder() {
        let stretches = loop.fold.stretches(from: time(5), to: time(33))
        #expect(stretches.map(\.from) == [time(5), time(10), time(20), time(30)])
        #expect(stretches.map(\.to) == [time(10), time(20), time(30), time(33)])
        #expect(stretches.map(\.source.start) == [time(15), time(10), time(10), time(10)])
        #expect(stretches.map(\.source.end) == [time(20), time(20), time(20), time(13)])
        #expect(stretches.map(\.ahead) == [time(-10), .zero, time(10), time(20)])
    }

    /// Frames 20 to 30 of an animation 24 long: its last 4, then its first 6.
    @Test func aLoopReachesPastAnAnimationsOwnEnd() throws {
        let fold = try #require(SourceFold.looping(ClipLoop(start: time(20), length: time(10)), over: SourceFold(mode: .loop, length: time(24))))
        #expect(fold.afterItsEnd == .loop)
        #expect(fold.time(time(23)) == time(23))
        #expect(fold.time(time(24)) == .zero)
        #expect(fold.time(time(30)) == time(20))
        #expect(fold.time(time(36)) == time(2))
        let stretches = fold.stretches(from: time(20), to: time(40))
        #expect(stretches.map(\.from) == [time(20), time(24), time(30), time(34)])
        #expect(stretches.map(\.to) == [time(24), time(30), time(34), time(40)])
        #expect(stretches.map(\.source.start) == [time(20), .zero, time(20), .zero])
        #expect(stretches.map(\.ahead) == [.zero, time(24), time(10), time(34)])
        #expect(fold.times(of: time(2), from: time(20), to: time(39)).contains(time(36)))
        #expect(fold.used(from: time(20), to: time(40)) == CMTimeRange(start: .zero, end: time(24)))

        // Stopped, the rest of each iteration is empty.
        let stopped = try #require(SourceFold.looping(ClipLoop(start: time(20), length: time(10)), over: SourceFold(mode: .stop, length: time(24))))
        #expect(stopped.time(time(25)) == nil && stopped.time(time(31)) == time(21))
        #expect(stopped.stretches(from: time(20), to: time(40)).map(\.from) == [time(20), time(30)])
    }

    @Test func whatALoopedClipPlaysOfItsFile() {
        let (project, clip, media) = make(10, 50)
        #expect(clip.playedRange == loop.range)
        #expect(clip.usedRange(of: media) == loop.range)
        #expect(clip.footagePiece?.start == time(10) && clip.footagePiece?.end == time(20))
        #expect(project.uses(of: .media(media.id), within: CMTimeRange(start: time(30), end: time(40))).isEmpty)
        #expect(project.uses(of: .media(media.id), within: CMTimeRange(start: time(12), end: time(13))).count == 1)
        // Less than an iteration plays only that much of it.
        #expect(make(22, 25).1.playedRange == CMTimeRange(start: time(12), end: time(15)))
        #expect(clip.sourceTimes(playing: time(12)).contains(time(42)))
        #expect(clip.sourceTimes(playing: time(30)).isEmpty)
    }

    @Test func itRunsOnPastItsFootage() throws {
        let (project, clip, _) = make(10, 50)
        #expect(project.hasEndlessSource(clip) && project.fitsFootage(clip))
        #expect(project.afterItsEnd(of: clip) == nil)
        let layer = project.timelines[0].layers[0].id
        let longer = try #require(project.resolvedLoopEdge(of: clip.id, in: project.rootTimelineID, layer: layer, edge: .trailing, to: time(538)))
        #expect(longer.trimEnd == time(500) && longer.loop == loop)
    }

    @Test func aLoopedAnimationKeepsWhatItDoesAfterItsEnd() {
        var (project, clip, _) = make(0, 48, codec: "GIF", loop: ClipLoop(start: .zero, length: time(6)))
        #expect(project.afterItsEnd(of: clip) == .loop)
        project.setAfterItsEnd(.hold, ofClips: [clip.id], in: project.rootTimelineID)
        clip = project.timelines[0].layers[0].clips[0]
        #expect(project.afterItsEnd(of: clip) == .hold)
        #expect(project.sourceFold(of: clip)?.mode == .loop)
    }

    /// The blade: two loops, every frame showing what it did.
    @Test func aSplitKeepsThePhase() throws {
        var (project, clip, media) = make(10, 50)
        let whole = clip
        project.timelines[0].layers[0].clips.splitClip(clip.id, at: time(27))
        let halves = project.timelines[0].layers[0].clips
        #expect(halves.count == 2 && halves.allSatisfy { $0.loop == loop })
        for frame in 48..<88 {
            let at = time(Int64(frame))
            clip = try #require(halves.first { $0.startOffset <= at && at < $0.endOffset })
            #expect(clip.fileTime(in: media, forSourceTime: clip.sourceTime(atTimelineTime: at))
                == whole.fileTime(in: media, forSourceTime: whole.sourceTime(atTimelineTime: at)))
        }
    }

    @Test func aCutInWhatItRepeatsLeavesItAlone() {
        var (project, clip, media) = make(10, 50)
        project.followSceneCuts(SceneCutChange(added: [time(15), time(35)], removed: []), ofAsset: media.id)
        #expect(project.timelines[0].layers[0].clips == [clip])
        clip.loop = nil
        project.timelines[0].layers[0].clips = [clip]
        project.followSceneCuts(SceneCutChange(added: [time(15), time(35)], removed: []), ofAsset: media.id)
        #expect(project.timelines[0].layers[0].clips.count == 3)
    }

    @Test func savedAndReadBack() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-loop-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let gif = folder.appending(path: "Loop.gif")
        try AnimatedFixtures.gif([.fill(3), .fill(4)]).write(to: gif)
        let media = try await MediaImporter.importClip(at: gif, packageURL: nil)
        var project = EditingProject.empty
        project.timelines[0].frameRate = 24
        project.addMedia(media)
        var looped = TimelineClip(source: .media(media.id), startOffset: .zero, trimStart: time(2), trimEnd: time(14))
        looped.loop = ClipLoop(start: time(2), length: time(2))
        let plain = TimelineClip(source: .media(media.id), startOffset: time(100), trimStart: .zero, trimEnd: time(24))
        project.timelines[0].layers = [TimelineLayer(customName: nil, kind: .video, clips: [looped, plain])]
        let package = folder.appending(path: "Project.amv", directoryHint: .isDirectory)
        try await ProjectStore.save(project, to: package)
        let clips = try await ProjectStore.load(from: package).project.timelines[0].layers[0].clips
        #expect(clips.map(\.loop) == [looped.loop, nil])
        #expect(clips[0].trimStart == time(2) && clips[0].trimEnd == time(14))
    }
}
