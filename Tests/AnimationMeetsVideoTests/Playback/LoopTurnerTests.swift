import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// A loop's turns taken by a real player on a drawn timeline
/// (docs/loop-region.md, "The turn").
@MainActor
@Suite(.serialized)
struct LoopTurnerTests {
    private func frame(_ number: Int64) -> CMTime { CMTime(value: number, timescale: 24) }

    /// A player on a six-second clip, looping `frames` of it.
    private func looping(_ frames: Range<Int64>, _ body: @MainActor (PlaybackModel, ComposedTimeline, StructureKey) async throws -> Void) async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        try await fixture.addClip(luma: 200, frames: 144)
        let composed = try await fixture.build(forPreview: true)
        let key = StructureKey(project: fixture.project)
        let playback = PlaybackModel()
        defer { playback.clearItem() }
        await playback.swap(to: composed, key: key, frameRate: 24, at: frame(frames.lowerBound))
        playback.loop.show(
            LoopRegion(start: frame(frames.lowerBound), end: frame(frames.upperBound)), duration: frame(144), frameDuration: frame(1)
        )
        try await body(playback, composed, key)
    }

    private struct NeverCame: Error, CustomStringConvertible { let description: String }

    /// Waits on the turner, saying where it stood if it never came.
    private func wait(_ what: String, _ playback: PlaybackModel, _ condition: () -> Bool) async throws {
        let clock = ContinuousClock(), deadline = clock.now + .seconds(20)
        while !condition() {
            guard clock.now < deadline else {
                throw NeverCame(description: "\(what) never came: \(playback.turner.summary); playing \(playback.isPlaying)")
            }
            try await Task.sleep(for: .milliseconds(5)) // real time: the player's own
        }
    }

    /// Two items take turns, three for a loop under a second, and nothing
    /// jumps.
    @Test(arguments: [24..<72, 24..<42] as [Range<Int64>])
    func itTurnsWithoutAJump(_ frames: Range<Int64>) async throws {
        try await looping(frames) { playback, _, _ in
            var jumps = 0
            let jump = playback.loop.jump
            playback.togglePlayback()
            try await wait("a turn to be armed", playback) { playback.turner.isArmed }
            playback.loop.jump = { jumps += 1; jump($0) }
            var items: Set<ObjectIdentifier> = []
            for turn in 1...3 {
                try await wait("turn \(turn)", playback) { playback.turner.turns >= turn }
                items.insert(ObjectIdentifier(try #require(playback.player.currentItem)))
                let now = playback.player.currentTime()
                #expect(now >= frame(frames.lowerBound) && now < frame(frames.upperBound))
                #expect(playback.isPlaying)
            }
            #expect(jumps == 0)
            #expect(items.count == LoopTurner.waitingCount(forSeconds: Double(frames.count) / 24) + 1)
        }
    }

    /// How long the player stood still over `count` turns of a loop: the
    /// time that went by less the time played.
    private func stood(over count: Int, turnsItself: Bool) async throws -> Double {
        var stood = Double.nan
        try await looping(24..<72) { playback, _, _ in
            if !turnsItself { playback.turner.makeItem = { nil } }
            var turns = 0
            let jump = playback.loop.jump
            playback.loop.jump = { turns += 1; jump($0) }
            @MainActor func all() -> Int { turns + playback.turner.turns }
            playback.togglePlayback()
            // From within the second round on, past starting to play.
            try await wait("the first turn", playback) { all() == 1 && playback.player.currentTime() > frame(36) && playback.player.currentTime() < frame(60) }
            let clock = CMClockGetHostTimeClock()
            let from = CMClockGetTime(clock).seconds, at = playback.player.currentTime().seconds
            try await wait("the last turn", playback) {
                all() == 1 + count && playback.player.currentTime() > frame(36) && playback.player.currentTime() < frame(60)
            }
            let played = Double(count) * 2 + playback.player.currentTime().seconds - at
            stood = CMClockGetTime(clock).seconds - from - played
            if turnsItself { #expect(turns == 0, "\(playback.turner.summary)") }
        }
        return stood
    }

    /// What the turner is for: the player stands still for less than it
    /// does when it seeks back.
    @Test func itStandsStillForLessThanASeek() async throws {
        let seeking = try await stood(over: 4, turnsItself: false)
        let turning = try await stood(over: 4, turnsItself: true)
        print("Measured: 4 turns of a 2 s loop stood still \(turning) s, by seeks \(seeking) s")
        #expect(turning < 0.1 && turning < seeking, "4 turns stood still \(turning) s, by seeks \(seeking) s")
    }

    /// Paused, or its loop turned off, the player is a plain one again.
    @Test func pausingAndTurningOffLetTheWaitingItemsGo() async throws {
        try await looping(24..<72) { playback, _, _ in
            playback.togglePlayback()
            try await wait("a turn to be armed", playback) { playback.turner.isArmed }
            #expect(playback.player.items().count == 2)
            playback.pause()
            try await waitUntil("the player to pause") { !playback.isPlaying }
            #expect(playback.player.items().count == 1)
            #expect(playback.player.actionAtItemEnd == .pause)
            #expect(playback.player.currentItem?.forwardPlaybackEndTime.isValid == false)

            playback.togglePlayback()
            try await wait("a turn to be armed again", playback) { playback.turner.isArmed }
            playback.loop.toggle()
            #expect(!playback.turner.isArmed && playback.player.items().count == 1)
            try await waitUntil("it to play on past the end") { playback.player.currentTime() > frame(80) }
        }
    }

    /// An item swapped in while it loops takes the old ones' place, and
    /// goes on turning.
    @Test func anItemSwappedInLoopsOn() async throws {
        try await looping(24..<72) { playback, composed, key in
            playback.togglePlayback()
            try await wait("a turn to be armed", playback) { playback.turner.isArmed }
            let old = playback.player.items()
            await playback.swap(to: composed, key: key, frameRate: 24, at: frame(30))
            #expect(!playback.player.items().contains { item in old.contains { $0 === item } })
            let turns = playback.turner.turns
            try await wait("a turn after the swap", playback) { playback.turner.turns > turns }
            #expect(playback.isPlaying)
        }
    }

    /// Nothing waits while nothing loops.
    @Test func withoutALoopThePlayerHoldsOneItem() async throws {
        try await looping(24..<48) { playback, _, _ in
            playback.loop.toggle()
            playback.togglePlayback()
            try await waitUntil("it to play past the region") { playback.player.currentTime() > frame(60) }
            #expect(playback.player.items().count == 1 && playback.turner.waiting.isEmpty)
        }
    }
}
