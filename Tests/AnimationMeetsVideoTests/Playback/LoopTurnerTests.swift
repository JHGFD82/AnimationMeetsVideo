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

    /// A player on a six-second clip, with a tone under it if `sound`,
    /// looping `frames` of it.
    private func looping(_ frames: Range<Int64>, sound: Bool = false, _ body: @MainActor (PlaybackModel, ComposedTimeline, StructureKey) async throws -> Void) async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        try await fixture.addClip(luma: 200, frames: 144)
        if sound {
            let made = try AudioMixSupport.tone(frequency: 440, seconds: 6)
            let url = fixture.directory.appending(path: "loop-tone.wav")
            try FileManager.default.moveItem(at: made, to: url)
            let media = MediaClip(
                name: "Tone", kind: .audio, url: url, duration: CMTime(value: 6, timescale: 1), frameRate: 0,
                colorSpace: .rec709, codecName: "PCM", hasAudio: true
            )
            _ = fixture.project.importClip(media, intoTimeline: fixture.timelineID)
        }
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

    /// The turns of a loop that were seeks, not the turner's.
    @MainActor
    private final class Seeks {
        var count = 0
        /// Where the turner stood at the last of them.
        var summary = ""
        /// The longest a wait went between two looks, which is how long
        /// the main actor was held up.
        var heldUp = Duration.zero
    }

    /// Counts the seeks `playback`'s loop turns back by from now on.
    private func countSeeks(of playback: PlaybackModel) -> Seeks {
        let seeks = Seeks(), jump = playback.loop.jump, turner = playback.turner
        playback.loop.jump = { time in
            seeks.count += 1
            seeks.summary = turner.summary
            jump(time)
        }
        return seeks
    }

    /// Waits on the turner, saying where it stood if it never came.
    private func wait(_ what: String, _ playback: PlaybackModel, _ seeks: Seeks? = nil, _ condition: () -> Bool) async throws {
        let clock = ContinuousClock(), deadline = clock.now + .seconds(20)
        var looked = clock.now
        while !condition() {
            guard clock.now < deadline else {
                throw NeverCame(description: "\(what) never came: \(playback.turner.summary); playing \(playback.isPlaying)")
            }
            try await Task.sleep(for: .milliseconds(5)) // real time: the player's own
            let now = clock.now
            if let seeks { seeks.heldUp = max(seeks.heldUp, now - looked) }
            looked = now
        }
    }

    /// Does `attempt` again until no turn in it was a seek, up to four
    /// times. The turner leaves a turn it isn't ready for to a seek, as on
    /// a Mac busy with the rest of the suite, which is no fault of the
    /// turns it takes (F247 in docs/code-review-notes.md). Each time is
    /// printed, and a turner that never does without still fails.
    private func withoutASeek(_ playback: PlaybackModel, _ seeks: Seeks, _ attempt: @MainActor () async throws -> Void) async throws {
        for _ in 0..<4 {
            let before = seeks.count
            seeks.heldUp = .zero
            try await attempt()
            if seeks.count == before { return }
            print("Measured: a turn was a seek's, trying again; the main actor was held up for \(seeks.heldUp) at most; at the seek: \(seeks.summary)")
        }
        throw NeverCame(description: "Turns without a seek never came; at the last seek: \(seeks.summary)")
    }

    /// Two players take turns, three for a loop under a second, and nothing
    /// jumps.
    @Test(arguments: [24..<72, 24..<42] as [Range<Int64>])
    func itTurnsWithoutAJump(_ frames: Range<Int64>) async throws {
        try await looping(frames) { playback, _, _ in
            let seeks = countSeeks(of: playback)
            playback.togglePlayback()
            try await withoutASeek(playback, seeks) {
                try await wait("a turn to be armed", playback, seeks) { playback.turner.isArmed }
                let turns = playback.turner.turns, before = seeks.count
                var players: Set<ObjectIdentifier> = []
                for turn in 1...3 {
                    try await wait("turn \(turn)", playback, seeks) { playback.turner.turns >= turns + turn || seeks.count > before }
                    guard seeks.count == before else { return }
                    players.insert(ObjectIdentifier(playback.player))
                    #expect(playback.player === playback.turner.player)
                    let now = playback.player.currentTime()
                    #expect(now >= frame(frames.lowerBound) && now < frame(frames.upperBound))
                    #expect(playback.isPlaying)
                }
                #expect(players.count == LoopTurner.waitingCount(forSeconds: Double(frames.count) / 24) + 1)
            }
        }
    }

    /// A turn the turner isn't ready for is a seek's, and the next are its
    /// own again. `withoutASeek` counts on it, and is tried here.
    @Test func aTurnItIsntReadyForIsASeeks() async throws {
        try await looping(24..<72) { playback, _, _ in
            let seeks = countSeeks(of: playback)
            playback.togglePlayback()
            var attempts = 0
            try await withoutASeek(playback, seeks) {
                attempts += 1
                try await wait("a turn to be armed", playback, seeks) { playback.turner.isArmed }
                // Called off, and not armed again before a seek has landed.
                if attempts == 1 { playback.turner.jumping() }
                let turns = playback.turner.turns, before = seeks.count
                try await wait("a turn", playback, seeks) { playback.turner.turns > turns || seeks.count > before }
                if attempts == 1 { #expect(playback.turner.turns == turns && seeks.count == before + 1) }
            }
            #expect(attempts > 1 && playback.turner.turns > 0 && playback.isPlaying)
        }
    }

    @MainActor
    private final class Count { var value = 0 }

    /// A waiting player that is never ready is replaced by another, and
    /// the loop turns by itself again, rather than by seeks for good (F251
    /// in docs/code-review-notes.md).
    @Test func aPlayerThatIsNeverReadyIsReplaced() async throws {
        try await looping(24..<72) { playback, _, _ in
            let turner = playback.turner, preroll = turner.preroll
            let prerolls = Count()
            turner.primeLimit = .milliseconds(500)
            turner.preroll = { player in
                prerolls.value += 1
                guard prerolls.value > 1 else {
                    // Until it is let go.
                    while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(20)) } // real time: a preroll that never ends
                    return
                }
                await preroll(player)
            }
            playback.togglePlayback()
            try await wait("the first to be waited for", playback) { prerolls.value == 1 }
            let first = try #require(turner.waiting.first)
            try await wait("a turn without it", playback) { turner.turns > 0 }
            #expect(!turner.waiting.contains { $0 === first } && playback.player.currentItem !== first)
            #expect(prerolls.value > 1 && playback.isPlaying)
        }
    }

    /// The timeline's playhead goes on with whichever player plays.
    @Test func thePlayheadFollowsEveryTurn() async throws {
        try await looping(24..<42) { playback, _, _ in
            let rail = PlayheadRail.RailView(frame: CGRect(x: 0, y: 0, width: 600, height: 80))
            playback.togglePlayback()
            for turn in 1...3 {
                try await wait("turn \(turn)", playback) { playback.turner.turns >= turn }
                rail.apply(playheadX: 0, snapX: nil, height: 80, headTop: 0, following: PlayheadRail.Following(
                    player: playback.player, pixelsPerSecond: 100, originX: 20, seconds: 6, generation: playback.followGeneration,
                    isLooping: playback.loop.activeRange != nil
                ))
                for _ in 0..<2 {
                    let before = playback.player.currentTime().seconds
                    rail.placeByTime()
                    let after = playback.player.currentTime().seconds
                    #expect(rail.placedX >= 20 + 100 * before - 0.01 && rail.placedX <= 20 + 100 * after + 0.01)
                    #expect(before >= 1 && after < 1.8)
                }
            }
            rail.apply(playheadX: nil, snapX: nil, height: 80, headTop: 0, following: nil)
        }
    }

    /// How long the player stood still over `count` turns of a loop: the
    /// time that went by less the time played. With `turnsItself`, over
    /// turns that were all the turner's: a seek's among them would be
    /// timed as one of its own.
    private func stood(over count: Int, sound: Bool, turnsItself: Bool) async throws -> Double {
        var stood = Double.nan
        try await looping(24..<72, sound: sound) { playback, _, _ in
            if !turnsItself { playback.turner.makeItem = { nil } }
            let seeks = countSeeks(of: playback)
            @MainActor func turns() -> Int { seeks.count + playback.turner.turns }
            @MainActor func isMidway() -> Bool {
                let now = playback.player.currentTime()
                return now > frame(36) && now < frame(60)
            }
            @MainActor func time() async throws {
                // From within the second round on, past starting to play.
                // Or a later one, where a busy Mac looks away that long.
                try await wait("the first turn", playback, seeks) { turns() >= 1 && isMidway() }
                let first = turns()
                let clock = CMClockGetHostTimeClock()
                let from = CMClockGetTime(clock).seconds, at = playback.player.currentTime().seconds
                try await wait("the last turn", playback, seeks) { turns() >= first + count && isMidway() }
                let played = Double(turns() - first) * 2 + playback.player.currentTime().seconds - at
                stood = CMClockGetTime(clock).seconds - from - played
            }
            playback.togglePlayback()
            guard turnsItself else { return try await time() }
            // The first turn, before those timed, may be a seek.
            try await wait("the first turn", playback, seeks) { turns() >= 1 && isMidway() }
            try await withoutASeek(playback, seeks) { try await time() }
        }
        return stood
    }

    /// What the turner is for: the player stands still for less than it
    /// does when it seeks back.
    @Test(arguments: [false, true])
    func itStandsStillForLessThanASeek(sound: Bool) async throws {
        let seeking = try await stood(over: 4, sound: sound, turnsItself: false)
        let turning = try await stood(over: 4, sound: sound, turnsItself: true)
        print("Measured: 4 turns of a 2 s loop\(sound ? " with sound" : "") stood still \(turning) s, by seeks \(seeking) s")
        #expect(turning < 0.04 && turning < seeking, "4 turns stood still \(turning) s, by seeks \(seeking) s")
    }

    /// The model's time, which the periodic observer keeps, runs on in the
    /// player a turn went on to, and so does the loop's watch of its end.
    @Test func whatWatchedThePlayerWatchesTheNext() async throws {
        try await looping(24..<72) { playback, _, _ in
            var last: AVPlayer?
            playback.playerChanged = { last = $0 }
            let first = playback.player
            playback.togglePlayback()
            try await wait("a turn", playback) { playback.turner.turns == 1 }
            #expect(last === first && playback.player !== first)
            try await wait("the time to run on", playback) { playback.currentTime > frame(30) && playback.currentTime < frame(60) }
            // By a seek now, which only the end's watch makes.
            playback.turner.loop(over: nil)
            var jumps = 0
            let jump = playback.loop.jump
            playback.loop.jump = { jumps += 1; jump($0) }
            try await wait("a jump back", playback) { jumps == 1 }
            playback.pause()
            try await waitUntil("it to pause") { !playback.isPlaying }
        }
    }

    /// Paused, or its loop turned off, the player is a plain one again.
    @Test func pausingAndTurningOffLetTheWaitingItemsGo() async throws {
        try await looping(24..<72) { playback, _, _ in
            playback.togglePlayback()
            try await wait("a turn to be armed", playback) { playback.turner.isArmed }
            #expect(playback.turner.waiting.count == 1)
            playback.pause()
            try await waitUntil("the player to pause") { !playback.isPlaying }
            #expect(playback.turner.waiting.isEmpty)
            #expect(playback.player.actionAtItemEnd == .pause)
            #expect(playback.player.currentItem?.forwardPlaybackEndTime.isValid == false)

            playback.togglePlayback()
            try await wait("a turn to be armed again", playback) { playback.turner.isArmed }
            playback.loop.toggle()
            #expect(!playback.turner.isArmed && playback.turner.waiting.isEmpty)
            try await waitUntil("it to play on past the end") { playback.player.currentTime() > frame(80) }
        }
    }

    /// An item swapped in while it loops takes the old ones' place, and
    /// goes on turning.
    @Test func anItemSwappedInLoopsOn() async throws {
        try await looping(24..<72) { playback, composed, key in
            playback.togglePlayback()
            try await wait("a turn to be armed", playback) { playback.turner.isArmed }
            let old = [playback.player.currentItem].compactMap { $0 } + playback.turner.waiting
            await playback.swap(to: composed, key: key, frameRate: 24, at: frame(30))
            #expect(!old.contains { $0 === playback.player.currentItem } && playback.turner.waiting.isEmpty)
            let turns = playback.turner.turns
            try await wait("a turn after the swap", playback) { playback.turner.turns > turns }
            #expect(playback.isPlaying)
        }
    }

    /// Nothing waits while nothing loops.
    @Test func withoutALoopNothingWaits() async throws {
        try await looping(24..<48) { playback, _, _ in
            playback.loop.toggle()
            playback.togglePlayback()
            try await waitUntil("it to play past the region") { playback.player.currentTime() > frame(60) }
            #expect(playback.turner.turns == 0 && playback.turner.waiting.isEmpty)
        }
    }
}
