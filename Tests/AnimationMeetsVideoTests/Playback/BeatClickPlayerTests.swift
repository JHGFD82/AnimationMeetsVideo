import AVFoundation
import Testing
@testable import AnimationMeetsVideo

@Suite struct BeatClickPlayerTests {
    @Test func blipIsShortQuietAndFadesIn() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let blip = try #require(BeatClickPlayer.makeBlip(frequency: 1000, format: format))
        #expect(blip.frameLength == 2_400)

        let channels = try #require(blip.floatChannelData)
        let left = UnsafeBufferPointer(start: channels[0], count: Int(blip.frameLength))
        let right = UnsafeBufferPointer(start: channels[1], count: Int(blip.frameLength))
        #expect(Array(left) == Array(right))
        #expect(left[0] == 0)
        let peak = left.map(abs).max() ?? 0
        #expect(peak > 0.3 && peak <= 0.5)
        // Decayed to near silence by the end, so it doesn't click off.
        #expect(abs(left[left.count - 1]) < 0.01)
    }

    private func ticks(from start: Double, to end: Double, over turn: ClosedRange<Double>?) -> [Double] {
        func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }
        let beats = stride(from: 0.0, to: 10, by: 0.5).map { BeatClickPlayer.Tick(time: time($0)) }
        let range = turn.map { CMTimeRange(start: time($0.lowerBound), end: time($0.upperBound)) }
        return BeatClickPlayer.ticks(beats, from: time(start), to: time(end), over: range).map(\.time.seconds)
    }

    /// Past a loop's end come its start's beats, the one on its first
    /// frame among them, and none past the end.
    @Test func beatsRunOverALoopsTurn() {
        #expect(ticks(from: 3, to: 4.5, over: nil) == [3, 3.5, 4])
        #expect(ticks(from: 3, to: 4.5, over: 2...6) == [3, 3.5, 4])
        // The beat at 4 is the one at 2, a loop later.
        #expect(ticks(from: 3.25, to: 4.25, over: 2...4) == [3.5, 4])
        #expect(ticks(from: 3.75, to: 4.75, over: 2...4) == [4, 4.5])
        // Scheduled past the end already: on from there.
        #expect(ticks(from: 4.25, to: 5.25, over: 2...4) == [4.5, 5])
        // The start isn't on a beat.
        #expect(ticks(from: 3.25, to: 4.75, over: 2.25...4) == [3.5, 4.25])
        // One turn ahead at most.
        #expect(ticks(from: 2, to: 5, over: 2...3) == [2, 2.5, 3, 3.5])
    }
}
