import AVFoundation
import CoreMedia
import Foundation

/// The loudness an export is delivered at: the mix as it is, or gained to
/// a delivery spec's integrated loudness with its peaks held under
/// `LoudnessMastering.ceiling`.
enum LoudnessTarget: String, CaseIterable, Identifiable, Sendable {
    case asMixed
    /// Streaming services: YouTube, Spotify, TikTok.
    case streaming
    /// Apple's and most podcasts' spec.
    case podcast
    /// EBU R128 broadcast.
    case broadcast

    var id: Self { self }

    var lufs: Double? {
        switch self {
        case .asMixed: nil
        case .streaming: -14
        case .podcast: -16
        case .broadcast: -23
        }
    }

    var name: String {
        switch self {
        case .asMixed: "As Mixed"
        case .streaming: "−14 LUFS"
        case .podcast: "−16 LUFS"
        case .broadcast: "−23 LUFS"
        }
    }

    /// What it is for, to follow its name in a sentence.
    var detail: String {
        switch self {
        case .asMixed: "the sound as it is mixed"
        case .streaming: "for streaming services"
        case .podcast: "for podcasts and Apple's spec"
        case .broadcast: "for EBU R128 broadcast"
        }
    }
}

/// Gains an export's sound to a loudness target and holds its peaks under
/// a ceiling. AVFoundation's audio mix has taps on its tracks but none on
/// their sum, so the mix is read out once to measure it and again to render
/// it, gained and limited, to a file whose sound replaces the
/// composition's tracks for the export. See docs/audio.md, "Loudness on
/// export".
enum LoudnessMastering {
    /// Where peaks are held, in dBTP: true peak, between samples too, as
    /// streaming services ask, and with room for a lossy encode or a
    /// converter at an event (F179, code-review-notes.md).
    static let ceiling = -1.0
    /// The mix is read at this rate, in stereo.
    static let sampleRate = 48_000.0
    /// The most frames the limiter takes at once.
    private static let chunk = 4096

    /// What mastering did, for a test or a note to the person.
    struct Report: Equatable, Sendable {
        /// The mix's integrated loudness before, in LUFS.
        var measured: Double
        /// The gain applied, in dB.
        var gain: Double
        /// What it came out at: its integrated loudness, in LUFS, and its
        /// true peak, in dBTP.
        var result: Double = Loudness.silence
        var peak: Double = -.infinity
        /// The most the limiter held a peak down, in dB; 0 when it never
        /// had to.
        var limiting: Double = 0

        init(measured: Double, gain: Double, rendered: Rendered) {
            self.measured = measured
            self.gain = gain
            result = rendered.output.integrated
            peak = rendered.truePeak
            limiting = rendered.limiting
        }

        init(measured: Double, gain: Double, result: Double, peak: Double, limiting: Double) {
            self.measured = measured
            self.gain = gain
            self.result = result
            self.peak = peak
            self.limiting = limiting
        }

        /// The loudness it was aimed at, in LUFS.
        var target: Double { measured + gain }

        /// How far under its target it came out, in LU, when the limiting
        /// it needed left it audibly short; nil when it reached it.
        var shortfall: Double? {
            let short = target - result
            return result.isFinite && short >= 0.5 ? short : nil
        }

        /// A sentence or two for the person who exported.
        var summary: String {
            func number(_ value: Double) -> String { Loudness.label(value) }
            let direction = gain >= 0 ? "raised" : "lowered"
            var text = "The mix measured \(number(measured)) LUFS and was \(direction) \(NumericExpression.format(abs(gain), maxFractionDigits: 1)) dB to \(number(result)) LUFS."
            if limiting >= 0.1 {
                text += " The limiter held its peaks down by up to \(NumericExpression.format(limiting, maxFractionDigits: 1)) dB"
                text += limiting >= 6 ? ", which can be heard: mixing it louder, or with fewer sharp peaks, would need less." : "."
            } else {
                text += " Its peaks needed no limiting."
            }
            if let shortfall {
                text += " That is \(NumericExpression.format(shortfall, maxFractionDigits: 1)) LU under the target of \(number(target)) LUFS: holding its peaks under \(number(LoudnessMastering.ceiling)) dBTP left it quieter. Bringing its sharpest peaks down in the mix would let it reach the target."
            }
            text += " The loudest true peak is \(number(peak)) dBTP."
            return text
        }
    }

    /// What a render wrote: its loudness, its true peak in dBTP, and the
    /// most the limiter held a peak down, in dB.
    struct Rendered: Sendable {
        var output: LoudnessMeasurement
        var truePeak: Double
        var limiting: Double
    }

    /// Masters `composed`'s sound to `target` in place: measures it, renders
    /// it into `directory`, and puts the rendered file in place of its audio
    /// tracks. Returns nil, changing nothing, when there is no target, no
    /// sound, or only silence. `progress` goes from 0 to 1 over both reads.
    static func master(
        _ composed: ComposedTimeline, curves: MixCurves, to target: LoudnessTarget, in directory: URL,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> (report: Report, file: URL)? {
        guard let lufs = target.lufs, !composed.audioTracks.isEmpty else { return nil }
        let measurement = try await measure(composed, curves: curves) { progress($0 / 2) }
        guard measurement.integrated.isFinite else { return nil }
        let gain = lufs - measurement.integrated
        let url = directory.appending(path: "mastered-\(UUID().uuidString).caf")
        let rendered = try await render(composed, curves: curves, gain: gain, to: url) { progress(0.5 + $0 / 2) }
        try await replaceAudio(of: composed.composition, with: url)
        return (Report(measured: measurement.integrated, gain: gain, rendered: rendered), url)
    }

    /// The loudness of the mix as it plays.
    static func measure(
        _ composed: ComposedTimeline, curves: MixCurves, progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> LoudnessMeasurement {
        let mix = try await TapFreeMix.prepare(composed, curves: curves, sampleRate: sampleRate)
        return try await SampleReading.run { isCancelled in
            var measurement = LoudnessMeasurement(sampleRate: sampleRate, channels: 2)
            let total = Double(max(mix.length, 1))
            try mix.read(isCancelled: isCancelled) { left, right, frames, start in
                measurement.add(planar: [left, right], frames: frames)
                progress(min(1, Double(start + frames) / total))
            }
            return measurement
        }
    }

    /// Renders the mix to a file at `url`, a 32-bit float CAF unless
    /// `fileSettings` says otherwise: gained by `gain` dB, then, `limiting`,
    /// through a true-peak limiter that holds it under `ceiling` dBTP
    /// (`TruePeakLimiter`). The limiter
    /// looks ahead, so its first moments are dropped and its last flushed
    /// out, keeping the sound in step with the picture. Unlimited, it is
    /// the mix as it is, and samples past full scale clip in a file that
    /// holds integers.
    @discardableResult
    static func render(
        _ composed: ComposedTimeline, curves: MixCurves, gain: Double = 0, limiting: Bool = true, to url: URL,
        fileSettings: [String: Any]? = nil, progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> Rendered {
        let fileSettings = HandedOver(value: fileSettings)
        let mix = try await TapFreeMix.prepare(composed, curves: curves, sampleRate: sampleRate)
        return try await SampleReading.run { isCancelled in
            var written = LoudnessMeasurement(sampleRate: sampleRate, channels: 2)
            var truePeak = TruePeakMeter(channels: 2)
            guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2),
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(chunk))
            else { throw CompositionError.exportFailed("The sound couldn't be limited.") }
            let limiter = TruePeakLimiter(ceiling: ceiling, sampleRate: sampleRate)
            // The buffers keep channels apart, but a file holds them
            // interleaved; saying so keeps Core Audio from logging that it
            // ignored the buffers' layout.
            var floatFile = format.settings
            floatFile[AVLinearPCMIsNonInterleaved] = false
            let file = try AVAudioFile(
                forWriting: url, settings: fileSettings.value ?? floatFile, commonFormat: .pcmFormatFloat32, interleaved: false
            )
            let into = Float(pow(10, gain / 20))
            var toSkip = limiting ? limiter.latency : 0
            let latencyFrames = toSkip

            func push(_ frames: Int, fill: (UnsafeMutablePointer<Float>, Int) -> Void) throws {
                let channels = buffer.floatChannelData!
                for channel in 0..<2 {
                    fill(channels[channel], channel)
                    for frame in 0..<frames { channels[channel][frame] *= into }
                }
                buffer.frameLength = AVAudioFrameCount(frames)
                if limiting { limiter.process([channels[0], channels[1]], frames: frames) }
                let skipped = min(toSkip, frames)
                toSkip -= skipped
                guard frames > skipped else { return }
                for channel in 0..<2 {
                    let data = channels[channel]
                    for frame in skipped..<frames { data[frame - skipped] = data[frame] }
                }
                buffer.frameLength = AVAudioFrameCount(frames - skipped)
                written.add(planar: [UnsafePointer(channels[0]), UnsafePointer(channels[1])], frames: frames - skipped)
                truePeak.add([UnsafePointer(channels[0]), UnsafePointer(channels[1])], frames: frames - skipped)
                try file.write(from: buffer)
            }

            let total = Double(max(mix.length, 1))
            try mix.read(chunk: chunk, isCancelled: isCancelled) { left, right, frames, start in
                try push(frames) { destination, channel in destination.update(from: channel == 0 ? left : right, count: frames) }
                progress(min(1, Double(start + frames) / total))
            }
            // What the limiter still holds.
            var flushed = latencyFrames
            while flushed > 0 {
                let frames = min(chunk, flushed)
                try push(frames) { destination, _ in destination.update(repeating: 0, count: frames) }
                flushed -= frames
            }
            truePeak.finish()
            return Rendered(output: written, truePeak: truePeak.decibels, limiting: limiting ? limiter.reduction : 0)
        }
    }

    /// Takes out the composition's audio tracks and puts the sound of the
    /// file at `url` in their place, from the start.
    static func replaceAudio(of composition: AVMutableComposition, with url: URL) async throws {
        // Taken first: a composition of sound alone is empty without it.
        let length = composition.duration
        for track in composition.tracks(withMediaType: .audio) { composition.removeTrack(track) }
        try await addAudio(to: composition, from: url, upTo: length)
    }

    /// Adds the sound of the file at `url` to the composition as a track of
    /// its own, after its others, from the start and for no longer than
    /// `length`.
    static func addAudio(to composition: AVMutableComposition, from url: URL, upTo length: CMTime) async throws {
        let asset = AVURLAsset(url: url)
        guard let source = try await asset.loadTracks(withMediaType: .audio).first else {
            throw CompositionError.exportFailed("The mastered sound couldn't be read.")
        }
        let length = CMTimeMinimum(try await asset.load(.duration), length)
        guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw CompositionError.exportFailed("The mastered sound couldn't be added.")
        }
        // Held until inserted: a track whose asset is gone can't be.
        try withExtendedLifetime(asset) {
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: source, at: .zero)
        }
    }
}
