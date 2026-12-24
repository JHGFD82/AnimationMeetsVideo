import Accelerate
import AVFoundation
import CoreMedia
import Foundation

/// The sound a Waveform draws (see docs/waveform-effect.md, "Drawing and
/// caching"): each file's samples, read the first time a Waveform hears it
/// and kept for the session, 16-bit at 44.1 kHz in up to two channels
/// (about 32 MB for a three-minute stereo song), and the mix of the clips
/// it hears read from them at any moment.
///
/// The compositor draws a Waveform at once, on its own thread, so a file
/// not read yet is read there and then (a fraction of a second a minute
/// of sound), one reader per file. Building a timeline starts reading the
/// files its Waveforms hear in the background (`prefetch`), so by the
/// time a frame is drawn they are usually there. Drawing never shows a
/// waveform before its sound has been read, so nothing drawn or rendered
/// needs drawing again when it arrives.
final class WaveformAudio: @unchecked Sendable {
    static let shared = WaveformAudio()

    /// A file's samples.
    struct Samples: Sendable {
        static let rate = 44_100.0
        /// Each channel's samples; one channel for a mono file.
        let channels: [[Int16]]

        var count: Int { channels.first?.count ?? 0 }
        var bytes: Int { channels.reduce(0) { $0 + $1.count * MemoryLayout<Int16>.size } }

        /// Channel `channel` (0 left, 1 right; the left again for a mono
        /// file) at sample `index`, -1...1; 0 outside the file.
        @inline(__always)
        func value(_ channel: Int, at index: Int) -> Double {
            guard index >= 0, index < count else { return 0 }
            let samples = channels[min(channel, channels.count - 1)]
            return Double(samples[index]) / 32_768
        }
    }

    private let lock = NSLock()
    private var read: [URL: Samples] = [:]
    /// When each file's samples were last asked for, by `now`.
    private var used: [URL: Double] = [:]
    /// Seconds, rising: stood in for by tests.
    private let now: @Sendable () -> Double
    /// One lock a file, held while it is read, so it is read once.
    private var reading: [URL: NSLock] = [:]
    /// Bumped by `forget`: a read started before may be of a file as it
    /// was, and isn't kept.
    private var generation = 0

    /// How many bytes of samples are kept before the files least recently
    /// heard go: a thirty-second of the Mac's memory, at most 256 MB, about
    /// 25 minutes of stereo sound. A song is read again in a fraction of a
    /// second. Files heard within `inUse` seconds are kept besides, however
    /// large: they are what is being drawn, and a frame that heard more
    /// than the budget would otherwise read its files again each time.
    /// Each was kept for the session, at about 10 MB a minute of a file,
    /// however many files a Waveform had heard (code-review-notes.md,
    /// F201).
    let budget: Int
    static let inUse = 30.0

    init(
        budget: Int = Int(min(UInt64(256 << 20), ProcessInfo.processInfo.physicalMemory / 32)),
        now: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.budget = budget
        self.now = now
        MemoryWatch.shared.add(self) { [weak self] in self?.keepOnlyInUse() }
    }

    /// Whether the samples of the file at `url` are kept, without reading it.
    func isKept(_ url: URL) -> Bool { lock.withLock { read[url] != nil } }

    /// How many files' samples are kept, and their bytes.
    var kept: (files: Int, bytes: Int) {
        lock.withLock { (read.count, read.values.reduce(0) { $0 + $1.bytes }) }
    }

    /// The samples of the file at `url`, reading it first if need be. Nil
    /// for a file with no sound, or one that can't be read.
    func samples(for url: URL) -> Samples? {
        let fileLock: NSLock = lock.withLock {
            if let lock = reading[url] { return lock }
            let made = NSLock()
            reading[url] = made
            return made
        }
        return fileLock.withLock {
            let (done, started): (Samples?, Int) = lock.withLock {
                if read[url] != nil { used[url] = now() }
                return (read[url], generation)
            }
            if let done { return done }
            guard let samples = Self.decode(url) else { return nil }
            keep(samples, for: url, readIn: started)
            return samples
        }
    }

    /// Keeps a file's samples, unless forgotten since they were read, and
    /// lets those least recently heard go past the budget, of the files not
    /// heard within `inUse` seconds.
    private func keep(_ samples: Samples, for url: URL, readIn started: Int) {
        lock.withLock {
            guard started == generation else { return }
            let time = now()
            read[url] = samples
            used[url] = time
            var bytes = read.values.reduce(0) { $0 + $1.bytes }
            let idle = used.filter { time - $0.value > Self.inUse }.sorted { $0.value < $1.value }.map(\.key)
            for file in idle where bytes > budget {
                bytes -= read.removeValue(forKey: file)?.bytes ?? 0
                used[file] = nil
            }
        }
    }

    /// Lets go of the samples of the files at `urls`, for when they were
    /// replaced or changed on disk: they are read again when next heard.
    /// A read of one under way isn't kept.
    func forget(_ urls: [URL]) {
        let paths = Set(urls.map(\.path))
        lock.withLock {
            generation += 1
            read = read.filter { !paths.contains($0.key.path) }
            used = used.filter { !paths.contains($0.key.path) }
        }
    }

    /// What a memory warning does: keeps only the files heard within
    /// `inUse` seconds, which frames being drawn want, rather than have them
    /// read again in the middle of drawing.
    private func keepOnlyInUse() {
        lock.withLock {
            let time = now()
            used = used.filter { time - $0.value <= Self.inUse }
            read = read.filter { used[$0.key] != nil }
        }
    }

    /// Takes `samples` as the file at `url`'s, as if read: for tests.
    func store(_ samples: Samples, for url: URL) {
        keep(samples, for: url, readIn: lock.withLock { generation })
    }

    /// Starts reading `urls` in the background.
    func prefetch(_ urls: [URL]) {
        let missing = lock.withLock { urls.filter { read[$0] == nil } }
        guard !missing.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async {
            for url in missing { _ = self.samples(for: url) }
        }
    }

    /// The file's first sound track as 16-bit samples at `Samples.rate`,
    /// in one or two channels.
    private static func decode(_ url: URL) -> Samples? {
        let asset = AVURLAsset(url: url)
        let loaded = SampleReading.waiting { () async throws -> (AVAssetTrack, [CMFormatDescription])? in
            guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return nil }
            return (track, try await track.load(.formatDescriptions))
        }
        guard let (track, formats) = loaded ?? nil else { return nil }
        let sourceChannels = formats.first
            .flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame } ?? 1
        let channelCount = sourceChannels >= 2 ? 2 : 1
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: Samples.rate,
            AVNumberOfChannelsKey: channelCount,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        var channels = [[Int16]](repeating: [], count: channelCount)
        var chunk: [Int16] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let count = CMBlockBufferGetDataLength(block) / MemoryLayout<Int16>.size
            guard count > 0 else { continue }
            if chunk.count != count { chunk = [Int16](repeating: 0, count: count) }
            let status = chunk.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
            }
            guard status == kCMBlockBufferNoErr else { continue }
            for frame in 0..<(count / channelCount) {
                for c in 0..<channelCount { channels[c].append(chunk[frame * channelCount + c]) }
            }
        }
        guard reader.status == .completed, !(channels.first?.isEmpty ?? true) else { return nil }
        return Samples(channels: channels)
    }

    // MARK: The mix

    /// What `sound` plays at each of `times` (seconds of the timeline its
    /// clips are in), in channel `channel` (0 left, 1 right, nil both
    /// mixed), each clip at its volume and its layer's, through every
    /// clip it plays in. When a point stands for more samples than `span`
    /// seconds, it is the one of them furthest from silence, so a long
    /// window keeps its peaks.
    ///
    /// Where `times` run sample by sample (a spectrum, a level, a filtered
    /// Wave), a clip under an EQ is heard through it (`equalized`);
    /// sparser points can't run a filter, so they hear it without.
    func mix(_ sound: WaveformSound, at times: [Double], channel: Int?, span: Double = 0) -> [Double] {
        var mixed = [Double](repeating: 0, count: times.count)
        let reach = max(Int(span * Samples.rate), 1)
        let runs = reach == 1 && times.count > 1 && abs((times[1] - times[0]) * Samples.rate - 1) < 1e-6
        let first = times.min() ?? 0, last = (times.max() ?? 0) + span
        for source in sound.sources {
            // Not read at all for times it doesn't play at: a Waveform
            // hears every clip of the layers it listens to.
            if let outer = source.chain.first?.clip,
               outer.endOffset.seconds <= first - Self.equalizerLeadIn || outer.startOffset.seconds > last { continue }
            guard let samples = samples(for: source.url) else { continue }
            func value(at i: Int) -> Double {
                guard let channel else { return (samples.value(0, at: i) + samples.value(1, at: i)) / 2 }
                return samples.value(channel, at: i)
            }
            if runs, source.hasEqualizers {
                let heard = equalized(source, from: times[0], count: times.count, value: value)
                for k in mixed.indices { mixed[k] += heard[k] }
                continue
            }
            for (k, time) in times.enumerated() {
                guard let (index, gain) = Self.locate(source, at: time) else { continue }
                if reach > 1 {
                    var peak = 0.0
                    for i in index..<(index + reach) {
                        let v = value(at: i)
                        if abs(v) > abs(peak) { peak = v }
                    }
                    mixed[k] += peak * gain
                } else {
                    mixed[k] += value(at: index) * gain
                }
            }
        }
        return mixed
    }

    /// Where `source` plays at `time` (seconds of the Waveform's timeline):
    /// the sample of its file, and how loud, every clip and layer on the
    /// way in at its volume. Nil while it doesn't play, or is silent.
    static func locate(_ source: WaveformSound.Source, at time: Double) -> (index: Int, gain: Double)? {
        var now = CMTime(seconds: time, preferredTimescale: 96_000)
        var decibels = 0.0
        for placed in source.chain {
            let clip = placed.clip
            guard now >= clip.startOffset, now < clip.endOffset else { return nil }
            if let layer = placed.layerVolume { decibels += layer.value(at: now) }
            let inner = clip.sourceTime(atTimelineTime: now)
            decibels += clip.volume.value(at: inner)
            now = clip.loopedTime(inner)
        }
        guard decibels > AudioLevel.silence else { return nil }
        return (Int((source.asset.fileTime(forSourceTime: now).seconds * Samples.rate).rounded()), pow(10, decibels / 20))
    }

    /// How long before a run of samples an EQ starts, so it has settled.
    static let equalizerLeadIn = 0.05

    /// `count` samples of `source` from `first` seconds, one a sample,
    /// through the EQs of every clip and layer on the way in, as set in
    /// the middle of the run (a keyframed EQ is read once a run).
    private func equalized(_ source: WaveformSound.Source, from first: Double, count: Int, value: (Int) -> Double) -> [Double] {
        let lead = Int(Self.equalizerLeadIn * Samples.rate)
        let start = first - Double(lead) / Samples.rate
        var signal = (0..<(count + lead)).map { i -> Double in
            guard let (index, gain) = Self.locate(source, at: start + Double(i) / Samples.rate) else { return 0 }
            return value(index) * gain
        }
        // Each EQ as set at the run's middle, in the time it is keyed in.
        var time = CMTime(seconds: first + Double(count / 2) / Samples.rate, preferredTimescale: 96_000)
        var settings: [Equalizer.Settings] = []
        for placed in source.chain {
            settings += placed.layerEqualizers.map { Equalizer.settings(of: $0, at: time) }
            time = placed.clip.sourceTime(atTimelineTime: time)
            settings += placed.clipEqualizers.map { Equalizer.settings(of: $0, at: time) }
            time = placed.clip.loopedTime(time)
        }
        var output = 0.0
        for setting in settings {
            output += setting.output
            var sections: [Biquad] = []
            for band in setting.bands { Equalizer.appendSections(for: band, sampleRate: Samples.rate, to: &sections) }
            for section in sections { signal = WaveformDrawing.run(signal, through: section) }
        }
        let gain = pow(10, output / 20)
        return signal[lead...].map { $0 * gain }
    }

    // MARK: The spectrum

    /// Samples looked at for a spectrum: about a tenth of a second, enough
    /// to tell 20 Hz from 30.
    static let spectrumLength = 4096
    /// Only ever used to transform, which doesn't change it.
    nonisolated(unsafe) private static let spectrumSetup = vDSP.FFT(log2n: vDSP_Length(12), radix: .radix2, ofType: DSPSplitComplex.self)
    private static let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: spectrumLength, isHalfWindow: false)
    /// The quietest level a spectrum shows, in decibels.
    static let floor = -80.0

    /// How loud `sound` is at `bands` frequencies (hertz) around `time`
    /// (seconds of its clips' timeline), in channel `channel` (nil both),
    /// each 0 (at `floor` decibels or below) to 1 (full scale) and more for
    /// louder, before any gain.
    func spectrum(_ sound: WaveformSound, at time: Double, bands: [Double], channel: Int?, floor: Double = WaveformAudio.floor) -> [Double] {
        let n = Self.spectrumLength
        let times = (0..<n).map { time + (Double($0) - Double(n / 2)) / Samples.rate }
        let wave = mix(sound, at: times, channel: channel).map { Float($0) }
        guard let fft = Self.spectrumSetup, wave.contains(where: { $0 != 0 }) else { return bands.map { _ in 0 } }
        let windowed = vDSP.multiply(wave, Self.window)
        var real = [Float](repeating: 0, count: n / 2), imaginary = [Float](repeating: 0, count: n / 2)
        var magnitudes = [Float](repeating: 0, count: n / 2)
        real.withUnsafeMutableBufferPointer { realPointer in
            imaginary.withUnsafeMutableBufferPointer { imaginaryPointer in
                var split = DSPSplitComplex(realp: realPointer.baseAddress!, imagp: imaginaryPointer.baseAddress!)
                windowed.withUnsafeBufferPointer { input in
                    input.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(n / 2))
                    }
                }
                let input = split
                fft.forward(input: input, output: &split)
                vDSP.absolute(split, result: &magnitudes)
            }
        }
        // A full-scale sine through a Hann window comes out at n / 2 times
        // half its amplitude, doubled by the packed transform.
        let fullScale = Double(n) / 2
        let binWidth = Samples.rate / Double(n)
        return bands.map { frequency in
            let bin = (frequency / binWidth).clamped(between: 1, and: Double(n / 2 - 2))
            let low = Int(bin), fraction = bin - Double(low)
            let magnitude = Double(magnitudes[low]) * (1 - fraction) + Double(magnitudes[low + 1]) * fraction
            let decibels = 20 * log10(max(magnitude / fullScale, 1e-9))
            return max((decibels - floor) / -floor, 0)
        }
    }

    // MARK: The level

    /// Seconds of sound a level is measured over: a VU meter's 50 ms.
    static let levelSpan = 0.05

    /// How loud `sound` is over `levelSpan` up to `time`, in channel
    /// `channel` (nil both): its RMS level as 0 (at `floor` decibels or
    /// below) to 1 (a full-scale sine, -3 dB RMS) and more for louder.
    func level(_ sound: WaveformSound, at time: Double, channel: Int?, floor: Double = WaveformAudio.floor) -> Double {
        let count = Int(Self.levelSpan * Samples.rate)
        let wave = mix(sound, at: (0..<count).map { time - Self.levelSpan + Double($0) / Samples.rate }, channel: channel)
        let power = wave.reduce(0) { $0 + $1 * $1 } / Double(max(count, 1))
        // A full-scale sine's RMS is 1/√2, -3 dB: it reads full.
        let decibels = 10 * log10(max(power * 2, 1e-12))
        return max((decibels - floor) / -floor, 0)
    }

    // MARK: Looking back

    /// The moments a Waveform looks back at, for its attack, release, peak
    /// hold and Spectrogram, are on a grid this many seconds apart, so the
    /// measures there are kept between frames (`measured`).
    static let gridStep = 0.02

    private struct MeasureKey: Hashable {
        var sound: UInt64
        var channel: Int
        var grid: Int
        /// The bands and floor, or the floor alone for a level.
        var settings: Int
    }

    private var measures: [MeasureKey: [Double]] = [:]

    /// `measure` at grid point `grid` (`grid * gridStep` seconds), kept
    /// for `sound`, `channel` and `settings` (a hash of what else it
    /// depends on) until too many are kept.
    func measured(_ sound: WaveformSound, grid: Int, channel: Int?, settings: Int, _ measure: (Double) -> [Double]) -> [Double] {
        let key = MeasureKey(sound: sound.fingerprint, channel: channel ?? -1, grid: grid, settings: settings)
        if let kept = lock.withLock({ measures[key] }) { return kept }
        let value = measure(Double(grid) * Self.gridStep)
        lock.withLock {
            if measures.count > 50_000 { measures.removeAll(keepingCapacity: true) }
            measures[key] = value
        }
        return value
    }
}
