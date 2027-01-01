import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Scrubbing over a picture that holds still (docs/rendering.md, "Over a
/// still"): it stays as sharp as it was, and nothing is sought until the
/// moves rest. And a paused frame of a rendered stretch is drawn again at
/// full size as any other is.
@MainActor
@Suite(.serialized, .enabled(if: CGDisplayIsAsleep(CGMainDisplayID()) == 0))
struct StillScrubTests {
    private func frame(_ number: Int) -> CMTime { CMTime(value: Int64(number), timescale: 24) }
    /// Wider than the scrub cache keeps frames (`ScrubCache.longestSide`).
    private static let size = CGSize(width: 1280, height: 720)

    /// A second of footage and then a still for 3 seconds.
    private func makeFixture() async throws -> (fixture: DrawingFixture, stillClip: UUID) {
        var fixture = try DrawingFixture(frame: Self.size)
        let placed = try await fixture.addClip(luma: 120, frames: 24)
        let url = fixture.directory.appending(path: "still.png")
        let context = try #require(CGContext(
            data: nil, width: 1280, height: 720, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1280, height: 720))
        let target = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(target, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(target))
        let still = MediaClip(
            name: "Still", kind: .image, url: url, duration: MediaClip.stillLength, frameRate: 0, colorSpace: .rec709, codecName: "PNG"
        )
        fixture.project.addMedia(still)
        let clip = TimelineClip(source: .media(still.id), startOffset: frame(24), trimStart: .zero, trimEnd: frame(72))
        fixture.project.updateLayer(placed.layerID, in: fixture.timelineID) { $0.clips.append(clip) }
        return (fixture, clip.id)
    }

    private func width(_ playback: PlaybackModel) -> Int { playback.display.buffer.map(CVPixelBufferGetWidth) ?? 0 }

    private func park(_ fixture: DrawingFixture, at time: CMTime, level: PreviewLevel, cache: RenderCache? = nil) async throws -> PlaybackModel {
        let composed = try await CompositionExporter.buildComposedTimeline(
            for: fixture.project, timelineID: fixture.timelineID, forPreview: true, cache: cache
        )
        if cache != nil { try #require(!composed.cachedKeys.isEmpty) }
        let playback = PlaybackModel(level: level)
        playback.scrubCache.settleSeconds = 0
        try #require(await playback.swap(to: composed, key: StructureKey(project: fixture.project), frameRate: 24, at: time))
        return playback
    }

    @Test(arguments: [PreviewLevel.full, .half])
    func aFastDragOverAStillKeepsItSharpAndLandsExactly(level: PreviewLevel) async throws {
        let (fixture, _) = try await makeFixture()
        defer { fixture.cleanUp() }
        let playback = try await park(fixture, at: frame(30), level: level)
        defer { playback.clearItem() }
        try await waitUntil("the still at full size") { width(playback) == 1280 }
        try await waitUntil("the cache to fill") { playback.scrubCache.count == 96 }
        let sharp = playback.display.buffer
        var shown = 0
        playback.display.onShow = { _ in shown += 1 }
        let clock = ManualClock()
        playback.paceClock = PaceClock(clock)
        for number in stride(from: 32, through: 90, by: 2) {
            playback.seek(to: frame(number))
            clock.advance(by: .milliseconds(10))
            await Task.yield()
        }
        #expect(shown == 0)
        #expect(playback.display.buffer === sharp)
        #expect(playback.currentTime == frame(90))
        #expect(abs(playback.player.currentTime().seconds - frame(30).seconds) < 0.001)

        try await waitUntil("the player to land") {
            clock.advance(by: ScrubPacing.rest)
            return abs(playback.player.currentTime().seconds - frame(90).seconds) < 0.001
        }
        for _ in 0..<20 { await Task.yield() }
        #expect(playback.display.buffer === sharp)
    }

    @Test(arguments: [PreviewLevel.full, .half])
    func aDragOnToAStillShowsItSharpBeforeItRests(level: PreviewLevel) async throws {
        let (fixture, _) = try await makeFixture()
        defer { fixture.cleanUp() }
        let playback = try await park(fixture, at: frame(4), level: level)
        defer { playback.clearItem() }
        try await waitUntil("the cache to fill") { playback.scrubCache.count == 96 }
        let clock = ManualClock()
        playback.paceClock = PaceClock(clock)
        for number in stride(from: 6, through: 40, by: 2) {
            playback.seek(to: frame(number))
            clock.advance(by: .milliseconds(10))
            await Task.yield()
        }
        // The clock stands, so the moves haven't rested.
        try await waitUntil("the still at full size") { width(playback) == 1280 }
        let sharp = playback.display.buffer
        playback.seek(to: frame(60))
        #expect(playback.display.buffer === sharp)
        // Off it and back on, it is there at once.
        playback.seek(to: frame(10))
        clock.advance(by: .milliseconds(10))
        playback.seek(to: frame(50))
        #expect(playback.display.buffer === sharp)
    }

    @Test func anEditOfAStillLetsGoOfItsPicture() async throws {
        var (fixture, clip) = try await makeFixture()
        defer { fixture.cleanUp() }
        fixture.setTransform([(.scale, [100, 100])], ofClip: clip)
        let playback = try await park(fixture, at: frame(30), level: .full)
        defer { playback.clearItem() }
        try await waitUntil("the still") { width(playback) == 1280 }
        let before = playback.display.buffer
        fixture.setTransform([(.scale, [40, 40])], ofClip: clip)
        playback.showValues(fixture.project.clipsByID)
        try await waitUntil("the edit") { playback.display.buffer !== before }
        let edited = playback.display.buffer
        playback.seek(to: frame(60))
        #expect(playback.display.buffer !== before)
        try await waitUntil("the player to land") { abs(playback.player.currentTime().seconds - frame(60).seconds) < 0.001 }
        #expect(edited != nil && playback.display.buffer !== before)
    }

    @Test func aKeyframedStillIsNotOnePicture() async throws {
        var (fixture, clip) = try await makeFixture()
        defer { fixture.cleanUp() }
        fixture.setTransform([(.scale, [100, 100])], ofClip: clip)
        fixture.project.editClip(clip, in: fixture.timelineID) {
            $0.effects[0].controls[0].number = AnimatedValue(ComponentValue(values: [100, 100]), keyframes: [
                Keyframe(time: frame(12), value: ComponentValue(values: [100, 100])),
                Keyframe(time: frame(24), value: ComponentValue(values: [50, 50])),
            ])
        }
        let composed = try await fixture.build(forPreview: true)
        let stretches = try #require(composed.videoComposition).instructions.compactMap { $0 as? LayeredInstruction }
        func stretch(_ number: Int) throws -> LayeredInstruction { try #require(stretches.first { $0.timeRange.containsTime(frame(number)) }) }
        // Keyframes at timeline frames 36 and 48.
        #expect(try stretch(26).showsOnePicture(at: frame(26), and: frame(34), values: nil))
        #expect(try stretch(60).showsOnePicture(at: frame(60), and: frame(80), values: nil))
        #expect(try !stretch(40).holdsStill(at: frame(40), values: nil))
        #expect(try !stretch(26).showsOnePicture(at: frame(26), and: frame(60), values: nil))
        // Footage never is.
        #expect(try !stretch(4).holdsStill(at: frame(4), values: nil))
        #expect(try !stretch(4).showsOnePicture(at: frame(4), and: frame(5), values: nil))
    }

    @Test func aRenderedStretchIsDrawnAtFullSizeOncePaused() async throws {
        var (fixture, clip) = try await makeFixture()
        defer { fixture.cleanUp() }
        fixture.setTransform([(.scale, [80, 80]), (.opacity, [50])], ofClip: clip)
        _ = try await fixture.addClip(luma: 60, frames: 96)
        fixture.project.timelines[0].layers.swapAt(0, 1)
        let package = fixture.directory.appending(path: "Test.amv", directoryHint: .isDirectory)
        try ProjectStore.preparePackage(at: package)
        let cache = RenderCache(packageURL: package)
        let exported = try await fixture.build()
        for segment in exported.segments where segment.needsRender {
            try await SegmentRenderer.render(segment, from: exported, into: cache)
        }
        let playback = try await park(fixture, at: frame(40), level: .half, cache: cache)
        defer { playback.clearItem() }
        playback.showValues(fixture.project.clipsByID)
        try await waitUntil("the rendered stretch at full size") { width(playback) == 1280 }
    }
}
