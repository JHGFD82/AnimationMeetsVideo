import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Playing stops the player between frames, but the playhead rests on the
/// frame the viewer shows: left between two, it sat off the ruler's frame
/// lines while its timecode could name the next frame.
@MainActor
@Suite(.serialized)
struct StoppingOnAFrameTests {
    private func frame(_ number: Int64) -> CMTime { CMTime(value: number, timescale: 24) }

    @Test func thePlayheadRestsOnTheFrameShown() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        try await fixture.addClip(luma: 200, frames: 72)
        let composed = try await fixture.build(forPreview: true)
        let playback = PlaybackModel()
        defer { playback.clearItem() }
        await playback.swap(to: composed, key: StructureKey(project: fixture.project), frameRate: 24, at: frame(5))

        // Stopped a few times, since one stop might fall on a frame.
        for _ in 0..<3 {
            let start = playback.player.currentTime().seconds
            playback.togglePlayback()
            try await waitUntil("playing to get on", every: .milliseconds(3)) {
                playback.isPlaying && playback.player.currentTime().seconds > start + 0.11
            }
            playback.pause()
            try await waitUntil("playing to stop", every: .milliseconds(3)) { !playback.isPlaying }
            try await Task.sleep(for: .milliseconds(100)) // real time: the player's tick for stopping comes in its own time, and nothing marks that it has
            let stopped = playback.player.currentTime().seconds
            let rest = Int64((stopped * 24 + 1e-6).rounded(.down))
            #expect(playback.currentTime == frame(rest))
        }
    }
}
