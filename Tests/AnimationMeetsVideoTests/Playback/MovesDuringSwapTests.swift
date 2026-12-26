import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// An edit swaps a new item in where the player was. The playhead moved
/// meanwhile sent the item going out, so the new one was left where it
/// was built for, and the viewer showed that frame until the next move
/// (F211).
@MainActor
@Suite(.serialized)
struct MovesDuringSwapTests {
    private func frame(_ number: Int64) -> CMTime { CMTime(value: number, timescale: 24) }

    /// When the playhead moves, against the swap.
    enum Move: CaseIterable { case justBefore, once, twice }

    @Test(arguments: Move.allCases)
    func theNewItemGoesWhereThePlayheadWent(_ move: Move) async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        try await fixture.addClip(luma: 200, frames: 72)
        let composed = try await fixture.build(forPreview: true)
        let key = StructureKey(project: fixture.project)
        let playback = PlaybackModel()
        defer { playback.clearItem() }
        await playback.swap(to: composed, key: key, frameRate: 24, at: frame(5))
        let old = try #require(playback.player.currentItem)

        if move == .justBefore { playback.seek(to: frame(40)) }
        let swap = Task { await playback.swap(to: composed, key: key, frameRate: 24, at: frame(5)) }
        await Task.yield()
        if move != .justBefore {
            playback.seek(to: frame(move == .once ? 40 : 20))
            if move == .twice { playback.seek(to: frame(40)) }
        }
        _ = await swap.value
        try #require(playback.player.currentItem !== old)
        try await waitUntil("the new item to go to the playhead", limit: .seconds(5)) {
            playback.player.currentTime() == frame(40)
        }
        #expect(playback.currentTime == frame(40))
    }

    /// Playing, the new item takes a moment to be ready, and until then it
    /// said it was at 0: the playhead jumped to the start and back.
    @Test func swappedAsItPlaysThePlayheadStaysThere() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        try await fixture.addClip(luma: 200, frames: 144)
        let composed = try await fixture.build(forPreview: true)
        let key = StructureKey(project: fixture.project)
        let playback = PlaybackModel()
        defer { playback.clearItem() }
        await playback.swap(to: composed, key: key, frameRate: 24, at: frame(48))
        let old = try #require(playback.player.currentItem)
        playback.togglePlayback()
        try await waitUntil("it to play", limit: .seconds(10)) {
            playback.isPlaying && playback.player.currentTime() > frame(50)
        }
        let from = playback.player.currentTime()
        var swapped = false
        let swap = Task {
            await playback.swap(to: composed, key: key, frameRate: 24, at: from)
            swapped = true
        }
        var earliest = CMTime.positiveInfinity
        try await waitUntil("the new item to show", limit: .seconds(10), every: .milliseconds(1)) {
            for time in [playback.player.currentTime(), playback.currentTime] where time.isNumeric {
                earliest = CMTimeMinimum(earliest, time)
            }
            return swapped
        }
        await swap.value
        try #require(playback.player.currentItem !== old)
        // The parked playhead's ticks may be a few frames old at the start.
        #expect(earliest > frame(46), "It went back to \(earliest.seconds) s from \(from.seconds) s")
        #expect(playback.isPlaying)
    }

    /// Another timeline is shown at its own playhead, whatever seek of the
    /// one before was still under way.
    @Test func anotherTimelineIsntSentWhereTheLastOneWas() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        try await fixture.addClip(luma: 200, frames: 72)
        let composed = try await fixture.build(forPreview: true)
        let key = StructureKey(project: fixture.project)
        let playback = PlaybackModel()
        defer { playback.clearItem() }
        await playback.swap(to: composed, key: key, frameRate: 24, at: frame(5))
        playback.seek(to: frame(40))
        playback.showTimeline(from: frame(10))
        await playback.swap(to: composed, key: key, frameRate: 24, at: frame(10))
        try await Task.sleep(for: .milliseconds(300)) // real time: nothing should move it, which there is nothing to wait for
        #expect(playback.player.currentTime() == frame(10))
    }
}
