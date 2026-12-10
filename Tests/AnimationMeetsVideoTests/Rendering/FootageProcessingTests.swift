import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Which clips the viewer covers and the timeline marks while their
/// footage's ProRes copy is made (docs/rendering.md, "Before a copy is
/// ready").
struct FootageProcessingTests {
    private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }

    /// A 10 s video placed in the timeline, at a path with no file.
    private func place(_ name: String, in fixture: inout DrawingFixture) throws -> (assetID: UUID, clipID: UUID) {
        let media = MediaClip(
            name: name, kind: .video, url: fixture.directory.appending(path: "\(name)-\(UUID().uuidString).mp4"),
            duration: seconds(10), frameRate: 24, colorSpace: .rec709, codecName: "H.264"
        )
        let imported = fixture.project.importClip(media, intoTimeline: fixture.timelineID)
        let placed = try #require(imported)
        return (media.id, placed.clipID)
    }

    @Test func marksTheClipsWhoseCopyIsntMade() throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        _ = try place("First", in: &fixture)
        let second = try place("Second", in: &fixture)
        let wanted = ViewerCopies.stretches(in: fixture.project)
        #expect(wanted.count == 2)

        // Only the second's copy is still to make.
        let unmade = wanted.filter { $0.assetID == second.assetID }
        let spans = FootageProcessing.spans(in: fixture.project, timelineID: fixture.timelineID, unmade: unmade)
        #expect(spans.map(\.clipID) == [second.clipID])
        #expect(spans.first?.name == "Second")
        let clip = try #require(fixture.project.timelines[0].layers.flatMap(\.clips).first { $0.id == second.clipID })
        #expect(spans.first?.range == CMTimeRange(start: clip.startOffset, end: clip.endOffset))
        let inside = CMTimeAdd(clip.startOffset, seconds(1))
        #expect(FootageProcessing.spans(spans, at: inside).count == 1)
        #expect(FootageProcessing.spans(spans, at: CMTimeAdd(clip.endOffset, seconds(1))).isEmpty)

        // Once every copy is made, nothing.
        #expect(FootageProcessing.spans(in: fixture.project, timelineID: fixture.timelineID, unmade: []).isEmpty)
    }

    @Test func aNestedTimelineWaitsWhileAnythingInItDoes() throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let placed = try place("Inner", in: &fixture)
        let made = fixture.project.nestClips([placed.clipID], in: fixture.timelineID, named: "Group")
        let nested = try #require(made)
        let unmade = ViewerCopies.stretches(in: fixture.project)
        let spans = FootageProcessing.spans(in: fixture.project, timelineID: fixture.timelineID, unmade: unmade)
        #expect(spans.map(\.clipID) == [nested.clipID])
        #expect(spans.first?.name == "Group")
    }
}
