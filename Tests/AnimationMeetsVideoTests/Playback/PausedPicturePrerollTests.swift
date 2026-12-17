import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// A preroll has the player let go of the frame being drawn, which then
/// never shows, so it waits until the paused frame is drawn (F193).
/// With the display asleep a paused player hands over no frames at all.
@MainActor
@Suite(.serialized, .enabled(if: CGDisplayIsAsleep(CGMainDisplayID()) == 0))
struct PausedPicturePrerollTests {
    private func frame(_ number: Int64) -> CMTime { CMTime(value: number, timescale: 24) }

    /// A model showing a drawn clip's first frame, paced on `clock`.
    private func makePlayback(_ fixture: inout DrawingFixture, clock: ManualClock) async throws -> PlaybackModel {
        let clip = try await fixture.addClip(luma: 200, frames: 72)
        fixture.setTransform([(.scale, [50, 50])], ofClip: clip.clipID)
        let playback = PlaybackModel()
        playback.paceClock = PaceClock(clock)
        let composed = try await fixture.build(forPreview: true)
        let shown = await playback.swap(to: composed, key: StructureKey(project: fixture.project), frameRate: 24, at: .zero)
        try #require(shown)
        return playback
    }

    @Test func aPrerollWaitsWhileTheFrameSoughtIsDrawn() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let clock = ManualClock()
        let playback = try await makePlayback(&fixture, clock: clock)
        defer { playback.clearItem() }
        // The swap's own preroll, done.
        try await waitUntil("the frame shown to be finished") { !playback.capture.isUnderWay }
        let before = playback.prerolls

        playback.seek(to: frame(30))
        // Drawn as slowly as a heavy look at 4K: not done until the test
        // says so.
        let slow = try #require(playback.capture.begin(frame(30), frameDuration: frame(1)))
        let old = playback.display.buffer
        try await waitUntil("frame 30 to show") {
            clock.advance(by: .milliseconds(50))
            return playback.display.buffer !== old
        }
        for _ in 0..<20 {
            clock.advance(by: PlaybackModel.prerollRest)
            await Task.yield()
        }
        #expect(playback.prerolls == before)

        playback.capture.finish(slow)
        try await waitUntil("the preroll") {
            clock.advance(by: .milliseconds(20))
            return playback.prerolls > before
        }
        #expect(playback.prerolls == before + 1)
    }

    /// Only the frame armed for is waited for, and only until it is done.
    @Test func aFrameIsUnderWayUntilItIsFinished() async throws {
        let capture = SourceCapture()
        capture.arm(at: frame(10))
        #expect(!capture.isUnderWay)
        #expect(capture.begin(frame(11), frameDuration: frame(1)) == nil)
        let begun = capture.begin(frame(10), frameDuration: frame(1))
        #expect(begun != nil)
        #expect(capture.isUnderWay)

        // Sought elsewhere, the one before no longer counts, done or not.
        capture.arm(at: frame(20))
        #expect(!capture.isUnderWay)
        let next = capture.begin(frame(20), frameDuration: frame(1))
        capture.finish(begun)
        #expect(capture.isUnderWay)
        capture.finish(next)
        try await waitUntil("the frame to be handed over") { !capture.isUnderWay }
    }
}
