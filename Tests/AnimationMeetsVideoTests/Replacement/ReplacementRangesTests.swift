import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// What a replacement file has to have, and how long it is in the
/// original's time (code-review-notes.md, F78 and F215).
@Suite struct ReplacementRangesTests {
    private func s(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }

    private func media(_ name: String, lasting seconds: Double) -> MediaClip {
        MediaClip(
            name: name, kind: .video, url: URL(filePath: "/\(name).mov"), duration: s(seconds),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
    }

    /// Two shots of one 10 s file, 1...3 and 5...7, cut together.
    private func cut() throws -> (project: EditingProject, asset: UUID, clips: [UUID]) {
        var project = EditingProject.empty
        let asset = media("m", lasting: 10)
        _ = project.importClip(asset, intoTimeline: project.rootTimelineID)
        let t = try #require(project.timelines.firstIndex { $0.id == project.rootTimelineID })
        let l = try #require(project.timelines[t].layers.firstIndex { !$0.clips.isEmpty })
        let first = TimelineClip(source: .media(asset.id), startOffset: .zero, trimStart: s(1), trimEnd: s(3))
        let second = TimelineClip(source: .media(asset.id), startOffset: s(2), trimStart: s(5), trimEnd: s(7))
        project.timelines[t].layers[l].clips = [first, second]
        return (project, asset.id, [first.id, second.id])
    }

    @Test func aDissolvesFootagePastTheCutIsNeeded() throws {
        var (project, asset, clips) = try cut()
        #expect(project.neededRanges(ofMedia: asset).count == 2)
        let timeline = project.rootTimelineID
        project.editClip(clips[1], in: timeline) {
            $0.transitionIn = ClipTransition(kind: .crossDissolve, duration: s(1), lead: s(0.25))
        }
        let needed = project.neededRanges(ofMedia: asset)
        #expect(needed.contains(CMTimeRange(start: s(4.75), end: s(5))))
        #expect(needed.contains(CMTimeRange(start: s(3), end: s(3.75))))
        // The browser marks what the clips themselves show.
        #expect(project.usedRanges(ofMedia: asset).count == 2)
    }

    @Test func aBackwardsClipsDissolveNeedsFootageAtItsOtherEnd() throws {
        var (project, asset, clips) = try cut()
        project.editClip(clips[1], in: project.rootTimelineID) {
            $0.time.speed = AnimatedValue(-100)
            $0.transitionIn = ClipTransition(kind: .crossDissolve, duration: s(0.5), lead: s(0.5))
        }
        let needed = project.neededRanges(ofMedia: asset)
        #expect(needed.contains(CMTimeRange(start: s(7), end: s(7.5))))
    }

    /// With a second of leader, an 11 s file ends where the original did.
    @Test func aShiftedReplacementEndsWhereItsFootageDoes() throws {
        var (project, asset, _) = try cut()
        project.replaceMedia(id: asset, with: media("new", lasting: 11), offset: s(1))
        #expect(project.sourceDuration(for: .media(asset)) == s(10))
        // One that starts a second in is a second shorter, and ends there too.
        project.replaceMedia(id: asset, with: media("late", lasting: 9), offset: s(-1))
        #expect(project.sourceDuration(for: .media(asset)) == s(10))
    }

    @Test func aLoopingInputNeedsNoMoreThanTheFootage() throws {
        var (project, asset, clips) = try cut()
        var matte = Effect(kind: .matte)
        matte.input = EffectInput(source: .asset(asset), loops: true)
        project.editClip(clips[0], in: project.rootTimelineID) { $0.effects = [matte] }
        project.replaceMedia(id: asset, with: media("new", lasting: 11), offset: s(1))
        #expect(project.usedInputRanges(ofMedia: asset) == [CMTimeRange(start: .zero, end: s(10))])
    }

    @Test func aRunningAnalysisTakesOnEditsMadeMeanwhile() {
        var analysis = ReplacementAnalysis(
            replacement: media("new", lasting: 6), snapshot: snapshot, audioEnvelope: nil, hasReference: true,
            report: MediaComparison.Report(), suggestion: nil, verdict: .aligned, proposedOffset: .zero,
            missingRanges: [], usedRanges: [CMTimeRange(start: s(1), end: s(3))]
        )
        #expect(analysis.needsNoQuestions)
        analysis.use([CMTimeRange(start: s(5), end: s(7))])
        #expect(!analysis.needsNoQuestions)
        #expect(analysis.missingRanges == [CMTimeRange(start: s(6), end: s(7))])
        #expect(analysis.report.blockers.count == 1)
        analysis.use([CMTimeRange(start: s(1), end: s(3))])
        #expect(analysis.needsNoQuestions)
    }

    private var snapshot: AssetMetadataSnapshot {
        AssetMetadataSnapshot(
            fileName: "new.mov", originalPath: "/new.mov", byteCount: 1, modified: nil, isVideo: true,
            durationValue: 3600, durationTimescale: 600, frameRate: 24, width: 320, height: 180, codecName: "ProRes 422",
            colorPrimaries: nil, colorTransfer: nil, colorMatrix: nil, audioSampleRate: nil, capturedAt: 0
        )
    }
}
