import Accelerate
import Foundation

/// Turns audio into a curve of how much new sound starts at each moment
/// (spectral flux: the growth of each frequency's loudness from one short
/// frame to the next). It takes samples as they are decoded, so a long file
/// is never held in memory.
final class OnsetAnalyzer {
    static let windowSize = 1024
    static let hopSize = 256
    static var framesPerSecond: Double { BeatDetector.sampleRate / Double(hopSize) }

    /// The sample a frame is centered on, counted from the start of the audio.
    static func centerSample(ofFrame frame: Int) -> Int64 {
        Int64(frame * hopSize + windowSize / 2)
    }

    /// How far before the hit itself the curve peaks, in samples at
    /// detection's rate: spectral flux rises as soon as a hit enters the
    /// window, which is centered after it. Measured on sharp clicks with
    /// peaks refined as `hitSample` refines them, as `BeatFitting.onsetLead`
    /// was at its finer hop (180 samples, 8.2 ms, the median lead of refined
    /// peaks). Reported at the center, beats came a median
    /// 9 ms early, so a quarter landed a frame early at 24 fps (F110).
    ///
    /// It is the lead of a full-scale (0 dBFS) burst: log compression
    /// makes a quiet hit's curve peak later, by about 4 ms at -40 dBFS.
    static let detectionLead = 180

    /// `detectionLead` for the `transients` curve, measured the same way.
    /// Smaller: it compares each band with the frames two hops back, so its
    /// growth comes at the hit rather than as the hit enters the window.
    static let transientLead = 96

    /// The lead of `source`'s curve.
    static func lead(of source: BeatTracker.Source) -> Int {
        switch source {
        case .flux: detectionLead
        case .transients: transientLead
        }
    }

    /// The sample where the hit at `frame` of `envelope` is: the curve's
    /// peak there found between frames, by the parabola through it and its
    /// neighbors (its center, for a frame that isn't a peak), moved later
    /// by `lead`, the lead of the curve `envelope` is.
    static func hitSample(ofFrame frame: Int, in envelope: [Float], lead: Int = detectionLead) -> Int64 {
        var center = Double(centerSample(ofFrame: frame))
        if frame > 0, frame + 1 < envelope.count {
            let before = Double(envelope[frame - 1]), at = Double(envelope[frame]), after = Double(envelope[frame + 1])
            let bend = before - 2 * at + after
            if at >= before, at >= after, bend < 0 {
                let offset = (0.5 * (before - after) / bend).clamped(between: -0.5, and: 0.5)
                center += offset * Double(hopSize)
            }
        }
        return Int64((center + Double(lead)).rounded())
    }

    /// `hitSample` of each of `frames`, in order, kept strictly increasing:
    /// two beats a frame apart could otherwise meet between them.
    static func hitSamples(ofFrames frames: [Int], in envelope: [Float], lead: Int = detectionLead) -> [Int64] {
        var samples: [Int64] = []
        samples.reserveCapacity(frames.count)
        for frame in frames {
            let sample = hitSample(ofFrame: frame, in: envelope, lead: lead)
            samples.append(samples.last.map { max(sample, $0 + 1) } ?? sample)
        }
        return samples
    }

    /// Samples from one frame to the next. Detection uses `hopSize`; beat
    /// matching uses a smaller hop, for beats placed within a few
    /// milliseconds.
    let hop: Int
    var framesPerSecond: Double { BeatDetector.sampleRate / Double(hop) }

    private(set) var envelope: [Float] = []

    // MARK: Transients

    /// A second onset curve that hears hits rather than any new sound
    /// (after Böck and Widmer's SuperFlux): the spectrum summed into bands
    /// `bandsPerOctave` to an octave from `lowestBand` to `highestBand` Hz;
    /// log compressed; each band's growth measured against the loudest of
    /// it and its neighbours `transientLag` samples before, so energy that
    /// only slid to the next band (vibrato, a glide) isn't counted as a new
    /// sound; and the growth weighted by the octaves the band spans
    /// (`bandWeights`), so every octave has the same say.
    private(set) var transients: [Float] = []

    static let bandsPerOctave = 12.0
    /// Above the bin next to DC, which is rumble and offset more than notes.
    static let lowestBand = 40.0
    static let highestBand = 10_000.0
    /// How far back each band is compared, in samples: two of detection's
    /// hops, about 23 ms, so the curve doesn't depend on where a hit falls
    /// against the hop and slow growth counts for less than a hit.
    static let transientLag = 512

    /// The first bin of each band, then one past the last band's last bin.
    /// Bands narrower than a bin, below about 360 Hz, are one bin each.
    static let bandEdges: [Int] = {
        let binWidth = BeatDetector.sampleRate / Double(windowSize)
        let top = min(Int((highestBand / binWidth).rounded()), windowSize / 2 - 1)
        var edges: [Int] = []
        var frequency = lowestBand
        while frequency < highestBand {
            let bin = max(1, Int((frequency / binWidth).rounded()))
            if bin < top && bin > (edges.last ?? 0) { edges.append(bin) }
            frequency *= pow(2, 1 / bandsPerOctave)
        }
        edges.append(top + 1)
        return edges
    }()

    /// Each band's share of the transient curve: the octaves it spans,
    /// in `bandsPerOctave`ths, so a one-bin band low down, which spans far
    /// more than a twelfth of an octave, counts for as much as the bands
    /// of a twelfth higher up that cover the same span. Without it a kick,
    /// a handful of bins, is outvoted by a hat's dozens of bands and the
    /// beat goes to the hats. It is a weight of about 1/f on each bin.
    /// Capping it for the lowest bins, against rumble, was tried: it gave
    /// the hats the beat back at 120 BPM and didn't help under rumble.
    static let bandWeights: [Float] = zip(bandEdges, bandEdges.dropFirst()).map { low, high in
        Float(bandsPerOctave * log2((Double(high) - 0.5) / (Double(low) - 0.5)))
    }

    /// The transient curve of the bands up to `bodyTop` Hz alone: where a
    /// kick and a snare's body sound and a hi-hat doesn't, so beats on
    /// hats alone show as nothing here (`BeatTracker.undoubled`).
    private(set) var body: [Float] = []

    static let bodyTop = 400.0

    /// The bands `body` sums: those wholly below `bodyTop`.
    static let bodyBands: Range<Int> = {
        let binWidth = BeatDetector.sampleRate / Double(windowSize)
        let count = zip(bandEdges, bandEdges.dropFirst()).prefix { (Double($1) - 0.5) * binWidth <= bodyTop }.count
        return 0..<count
    }()

    private var bands: [Float]
    /// The compressed bands of the last frames, oldest first, as many as
    /// `transientLag` spans.
    private var bandHistory: [[Float]] = []
    private var lagFrames: Int { max(1, Self.transientLag / hop) }

    private let log2n = vDSP_Length(10)
    private let fft: FFTSetup
    private let window: [Float]
    private var pending: [Float] = []
    private var previous: [Float]
    private var hasPrevious = false

    private var frame: [Float]
    private var realPart: [Float]
    private var imaginaryPart: [Float]
    private var magnitudes: [Float]
    private var scaled: [Float]
    private var compressed: [Float]

    init(hop: Int = OnsetAnalyzer.hopSize) {
        precondition(hop > 0 && hop <= Self.windowSize)
        self.hop = hop
        let bins = Self.windowSize / 2
        fft = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        var hann = [Float](repeating: 0, count: Self.windowSize)
        vDSP_hann_window(&hann, vDSP_Length(Self.windowSize), Int32(vDSP_HANN_NORM))
        window = hann
        previous = [Float](repeating: 0, count: bins)
        frame = [Float](repeating: 0, count: Self.windowSize)
        realPart = [Float](repeating: 0, count: bins)
        imaginaryPart = [Float](repeating: 0, count: bins)
        magnitudes = [Float](repeating: 0, count: bins)
        scaled = [Float](repeating: 0, count: bins)
        compressed = [Float](repeating: 0, count: bins)
        bands = [Float](repeating: 0, count: Self.bandEdges.count - 1)
    }

    deinit {
        vDSP_destroy_fftsetup(fft)
    }

    func append(_ samples: UnsafeBufferPointer<Float>) {
        pending.append(contentsOf: samples)
        var start = 0
        while pending.count - start >= Self.windowSize {
            processFrame(startingAt: start)
            start += hop
        }
        pending.removeFirst(start)
    }

    private func processFrame(startingAt start: Int) {
        let bins = Self.windowSize / 2
        pending.withUnsafeBufferPointer { samples in
            vDSP_vmul(samples.baseAddress! + start, 1, window, 1, &frame, 1, vDSP_Length(Self.windowSize))
        }
        computeMagnitudes()

        // Log compression so a quiet hi-hat counts as much as a loud kick.
        var scale = 1000 / Float(Self.windowSize)
        vDSP_vsmul(magnitudes, 1, &scale, &scaled, 1, vDSP_Length(bins))
        var count = Int32(bins)
        vvlog1pf(&compressed, scaled, &count)

        var flux: Float = 0
        if hasPrevious {
            for bin in 1..<bins {
                flux += max(0, compressed[bin] - previous[bin])
            }
        }
        envelope.append(flux)
        hasPrevious = true
        swap(&previous, &compressed)
        appendTransient()
    }

    /// The transient curve's value for the frame in `magnitudes`.
    private func appendTransient() {
        let edges = Self.bandEdges
        let count = edges.count - 1
        magnitudes.withUnsafeBufferPointer { magnitude in
            for band in 0..<count {
                var sum: Float = 0
                vDSP_sve(magnitude.baseAddress! + edges[band], 1, &sum, vDSP_Length(edges[band + 1] - edges[band]))
                bands[band] = sum
            }
        }
        var scale = 1000 / Float(Self.windowSize)
        var n = Int32(count)
        bands.withUnsafeMutableBufferPointer { band in
            vDSP_vsmul(band.baseAddress!, 1, &scale, band.baseAddress!, 1, vDSP_Length(count))
            vvlog1pf(band.baseAddress!, band.baseAddress!, &n)
        }

        var flux: Float = 0, bodyFlux: Float = 0
        if bandHistory.count == lagFrames, let then = bandHistory.first {
            for band in 0..<count {
                let low = max(0, band - 1), high = min(count - 1, band + 1)
                var reference = then[low]
                for neighbour in low...high { reference = max(reference, then[neighbour]) }
                let growth = max(0, bands[band] - reference) * Self.bandWeights[band]
                flux += growth
                if Self.bodyBands.contains(band) { bodyFlux += growth }
            }
        }
        transients.append(flux)
        body.append(bodyFlux)
        bandHistory.append(bands)
        if bandHistory.count > lagFrames { bandHistory.removeFirst() }
    }

    /// The magnitude of every frequency bin of `frame` into `magnitudes`,
    /// indexed by bin, with DC (index 0) left at zero and Nyquist left out.
    ///
    /// `vDSP_fft_zrip` packs its output: `realp[0]` is the DC bin and
    /// `imagp[0]` is the Nyquist bin, two real values from different
    /// frequencies rather than one complex bin. Neither says anything about
    /// where a note starts (DC is offset, Nyquist is above anything the
    /// downsampled audio holds), so they are left out of the flux rather
    /// than mixed into one meaningless magnitude.
    private func computeMagnitudes() {
        let bins = Self.windowSize / 2
        realPart.withUnsafeMutableBufferPointer { real in
            imaginaryPart.withUnsafeMutableBufferPointer { imaginary in
                var split = DSPSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                frame.withUnsafeBufferPointer { input in
                    input.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: bins) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(bins))
                    }
                }
                vDSP_fft_zrip(fft, &split, 1, log2n, FFTDirection(kFFTDirection_Forward))
                var interior = DSPSplitComplex(realp: real.baseAddress! + 1, imagp: imaginary.baseAddress! + 1)
                magnitudes.withUnsafeMutableBufferPointer { output in
                    vDSP_zvabs(&interior, 1, output.baseAddress! + 1, 1, vDSP_Length(bins - 1))
                    output[0] = 0
                }
            }
        }
    }

    /// The bin magnitudes `computeMagnitudes` gives for one unwindowed
    /// frame of `windowSize` samples, for tests.
    func magnitudes(ofFrame samples: [Float]) -> [Float] {
        precondition(samples.count == Self.windowSize)
        frame = samples
        computeMagnitudes()
        return magnitudes
    }
}
