import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The sound a Waveform effect hears is kept in memory, within a budget,
/// and let go when its file changes (code-review-notes.md, F201).
struct WaveformAudioMemoryTests {
    private static func samples(seconds: Double, level: Int16 = 1_000) -> WaveformAudio.Samples {
        let count = Int(seconds * WaveformAudio.Samples.rate)
        return WaveformAudio.Samples(channels: [[Int16](repeating: level, count: count), [Int16](repeating: -level, count: count)])
    }

    private static func url(_ name: String) -> URL {
        URL(fileURLWithPath: "/dev/null/amv-heard-\(name)-\(UUID().uuidString).wav")
    }

    /// A clock the test moves.
    private final class Clock: @unchecked Sendable {
        var seconds = 0.0
    }

    @Test func theFilesHeardLeastRecentlyGoPastTheBudget() {
        // One second of stereo is 176,400 bytes: three fit, four don't.
        let clock = Clock()
        let audio = WaveformAudio(budget: 3 * 176_400) { clock.seconds }
        let files = (0..<4).map { Self.url("\($0)") }
        for file in files.prefix(3) {
            audio.store(Self.samples(seconds: 1), for: file)
            clock.seconds += 60
        }
        #expect(audio.kept.files == 3)
        // Heard again, the first is now the latest but one.
        #expect(audio.samples(for: files[0]) != nil)
        clock.seconds += 60
        audio.store(Self.samples(seconds: 1), for: files[3])
        #expect(audio.kept.files == 3)
        #expect(audio.kept.bytes <= audio.budget)
        // The second was heard least recently.
        #expect(files.map { audio.isKept($0) } == [true, false, true, true])
    }

    @Test func filesHeardLatelyAreKeptPastTheBudget() {
        // What a frame hears together, more than the budget, isn't read
        // again for each frame.
        let clock = Clock()
        let audio = WaveformAudio(budget: 176_400) { clock.seconds }
        let files = (0..<3).map { Self.url("\($0)") }
        for file in files {
            audio.store(Self.samples(seconds: 1), for: file)
            clock.seconds += 1
        }
        #expect(files.allSatisfy { audio.isKept($0) })
        // Once they have gone unheard, the next read lets them go.
        clock.seconds += WaveformAudio.inUse + 1
        let next = Self.url("next")
        audio.store(Self.samples(seconds: 0.5), for: next)
        #expect(audio.isKept(next) && !files.contains { audio.isKept($0) })
    }

    @Test func aChangedFileIsForgottenAndOthersKept() {
        let audio = WaveformAudio()
        let changed = Self.url("changed"), other = Self.url("other")
        audio.store(Self.samples(seconds: 1), for: changed)
        audio.store(Self.samples(seconds: 1), for: other)
        audio.forget([changed])
        #expect(!audio.isKept(changed) && audio.isKept(other))
    }
}
