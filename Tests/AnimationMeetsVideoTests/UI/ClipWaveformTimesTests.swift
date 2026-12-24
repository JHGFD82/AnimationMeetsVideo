import CoreMedia
import Testing
@testable import AnimationMeetsVideo

/// Which file time each point of a clip's waveform shows
/// (`WaveformFileTimes`, `ClipBlockView.waveformFileTimes`).
struct ClipWaveformTimesTests {
    private func seconds(_ value: Double) -> CMTime {
        CMTime(seconds: value, preferredTimescale: 600)
    }

    private let media = MediaClip(
        name: "Song", kind: .audio, url: nil, duration: CMTime(value: 60, timescale: 1),
        frameRate: 0, colorSpace: .rec709, codecName: "AAC"
    )

    @Test func oneSpeedIsAStraightLine() {
        let times = WaveformFileTimes.linear(start: 2, secondsPerPoint: 0.01)
        #expect(times.seconds(atX: 0) == 2)
        #expect(abs(times.seconds(atX: 100) - 3) < 1e-9)
        #expect(abs(times.seconds(atX: -10) - 1.9) < 1e-9)
    }

    @Test func anchorsAreFollowedBetweenAndPastTheEnds() {
        let times = WaveformFileTimes(anchors: [.init(x: 10, seconds: 1), .init(x: 0, seconds: 0), .init(x: 30, seconds: 5)])
        #expect(times.seconds(atX: 5) == 0.5)
        #expect(times.seconds(atX: 20) == 3)
        #expect(times.seconds(atX: 40) == 7)
    }

    /// A clip at one speed is read as before, a line.
    @Test func aClipAtOneSpeedHasTwoAnchors() {
        let clip = TimelineClip(source: .media(media.id), startOffset: seconds(1), trimStart: seconds(2), trimEnd: seconds(6))
        let times = ClipBlockView.waveformFileTimes(of: clip, media: media, pixelsPerSecond: 50, inset: 0, width: 200)
        #expect(times.anchors.count == 2)
        #expect(abs(times.seconds(atX: 200) - 6) < 0.01)
    }

    /// Ramping from half speed to double, the end of the drawn waveform is
    /// the end of the trim, where reading at the first speed throughout
    /// would stop far short.
    @Test func aRampedClipIsDrawnAsFarAsItPlays() {
        var clip = TimelineClip(source: .media(media.id), startOffset: .zero, trimStart: .zero, trimEnd: seconds(8))
        clip.time.speed = AnimatedValue(100, keyframes: [Keyframe(time: seconds(2), value: 50), Keyframe(time: seconds(6), value: 200)])
        #expect(RetimeMark.marks(of: clip).count > 1)
        let width = CGFloat(clip.placedDuration.seconds) * 50
        let times = ClipBlockView.waveformFileTimes(of: clip, media: media, pixelsPerSecond: 50, inset: 0, width: width)
        #expect(times.anchors.count > 2)
        #expect(abs(times.seconds(atX: 0)) < 0.01)
        #expect(abs(times.seconds(atX: width) - 8) < 0.05)
        let firstSpeedOnly = 0.5 * clip.placedDuration.seconds
        #expect(abs(firstSpeedOnly - 8) > 1)
    }

    /// Two seconds of a song played two and a half times, at 50 points a
    /// second: it goes back to the start of them at each loop point.
    @Test func aLoopedClipStartsOverAtEachLoopPoint() {
        var clip = TimelineClip(source: .media(media.id), startOffset: seconds(1), trimStart: seconds(3), trimEnd: seconds(8))
        clip.loop = ClipLoop(start: seconds(3), length: seconds(2))
        let times = ClipBlockView.waveformFileTimes(of: clip, media: media, pixelsPerSecond: 50, inset: 0, width: 250)
        for (x, file) in [(CGFloat(0), 3.0), (50, 4), (99, 4.98), (100, 3), (150, 4), (200, 3), (249, 3.98)] {
            #expect(abs(times.seconds(atX: x) - file) < 0.001)
        }
        // A bar over a loop point reads both sides of it, not the whole
        // iteration between them.
        let ranges = times.ranges(fromX: 99, to: 101)
        #expect(ranges.count == 2)
        #expect(abs(ranges[0].lowerBound - 4.98) < 0.001 && abs(ranges[0].upperBound - 5) < 0.001)
        #expect(abs(ranges[1].lowerBound - 3) < 0.001 && abs(ranges[1].upperBound - 3.02) < 0.001)
        #expect(times.ranges(fromX: 98, to: 100).count == 1)

        // Drawn from partway through, and backwards.
        let later = ClipBlockView.waveformFileTimes(of: clip, media: media, pixelsPerSecond: 50, inset: 60, width: 100)
        #expect(abs(later.seconds(atX: 0) - 4.2) < 0.001 && abs(later.seconds(atX: 50) - 3.2) < 0.001)
        clip.time.speed = AnimatedValue(-100)
        clip.trimStart = seconds(0)
        clip.trimEnd = seconds(5)
        let backwards = ClipBlockView.waveformFileTimes(of: clip, media: media, pixelsPerSecond: 50, inset: 0, width: 250)
        #expect(abs(backwards.seconds(atX: 0) - 5) < 0.001 && abs(backwards.seconds(atX: 99) - 3.02) < 0.001)
        #expect(abs(backwards.seconds(atX: 100) - 5) < 0.001)
    }

    /// A looped clip whose speed changes is drawn as it plays: 1 s at 100%,
    /// then the other at 50%, in both iterations.
    @Test func aLoopedRampIsDrawnAsItPlays() {
        var clip = TimelineClip(source: .media(media.id), startOffset: .zero, trimStart: seconds(3), trimEnd: seconds(7))
        clip.loop = ClipLoop(start: seconds(3), length: seconds(2))
        clip.time.speed = AnimatedValue(100, keyframes: [
            Keyframe(time: seconds(3), value: 100.0, hold: true), Keyframe(time: seconds(4), value: 50.0, hold: true),
        ])
        let times = ClipBlockView.waveformFileTimes(of: clip, media: media, pixelsPerSecond: 50, inset: 0, width: 300)
        for (x, file) in [(CGFloat(0), 3.0), (25, 3.5), (50, 4), (100, 4.5), (149, 4.99), (150, 3), (175, 3.5), (250, 4.5)] {
            #expect(abs(times.seconds(atX: x) - file) < 0.002, "at \(x)")
        }
    }

    /// Iterations too narrow for a bar each: every bar reads a whole one.
    @Test func veryShortIterationsAreReadWhole() {
        var clip = TimelineClip(source: .media(media.id), startOffset: .zero, trimStart: .zero, trimEnd: seconds(100))
        clip.loop = ClipLoop(start: .zero, length: seconds(0.1))
        let times = ClipBlockView.waveformFileTimes(of: clip, media: media, pixelsPerSecond: 2, inset: 0, width: 200)
        #expect(times.anchors.count <= 200)
        for x in stride(from: CGFloat(0), to: 200, by: ClipWaveform.barStep) {
            let ranges = times.ranges(fromX: x, to: x + ClipWaveform.barStep)
            #expect(ranges.count == 1 && ranges[0].lowerBound == 0 && abs(ranges[0].upperBound - 0.1) < 0.001)
        }
    }
}
