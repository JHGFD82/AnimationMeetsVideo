import Accelerate

/// Brings sound down to a whole fraction of its sample rate, as one stream,
/// so that sample `n` out is always the moment of sample `n * factor` in.
///
/// The asset reader can't be asked for a low rate: converting to one, it
/// gives out slightly more samples than the sound lasts, and stamps them
/// as if it hadn't, so the sound runs later and later. At the end of a
/// 24-minute video a click read at 8,000 Hz was a quarter of a second late,
/// and at 22,050 Hz 76 ms, though never at 44,100 or 48,000
/// (docs/code-review-notes.md, F200). Read at one of those and bring it
/// down with this.
final class Decimator {
    let factor: Int
    private let channelCount: Int
    /// A low pass just under half the rate given out, symmetric, so that it
    /// delays nothing once centered.
    private let filter: [Float]
    private let half: Int
    /// Each channel's samples still needed, from `half` before the next one
    /// to give out.
    private var held: [[Float]]
    private var received = 0
    private var given = 0

    /// `reach` is how many samples given out the filter spans on each side:
    /// more keeps more of the highest octave, and takes longer. A `factor`
    /// of 1 passes the sound through.
    init(factor: Int, channelCount: Int = 1, reach: Int = 16) {
        self.factor = max(1, factor)
        self.channelCount = max(1, channelCount)
        let half = self.factor * reach
        self.half = half
        // A Blackman window's transition is about 5.5 / length wide: the
        // cutoff is placed so it ends at half the new rate.
        let length = 2 * half + 1
        let cutoff = 0.5 / Double(self.factor) - 2.75 / Double(length)
        var taps = (0..<length).map { index -> Double in
            let x = Double(index - half)
            let sinc = x == 0 ? 2 * cutoff : sin(2 * .pi * cutoff * x) / (.pi * x)
            let phase = 2 * Double.pi * Double(index) / Double(length - 1)
            return sinc * (0.42 - 0.5 * cos(phase) + 0.08 * cos(2 * phase))
        }
        let sum = taps.reduce(0, +)
        taps = taps.map { $0 / sum }
        filter = taps.map(Float.init)
        held = [[Float]](repeating: [Float](repeating: 0, count: half), count: self.channelCount)
    }

    /// Takes the next samples, interleaved, and gives `body` those that are
    /// ready, interleaved too. A partial frame at the end is ignored.
    func append(_ samples: UnsafeBufferPointer<Float>, _ body: (UnsafeBufferPointer<Float>) throws -> Void) rethrows {
        guard factor > 1 else { return try body(samples) }
        let frames = samples.count / channelCount
        for channel in 0..<channelCount {
            held[channel].reserveCapacity(held[channel].count + frames)
            if channelCount == 1 {
                held[channel].append(contentsOf: samples)
            } else {
                for frame in 0..<frames { held[channel].append(samples[frame * channelCount + channel]) }
            }
        }
        received += frames
        try give(atMost: .max, body)
    }

    /// Gives `body` what is left, once the sound has ended.
    func finish(_ body: (UnsafeBufferPointer<Float>) throws -> Void) rethrows {
        guard factor > 1 else { return }
        for channel in 0..<channelCount { held[channel].append(contentsOf: repeatElement(0, count: half)) }
        try give(atMost: (received + factor - 1) / factor - given, body)
    }

    private func give(atMost limit: Int, _ body: (UnsafeBufferPointer<Float>) throws -> Void) rethrows {
        let ready = held[0].count < filter.count ? 0 : (held[0].count - filter.count) / factor + 1
        let count = min(ready, limit)
        guard count > 0 else { return }
        var out = [Float](repeating: 0, count: count * channelCount)
        for channel in 0..<channelCount {
            if channelCount == 1 {
                vDSP_desamp(held[channel], factor, filter, &out, vDSP_Length(count), vDSP_Length(filter.count))
            } else {
                var one = [Float](repeating: 0, count: count)
                vDSP_desamp(held[channel], factor, filter, &one, vDSP_Length(count), vDSP_Length(filter.count))
                for frame in 0..<count { out[frame * channelCount + channel] = one[frame] }
            }
            held[channel].removeFirst(count * factor)
        }
        given += count
        try out.withUnsafeBufferPointer(body)
    }
}
