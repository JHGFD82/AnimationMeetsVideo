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
