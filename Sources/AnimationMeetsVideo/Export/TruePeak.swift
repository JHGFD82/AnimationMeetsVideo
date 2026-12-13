import Accelerate
import Foundation

/// True peak as ITU-R BS.1770 reads it: the largest magnitude of the sound
/// four times oversampled, so a peak that falls between samples counts.
/// A converter, a lossy encode or a sample-rate change rebuilds the wave
/// between samples, and can clip there though no sample is over
/// (code-review-notes.md, F179).
///
/// Judges each sample and the three points after it, a quarter, a half and
/// three quarters of the way to the next, interpolated by a windowed sinc
/// of `half` taps each side. A sample is judged once `half` samples after
/// it have come in.
struct TruePeakDetector {
    /// Taps on each side of a point.
    static let half = 12
    /// The interpolating filters for the points a quarter, a half and
    /// three quarters past a sample, over the samples `half - 1` before it
    /// to `half` after it, each summing to one.
    static let phases: [[Float]] = (1...3).map { quarter in
        let offset = Double(quarter) / 4
        let taps = (0..<(2 * half)).map { index -> Double in
            let x = Double(index - half + 1) - offset
            let sinc = x == 0 ? 1 : sin(Double.pi * x) / (Double.pi * x)
            return sinc * (0.5 + 0.5 * cos(Double.pi * x / Double(half)))
        }
        let sum = taps.reduce(0, +)
        return taps.map { Float($0 / sum) }
    }

    /// Each channel's samples from `half - 1` before the next to judge.
    private var history: [[Float]]
    private var interpolated: [Float] = []

    init(channels: Int) {
        history = Array(repeating: Array(repeating: 0, count: Self.half - 1), count: channels)
    }

    /// Takes `frames` more of each channel. Returns the samples it can now
    /// judge, in order, each channel's apart, and for each the largest
    /// magnitude on any channel at it and between it and the next.
    mutating func add(_ channels: [UnsafePointer<Float>], frames: Int) -> (peaks: [Float], samples: [[Float]]) {
        for channel in history.indices {
            history[channel].append(contentsOf: UnsafeBufferPointer(start: channels[channel], count: frames))
        }
        let count = history[0].count - 2 * Self.half + 1
        guard count > 0 else { return ([], Array(repeating: [], count: history.count)) }
        var peaks = [Float](repeating: 0, count: count)
        var samples: [[Float]] = []
        if interpolated.count < count { interpolated = [Float](repeating: 0, count: count) }
        for channel in history.indices {
            history[channel].withUnsafeBufferPointer { source in
                let judged = Array(source[(Self.half - 1) ..< (Self.half - 1 + count)])
                vDSP_vmaxmg(peaks, 1, judged, 1, &peaks, 1, vDSP_Length(count))
                for phase in Self.phases {
                    vDSP_conv(source.baseAddress!, 1, phase, 1, &interpolated, 1, vDSP_Length(count), vDSP_Length(phase.count))
                    vDSP_vmaxmg(peaks, 1, interpolated, 1, &peaks, 1, vDSP_Length(count))
                }
                samples.append(judged)
            }
            history[channel].removeFirst(count)
        }
        return (peaks, samples)
    }
}

/// The true peak of a stream of sound, in linear terms.
struct TruePeakMeter {
    private var detector: TruePeakDetector
    private(set) var peak: Float = 0
    private let channels: Int

    init(channels: Int) {
        self.channels = channels
        detector = TruePeakDetector(channels: channels)
    }

    mutating func add(_ channels: [UnsafePointer<Float>], frames: Int) {
        let judged = detector.add(channels, frames: frames)
        peak = max(peak, judged.peaks.max() ?? 0)
    }

    /// Judges the last samples, which need silence after them; nothing
    /// more is added after.
    mutating func finish() {
        let silence = [Float](repeating: 0, count: TruePeakDetector.half)
        silence.withUnsafeBufferPointer { zeros in
            add(Array(repeating: zeros.baseAddress!, count: channels), frames: zeros.count)
        }
    }

    /// In dBTP.
    var decibels: Double { peak > 0 ? 20 * log10(Double(peak)) : -.infinity }
}

/// Holds sound's true peak under a ceiling. It looks ahead `lookahead`
/// samples past each one it judges: the gain each sample needs is the
/// least any sample in the window ahead of it needs, eased back up after
/// a peak by `release`, then averaged over the window, so the gain is
/// fully down by each peak without a step. Delays the sound by `latency`
/// frames.
final class TruePeakLimiter {
    let lookahead: Int
    var latency: Int { TruePeakDetector.half + lookahead - 1 }
    /// The most the gain came down, as a linear factor.
    private(set) var leastGain: Float = 1

    private let limit: Float
    private let release: Float
    private var detector: TruePeakDetector
    private var waiting: [[Float]]
    private var needed: [Float] = []
    private var envelope: Float = 1
    private var recent: [Float]
    private var recentIndex = 0
    private var recentSum: Double
    private var out: [[Float]]

    /// `ceiling` in dBTP. The gain is aimed a hair under it: the points
    /// judged are a quarter of a sample apart, and the gain changes from
    /// sample to sample under a peak.
    init(ceiling: Double, sampleRate: Double, channels: Int = 2, lookahead seconds: Double = 0.002, release releaseSeconds: Double = 0.3) {
        lookahead = max(2, Int((seconds * sampleRate).rounded()))
        limit = Float(pow(10, (ceiling - 0.05) / 20))
        release = Float(exp(-1 / (releaseSeconds * sampleRate)))
        detector = TruePeakDetector(channels: channels)
        // Silence before the sound, judged like the rest: the gain at a
        // peak in the first moments is averaged over the window before it,
        // which has to have come down for it too.
        waiting = Array(repeating: Array(repeating: 0, count: lookahead - 1), count: channels)
        needed = Array(repeating: 1, count: lookahead - 1)
        recent = Array(repeating: 1, count: lookahead)
        recentSum = Double(lookahead)
        out = Array(repeating: Array(repeating: 0, count: TruePeakDetector.half), count: channels)
    }

    /// Limits `frames` of each channel in place, `latency` frames late.
    func process(_ channels: [UnsafeMutablePointer<Float>], frames: Int) {
        let judged = detector.add(channels.map { UnsafePointer($0) }, frames: frames)
        for channel in waiting.indices { waiting[channel].append(contentsOf: judged.samples[channel]) }
        needed.append(contentsOf: judged.peaks.map { $0 > limit ? limit / $0 : 1 })
        let ready = needed.count - lookahead + 1
        if ready > 0 {
            // The least gain in each window ahead: the most of its negation.
            var negated = [Float](repeating: 0, count: needed.count)
            vDSP_vneg(needed, 1, &negated, 1, vDSP_Length(needed.count))
            var least = [Float](repeating: 0, count: ready)
            vDSP_vswmax(negated, 1, &least, 1, vDSP_Length(ready), vDSP_Length(lookahead))
            for index in 0..<ready {
                let target = -least[index]
                envelope = target < envelope ? target : target + (envelope - target) * release
                recentSum += Double(envelope - recent[recentIndex])
                recent[recentIndex] = envelope
                recentIndex = (recentIndex + 1) % lookahead
                let gain = Float(recentSum / Double(lookahead))
                leastGain = min(leastGain, gain)
                for channel in out.indices { out[channel].append(waiting[channel][index] * gain) }
            }
            needed.removeFirst(ready)
            for channel in waiting.indices { waiting[channel].removeFirst(ready) }
        }
        for channel in out.indices {
            out[channel].withUnsafeBufferPointer { channels[channel].update(from: $0.baseAddress!, count: frames) }
            out[channel].removeFirst(frames)
        }
    }

    /// The most it held a peak down, in dB; 0 when it never had to.
    var reduction: Double { leastGain < 1 ? -20 * log10(Double(leastGain)) : 0 }
}
