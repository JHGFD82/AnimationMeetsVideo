import CoreMedia
import Foundation
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// Clips of animated pictures play on past their end. Which frames they
/// show is checked by `FrameIdentityTests`.
@MainActor @Suite struct AfterItsEndTests {
    private func time(_ value: Int64, _ scale: Int32 = 24) -> CMTime { CMTime(value: value, timescale: scale) }

    /// A clip of an animation one second long, from `start` to `end`.
    private func make(_ start: CMTime, _ end: CMTime, at offset: CMTime = .zero, codec: String = "GIF") -> (EditingProject, TimelineClip, UUID) {
        var project = EditingProject.empty
        project.timelines[0].frameRate = 24
        let media = MediaClip(name: "Loop", kind: .video, duration: time(24), frameRate: 12, colorSpace: .rec709, codecName: codec)
        project.addMedia(media)
        let clip = TimelineClip(source: .media(media.id), startOffset: offset, trimStart: start, trimEnd: end)
        let layer = TimelineLayer(customName: nil, kind: .video, clips: [clip])
        project.timelines[0].layers = [layer]
        return (project, clip, layer.id)
    }

    @Test func momentsFallInTheSourceAsTheModeSays() {
        func fold(_ mode: AfterItsEnd) -> SourceFold { SourceFold(mode: mode, length: time(24)) }
        #expect(fold(.loop).time(time(30)) == time(6))
        #expect(fold(.loop).time(time(-6)) == time(18))
        #expect(fold(.loop).time(time(48)) == .zero)
        // A hair before a restart, as rounding leaves it, is the restart.
        #expect(fold(.loop).time(CMTime(value: 999_999_999, timescale: 1_000_000_000)) == .zero)
        #expect(fold(.hold).time(time(-6)) == .zero)
        #expect(fold(.hold).time(time(90)) == fold(.hold).last)
        #expect(fold(.stop).time(time(-1)) == nil)
        #expect(fold(.stop).time(time(24)) == nil)
        #expect(fold(.stop).time(time(23)) == time(23))
    }

    @Test(arguments: AfterItsEnd.allCases) func stretchesCoverTheClipInOrder(_ mode: AfterItsEnd) {
        let fold = SourceFold(mode: mode, length: time(24))
        let stretches = fold.stretches(from: time(-10), to: time(60))
        for (a, b) in zip(stretches, stretches.dropFirst()) { #expect(a.to == b.from) }
        #expect(stretches.first?.from == (mode == .stop ? .zero : time(-10)))
        #expect(stretches.last?.to == (mode == .stop ? time(24) : time(60)))
        #expect(stretches.count == (mode == .loop ? 4 : mode == .hold ? 3 : 1))
        for stretch in stretches where !stretch.isHeld {
            #expect(stretch.source.duration == CMTimeSubtract(stretch.to, stretch.from))
            #expect(stretch.source.start >= .zero && stretch.source.end <= time(24))
        }
    }

    @Test func whatAClipUsesOfItsFile() {
        let loop = SourceFold(mode: .loop, length: time(24)), hold = SourceFold(mode: .hold, length: time(24))
        #expect(loop.used(from: time(30), to: time(40)) == CMTimeRange(start: time(6), end: time(16)))
        #expect(loop.used(from: time(20), to: time(30)) == CMTimeRange(start: .zero, end: time(24)))
        #expect(hold.used(from: time(20), to: time(90)) == CMTimeRange(start: time(20), end: time(24)))
        #expect(hold.used(from: time(50), to: time(90))?.end == time(24))
        #expect(SourceFold(mode: .stop, length: time(24)).used(from: time(50), to: time(90)) == nil)
    }

    @Test func aTrimReachesPastBothEndsAndKeepsThePhase() throws {
        var (project, clip, layer) = make(.zero, time(24), at: time(48))
        let id = project.rootTimelineID
        project.trimClipEnd(clip.id, in: id, layer: layer, to: time(100))
        project.trimClipStart(clip.id, in: id, layer: layer, to: time(-30))
        let trimmed = try #require(project.clipAndLayer(clip.id, in: id)?.clip)
        #expect(trimmed.trimStart == time(-30))
        #expect(trimmed.trimEnd == time(100))
        #expect(trimmed.startOffset == time(18))

        // Any other video stops at its ends.
        (project, clip, layer) = make(.zero, time(24), at: time(48), codec: "H.264")
        project.trimClipEnd(clip.id, in: project.rootTimelineID, layer: layer, to: time(100))
        project.trimClipStart(clip.id, in: project.rootTimelineID, layer: layer, to: time(-30))
        #expect(project.timelines[0].layers[0].clips[0] == clip)
    }

    @Test func aBackwardsClipReachesPastBothEnds() throws {
        var (project, clip, layer) = make(.zero, time(24), at: time(48))
        let id = project.rootTimelineID
        project.editTime(ofClip: clip.id, in: id, layer: layer) { $0.speed = AnimatedValue(-100) }
        let end = try #require(project.resolvedTrimEnd(of: clip.id, in: id, layer: layer, to: time(-40)))
        #expect(end.trimStart == time(-40))
        let start = try #require(project.resolvedTrimStart(of: clip.id, in: id, layer: layer, to: time(60)))
        #expect(start.trimEnd == time(60))
        clip = end
        #expect(project.fitsFootage(clip))
    }

    @Test func aSlipGoesRoundAndKeepsTheLength() throws {
        let (project, clip, layer) = make(.zero, time(24))
        let slipped = try #require(project.resolvedSlip(of: clip.id, in: project.rootTimelineID, layer: layer, by: time(-31)))
        #expect(slipped.trimStart == time(-31))
        #expect(slipped.trimmedDuration == time(24))
    }

    @Test func aTransitionHasAllItWantsOnEitherSide() {
        let (project, clip, _) = make(.zero, time(24))
        var next = clip
        next.id = UUID()
        next.startOffset = clip.endOffset
        let spare = project.spareFootage(outgoing: clip, incoming: next, frame: time(1), sceneTracks: [:])
        #expect(spare.tail > time(24 * 60) && spare.head > time(24 * 60))
    }

    @Test func onlyClipsThatPlayOnTakeTheSetting() {
        var (project, clip, _) = make(.zero, time(24))
        let id = project.rootTimelineID
        #expect(project.afterItsEnd(of: clip) == .loop)
        project.setAfterItsEnd(.hold, ofClips: [clip.id], in: id)
        #expect(project.timelines[0].layers[0].clips[0].afterItsEnd == .hold)
        project.setAfterItsEnd(.loop, ofClips: [clip.id], in: id)
        #expect(project.timelines[0].layers[0].clips[0].afterItsEnd == nil)

        (project, clip, _) = make(.zero, time(24), codec: "H.264")
        #expect(project.afterItsEnd(of: clip) == nil)
        project.setAfterItsEnd(.hold, ofClips: [clip.id], in: project.rootTimelineID)
        #expect(project.timelines[0].layers[0].clips[0].afterItsEnd == nil)
    }

    @Test func restartsAreMarkedWhereTheyPlay() {

        let (project, whole, _) = make(time(-12), time(60))
        let media = project.clips[0]
        func marks(_ clip: TimelineClip, zoom: CGFloat = 100) -> [Int] {
            let width = CGFloat(clip.placedDuration.seconds) * zoom
            return ClipThumbnails.restarts(of: clip, folding: clip.sourceFold(in: media), pixelsPerSecond: zoom, from: 0, width: width).map { Int($0.rounded()) }.sorted()
        }
        #expect(marks(whole) == [50, 150, 250])
        var clip = whole
        clip.time.speed = AnimatedValue(200)
        #expect(marks(clip) == [25, 75, 125])
        clip.time.speed = AnimatedValue(-100)
        #expect(marks(clip) == [50, 150, 250])
        #expect(marks(whole, zoom: 5) == [])
        clip = whole
        clip.afterItsEnd = .hold
        #expect(marks(clip) == [])
    }

    @Test func savedAndReadBack() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-after-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let gif = folder.appending(path: "Loop.gif")
        try AnimatedFixtures.gif([.fill(3), .fill(4)]).write(to: gif)
        let media = try await MediaImporter.importClip(at: gif, packageURL: nil)
        var project = EditingProject.empty
        project.addMedia(media)
        var clip = TimelineClip(source: .media(media.id), startOffset: .zero, trimStart: time(-24), trimEnd: time(48), afterItsEnd: .stop)
        var second = clip
        second.id = UUID()
        second.startOffset = time(100)
        second.afterItsEnd = nil
        project.timelines[0].layers = [TimelineLayer(customName: nil, kind: .video, clips: [clip, second])]
        let package = folder.appending(path: "Project.amv", directoryHint: .isDirectory)
        try await ProjectStore.save(project, to: package)
        let loaded = try await ProjectStore.load(from: package).project
        clip = loaded.timelines[0].layers[0].clips[0]
        #expect(clip.afterItsEnd == .stop && clip.trimStart == time(-24))
        #expect(loaded.timelines[0].layers[0].clips[1].afterItsEnd == nil)
    }

    @Test func aStillIsReadAgainAsAVideoInPlace() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-reimport-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let gif = folder.appending(path: "Loop.gif"), one = folder.appending(path: "One.gif")
        try AnimatedFixtures.gif([.fill(3), .fill(4)]).write(to: gif)
        try AnimatedFixtures.gif([.fill(3)]).write(to: one)
        var still = try await MediaImporter.importClip(at: gif, packageURL: nil, asStill: true)
        still.name = "My loop"
        var project = EditingProject.empty
        project.addMedia(still)
        let clips = [0, 200].map {
            TimelineClip(source: .media(still.id), startOffset: time($0), trimStart: .zero, trimEnd: time(120))
        }
        project.timelines[0].layers = [TimelineLayer(customName: nil, kind: .video, clips: clips)]
        #expect(StillReimport.title(for: still) { project.clipCount(ofAsset: still.id) } == "Reimport as Video (2 Clips)")
        let other = try MediaImporter.importStill(at: one)
        #expect(StillReimport.title(for: other) { 0 } == nil)

        var problem: String?
        var edits = 0
        await MediaImportFlow.reimportAsVideo(
            still.id, packageURL: nil, project: Binding(get: { project }, set: { project = $0; edits += 1 }), onError: { problem = $0 }
        )
        #expect(problem == nil)
        #expect(edits == 1)
        let media = try #require(project.mediaClip(id: still.id))
        #expect(media.kind == .video && media.name == "My loop" && media.isAnimatedPicture)
        #expect(abs(media.duration.seconds - 0.2) < 1e-6)
        #expect(project.timelines[0].layers[0].clips == clips)
        #expect(project.afterItsEnd(of: clips[0]) == .loop)
        #expect(StillReimport.title(for: media) { 2 } == nil)
    }
}
