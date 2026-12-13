import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The exported sound measured (code-review-plan.md, phase 8, "Sound"):
/// how 5.1 is mixed down to stereo, whether stems add up to the mix as
/// mixed, and how far a mastered mix's true peak, between samples, goes
/// over the ceiling held on its samples.
@Suite(.serialized) struct SoundOutputTests {
    private static let rate = 48_000.0

    private static func directory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-sound-out-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Writes `channels` of float sound, with `layout`, as CAF.
    private static func write(_ channels: [[Float]], layout: AudioChannelLayoutTag? = nil, to url: URL) throws {
        let format = try #require(layout.flatMap { AVAudioChannelLayout(layoutTag: $0) }
            .map { AVAudioFormat(standardFormatWithSampleRate: rate, channelLayout: $0) }
            ?? AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels.count)))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(channels[0].count)))
        buffer.frameLength = AVAudioFrameCount(channels[0].count)
        for (index, samples) in channels.enumerated() {
            samples.withUnsafeBufferPointer { buffer.floatChannelData![index].update(from: $0.baseAddress!, count: samples.count) }
        }
        try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false).write(from: buffer)
    }

    /// A file's channels as floats.
    private static func read(_ url: URL) throws -> [[Float]] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        return (0..<Int(buffer.format.channelCount)).map { Array(UnsafeBufferPointer(start: buffer.floatChannelData![$0], count: Int(buffer.frameLength))) }
    }

    /// The amplitude of `frequency` in `samples` (Goertzel), over the
    /// middle second so fades and edges don't count.
    private static func amplitude(of frequency: Double, in samples: [Float]) -> Double {
        let start = samples.count / 4, count = samples.count / 2
        let coefficient = 2 * cos(2 * Double.pi * frequency / rate)
        var (s1, s2) = (0.0, 0.0)
        for sample in samples[start ..< start + count] {
            let s0 = Double(sample) + coefficient * s1 - s2
            s2 = s1
            s1 = s0
        }
        let power = s1 * s1 + s2 * s2 - coefficient * s1 * s2
        return 2 * sqrt(max(power, 0)) / Double(count)
    }

    private static func sine(_ frequency: Double, _ amplitude: Double, seconds: Double, phase: Double = 0) -> [Float] {
        (0..<Int(seconds * rate)).map { Float(amplitude * sin(2 * Double.pi * frequency * Double($0) / rate + phase)) }
    }

    /// A project playing `url`, `seconds` long, as `AudioMixSupport` makes one.
    private static func project(playing url: URL, seconds: Double) throws -> EditingProject {
        try AudioMixSupport.project(playing: url, seconds: seconds).0
    }

    /// What reaches the mix's left and right from each channel of a 5.1
    /// file: a tone of its own on each, 0.1 high.
    @Test func surroundIsMixedDownByAStatedRule() async throws {
        let directory = try Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        // L R C LFE Ls Rs, each its own tone.
        let names = ["L", "R", "C", "LFE", "Ls", "Rs"]
        let tones = [300.0, 500, 700, 80, 1_100, 1_300]
        let source = directory.appending(path: "surround.caf")
        try Self.write(tones.map { Self.sine($0, 0.1, seconds: 2) }, layout: kAudioChannelLayoutTag_MPEG_5_1_A, to: source)
        let project = try Self.project(playing: source, seconds: 2)
        let mix = directory.appending(path: "mix.wav")
        try await AudioExport.exportMix(project: project, timelineID: project.rootTimelineID, loudness: .asMixed, to: mix)
        let out = try Self.read(mix)
        #expect(out.count == 2)
        var gains: [String: (left: Double, right: Double)] = [:]
        for (name, tone) in zip(names, tones) {
            gains[name] = (Self.amplitude(of: tone, in: out[0]) / 0.1, Self.amplitude(of: tone, in: out[1]) / 0.1)
        }
        print("SoundOutputTests 5.1 to stereo, gain into (left, right): " + names.map { "\($0) (\(String(format: "%.3f", gains[$0]!.left)), \(String(format: "%.3f", gains[$0]!.right)))" }.joined(separator: ", "))
        // ITU-R BS.775's downmix: L and R whole, C and the surrounds at
        // −3 dB (0.707) to both or their side, LFE left out.
        let expected: [String: (Double, Double)] = ["L": (1, 0), "R": (0, 1), "C": (0.707, 0.707), "LFE": (0, 0), "Ls": (0.707, 0), "Rs": (0, 0.707)]
        for name in names {
            let (got, want) = (gains[name]!, expected[name]!)
            #expect(abs(got.left - want.0) < 0.05 && abs(got.right - want.1) < 0.05, "\(name): \(got), not \(want)")
        }
    }

    /// Stems aren't mastered, so they add up to the mix as mixed
    /// (audio.md): two layers, each its own tone.
    @Test func stemsAddUpToTheMixAsMixed() async throws {
        let directory = try Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let low = directory.appending(path: "low.caf"), high = directory.appending(path: "high.caf")
        try Self.write([Self.sine(220, 0.2, seconds: 2), Self.sine(220, 0.2, seconds: 2)], to: low)
        try Self.write([Self.sine(880, 0.3, seconds: 2), Self.sine(880, 0.3, seconds: 2)], to: high)
        var project = try Self.project(playing: low, seconds: 2)
        let media = MediaClip(
            name: "High", kind: .audio, url: high, duration: CMTime(seconds: 2, preferredTimescale: 48_000),
            frameRate: 0, colorSpace: .rec709, codecName: "PCM", hasAudio: true
        )
        _ = project.importClip(media, intoTimeline: project.rootTimelineID)
        let mix = directory.appending(path: "mix.wav")
        try await AudioExport.exportMix(project: project, timelineID: project.rootTimelineID, loudness: .asMixed, to: mix)
        let stems = try await AudioExport.exportStems(project: project, timelineID: project.rootTimelineID, named: "Cut", in: directory.appending(path: "Stems"))
        #expect(stems.count == 2)
        let mixed = try Self.read(mix)
        let parts = try stems.map(Self.read)
        var worst: Float = 0
        for channel in 0..<2 {
            for index in 0..<mixed[channel].count {
                let sum = parts.reduce(Float(0)) { $0 + (index < $1[channel].count ? $1[channel][index] : 0) }
                worst = max(worst, abs(sum - mixed[channel][index]))
            }
        }
        print("SoundOutputTests stems against the mix: largest difference \(worst) (\(String(format: "%.1f", 20 * log10(Double(max(worst, 1e-12))))) dBFS); lengths \(mixed[0].count) and \(parts.map { $0[0].count })")
        // 24-bit files: each a step of 2^-23, so two stems and the mix
        // can be a few steps apart.
        #expect(worst < 1e-5)
    }

    /// Mastered, the mix's true peak, between samples too, stays under the
    /// ceiling (−1 dBTP), read by this test's own oversampler; before F179
    /// only samples were held, and this worst case reached +1.6 dBTP.
    /// Bursts at a quarter of the rate, phased so each sample falls 45°
    /// from a crest, over a quiet bed, mastered to −14 LUFS. Held down this
    /// hard it falls short of its target, and the report says so.
    @Test func aMasteredMixsTruePeakIsHeld() async throws {
        let directory = try Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        // Short and sparse, so the loudness is mostly the bed's and
        // mastering raises the bursts far past the ceiling.
        var signal = Self.sine(997, 0.02, seconds: 4)
        let burst = Self.sine(Self.rate / 4, 0.9, seconds: 0.002, phase: Double.pi / 4)
        for start in stride(from: Int(0.1 * Self.rate), to: signal.count - burst.count, by: Int(0.5 * Self.rate)) {
            for (offset, sample) in burst.enumerated() { signal[start + offset] += sample }
        }
        let source = directory.appending(path: "bursts.caf")
        try Self.write([signal, signal], to: source)
        let project = try Self.project(playing: source, seconds: 4)
        let mix = directory.appending(path: "mix.wav")
        let report = try await AudioExport.exportMix(project: project, timelineID: project.rootTimelineID, loudness: .streaming, to: mix)
        let out = try Self.read(mix)
        let samplePeak = out.flatMap { $0 }.map { abs(Double($0)) }.max() ?? 0
        let truePeak = out.map(Self.truePeak).max() ?? 0
        print("SoundOutputTests mastered to −14 LUFS: \(String(describing: report)); sample peak \(String(format: "%.2f", 20 * log10(samplePeak))) dBFS, true peak \(String(format: "%.2f", 20 * log10(truePeak))) dBTP")
        let mastered = try #require(report)
        #expect(mastered.limiting > 0, "the limiter held nothing")
        #expect(20 * log10(truePeak) <= LoudnessMastering.ceiling + 0.02)
        #expect(abs(mastered.peak - 20 * log10(truePeak)) < 0.1, "the report's true peak is the file's")
        #expect(mastered.shortfall != nil && mastered.summary.contains("under the target"))
    }

    /// The largest magnitude of `samples` four times oversampled, as
    /// BS.1770's true peak is read: a windowed sinc at each quarter step.
    static func truePeak(_ samples: [Float]) -> Double {
        let taps = 32
        var peak = 0.0
        for index in taps ..< samples.count - taps {
            for phase in 0..<4 {
                let at = Double(phase) / 4
                var sum = 0.0
                for k in -taps + 1 ... taps {
                    let x = Double(k) - at
                    let sinc = x == 0 ? 1 : sin(Double.pi * x) / (Double.pi * x)
                    let window = 0.5 + 0.5 * cos(Double.pi * x / Double(taps))
                    sum += Double(samples[index + k]) * sinc * window
                }
                peak = max(peak, abs(sum))
            }
        }
        return peak
    }
}
