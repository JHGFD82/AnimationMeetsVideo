import Foundation

/// What the Waveform Designer shows of a sound at one moment, measured as
/// the Waveform measures it (`WaveformAudio`). Slow the first time a file
/// is heard, which is read then, so it is worked out off the main thread
/// (`LatestWork`).
struct WaveformListening: Sendable {
    /// A sound and when it is heard, in seconds of its clips' timeline.
    struct Moment: Equatable, Sendable {
        var sound: WaveformSound
        var time: Double

        static func == (a: Moment, b: Moment) -> Bool { a.sound.fingerprint == b.sound.fingerprint && a.time == b.time }
    }

    /// The quietest measured, in decibels.
    static let lowest = -140.0
    /// How many frequencies are measured, evenly spaced by octave.
    static let frequencies = WaveformScale.log.frequencies(110, from: 20, to: 20_000)
    /// Seconds between the levels looked back at, and how many of them.
    static let levelStep = 2 * WaveformAudio.gridStep
    static let levelCount = 100

    /// How loud each of `frequencies` is, in decibels.
    var bands: [Double]
    /// How loud the sound was over the moments before, oldest first, the
    /// last at the moment itself, in decibels.
    var levels: [Double]

    init(_ moment: Moment, audio: WaveformAudio = .shared) {
        func decibels(_ share: Double) -> Double { share * -Self.lowest + Self.lowest }
        bands = audio.spectrum(moment.sound, at: moment.time, bands: Self.frequencies, channel: nil, floor: Self.lowest).map(decibels)
        var hasher = Hasher()
        hasher.combine("designer")
        let settings = hasher.finalize()
        let newest = Int((moment.time / WaveformAudio.gridStep).rounded(.down))
        levels = (0..<Self.levelCount).map { index in
            let grid = newest - (Self.levelCount - 1 - index) * 2
            return decibels(audio.measured(moment.sound, grid: grid, channel: nil, settings: settings) {
                [audio.level(moment.sound, at: $0, channel: nil, floor: Self.lowest)]
            }[0])
        }
    }

    /// The loudest or quietest `length` seconds of `sound` between `start`
    /// and `end`: where it begins. Nil where nothing is heard.
    static func find(
        _ stretch: WaveformStretch, of sound: WaveformSound, from start: Double, to end: Double, length: Double, audio: WaveformAudio = .shared
    ) -> Double? {
        guard end > start, length > 0 else { return nil }
        // A twentieth of a stretch apart, and at most 1,500 in all.
        let step = max(length / 20, (end - start) / 1500)
        let levels = stride(from: start, to: end, by: step).map {
            audio.level(sound, at: $0 + WaveformAudio.levelSpan, channel: nil, floor: lowest) * -lowest + lowest
        }
        guard levels.contains(where: { $0 > WaveformStretch.silence }) else { return nil }
        let count = min(max(Int((length / step).rounded()), 1), levels.count)
        return stretch.start(in: levels, count: count).map { min(start + Double($0) * step, max(end - length, start)) }
    }
}
