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

    /// Three formants' gain at every hertz up to Nyquist, and one past.
    private static let formantTable: [Double] = {
        let formants: [(center: Double, width: Double, gain: Double)] = [(700, 130, 1), (1220, 170, 0.6), (2600, 250, 0.3)]
        return (0...Int(rate / 2) + 1).map { hertz in
            formants.reduce(0.0) { $0 + $1.gain * exp(-pow((Double(hertz) - $1.center) / $1.width, 2) / 2) }
        }
    }()

    /// A sung-sounding tone: a sawtooth's harmonics weighted by three
    /// formants, notes swelling in over 80 ms and gliding to the next pitch
    /// over `glide` seconds, with `vibrato` Hz vibrato of about ±3%. With
    /// `wander` (a singer's), the vibrato's rate drifts by up to that share
    /// of it, its depth differs from note to note, and it sets in 150 ms
    /// into each note; without, it is a perfectly regular sine throughout.
    static func vocal(
        notes: [(time: Double, frequency: Double)], seconds: Double, glide: Double = 0.06,
        vibrato: Double = 5.5, wander: Double = 0, level: Float = 0.3, seed: UInt64 = 5
    ) -> [Float] {
        var out = [Float](repeating: 0, count: samples(seconds))
        guard let first = notes.first else { return out }
        var generator = SeededGenerator(state: seed)
        // The vibrato's rate, a point every quarter second joined linearly,
        // and each note's depth.
        let rates = (0...Int(seconds * 4) + 1).map { _ in vibrato * (1 + wander * Double.random(in: -1...1, using: &generator)) }
        let depths = notes.map { _ in 0.03 * (1 + (wander > 0 ? Double.random(in: -0.4...0.4, using: &generator) : 0)) }
        var vibratoPhase = 0.0
        var phases = [Double](repeating: 0, count: 24)
        var note = 0
        for i in samples(first.time)..<out.count {
            let t = Double(i) / rate
            while note + 1 < notes.count, notes[note + 1].time <= t { note += 1 }
            var f0 = notes[note].frequency
            let into = t - notes[note].time
            if note > 0, into < glide { f0 = notes[note - 1].frequency + (f0 - notes[note - 1].frequency) * into / glide }
            let slot = t * 4, low = Int(slot), share = slot - Double(low)
            vibratoPhase += 2 * .pi * (rates[low] * (1 - share) + rates[min(low + 1, rates.count - 1)] * share) / rate
            let onset = wander > 0 ? min(1, max(0, (into - 0.15) / 0.2)) : 1
            f0 *= 1 + depths[note] * onset * sin(vibratoPhase)
            var value = 0.0
            for harmonic in 1...24 {
                let frequency = f0 * Double(harmonic)
                guard frequency < rate / 2 else { break }
                phases[harmonic - 1] += 2 * .pi * frequency / rate
                // The formants' gain from a table every hertz, interpolated.
                let place = frequency, below = Int(place), part = place - Double(below)
                let weight = formantTable[below] * (1 - part) + formantTable[below + 1] * part
                value += sin(phases[harmonic - 1]) * (0.05 + weight) / Double(harmonic).squareRoot()
            }
            out[i] = Float(value * min(1, (t - first.time) / 0.08)) * level * 0.3
        }
        return out
    }

    /// Brown noise (white noise, leakily integrated) in bursts of 150 to
    /// 400 ms with a 20 ms attack, at random times, its RMS `decibels`:
    /// rumble, handling noise.
    static func rumble(seconds: Double, decibels: Double = -20, seed: UInt64 = 41) -> [Float] {
        var generator = SeededGenerator(state: seed)
        var out = [Float](repeating: 0, count: samples(seconds))
        var level = 0.0
        var at = 0.2
        while at < seconds {
            let length = samples(Double.random(in: 0.15...0.4, using: &generator)), start = samples(at)
            for i in 0..<length where start + i < out.count {
                level = 0.995 * level + Double.random(in: -1...1, using: &generator)
                let envelope = min(1, Double(i) / Double(samples(0.02))) * min(1, Double(length - i) / Double(samples(0.02)))
                out[start + i] = Float(level * envelope)
            }
            at += Double.random(in: 0.3...1.5, using: &generator)
        }
        return normalized(out, rmsDecibels: decibels)
    }

    /// Hits of `sound` at random times: gaps drawn uniformly from 0.3 to
    /// 1.5 s, which bunches them about a mean as a sloppy player would, or
    /// exponentially (Poisson, no period at all), a mean of 0.6 s and at
    /// least 80 ms.
    static func randomHits(_ sound: [Float], seconds: Double, poisson: Bool, seed: UInt64) -> [Float] {
        var generator = SeededGenerator(state: seed)
        var out = [Float](repeating: 0, count: samples(seconds))
        var at = 0.3
        while at < seconds {
            add(sound, at: at, into: &out)
            at += poisson ? max(0.08, -0.6 * log(Double.random(in: 1e-9..<1, using: &generator))) : Double.random(in: 0.3...1.5, using: &generator)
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
        /// Kick on 1 and 3, snare on 2 and 4, hats on eighths: rock's beat.
        case backbeat
        /// No kick: snare on 2 and 4, hats on eighths.
        case snareOnly
        /// Kick and snare together on 3 alone, hats on eighths: a one drop,
        /// or half time.
        case oneDrop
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
    /// `silentBars` (counted from 0, four beats each) are left out, and
    /// `missingSnares` of the snares on 2 and 4, at random.
    static func drums(
        _ pattern: Pattern, grid: [Double], seconds: Double, swing: Double = 0, silentBars: Set<Int> = [], missingSnares: Double = 0
    ) -> Drums {
        var out = [Float](repeating: 0, count: samples(seconds))
        var beats: [Double] = []
        var generator = SeededGenerator(state: 31)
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
            case .backbeat:
                if inBar == 0 || inBar == 2 { add(kick, at: time, into: &out) }
                add(hat, at: time, into: &out)
                add(hat, at: offbeat, into: &out)
            case .snareOnly:
                add(hat, at: time, into: &out)
                add(hat, at: offbeat, into: &out)
            case .oneDrop:
                if inBar == 2 {
                    add(kick, at: time, into: &out)
                    add(snare, at: time, into: &out)
                }
                add(hat, at: time, into: &out)
                add(hat, at: offbeat, into: &out)
            }
            let missing = Double.random(in: 0..<1, using: &generator) < missingSnares
            if pattern != .oneDrop, inBar == 1 || inBar == 3, !missing { add(snare, at: time, into: &out) }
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
        try write(track, fileRate: fileRate, aac: aac, to: url)
    }

    /// `track`, mono at `fileRate` (`rate` as the sounds here are made),
    /// written to `url` as 32-bit float PCM, or as 128 kb/s AAC.
    static func write(_ track: [Float], fileRate: Double = rate, aac: Bool = false, to url: URL) throws {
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
        /// The curve the beats were placed on, nil with none.
        var source: BeatTracker.Source?
    }

    /// Beats as `BeatDetector.analyze` places them, none when the tracker
    /// finds no steady pulse.
    static func detect(_ samples: [Float]) throws -> Placement {
        let analyzer = OnsetAnalyzer()
        samples.withUnsafeBufferPointer { analyzer.append($0) }
        guard let result = try BeatTracker.track(
            flux: analyzer.envelope, transients: analyzer.transients, body: analyzer.body, framesPerSecond: OnsetAnalyzer.framesPerSecond
        ) else {
            return Placement(beats: [], beatsPerMinute: nil, source: nil)
        }
        let curve = result.source == .transients ? analyzer.transients : analyzer.envelope
        let beats = OnsetAnalyzer.hitSamples(ofFrames: result.frames, in: curve, lead: OnsetAnalyzer.lead(of: result.source))
            .map { Double($0) / rate }
        return Placement(beats: beats, beatsPerMinute: result.beatsPerMinute, source: result.source)
    }

    /// Signed error, in seconds, of each of `sound` placed every half second
    /// at each of `phases` (samples into a hop), refined at the curve's peak
    /// nearest it as detection refines a beat (`OnsetAnalyzer.hitSample`),
    /// without the tracker choosing the frame.
    static func refinedErrors(of sound: [Float], phases: some Sequence<Int>, source: BeatTracker.Source = .flux) -> [Double] {
        var errors: [Double] = []
        for phase in phases {
            let times = (0..<6).map { 0.3 + Double($0) * 0.5 + Double(phase) / rate }
            var track = [Float](repeating: 0, count: samples(3.6))
            for time in times { add(sound, at: time, into: &track) }
            let analyzer = OnsetAnalyzer()
            track.withUnsafeBufferPointer { analyzer.append($0) }
            let envelope = source == .transients ? analyzer.transients : analyzer.envelope
            for time in times {
                let hit = time * rate
                let center = Int(((hit - Double(OnsetAnalyzer.windowSize / 2)) / Double(OnsetAnalyzer.hopSize)).rounded())
                let range = max(1, center - 4)...min(envelope.count - 2, center + 4)
                guard let peak = range.max(by: { envelope[$0] < envelope[$1] }) else { continue }
                errors.append((Double(OnsetAnalyzer.hitSample(ofFrame: peak, in: envelope, lead: OnsetAnalyzer.lead(of: source))) - hit) / rate)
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

    /// The median gap between consecutive `times`, nil with fewer than two.
    static func medianGap(_ times: [Double]) -> Double? {
        let gaps = zip(times, times.dropFirst()).map { $1 - $0 }.filter { $0 > 0 }
        return gaps.isEmpty ? nil : median(gaps)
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

    /// The metrical level `found` came out at against a `nominal` tempo:
    /// 1, 0.5 (half tempo) or 2 (double), whichever its tempo is within 15%
    /// of; 0 for none of them or no beats.
    static func metricalLevel(_ found: Placement, nominal: Double) -> Double {
        guard let bpm = found.beatsPerMinute, bpm > 0 else { return 0 }
        return [0.5, 1, 2].first { abs(bpm / nominal / $0 - 1) < 0.15 } ?? 0
    }

    /// `score` against `references` taken at metrical `level`: every other
    /// one at half tempo (whichever half scores better, so a chain on 2
    /// and 4 counts as much as one on 1 and 3), with the points between
    /// added at double.
    static func score(_ beats: [Double], atLevel level: Double, of references: [Double], tolerance: Double, seconds: Double) -> Score {
        switch level {
        case 0.5:
            let halves = [0, 1].map { offset in references.enumerated().filter { $0.offset % 2 == offset }.map(\.element) }
            return halves.map { score(beats, against: $0, tolerance: tolerance, seconds: seconds) }.max { $0.fMeasure < $1.fMeasure }!
        case 2:
            let between = zip(references, references.dropFirst()).map { ($0 + $1) / 2 }
            return score(beats, against: (references + between).sorted(), tolerance: tolerance, seconds: seconds)
        default:
            return score(beats, against: references, tolerance: tolerance, seconds: seconds)
        }
    }

    /// Continuity, after mir_eval's: a beat is correct when it lies within
    /// 17.5% of the local reference interval of a reference, and, after the
    /// first, its interval from the beat before is within 17.5% of that
    /// reference's interval from the one before, which the beat before
    /// was nearest. `longest` (CMLc) is the longest run of correct beats,
    /// `total` (CMLt) all of them, each over the larger of the two counts.
    /// Away from the first and last `margin` seconds, as `score`.
    static func continuity(_ beats: [Double], against references: [Double], seconds: Double, margin: Double = 2) -> (longest: Double, total: Double) {
        let inside = { (time: Double) in time > margin && time < seconds - margin }
        let references = references.filter(inside), beats = beats.filter(inside)
        guard references.count > 1, !beats.isEmpty else { return (0, 0) }
        func interval(at index: Int) -> Double {
            index + 1 < references.count ? references[index + 1] - references[index] : references[index] - references[index - 1]
        }
        let nearest = beats.map { beat in references.indices.min { abs(references[$0] - beat) < abs(references[$1] - beat) }! }
        var run = 0, longest = 0, total = 0
        for (i, beat) in beats.enumerated() {
            let j = nearest[i], tolerance = 0.175 * interval(at: j)
            var correct = abs(beat - references[j]) < tolerance
            if correct, i > 0 {
                correct = nearest[i - 1] == j - 1 && abs((beat - beats[i - 1]) - (references[j] - references[j - 1])) < tolerance
            }
            if correct {
                run += 1
                total += 1
                longest = max(longest, run)
            } else {
                run = 0
            }
        }
        let count = Double(max(beats.count, references.count))
        return (Double(longest) / count, Double(total) / count)
    }
}
