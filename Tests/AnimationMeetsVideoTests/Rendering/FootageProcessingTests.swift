import CoreMedia
import CoreGraphics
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

    /// The notice's backdrop is the clip's first frame, in the file's time.
    @Test func aSpansPosterIsItsClipsFirstFrame() throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let placed = try place("Trimmed", in: &fixture)
        let layer = try #require(fixture.project.timelines[0].layers.firstIndex { $0.clips.contains { $0.id == placed.clipID } })
        let index = try #require(fixture.project.timelines[0].layers[layer].clips.firstIndex { $0.id == placed.clipID })
        fixture.project.timelines[0].layers[layer].clips[index].trimStart = seconds(2)
        let asset = try #require(fixture.project.mediaClip(id: placed.assetID))
        let unmade = ViewerCopies.stretches(in: fixture.project)
        let span = try #require(FootageProcessing.spans(in: fixture.project, timelineID: fixture.timelineID, unmade: unmade).first)
        let url = try #require(asset.url)
        #expect(span.poster == ProcessingSpan.Poster(url: url, time: asset.fileTime(forSourceTime: seconds(2))))
    }

    /// Blurred and darkened to 40%, at the frame's size.
    @Test func aBackdropIsTheFrameDarkened() throws {
        let width = 64, height = 36
        var pixels = [UInt8](repeating: 200, count: width * height * 4)
        let made = pixels.withUnsafeMutableBytes { bytes in
            CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )?.makeImage()
        }
        let frame = try #require(made)
        let blurred = ProcessingPosters.blurred(frame)
        let backdrop = try #require(blurred)
        #expect(backdrop.width == width && backdrop.height == height)
        let mean = try #require(Self.meanLuma(backdrop))
        #expect(abs(mean - 80) < 12)
    }

    /// Read while its clip waits, dropped once it doesn't.
    @Test @MainActor func aBackdropIsHeldOnlyWhileItsClipWaits() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        _ = try await fixture.addClip(luma: 200, compressed: true)
        let spans = FootageProcessing.spans(in: fixture.project, timelineID: fixture.timelineID, unmade: ViewerCopies.stretches(in: fixture.project))
        let span = try #require(spans.first)
        let posters = ProcessingPosters()
        posters.keep(spans)
        posters.show(span)
        try await waitUntil("the backdrop is read") { posters.image(for: span) != nil }
        let image = try #require(posters.image(for: span))
        let mean = try #require(Self.meanLuma(image))
        #expect(mean < 110)
        posters.keep([])
        #expect(posters.images.isEmpty)
    }

    /// Only the clip the notice covers has its frame read, and a few are
    /// held: every waiting clip's at once kept the first build of a large
    /// project waiting (F196).
    @Test @MainActor func onlyTheClipCoveredHasItsBackdropRead() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        _ = try await fixture.addClip(luma: 200, compressed: true)
        let url = try #require(fixture.project.clips.first?.url)
        let spans = (0..<ProcessingPosters.limit + 3).map { index in
            ProcessingSpan(
                clipID: UUID(), range: CMTimeRange(start: seconds(Double(index)), duration: seconds(1)), name: "Shot",
                poster: ProcessingSpan.Poster(url: url, time: CMTime(value: CMTimeValue(index), timescale: 600))
            )
        }
        let posters = ProcessingPosters()
        posters.keep(spans)
        for span in spans {
            posters.show(span)
            try await waitUntil("the backdrop is read") { posters.image(for: span) != nil }
            #expect(posters.images.count == min((spans.firstIndex(of: span) ?? 0) + 1, ProcessingPosters.limit))
        }
        #expect(posters.image(for: spans[0]) == nil)
        // Going past one before it is read drops it.
        posters.show(spans[0])
        posters.show(spans[1])
        try await waitUntil("the second's is read") { posters.image(for: spans[1]) != nil }
        #expect(posters.image(for: spans[0]) == nil)
    }

    private static func meanLuma(_ image: CGImage) -> Double? {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        var total = 0
        for i in stride(from: 0, to: pixels.count, by: 4) { total += Int(pixels[i + 1]) }
        return Double(total) / Double(width * height)
    }

    /// A clip is marked from the moment the viewer is asked to show it,
    /// before the viewer has built it from the original, and stays marked
    /// once its copy is made until the viewer's item reads the copy: a
    /// copy of a few seconds is made in a fraction of one, while the
    /// original was still on screen, and the mark was gone before it
    /// could be seen.
    @Test @MainActor func aClipIsMarkedUntilTheViewerReadsItsCopy() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let placed = try await fixture.addClip(luma: 120, compressed: true)
        let renderer = RenderScheduler()
        renderer.packageURL = fixture.directory
        defer { renderer.packageURL = nil }
        // Held back, so the copy isn't made before it is looked at.
        renderer.setPlaying(true)
        renderer.noteRequested(project: fixture.project, timelineID: fixture.timelineID)
        #expect(renderer.processing.map(\.clipID) == [placed.clipID])
        #expect(renderer.processing.first?.isCopied == false)
        // The viewer's item, built from the original.
        renderer.noteShown(copies: renderer.viewerCopies.index)
        #expect(renderer.processing.map(\.clipID) == [placed.clipID])

        renderer.setPlaying(false)
        try await waitUntil("the copy is made") { renderer.viewerCopies.isSettled }
        #expect(renderer.processing.map(\.clipID) == [placed.clipID])
        #expect(renderer.processing.first?.isCopied == true)
        renderer.noteShown(copies: renderer.viewerCopies.index)
        #expect(renderer.processing.isEmpty)
    }

    /// Through the viewer's pipeline, as the editor drives it: the mark
    /// goes only once an item reading the copy is swapped in.
    @Test @MainActor func theViewersRebuildWithTheCopyClearsTheMark() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let placed = try await fixture.addClip(luma: 120, compressed: true)
        let renderer = RenderScheduler()
        renderer.packageURL = fixture.directory
        defer { renderer.packageURL = nil }
        renderer.setPlaying(true)
        let playback = PlaybackModel()
        let pipeline = ViewerPipeline(playback: playback, renderer: renderer)
        let source = ViewerSource(project: fixture.project, renderProject: fixture.project, timelineID: fixture.timelineID)
        playback.showTimeline(from: .zero)
        pipeline.send(.appeared(source, at: .zero))
        try await waitUntil("the original is shown") { pipeline.swapsApplied >= 1 }
        #expect(renderer.processing.map(\.clipID) == [placed.clipID])

        renderer.setPlaying(false)
        try await waitUntil("the viewer reads the copy") { renderer.processing.isEmpty }
        #expect(renderer.viewerCopies.isSettled)
        #expect(pipeline.swapsApplied >= 2)
    }

    /// The notice covers the clip the viewer shows: where the pointer
    /// skims while it does, not only at the playhead. Skimming over a clip
    /// just placed, with the playhead parked on another, showed other
    /// clips' frames and no notice.
    @Test func theNoticeFollowsASkim() {
        let waiting = ProcessingSpan(
            clipID: UUID(), range: CMTimeRange(start: seconds(25), end: seconds(265)), name: "Movie", poster: nil
        )
        // Parked on another clip: nothing.
        #expect(ProcessingNotice.span(in: [waiting], playhead: seconds(4), skim: nil) == nil)
        // Skimming over the clip waiting: it.
        #expect(ProcessingNotice.span(in: [waiting], playhead: seconds(4), skim: seconds(30)) == waiting)
        // Skimming elsewhere, with the playhead on it: what is shown is elsewhere.
        #expect(ProcessingNotice.span(in: [waiting], playhead: seconds(30), skim: seconds(4)) == nil)
        #expect(ProcessingNotice.span(in: [waiting], playhead: seconds(30), skim: nil) == waiting)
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
