import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// AVFoundation now and then never finishes a seek after a preroll, until
/// it is given another (F212). The viewer stood still from then on.
@MainActor
@Suite(.serialized)
struct UnfinishedSeekTests {
    private func frame(_ number: Int64) -> CMTime { CMTime(value: number, timescale: 24) }

    /// A model at the start of a clip, and its project.
    private func makePlayback(_ fixture: inout DrawingFixture) async throws -> PlaybackModel {
        try await fixture.addClip(luma: 200, frames: 72)
        let playback = PlaybackModel()
        await playback.swap(
            to: try await fixture.build(forPreview: true), key: StructureKey(project: fixture.project), frameRate: 24, at: .zero
        )
        return playback
    }

    @Test(arguments: [false, true])
    func aSeekThatNeverFinishesDoesntHoldUpTheViewer(_ movesOn: Bool) async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let playback = try await makePlayback(&fixture)
        defer { playback.clearItem() }
        let real = playback.startSeek
        var asked: [CMTime] = []
        playback.startSeek = { time, tolerance, done in
            asked.append(time)
            if asked.count > 1 { real(time, tolerance, done) }
        }
        playback.seek(to: frame(30))
        try await waitUntil("the seek to be asked for") { !asked.isEmpty }
        if movesOn { playback.seek(to: frame(40)) }
        let last = frame(movesOn ? 40 : 30)
        try await waitUntil("the player to get there", limit: .seconds(10)) { playback.player.currentTime() == last }
        #expect(asked == [frame(30), last])
    }

    /// An edit of values during a seek draws the frame again once the seek
    /// is done, where it landed, rather than the one it left (F213).
    @Test func anEditDuringASeekDrawsTheFrameItLandsOn() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let playback = try await makePlayback(&fixture)
        defer { playback.clearItem() }
        let real = playback.startSeek
        var land: (() -> Void)?
        playback.startSeek = { time, tolerance, done in land = { real(time, tolerance, done) } }
        playback.seek(to: frame(30))
        try await waitUntil("the seek to be asked for") { land != nil }
        let before = playback.player.currentItem?.videoComposition
        playback.showValues(fixture.project.clipsByID)
        #expect(playback.player.currentItem?.videoComposition === before)
        #expect(!playback.capture.wants(.zero, frameDuration: frame(1)))
        #expect(playback.capture.wants(frame(30), frameDuration: frame(1)))
        land?()
        try await waitUntil("the frame to be drawn again") { playback.player.currentItem?.videoComposition !== before }
        #expect(playback.capture.wants(frame(30), frameDuration: frame(1)))
    }
}
