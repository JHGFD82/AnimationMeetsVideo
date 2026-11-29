import AVFoundation
import Foundation
@testable import AnimationMeetsVideo

/// Synthetic music for measuring where beats are placed, at detection's
/// rate, with every hit's start known to the sample: clicks, swells of
/// set attack, a drum kit, sub bass, pads and a vocal-like tone, and mixes
/// of them. Every sound is made from a seed, so a run is the same each time.
enum BeatSignals {
    static let rate = BeatDetector.sampleRate

    static func samples(_ seconds: Double) -> Int { Int((seconds * rate).rounded()) }

    // MARK: Sounds

    /// One sample at `level`.
    static func impulse(level: Float = 1) -> [Float] { [level] }

    /// A decaying noise burst, 30 ms long, as `BeatDetectorTests` clicks are.
    static func burst(level: Float = 0.8, seed: UInt64 = 1) -> [Float] {
        var generator = SeededGenerator(state: seed)
        return (0..<samples(0.03)).map { i in
            Float.random(in: -1...1, using: &generator) * Float(exp(-Double(i) / (0.006 * rate))) * level
        }
    }

    enum Rise { case linear, exponential }
    enum Body { case noise, tone(Double) }

    /// The envelope of a swell: 0 to 1 over `rise` seconds, then a decay
    /// that has fallen 60 dB `decay` seconds later.
    static func swellEnvelope(rise: Double, shape: Rise, decay: Double = 0.3) -> [Double] {
        let riseCount = max(samples(rise), 1), decayCount = samples(decay)
        let up = (0..<riseCount).map { i -> Double in
            let x = Double(i) / Double(riseCount)
            return switch shape {
            case .linear: x
            case .exponential: (exp(5 * x) - 1) / (exp(5) - 1)
            }
        }
        let down = (0..<decayCount).map { i in exp(-6.9 * Double(i) / Double(decayCount)) }
        return up + down
    }

    /// Noise or a tone under `swellEnvelope`.
    static func swell(rise: Double, shape: Rise, body: Body, level: Float = 0.5, seed: UInt64 = 2) -> [Float] {
        var generator = SeededGenerator(state: seed)
        return swellEnvelope(rise: rise, shape: shape).enumerated().map { i, envelope in
            let source: Double = switch body {
            case .noise: Double.random(in: -1...1, using: &generator)
            case .tone(let frequency): sin(2 * .pi * frequency * Double(i) / rate)
            }
            return Float(source * envelope) * level
        }
    }

    /// Where a swell's energy (its envelope squared) first reaches half
    /// its peak, from its start, in seconds.
    static func halfEnergyPoint(rise: Double, shape: Rise) -> Double {
        let envelope = swellEnvelope(rise: rise, shape: shape)
        let index = envelope.firstIndex { $0 * $0 >= 0.5 } ?? 0
        return Double(index) / rate
    }

    /// A pitch-swept sine with a linear attack, like an electronic kick:
    /// from `high` down to `low` Hz, its level falling to a thousandth
    /// over `decay` seconds.
    static func sweptSine(high: Double = 150, low: Double = 50, sweep: Double = 0.03, attack: Double, decay: Double, level: Float) -> [Float] {
        var phase = 0.0
        let attackCount = max(samples(attack), 1)
        return (0..<samples(decay)).map { i in
            let t = Double(i) / rate
            phase += 2 * .pi * (low + (high - low) * exp(-t / sweep)) / rate
            let rise = min(1, Double(i) / Double(attackCount))
            return Float(sin(phase) * rise * exp(-6.9 * t / decay)) * level
        }
    }

    static func kick(level: Float = 0.9) -> [Float] { sweptSine(attack: 0.005, decay: 0.4, level: level) }

    /// A kick with a long boom that runs into the next beat.
    static func eightOhEight(level: Float = 0.9) -> [Float] { sweptSine(sweep: 0.05, attack: 0.005, decay: 0.8, level: level) }

    static func snare(level: Float = 0.6, seed: UInt64 = 3) -> [Float] {
        var generator = SeededGenerator(state: seed)
        let attack = samples(0.002)
        return (0..<samples(0.25)).map { i in
            let t = Double(i) / rate
            let noise = Double.random(in: -1...1, using: &generator) * exp(-t / 0.05)
            let tone = sin(2 * .pi * 180 * t) * exp(-t / 0.08)
            return Float((0.6 * noise + 0.4 * tone) * min(1, Double(i) / Double(attack))) * level
        }
    }

    /// High-passed noise (twice differenced), 1 ms attack, about 50 ms long.
    static func hat(level: Float = 0.3, seed: UInt64 = 4) -> [Float] {
        var generator = SeededGenerator(state: seed)
        var last = 0.0, lastDifference = 0.0
        let attack = samples(0.001)
        return (0..<samples(0.05)).map { i in
            let noise = Double.random(in: -1...1, using: &generator)
            let difference = noise - last
            let second = difference - lastDifference
            last = noise
            lastDifference = difference
            let t = Double(i) / rate
            return Float(0.5 * second * exp(-t / 0.012) * min(1, Double(i) / Double(attack))) * level
        }
    }

    /// A sine burst at `frequency` with a linear attack, `length` long.
    static func sine(_ frequency: Double, attack: Double, length: Double, level: Float) -> [Float] {
        let attackCount = max(samples(attack), 1), count = samples(length)
        return (0..<count).map { i in
            let rise = min(1, Double(i) / Double(attackCount))
            let release = min(1, Double(count - i) / Double(samples(0.01)))
            return Float(sin(2 * .pi * frequency * Double(i) / rate) * rise * release) * level
        }
    }

    /// Chords, each a few sawtooth-like tones (six harmonics) swelling in
    /// over `attack` and crossfading into the next at its time.
    static func pad(chords: [(time: Double, frequencies: [Double])], seconds: Double, attack: Double = 0.08, level: Float = 0.3) -> [Float] {
        var out = [Float](repeating: 0, count: samples(seconds))
        for (index, chord) in chords.enumerated() {
            let start = samples(chord.time)
            let end = index + 1 < chords.count ? samples(chords[index + 1].time) + samples(attack) : out.count
            for i in start..<min(end, out.count) {
                let t = Double(i - start) / rate
                let fadeIn = min(1, t / attack)
                let fadeOut = index + 1 < chords.count ? min(1, Double(end - i) / Double(samples(attack))) : 1
                var value = 0.0
                for frequency in chord.frequencies {
                    for harmonic in 1...6 where frequency * Double(harmonic) < rate / 2 {
                        value += sin(2 * .pi * frequency * Double(harmonic) * t) / Double(harmonic)
                    }
                }
                out[i] += Float(value / Double(chord.frequencies.count) * fadeIn * fadeOut) * level
            }
        }
        return out
    }

    /// A sung-sounding tone: a sawtooth's harmonics weighted by three
    /// formants, with 5.5 Hz vibrato, notes swelling in over 80 ms and
    /// gliding to the next pitch over `glide` seconds.
    static func vocal(notes: [(time: Double, frequency: Double)], seconds: Double, glide: Double = 0.06, level: Float = 0.3) -> [Float] {
        var out = [Float](repeating: 0, count: samples(seconds))
        guard let first = notes.first else { return out }
        let formants: [(center: Double, width: Double, gain: Double)] = [(700, 130, 1), (1220, 170, 0.6), (2600, 250, 0.3)]
        var phases = [Double](repeating: 0, count: 40)
        var note = 0
        for i in samples(first.time)..<out.count {
            let t = Double(i) / rate
            while note + 1 < notes.count, notes[note + 1].time <= t { note += 1 }
            var f0 = notes[note].frequency
            if note > 0 {
                let into = t - notes[note].time
                if into < glide { f0 = notes[note - 1].frequency + (f0 - notes[note - 1].frequency) * into / glide }
            }
            f0 *= 1 + 0.03 * sin(2 * .pi * 5.5 * t)
            var value = 0.0
            for harmonic in 1...40 {
                let frequency = f0 * Double(harmonic)
                guard frequency < rate / 2 else { break }
                phases[harmonic - 1] += 2 * .pi * frequency / rate
                let weight = formants.reduce(0.0) { sum, formant in
                    sum + formant.gain * exp(-pow((frequency - formant.center) / formant.width, 2) / 2)
                }
                value += sin(phases[harmonic - 1]) * (0.05 + weight) / Double(harmonic).squareRoot()
            }
            out[i] = Float(value * min(1, (t - first.time) / 0.08)) * level * 0.3
        }
        return out
    }

    // MARK: Putting sounds together

    /// `sound` added into `track` from `start` seconds.
    static func add(_ sound: [Float], at start: Double, gain: Float = 1, into track: inout [Float]) {
        let first = samples(start)
        for (i, value) in sound.enumerated() where first + i >= 0 && first + i < track.count {
            track[first + i] += value * gain
        }
    }

    /// The tracks added together, `gains` in decibels.
    static func mix(_ tracks: [[Float]], gains: [Double]) -> [Float] {
        let count = tracks.map(\.count).max() ?? 0
        var out = [Float](repeating: 0, count: count)
        for (track, gain) in zip(tracks, gains) {
            let scale = Float(pow(10, gain / 20))
            for i in track.indices { out[i] += track[i] * scale }
        }
        return out
    }

    static func rms(_ track: [Float]) -> Double {
        guard !track.isEmpty else { return 0 }
        return (track.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(track.count)).squareRoot()
    }

    /// `track` scaled so its RMS is `decibels` below full scale.
    static func normalized(_ track: [Float], rmsDecibels decibels: Double) -> [Float] {
        let scale = Float(pow(10, decibels / 20) / max(rms(track), 1e-12))
        return track.map { $0 * scale }
    }

    /// A soft limiter on the master, as a dense, mastered mix has.
    static func limited(_ track: [Float], drive: Float = 3) -> [Float] {
        let peak = track.map(abs).max() ?? 1
        let normal = tanh(drive)
        return track.map { tanh(drive * $0 / max(peak, 1e-6)) / normal * 0.95 }
    }

    // MARK: Patterns

    /// Beat times from `first` to `seconds` at a tempo following `bpm(t)`.
    static func beatTimes(seconds: Double, first: Double, bpm: (Double) -> Double) -> [Double] {
        var times: [Double] = []
        var time = first
        while time < seconds {
            times.append(time)
            time += 60 / bpm(time)
        }
        return times
    }

    enum Pattern {
        /// Kick on every beat, snare on 2 and 4, hats on eighths.
        case fourOnTheFloor
        /// Kick on 1 and the "and" of 2, snare on 2 and 4, hats on eighths.
        case syncopated
        /// Kicks and snares as `fourOnTheFloor`, hats only on the offbeat
        /// eighths and 6 dB louder than the kick.
        case loudOffbeatHats
    }

    struct Drums {
        var samples: [Float]
        /// Where each beat (quarter note) is, in seconds, by the hit
        /// playing on it, for every beat that has one.
        var beats: [Double]
        /// Every beat of the grid, sounding or not.
        var grid: [Double]
    }

    /// A drum kit playing `pattern` on `grid`. `swing` delays every second
    /// eighth toward a triplet (0 straight, 1 full triplet). Bars in
    /// `silentBars` (counted from 0, four beats each) are left out.
    static func drums(_ pattern: Pattern, grid: [Double], seconds: Double, swing: Double = 0, silentBars: Set<Int> = []) -> Drums {
        var out = [Float](repeating: 0, count: samples(seconds))
        var beats: [Double] = []
        let kick = kick(), snare = snare(), hat = hat()
        for (index, time) in grid.enumerated() {
            guard !silentBars.contains(index / 4) else { continue }
            let next = index + 1 < grid.count ? grid[index + 1] : time + (index > 0 ? time - grid[index - 1] : 0.5)
            let period = next - time
            let offbeat = time + period * (0.5 + swing / 6)
            let inBar = index % 4
            switch pattern {
            case .fourOnTheFloor:
                add(kick, at: time, into: &out)
                add(hat, at: time, into: &out)
                add(hat, at: offbeat, into: &out)
            case .syncopated:
                if inBar == 0 || inBar == 2 { add(kick, at: time, into: &out) }
                if inBar == 1 { add(kick, at: offbeat, into: &out) }
                add(hat, at: time, into: &out)
                add(hat, at: offbeat, into: &out)
            case .loudOffbeatHats:
                add(kick, at: time, into: &out)
                add(hat, at: offbeat, gain: 2 * 0.9 / 0.3, into: &out)
            }
            if inBar == 1 || inBar == 3 { add(snare, at: time, into: &out) }
            beats.append(time)
        }
        return Drums(samples: out, beats: beats, grid: grid)
    }

    /// A I–V–vi–IV progression in C, one chord a bar of `beatsPerBar`
    /// beats on `grid`, changing on the bar's first beat, or `offset`
    /// beats after it.
    static func progression(grid: [Double], offset: Double = 0) -> [(time: Double, frequencies: [Double])] {
        let chords: [[Double]] = [[261.6, 329.6, 392.0], [196.0, 246.9, 293.7], [220.0, 261.6, 329.6], [174.6, 220.0, 261.6]]
        let period = grid.count > 1 ? grid[1] - grid[0] : 0.5
        return stride(from: 0, to: grid.count, by: 4).enumerated().map { bar, index in
            (grid[index] + offset * period, chords[bar % chords.count])
        }
    }

    // MARK: Files

    /// `burst`s at `times` at `fileRate` (a song's rate, not detection's),
    /// written mono to `url` as 32-bit float PCM, or as 128 kb/s AAC.
    static func writeBursts(at times: [Double], seconds: Double, fileRate: Double = 44_100, aac: Bool, to url: URL) throws {
        var track = [Float](repeating: 0, count: Int(seconds * fileRate))
        var generator = SeededGenerator(state: 9)
        for time in times {
            let start = Int((time * fileRate).rounded())
            for i in 0..<Int(0.03 * fileRate) where start + i < track.count {
                track[start + i] = Float.random(in: -1...1, using: &generator) * Float(exp(-Double(i) / (0.006 * fileRate))) * 0.8
            }
        }
        let settings: [String: Any] = aac
            ? [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: fileRate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128_000]
            : [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: fileRate, AVNumberOfChannelsKey: 1,
               AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true]
        guard let format = AVAudioFormat(standardFormatWithSampleRate: fileRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(track.count))
        else { throw CocoaError(.fileWriteUnknown) }
        buffer.frameLength = AVAudioFrameCount(track.count)
        track.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: track.count) }
        let file = try AVAudioFile(forWriting: url, settings: settings)
        try file.write(from: buffer)
    }

    // MARK: Measuring

    struct Placement {
        /// The beats found, in seconds, from `OnsetAnalyzer.hitSamples`.
        var beats: [Double]
        var beatsPerMinute: Double?
    }

    /// Beats as `BeatDetector.analyze` places them, nil when the tracker
    /// finds no steady pulse.
    static func detect(_ samples: [Float]) throws -> Placement {
        let analyzer = OnsetAnalyzer()
        samples.withUnsafeBufferPointer { analyzer.append($0) }
        guard let result = try BeatTracker.track(envelope: analyzer.envelope, framesPerSecond: OnsetAnalyzer.framesPerSecond) else {
            return Placement(beats: [], beatsPerMinute: nil)
        }
        let beats = OnsetAnalyzer.hitSamples(ofFrames: result.frames, in: analyzer.envelope).map { Double($0) / rate }
        return Placement(beats: beats, beatsPerMinute: result.beatsPerMinute)
    }

    /// Signed error, in seconds, of each of `sound` placed every half second
    /// at each of `phases` (samples into a hop), refined at the curve's peak
    /// nearest it as detection refines a beat (`OnsetAnalyzer.hitSample`),
    /// without the tracker choosing the frame.
    static func refinedErrors(of sound: [Float], phases: some Sequence<Int>) -> [Double] {
        var errors: [Double] = []
        for phase in phases {
            let times = (0..<6).map { 0.3 + Double($0) * 0.5 + Double(phase) / rate }
            var track = [Float](repeating: 0, count: samples(3.6))
            for time in times { add(sound, at: time, into: &track) }
            let analyzer = OnsetAnalyzer()
            track.withUnsafeBufferPointer { analyzer.append($0) }
            let envelope = analyzer.envelope
            for time in times {
                let hit = time * rate
                let center = Int(((hit - Double(OnsetAnalyzer.windowSize / 2)) / Double(OnsetAnalyzer.hopSize)).rounded())
                let range = max(1, center - 4)...min(envelope.count - 2, center + 4)
                guard let peak = range.max(by: { envelope[$0] < envelope[$1] }) else { continue }
                errors.append((Double(OnsetAnalyzer.hitSample(ofFrame: peak, in: envelope)) - hit) / rate)
            }
        }
        return errors
    }

    /// How far, in seconds, the beat match panel's onset curve peaks
    /// before each of `sound` (placed as `refinedErrors` places it), as
    /// `BeatMatchAudio` builds that curve and `BeatFitting` finds its peaks.
    static func beatMatchLeads(of sound: [Float], phases: some Sequence<Int>) -> [Double] {
        var leads: [Double] = []
        for phase in phases {
            let times = (0..<6).map { 0.3 + Double($0) * 0.5 + Double(phase) / rate }
            var track = [Float](repeating: 0, count: samples(3.6))
            for time in times { add(sound, at: time, into: &track) }
            let analyzer = OnsetAnalyzer(hop: BeatMatchAudio.onsetHop)
            track.withUnsafeBufferPointer { analyzer.append($0) }
            guard let values = BeatTracker.prepared(analyzer.envelope, framesPerSecond: analyzer.framesPerSecond) else { continue }
            let curve = OnsetCurve(values: values, framesPerSecond: analyzer.framesPerSecond, start: Double(OnsetAnalyzer.windowSize / 2) / rate)
            for time in times {
                let peak = curve.peak(near: curve.frame(atSeconds: time), reach: 0.03 * curve.framesPerSecond)
                leads.append(time - curve.seconds(atFrame: peak.frame))
            }
        }
        return leads
    }

    static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return .nan }
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    struct Score: CustomStringConvertible {
        var precision: Double
        var recall: Double
        var fMeasure: Double { precision + recall > 0 ? 2 * precision * recall / (precision + recall) : 0 }
        /// Beat minus reference, in seconds, of each reference matched.
        var errors: [Double]

        func percentile(_ share: Double) -> Double {
            guard !errors.isEmpty else { return .nan }
            let sorted = errors.sorted()
            return sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * share).rounded()))]
        }

        var median: Double { percentile(0.5) }
        var worst: Double { errors.map(abs).max() ?? .nan }

        var description: String {
            func ms(_ x: Double) -> String { String(format: "%+.1f", x * 1000) }
            return String(format: "F %.3f (P %.2f R %.2f) n %d  ", fMeasure, precision, recall, errors.count)
                + "median \(ms(median)) ms, 5–95% \(ms(percentile(0.05)))…\(ms(percentile(0.95))), worst \(String(format: "%.1f", worst * 1000))"
        }
    }

    /// `beats` against `references`, away from the first and last
    /// `margin` seconds: each reference matched to the nearest unmatched
    /// beat within `tolerance`, as mir_eval's F-measure does.
    static func score(_ beats: [Double], against references: [Double], tolerance: Double, seconds: Double, margin: Double = 2) -> Score {
        let inside = { (time: Double) in time > margin && time < seconds - margin }
        let references = references.filter(inside), beats = beats.filter(inside)
        var used = Set<Int>()
        var errors: [Double] = []
        for reference in references {
            var best: (index: Int, distance: Double)?
            for (index, beat) in beats.enumerated() where !used.contains(index) {
                let distance = abs(beat - reference)
                if distance <= tolerance, distance < (best?.distance ?? .infinity) { best = (index, distance) }
            }
            if let best {
                used.insert(best.index)
                errors.append(beats[best.index] - reference)
            }
        }
        return Score(
            precision: beats.isEmpty ? 0 : Double(used.count) / Double(beats.count),
            recall: references.isEmpty ? 0 : Double(used.count) / Double(references.count),
            errors: errors
        )
    }
}
