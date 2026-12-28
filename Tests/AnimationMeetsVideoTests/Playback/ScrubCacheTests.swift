import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The scrub cache (docs/rendering.md, "Scrub cache"): parked, the frames
/// around the playhead are read into memory, and a fast drag over them
/// shows them without seeking the player, which lands exactly once the
/// drag rests. A 4 s, 24 fps clip on a 128 by 72 timeline.
@MainActor
@Suite(.serialized) struct ScrubCacheTests {
    private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }

    private func parked(at time: Double) async throws -> (PlaybackModel, DrawingFixture) {
        var fixture = try DrawingFixture()
        try await fixture.addClip(luma: 120, frames: 96)
        let composed = try await fixture.build(forPreview: true)
        let playback = PlaybackModel()
        playback.scrubCache.settleSeconds = 0
        let swapped = await playback.swap(to: composed, key: StructureKey(project: fixture.project), frameRate: 24, at: seconds(time))
        #expect(swapped)
        return (playback, fixture)
    }

    @Test func parkedItReadsTheFramesAroundThePlayhead() async throws {
        let (playback, fixture) = try await parked(at: 1)
        defer { fixture.cleanUp() }
        // From the start (3 s before is before it) to 4 s: all 96 frames.
        try await waitUntil("the cache to fill", every: .milliseconds(20)) { playback.scrubCache.count == 96 }
        #expect(playback.scrubCache.frame(at: seconds(3.5)) != nil)
        #expect(playback.scrubCache.keptBytes > 0)
    }

    @Test func aFastDragOverKeptFramesShowsThemAndLandsExactly() async throws {
        let (playback, fixture) = try await parked(at: 1)
        defer { fixture.cleanUp() }
        try await waitUntil("the cache to fill", every: .milliseconds(20)) { playback.scrubCache.count == 96 }
        // The drag's pace on a clock of the test's, not the Mac's: with
        // real sleeps a busy Mac stretched them past the rest, and the
        // drag was taken for slow moves that seeked.
        let clock = ManualClock()
        let paced = PaceClock(clock)
        // Every wait for the rest is held until the rest has passed, as a
        // busy Mac may start one: the landing must still come, which it
        // does only if its deadline was taken at the move (F5).
        let late = Gate()
        playback.paceClock = PaceClock(elapsed: paced.elapsed) { deadline in
            await late.wait()
            try await paced.sleep(deadline)
        }
        // Two frames every 10 ms: eight times normal speed.
        for frame in stride(from: 26, through: 70, by: 2) {
            playback.seek(to: CMTime(value: Int64(frame), timescale: 24))
            clock.advance(by: .milliseconds(10))
            await Task.yield()
        }
        let last = CMTime(value: 70, timescale: 24)
        // Shown from the cache. The first moves, before the pace told a
        // fast drag, seeked; the rest didn't, so the player is still near
        // where the drag began.
        #expect(playback.display.buffer === playback.scrubCache.frame(at: last))
        #expect(playback.player.currentTime().seconds < 1.6)
        #expect(playback.currentTime == last)
        // Rested, it lands exactly.
        clock.advance(by: ScrubPacing.rest)
        late.open()
        try await waitUntil("the player to land", every: .milliseconds(10)) {
            abs(playback.player.currentTime().seconds - last.seconds) < 0.001
        }
    }

    @Test func shortOfMemoryTheFramesNearestThePlayheadStay() async throws {
        let (playback, fixture) = try await parked(at: 1)
        defer { fixture.cleanUp() }
        let cache = playback.scrubCache
        try await waitUntil("the cache to fill", every: .milliseconds(20)) { cache.count == 96 }
        cache.trim(toFit: cache.keptBytes / 4)
        #expect(cache.count == 24)
        #expect(cache.frame(at: seconds(1)) != nil && cache.frame(at: seconds(1.4)) != nil)
        #expect(cache.frame(at: seconds(0)) == nil && cache.frame(at: seconds(3.5)) == nil)
    }

    // F244: every rest read the whole stretch again, what it held too.
    @Test func onlyFramesNotHeldAreReadFromThePlayheadOnFirst() {
        func missing(_ held: Set<Int>, around center: Int = 40) -> [ClosedRange<Int>] {
            ScrubCache.missing(from: 10, to: 99, around: center) { held.contains($0) }
        }
        #expect(missing([]) == [40...99, 10...39])
        #expect(missing(Set(10...99)) == [])
        // Moved on a little: what comes into reach at the far end alone.
        #expect(missing(Set(10...80)) == [81...99])
        // Nearest first, both ways.
        #expect(missing(Set(20...30).union(50...70)) == [40...49, 71...99, 31...39, 10...19])
        // A few held between are read again with their neighbors.
        #expect(missing(Set(50...57), around: 10) == [10...99])
        #expect(missing(Set(50...58), around: 10) == [10...49, 59...99])
        // The playhead at either end.
        #expect(missing([], around: 99) == [99...99, 10...98])
        #expect(missing([], around: 120) == [10...99])
    }

    @Test func aRestFurtherOnReadsTheRest() async throws {
        let (playback, fixture) = try await parked(at: 1)
        defer { fixture.cleanUp() }
        let cache = playback.scrubCache
        try await waitUntil("the cache to fill", every: .milliseconds(20)) { cache.count == 96 }
        cache.trim(toFit: cache.keptBytes / 4)
        let held = try #require(cache.frame(at: seconds(1.2)))
        playback.seek(to: seconds(1.25))
        try await waitUntil("the cache to fill again", every: .milliseconds(20)) { cache.count == 96 }
        #expect(cache.frame(at: seconds(1.2)) === held)
    }

    @Test func anEditLetsGoOfTheFrames() async throws {
        let (playback, fixture) = try await parked(at: 1)
        defer { fixture.cleanUp() }
        try await waitUntil("the cache to fill", every: .milliseconds(20)) { playback.scrubCache.count > 0 }
        playback.showValues([:])
        #expect(playback.scrubCache.count == 0)
    }
}

/// The stand-in while a fast scrub's seek is behind (docs/rendering.md,
/// "Thumbnails while catching up"): a plain clip's nearest filmstrip
/// picture, and nothing for a clip drawn any other way.
@MainActor
@Suite(.serialized) struct ScrubStandInTests {
    @Test func aPlainClipStandsInWithItsNearestKeptPicture() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let clip = try await fixture.addClip(luma: 120, frames: 48)
        let composed = try await fixture.build(forPreview: true)
        let drawing = try #require(composed.videoComposition)
        let time = CMTime(value: 30, timescale: 24)
        let place = try #require(ScrubStandIn.plainFile(at: time, of: drawing))
        #expect(abs(place.fileTime.seconds - time.seconds) < 0.001)
        // Nothing kept of the file yet: no stand-in.
        FrameThumbnails.invalidate()
        #expect(ScrubStandIn.picture(at: time, of: drawing) == nil)
        // A filmstrip made a picture a second in; it stands in at 1.25 s.
        _ = await FrameThumbnails.image(url: place.url, time: CMTime(value: 1, timescale: 1), height: 45)
        let standIn = try #require(ScrubStandIn.picture(at: time, of: drawing))
        #expect(CVPixelBufferGetPixelFormatType(standIn.buffer) == kCVPixelFormatType_32BGRA)
        // It says which moment it is of, and isn't made where unwanted.
        #expect(abs(standIn.seconds - 1) < 0.001)
        #expect(ScrubStandIn.picture(at: time, of: drawing, where: { _ in false }) == nil)

        // Scaled down, it no longer fills the frame plainly.
        fixture.setTransform([(.scale, [50, 50])], ofClip: clip.clipID)
        let scaled = try await fixture.build(forPreview: true)
        #expect(ScrubStandIn.plainFile(at: time, of: try #require(scaled.videoComposition)) == nil)
    }

    // F239: it was lighter than the frames around it, so the footage
    // flickered under a fast drag.
    @Test(arguments: [false, true])
    func itIsAsLightAsTheFootage(compressed: Bool) async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        try await fixture.addClip(luma: 116, frames: 48, compressed: compressed) // compressed: filmstrips are read from the file
        let composed = try await fixture.build(forPreview: true)
        let drawing = try #require(composed.videoComposition)
        let time = CMTime(value: 1, timescale: 1)
        let place = try #require(ScrubStandIn.plainFile(at: time, of: drawing))
        let kept = try #require(await FrameThumbnails.image(url: place.url, time: time, height: 45))
        let space = kept.cgImage(forProposedRect: nil, context: nil, hints: nil)?.colorSpace?.name as String? ?? "unnamed"
        let buffer = try #require(ScrubStandIn.picture(at: time, of: drawing)).buffer
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let bytes = try #require(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
        let middle = CVPixelBufferGetHeight(buffer) / 2 * CVPixelBufferGetBytesPerRow(buffer) + CVPixelBufferGetWidth(buffer) / 2 * 4
        let green = Int(bytes[middle + 1])
        #expect(abs(green - 116) <= 3, "the picture came in \(space)")
    }

    // F97: at a typed 23.976 the frame at time k was kept under k - 1, so a
    // look-up partway into a frame found the one after it.
    @Test func framesAreCountedInTheTimelinesExactFrames() {
        let frame = CMTime(value: 1001, timescale: 24_000).seconds
        for rate in [23.976, 24_000.0 / 1001, Double(Float(24_000.0 / 1001))] {
            for k in [0, 1, 24, 1000, 1999] {
                #expect(ScrubCache.index(of: Double(k) * frame, frameRate: rate) == k, "\(rate), frame \(k)")
                #expect(ScrubCache.index(of: (Double(k) + 0.5) * frame, frameRate: rate) == k, "\(rate), within \(k)")
            }
        }
    }
}
