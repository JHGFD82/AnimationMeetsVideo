import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

@Suite struct TapeScrubTests {
    /// A piece holding a 440 Hz sine at 0.5 on the left and -0.5 on the
    /// right, starting at phase 0 at the timeline's start.
    private static func sinePiece() -> TapePiece {
        let frames = Int(TapeScrub.pieceSeconds * TapeScrub.sampleRate)
        let left = (0..<frames).map { Float(0.5 * sin(2 * Double.pi * 440 * Double($0) / TapeScrub.sampleRate)) }
        return TapePiece(left: left, right: left.map { -$0 })
    }

    private static func sine(at frame: Double) -> Float {
        Float(0.5 * sin(2 * Double.pi * 440 * frame / TapeScrub.sampleRate))
    }

    /// Plays `frames` frames, returning the left channel.
    private static func play(
        _ transport: inout TapeTransport, target: Double, frames: Int, end: Double = 1e9, pieces: [Int: TapePiece]
    ) -> [Float] {
        var left = [Float](repeating: 0, count: frames), right = left
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                transport.render(target: target, end: end, pieces: pieces, frames: frames, left: l.baseAddress!, right: r.baseAddress!)
            }
        }
        return left
    }

    @Test func theDialStartsSlowAndGetsFaster() {
        #expect(TapeScrub.rate(forDrag: 0) == 0)
        #expect(TapeScrub.rate(forDrag: 2) == 0)
        // A short drag is slow; it speeds up the further it goes.
        #expect(TapeScrub.rate(forDrag: 30) < 0.1)
        #expect(abs(TapeScrub.rate(forDrag: 152) - 1) < 1e-9)
        var last = 0.0
        for points in stride(from: 3.0, through: 400, by: 1) {
            let rate = TapeScrub.rate(forDrag: points)
            #expect(rate > last)
            last = rate
        }
        // Left is backwards, as fast; and there's a top speed.
        #expect(TapeScrub.rate(forDrag: -90) == -TapeScrub.rate(forDrag: 90))
        #expect(TapeScrub.rate(forDrag: 5_000) == TapeScrub.maxRate)
    }

    /// At normal speed the head plays the mix as it is, reading between
    /// samples where it falls between them.
    @Test func atNormalSpeedItPlaysTheMix() {
        let pieces = [0: Self.sinePiece()]
        var transport = TapeTransport(sampleRate: TapeScrub.sampleRate)
        transport.cue(1_000.3)
        // Up to speed and level.
        _ = Self.play(&transport, target: 1, frames: 9_600, pieces: pieces)
        #expect(transport.rate == 1)
        for _ in 0..<200 {
            let heard = Self.play(&transport, target: 1, frames: 1, pieces: pieces)[0]
            #expect(abs(heard - Self.sine(at: transport.position)) < 0.001)
        }
    }

    /// The speed glides to the dial's within a few buffers, and starting
    /// from rest doesn't click.
    @Test func itGlidesWithoutClicking() {
        let pieces = [0: Self.sinePiece()]
        var transport = TapeTransport(sampleRate: TapeScrub.sampleRate)
        // A quarter of the way into a cycle, where the sine is at its peak.
        transport.cue(1_000 + TapeScrub.sampleRate / 440 / 4)
        let first = Self.play(&transport, target: 4, frames: 480, pieces: pieces)
        #expect(abs(first[0]) < 0.001)
        // Most of the way there after one 10 ms buffer, all of it soon.
        #expect(transport.rate > 1.5)
        #expect(transport.rate < 4)
        _ = Self.play(&transport, target: 4, frames: 9_600, pieces: pieces)
        #expect(transport.rate == 4)
        // Let go, it comes to rest, quietly.
        let stopping = Self.play(&transport, target: 0, frames: 9_600, pieces: pieces)
        #expect(transport.rate == 0)
        #expect(abs(stopping.last ?? 1) < 0.0001)
    }

    @Test func itPlaysBackwardsAndStopsAtEitherEnd() {
        let pieces = [0: Self.sinePiece()]
        var transport = TapeTransport(sampleRate: TapeScrub.sampleRate)
        transport.cue(4_800)
        _ = Self.play(&transport, target: -1, frames: 2_400, pieces: pieces)
        #expect(transport.position < 4_800)
        _ = Self.play(&transport, target: -8, frames: 4_800, pieces: pieces)
        #expect(transport.position == 0)
        #expect(transport.rate == 0)
        transport.cue(9_000)
        _ = Self.play(&transport, target: 8, frames: 4_800, end: 10_000, pieces: pieces)
        #expect(transport.position == 10_000)
        #expect(transport.rate == 0)
    }

    /// A piece not read yet is silence, not garbage.
    @Test func missingPiecesAreSilent() {
        var transport = TapeTransport(sampleRate: TapeScrub.sampleRate)
        transport.cue(200_000)
        let heard = Self.play(&transport, target: 1, frames: 4_800, pieces: [0: Self.sinePiece()])
        #expect(heard.allSatisfy { $0 == 0 })
    }

    @Test func piecesAreReadAheadTheWayItGoes() {
        #expect(TapeScrub.wanted(at: 5, backwards: false, end: 60) == [2, 3, 4, 1])
        #expect(TapeScrub.wanted(at: 5, backwards: true, end: 60) == [2, 1, 0, 3])
        // Not before the start or past the end.
        #expect(TapeScrub.wanted(at: 0.5, backwards: true, end: 60) == [0, 1])
        #expect(TapeScrub.wanted(at: 5, backwards: false, end: 6.5) == [2, 3, 1])
    }

    /// Each piece holds the mix from its own start, whatever preroll was
    /// read before it.
    @Test func aPieceIsTheMixFromItsStart() async throws {
        let url = try AudioMixSupport.tone(amplitude: 0.25, seconds: 6)
        defer { try? FileManager.default.removeItem(at: url) }
        var (project, _, layerID) = try AudioMixSupport.project(playing: url, seconds: 6)
        // Silent for the first 3 seconds, then full: the step shows where
        // the piece is.
        project.editVolume(of: layerID, in: project.rootTimelineID) {
            $0 = AnimatedValue(0, keyframes: [
                Keyframe(time: .zero, value: -96),
                Keyframe(time: CMTime(value: 2_999, timescale: 1_000), value: -96),
                Keyframe(time: CMTime(value: 3, timescale: 1), value: 0),
            ])
        }
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        let curves = MixCurves(MixCurves.of(project))
        // Off the cooperative pool, as the scrubber reads on its own queue:
        // reading blocks (see `SampleReading`).
        let handed = HandedOver(value: composed)
        let (piece, past) = try await SampleReading.run { _ in
            (TapeScrub.read(1, of: handed.value, curves: curves), TapeScrub.read(10, of: handed.value, curves: curves))
        }
        let rate = TapeScrub.sampleRate
        #expect(piece.left.count == Int(TapeScrub.pieceSeconds * rate))
        // Piece 1 is 2 to 4 seconds: quiet until a second in, then the tone.
        #expect(piece.left[Int(0.9 * rate)..<Int(0.99 * rate)].allSatisfy { abs($0) < 0.01 })
        #expect(abs(piece.left[Int(1.5 * rate)] - 0.25) < 0.005)
        // Past the end there's nothing, but still a piece.
        #expect(past.left.allSatisfy { $0 == 0 })
    }
}

/// The tape on a real engine: it needs an output device.
@Suite(.enabled(if: !AudioDevices.outputs().isEmpty))
struct TapeScrubEngineTests {
    @Test func theTapeRunsAtTheSpeedAskedAndComesToRest() async throws {
        let url = try AudioMixSupport.tone(amplitude: 0.25, seconds: 6)
        defer { try? FileManager.default.removeItem(at: url) }
        let (project, _, _) = try AudioMixSupport.project(playing: url, seconds: 6)
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        let tape = TapeScrub()
        defer { tape.close() }
        tape.setComposition(composed, curves: MixCurves(MixCurves.of(project)))
        tape.open(deviceUID: nil)
        // Near the end, so going back it has 5 s of timeline before it
        // stops at the start, however long a busy Mac keeps the test away.
        tape.cue(5.5)
        try await Task.sleep(for: .milliseconds(300)) // real time: checks that the cued tape doesn't move over time
        #expect(tape.position == 5.5)

        // Its speed, from its own movement once it is going: how long the
        // engine takes to get going on a busy machine (a CI runner) says
        // nothing about the speed. The position is the render thread's,
        // kept as it plays, and read with the clock, so the speed is had
        // over however long the test took to look again. Until a second
        // of the timeline has gone by, not for a fixed time: a 500 ms
        // sleep from 3 s, stretched past 1.5 s, would run it into the
        // start, where it stops, and make it look slow.
        let clock = ContinuousClock()
        tape.setRate(-2)
        try await waitUntil("the tape to get going", every: .milliseconds(10)) { tape.position <= 5.45 }
        let from = tape.position, started = clock.now
        try await waitUntil("a second of the timeline to go by", every: .milliseconds(10)) { tape.position <= from - 1 }
        let to = tape.position, took = (clock.now - started).seconds
        let speed = (to - from) / took
        #expect(to > 0, "ran into the start, so its speed says nothing")
        // Backwards at twice the speed, give or take a hiccup of the render
        // thread over the half second or so. 0.3 is 15%: the position is
        // read with the clock in one go, and is at most a render buffer
        // (about 10 ms) old at either end, 2% of half a second each, so a
        // late look by the test doesn't come near it.
        #expect(abs(speed + 2) < 0.3, "Ran at \(speed), \(from) → \(to) s in \(took) s")

        tape.setRate(0)
        try await waitUntil("the tape to come to rest", every: .milliseconds(10)) { tape.isStopped }
        let rest = tape.position
        try await Task.sleep(for: .milliseconds(100)) // real time: checks that the tape at rest doesn't move over time
        #expect(tape.position == rest)
    }

    // F92: the tape came to rest a tick before its frame at 23.976 fps, as
    // a timeline conformed to its media has it (a Float's rate), so the
    // exact seek showed the frame before the timecode's.
    @Test func theTapeRestsExactlyOnTheStartOfItsFrame() {
        let rate = Double(Float(24_000.0 / 1001))
        let frame = CMTime(value: 1001, timescale: 24_000)
        for index in [1, 2, 24, 25, 1000, 2999] {
            let start = CMTimeMultiply(frame, multiplier: Int32(index))
            // Anywhere in the frame, its very start included.
            for into in [0.0, 0.3, 0.999] {
                let rest = PlaybackModel.frameRest(atSeconds: start.seconds + into * frame.seconds, frameRate: rate)
                #expect(CMTimeCompare(rest, start) == 0, "frame \(index), \(into) in: \(rest.value)/\(rest.timescale)")
            }
        }
        #expect(CMTimeCompare(PlaybackModel.frameRest(atSeconds: 1.99, frameRate: 30), CMTime(value: 59, timescale: 30)) == 0)
    }
}
