import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Detection's flux against `OnsetAnalyzer.transients`, signal by signal:
/// whether the pulse check passes (✓), the periodicity it saw, F at 20 ms,
/// the median offset and the tempo. Printed with `BEAT_REPORT=1`, like
/// `BeatPlacementReport`; asserts nothing.
extension BeatPlacementReport {
    enum Curve: CaseIterable { case flux, transients }

    /// Both curves of `samples`, as `OnsetAnalyzer` makes them.
    func curves(_ samples: [Float]) -> [Curve: [Float]] {
        let analyzer = OnsetAnalyzer()
        samples.withUnsafeBufferPointer { analyzer.append($0) }
        return [.flux: analyzer.envelope, .transients: analyzer.transients]
    }

    /// The refined error of each burst against `curve`, as `BeatSignals.refinedErrors`.
    func leadErrors(_ sound: [Float], curve: Curve) -> [Double] {
        var errors: [Double] = []
        for phase in stride(from: 0, to: OnsetAnalyzer.hopSize, by: 8) {
            let times = (0..<6).map { 0.3 + Double($0) * 0.5 + Double(phase) / S.rate }
            var track = [Float](repeating: 0, count: S.samples(3.6))
            for time in times { S.add(sound, at: time, into: &track) }
            let envelope = curves(track)[curve]!
            for time in times {
                let hit = time * S.rate
                let center = Int(((hit - Double(OnsetAnalyzer.windowSize / 2)) / Double(OnsetAnalyzer.hopSize)).rounded())
                let range = max(1, center - 4)...min(envelope.count - 2, center + 4)
                guard let peak = range.max(by: { envelope[$0] < envelope[$1] }) else { continue }
                errors.append((Double(OnsetAnalyzer.hitSample(ofFrame: peak, in: envelope)) - hit) / S.rate)
            }
        }
        return errors
    }

    @Test func transientLead() {
        print("\n== Leads: refined peak minus burst, detectionLead (\(OnsetAnalyzer.detectionLead)) applied ==")
        for curve in Curve.allCases {
            for decibels in [-40.0, -20, -6, 0] {
                let errors = leadErrors(S.burst(level: Float(pow(10, decibels / 20))), curve: curve)
                let lead = Double(OnsetAnalyzer.detectionLead) - S.median(errors) * S.rate
                line("\(curve) \(Int(decibels)) dBFS", summary(errors) + String(format: "  → lead %.0f samples", lead))
            }
        }
    }

    /// How spiky a curve is: per 4-second stretch, its 98th percentile over
    /// its median, the median of those. Hits stand far above the curve
    /// between them; a voice's vibrato rises and falls smoothly.
    func peakiness(_ curve: [Float]) -> Double {
        let stretch = Int(4 * OnsetAnalyzer.framesPerSecond)
        var ratios: [Double] = []
        var start = 0
        while start + stretch <= curve.count {
            let sorted = curve[start..<start + stretch].sorted()
            let median = Double(sorted[sorted.count / 2]), high = Double(sorted[Int(Double(sorted.count - 1) * 0.98)])
            if high > 0 { ratios.append(high / max(median, high * 1e-3)) }
            start += stretch
        }
        return S.median(ratios)
    }

    /// Beats `curve` gives `samples`, ungated, moved by `shift` seconds
    /// when it is the transient curve (its lead less detection's).
    func compare(_ label: String, _ samples: [Float], references: [Double], seconds: Double, nominal: Double, shift: Double) throws {
        var cells: [String] = []
        let both = curves(samples)
        for curve in Curve.allCases {
            let envelope = both[curve]!
            guard let found = try BeatTracker.candidate(envelope: envelope, framesPerSecond: OnsetAnalyzer.framesPerSecond) else {
                cells.append("nothing".padding(toLength: 42, withPad: " ", startingAt: 0))
                continue
            }
            let beats = OnsetAnalyzer.hitSamples(ofFrames: found.frames, in: envelope).map {
                Double($0) / S.rate + (curve == .transients ? shift : 0)
            }
            let score = S.score(beats, against: references, tolerance: 0.02, seconds: seconds)
            let ratio = found.beatsPerMinute / nominal
            let octave = ratio > 1.4 ? "×2" : ratio < 0.7 ? "½" : "  "
            let gate = found.confidence.isSteadyBeat ? "✓" : "✗"
            cells.append(String(format: "%@ p%.2f pk%4.1f F%.2f %+5.1fms %3.0f%@", gate, found.confidence.periodicity, peakiness(envelope),
                                score.fMeasure, score.median * 1000, found.beatsPerMinute, octave)
                .padding(toLength: 48, withPad: " ", startingAt: 0))
        }
        line(label, cells.joined(separator: "| "))
    }

    @Test func transientCurve() throws {
        let shift = -S.median(leadErrors(S.burst(level: 1), curve: .transients))
        print("\n== flux | transients (shifted \(String(format: "%+.1f", shift * 1000)) ms); ✓ passes the pulse check, p periodicity ==")
        let seconds = 20.0
        for bpm in [55.0, 60, 70, 90, 120, 150, 160, 180] {
            let grid = S.beatTimes(seconds: seconds, first: 0.4) { _ in bpm }
            for pattern in [S.Pattern.fourOnTheFloor, .syncopated, .loudOffbeatHats] {
                let drums = S.drums(pattern, grid: grid, seconds: seconds)
                try compare("\(pattern) \(Int(bpm))", drums.samples, references: drums.beats, seconds: seconds, nominal: bpm, shift: shift)
            }
        }
        let grid = S.beatTimes(seconds: seconds, first: 0.4) { _ in 120 }
        var clicks = [Float](repeating: 0, count: S.samples(seconds))
        for time in grid { S.add(S.burst(), at: time, into: &clicks) }
        try compare("bursts 120", clicks, references: grid, seconds: seconds, nominal: 120, shift: shift)
        for frequency in [40.0, 80] {
            var bass = [Float](repeating: 0, count: S.samples(seconds))
            for time in grid { S.add(S.sine(frequency, attack: 0.01, length: 0.3, level: 0.8), at: time, into: &bass) }
            try compare("\(Int(frequency)) Hz bursts", bass, references: grid, seconds: seconds, nominal: 120, shift: shift)
        }
        var boom = [Float](repeating: 0, count: S.samples(seconds))
        for time in grid { S.add(S.eightOhEight(), at: time, into: &boom) }
        try compare("808", boom, references: grid, seconds: seconds, nominal: 120, shift: shift)

        print("-- should have no beats --")
        let notes = stride(from: 0, to: grid.count, by: 2).map { (grid[$0] + 0.27, [220.0, 246.9, 261.6, 293.7, 329.6][($0 / 2) % 5]) }
        for vibrato in [4.0, 5, 6, 7] {
            let voice = S.normalized(S.vocal(notes: notes, seconds: seconds, vibrato: vibrato), rmsDecibels: -20)
            try compare("vocal, \(Int(vibrato)) Hz vibrato", voice, references: grid, seconds: seconds, nominal: 120, shift: shift)
        }
        // Notes at irregular times (0.7 to 2.3 s apart) and one held note:
        // vibrato with no rhythm under it.
        var free = SeededGenerator(state: 21)
        var freeNotes: [(time: Double, frequency: Double)] = []
        var at = 0.3
        while at < seconds {
            freeNotes.append((at, [220.0, 246.9, 261.6, 293.7, 329.6].randomElement(using: &free)!))
            at += Double.random(in: 0.7...2.3, using: &free)
        }
        for wander in [0.0, 0.15] {
            let kind = wander > 0 ? "sung" : "sine"
            for vibrato in [4.0, 5, 6, 7] {
                let voice = S.normalized(S.vocal(notes: freeNotes, seconds: seconds, vibrato: vibrato, wander: wander), rmsDecibels: -20)
                try compare("free vocal, \(Int(vibrato)) Hz \(kind) vibrato", voice, references: grid, seconds: seconds, nominal: 120, shift: shift)
                let held = S.normalized(S.vocal(notes: [(0.3, 246.9)], seconds: seconds, vibrato: vibrato, wander: wander), rmsDecibels: -20)
                try compare("held note, \(Int(vibrato)) Hz \(kind) vibrato", held, references: grid, seconds: seconds, nominal: 120, shift: shift)
            }
        }
        for vibrato in [4.0, 6] {
            let voice = S.normalized(S.vocal(notes: notes, seconds: seconds, vibrato: vibrato, wander: 0.15), rmsDecibels: -20)
            try compare("vocal on the beat, \(Int(vibrato)) Hz sung vibrato", voice, references: grid, seconds: seconds, nominal: 120, shift: shift)
        }
        let glides = S.normalized(S.vocal(notes: notes, seconds: seconds, glide: 0.4), rmsDecibels: -20)
        try compare("vocal, 400 ms glides", glides, references: grid, seconds: seconds, nominal: 120, shift: shift)
        let pad = S.normalized(S.pad(chords: S.progression(grid: grid), seconds: seconds), rmsDecibels: -20)
        let offPad = S.normalized(S.pad(chords: S.progression(grid: grid, offset: 1.5), seconds: seconds), rmsDecibels: -20)
        try compare("pad, changes on the beat", pad, references: grid, seconds: seconds, nominal: 120, shift: shift)
        try compare("pad, changes off the beat", offPad, references: grid, seconds: seconds, nominal: 120, shift: shift)
        var generator = SeededGenerator(state: 11)
        let noise = (0..<S.samples(seconds)).map { _ in Float.random(in: -0.3...0.3, using: &generator) }
        try compare("white noise", noise, references: grid, seconds: seconds, nominal: 120, shift: shift)

        print("-- mixes --")
        let kit = S.normalized(S.drums(.fourOnTheFloor, grid: grid, seconds: seconds).samples, rmsDecibels: -20)
        let voice = S.normalized(S.vocal(notes: notes, seconds: seconds), rmsDecibels: -20)
        for ratio in [0.0, -12, -20] {
            let mix = S.mix([kit, pad, voice], gains: [ratio, 0, -3])
            try compare("kit+pad+vocal, drums \(Int(ratio)) dB", mix, references: grid, seconds: seconds, nominal: 120, shift: shift)
            try compare("  …limited", S.limited(mix), references: grid, seconds: seconds, nominal: 120, shift: shift)
        }

        print("-- noise swells, 100 BPM: median vs start (95th-percentile limit: half energy + max(5 ms, rise/10)) --")
        let swellGrid = S.beatTimes(seconds: seconds, first: 0.31) { _ in 100 }
        for shape in [S.Rise.linear, .exponential] {
            for rise in [0.005, 0.02, 0.05, 0.1, 0.2] {
                var track = [Float](repeating: 0, count: S.samples(seconds))
                let sound = S.swell(rise: rise, shape: shape, body: .noise)
                for time in swellGrid { S.add(sound, at: time, into: &track) }
                let both = curves(track)
                var cells: [String] = []
                for curve in Curve.allCases {
                    guard let found = try BeatTracker.candidate(envelope: both[curve]!, framesPerSecond: OnsetAnalyzer.framesPerSecond) else {
                        cells.append("nothing")
                        continue
                    }
                    let beats = OnsetAnalyzer.hitSamples(ofFrames: found.frames, in: both[curve]!).map {
                        Double($0) / S.rate + (curve == .transients ? shift : 0)
                    }
                    let score = S.score(beats, against: swellGrid, tolerance: 0.25, seconds: seconds)
                    let limit = S.halfEnergyPoint(rise: rise, shape: shape) + max(0.005, 0.1 * rise)
                    let late = score.percentile(0.95) <= limit ? "" : " LATE"
                    cells.append(String(format: "%+6.1f ms (limit %+5.1f)%@", score.median * 1000, limit * 1000, late)
                        .padding(toLength: 30, withPad: " ", startingAt: 0))
                }
                line("noise \(shape) \(Int(rise * 1000)) ms", cells.joined(separator: "| "))
            }
        }
    }
}
