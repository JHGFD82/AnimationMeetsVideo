import Foundation
import Testing
@testable import AnimationMeetsVideo

/// True peak, read and held (F179, code-review-notes.md).
@Suite struct TruePeakTests {
    private static let rate = 48_000.0

    /// A quarter of the sample rate, phased so every sample falls 45° from
    /// a crest: each sample is 0.707 of the wave's peak.
    private static func between(_ amplitude: Double, frames: Int) -> [Float] {
        (0..<frames).map { Float(amplitude * sin(Double.pi / 2 * Double($0) + Double.pi / 4)) }
    }

    private static func meter(_ channels: [[Float]]) -> Double {
        var meter = TruePeakMeter(channels: channels.count)
        channels[0].withUnsafeBufferPointer { left in
            channels[1].withUnsafeBufferPointer { right in
                meter.add([left.baseAddress!, right.baseAddress!], frames: left.count)
            }
        }
        meter.finish()
        return meter.decibels
    }

    /// Runs `channels` through `limiter` in chunks, then its latency of
    /// silence, and gives back what came out in step with what went in.
    private static func limit(_ channels: [[Float]], with limiter: TruePeakLimiter, chunk: Int = 1000) -> [[Float]] {
        var left = channels[0] + [Float](repeating: 0, count: limiter.latency)
        var right = channels[1] + [Float](repeating: 0, count: limiter.latency)
        let total = left.count
        var start = 0
        while start < total {
            let frames = min(chunk, total - start)
            left.withUnsafeMutableBufferPointer { leftBuffer in
                right.withUnsafeMutableBufferPointer { rightBuffer in
                    limiter.process([leftBuffer.baseAddress! + start, rightBuffer.baseAddress! + start], frames: frames)
                }
            }
            start += frames
        }
        return [Array(left[limiter.latency...]), Array(right[limiter.latency...])]
    }

    @Test func aPeakBetweenSamplesIsRead() {
        let wave = Self.between(1, frames: 4800)
        let samplePeak = 20 * log10(Double(wave.map(abs).max()!))
        let truePeak = Self.meter([wave, wave])
        #expect(abs(samplePeak - -3.01) < 0.01)
        // Switched on and off abruptly, the wave overshoots a little at
        // its edges; steady, it reads full scale.
        #expect(truePeak > -0.05 && truePeak < 0.2, "true peak \(truePeak) dBTP, samples \(samplePeak) dBFS")
    }

    /// Clicks four samples long, raised far past full scale, as a loud
    /// snare's attack might be: each is held, however short, the first at
    /// the very first sample too.
    @Test func shortClicksAreHeld() {
        let signal = (0..<48_000).map { frame -> Float in
            (frame % 2400 < 4 ? 2.5 : 0) + Float(0.03 * sin(2 * Double.pi * 997 * Double(frame) / Self.rate))
        }
        let limiter = TruePeakLimiter(ceiling: -1, sampleRate: Self.rate)
        let out = Self.limit([signal, signal], with: limiter)
        let samplePeak = out[0].map(abs).max() ?? 0
        #expect(20 * log10(Double(samplePeak)) <= -1 + 0.02)
        let peak = out.map(SoundOutputTests.truePeak).max() ?? 0
        #expect(20 * log10(peak) <= -1 + 0.02)
    }

    @Test func soundUnderTheCeilingPassesUnchangedInStep() {
        let tone = (0..<9600).map { Float(0.5 * sin(2 * Double.pi * 997 * Double($0) / Self.rate)) }
        let limiter = TruePeakLimiter(ceiling: -1, sampleRate: Self.rate)
        let out = Self.limit([tone, tone], with: limiter)
        #expect(out[0].count == tone.count)
        #expect(zip(out[0], tone).allSatisfy { abs($0 - $1) < 1e-6 })
        #expect(limiter.reduction == 0)
    }

    /// Bursts whose peaks fall between samples, over a quiet tone: held
    /// at the ceiling as an independent oversampler (a 64-tap sinc) reads
    /// it, the tone between them back to its own level.
    @Test func truePeaksAreHeldUnderTheCeiling() {
        var signal = (0..<96_000).map { Float(0.05 * sin(2 * Double.pi * 440 * Double($0) / Self.rate)) }
        let burst = Self.between(1.4, frames: 240)
        for start in stride(from: 4800, to: 40_000, by: 9600) {
            for (offset, sample) in burst.enumerated() { signal[start + offset] += sample }
        }
        let limiter = TruePeakLimiter(ceiling: -1, sampleRate: Self.rate)
        let out = Self.limit([signal, signal], with: limiter)
        let peak = out.map(SoundOutputTests.truePeak).max() ?? 0
        print("TruePeakTests: true peak \(String(format: "%.3f", 20 * log10(peak))) dBTP, held down \(String(format: "%.2f", limiter.reduction)) dB")
        #expect(20 * log10(peak) <= -1 + 0.02)
        #expect(limiter.reduction > 3)
        // Over a second after the last burst (the release eases back over
        // 0.3 s), the tone is its own again.
        let late = 95_000
        #expect(abs(out[0][late] - signal[late]) < 0.002)
    }
}
