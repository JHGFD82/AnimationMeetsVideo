import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The edges of placing beats by the transient curve: the lead by kind of
/// hit, rumble, kits with no kick or one hit a bar, slow kits, bass on
/// every beat, and whether the width of the curve's peaks tells hits from
/// vibrato. Printed with `BEAT_REPORT=1`; asserts nothing.
extension BeatPlacementReport {

    /// The median width, in milliseconds, of `curve`'s peaks at `frames`
    /// at half their height, interpolated between frames.
    func peakWidth(_ curve: [Float], at frames: [Int]) -> Double {
        let widths = frames.compactMap { frame -> Double? in
            guard frame > 0, frame < curve.count - 1 else { return nil }
            let low = max(0, frame - 2), high = min(curve.count - 1, frame + 2)
            guard let top = (low...high).max(by: { curve[$0] < curve[$1] }), curve[top] > 0 else { return nil }
            let half = curve[top] / 2
            func crossing(_ step: Int) -> Double {
                var i = top
                while i + step >= 0, i + step < curve.count, curve[i + step] > half { i += step }
                guard i + step >= 0, i + step < curve.count else { return Double(i) }
                let inside = curve[i], outside = curve[i + step]
                return Double(i) + Double(step) * Double((inside - half) / max(inside - outside, 1e-9))
            }
            return (crossing(1) - crossing(-1)) / OnsetAnalyzer.framesPerSecond * 1000
        }
        return S.median(widths)
    }

    /// Hits of `sound` at random times: gaps drawn uniformly from 0.3 to
    /// 1.5 s, or exponentially (Poisson) with a mean of 0.6 s and at least
    /// 80 ms.
    static func randomHits(_ sound: [Float], seconds: Double, poisson: Bool, seed: UInt64) -> [Float] {
        var generator = SeededGenerator(state: seed)
        var out = [Float](repeating: 0, count: S.samples(seconds))
        var at = 0.3
        while at < seconds {
            S.add(sound, at: at, into: &out)
            at += poisson ? max(0.08, -0.6 * log(Double.random(in: 1e-9..<1, using: &generator))) : Double.random(in: 0.3...1.5, using: &generator)
        }
        return out
    }

    /// How much of what is heard falls on the beats: the share of the
    /// height of `curve`'s peaks, standing above the surrounding second
    /// (`BeatTracker.prepared`), from the first beat to the last, within
    /// 20 ms of a beat or of the point halfway to the next. Proposed as a
    /// confidence for the beat match panel and not used: correct kits at
    /// half tempo or swung score 0.62 to 0.76, and a chain laid over random
    /// hits that passes the pulse check is fitted to those hits, so they
    /// score 0.63 to 0.75.
    static func gridAgreement(of frames: [Int], on curve: [Float]) -> Double? {
        guard frames.count >= 2, let first = frames.first, let last = frames.last, last > first,
              let onsets = BeatTracker.prepared(curve, framesPerSecond: OnsetAnalyzer.framesPerSecond)
        else { return nil }
        let reach = 0.02 * OnsetAnalyzer.framesPerSecond
        var points: [Double] = []
        for (beat, next) in zip(frames, frames.dropFirst()) { points += [Double(beat), Double(beat + next) / 2] }
        points.append(Double(last))
        var on = 0.0, all = 0.0, point = 0
        for frame in max(1, first - 2)..<min(onsets.count - 1, last + 3) {
            let value = onsets[frame]
            guard value > 0, value >= onsets[frame - 1], value >= onsets[frame + 1] else { continue }
            while point + 1 < points.count, points[point + 1] <= Double(frame) { point += 1 }
            let after = point + 1 < points.count ? abs(points[point + 1] - Double(frame)) : .infinity
            all += Double(value)
            if min(abs(Double(frame) - points[point]), after) <= reach { on += Double(value) }
        }
        return all > 0 ? on / all : nil
    }

    /// The detector's beats on `samples` and their grid agreement, or why there are none.
    func agreement(_ samples: [Float]) throws -> String {
        let analyzer = OnsetAnalyzer()
        samples.withUnsafeBufferPointer { analyzer.append($0) }
        guard let found = try BeatTracker.track(
            flux: analyzer.envelope, transients: analyzer.transients, body: analyzer.body, framesPerSecond: OnsetAnalyzer.framesPerSecond
        ) else { return "no pulse" }
        let grid = Self.gridAgreement(of: found.frames, on: analyzer.transients)
        return String(format: "grid %.2f  (%.0f BPM, %d beats)", grid ?? -1, found.beatsPerMinute, found.frames.count)
    }

    @Test func gridAgreementPopulations() throws {
        print("\n== Grid agreement: kits ==")
        for seconds in [10.0, 60.0] {
            for bpm in [70.0, 120, 150] {
                let grid = S.beatTimes(seconds: seconds, first: 0.4) { _ in bpm }
                for pattern in [S.Pattern.fourOnTheFloor, .syncopated, .loudOffbeatHats, .backbeat, .snareOnly, .oneDrop] {
                    line("\(pattern) \(Int(bpm)), \(Int(seconds)) s", try agreement(S.drums(pattern, grid: grid, seconds: seconds).samples))
                }
                line("dropouts \(Int(bpm)), \(Int(seconds)) s", try agreement(S.drums(.fourOnTheFloor, grid: grid, seconds: seconds, silentBars: [2, 3, 9]).samples))
                line("swung \(Int(bpm)), \(Int(seconds)) s", try agreement(S.drums(.syncopated, grid: grid, seconds: seconds, swing: 1).samples))
                let kit = S.normalized(S.drums(.fourOnTheFloor, grid: grid, seconds: seconds).samples, rmsDecibels: -20)
                let pad = S.normalized(S.pad(chords: S.progression(grid: grid), seconds: seconds), rmsDecibels: -20)
                let voice = S.normalized(S.vocal(notes: grid.enumerated().filter { $0.offset % 2 == 0 }.map { ($0.element + 0.27, 246.9) },
                                                 seconds: seconds, wander: 0.15), rmsDecibels: -20)
                for ratio in [-12.0, -20] {
                    line("kit \(Int(ratio)) dB under pad+vocal, limited, \(Int(bpm)), \(Int(seconds)) s",
                         try agreement(S.limited(S.mix([kit, pad, voice], gains: [ratio, 0, -3]))))
                }
            }
        }
        print("\n== Grid agreement: decoys ==")
        for seconds in [10.0, 60.0] {
            for seed in [1, 2, 3] as [UInt64] {
                for poisson in [false, true] {
                    let timing = poisson ? "Poisson" : "uniform"
                    line("random kicks, \(timing), \(Int(seconds)) s, seed \(seed)", try agreement(Self.randomHits(S.kick(), seconds: seconds, poisson: poisson, seed: seed)))
                    line("random snares, \(timing), \(Int(seconds)) s, seed \(seed)", try agreement(Self.randomHits(S.snare(), seconds: seconds, poisson: poisson, seed: seed)))
                }
                line("rumble, \(Int(seconds)) s, seed \(seed)", try agreement(S.rumble(seconds: seconds, seed: 40 + seed)))
            }
            for vibrato in [4.0, 6] {
                line("held note, \(Int(vibrato)) Hz sine vibrato, \(Int(seconds)) s",
                     try agreement(S.normalized(S.vocal(notes: [(0.3, 246.9)], seconds: seconds, vibrato: vibrato), rmsDecibels: -20)))
            }
        }
    }

    @Test func transientEdges() throws {
        print("\n== Lead by kind of hit: refined peak minus hit start, each curve's lead applied ==")
        for (name, sound) in [("burst", S.burst(level: 1)), ("kick", S.kick()), ("808", S.eightOhEight()), ("snare", S.snare()), ("hat", S.hat(level: 0.9))] {
            for source in [BeatTracker.Source.flux, .transients] {
                let errors = S.refinedErrors(of: sound, phases: stride(from: 0, to: OnsetAnalyzer.hopSize, by: 8), source: source)
                line("\(name), \(source)", summary(errors))
            }
        }

        let seconds = 20.0
        func row(_ label: String, _ samples: [Float], _ references: [Double], nominal: Double) throws {
            let found = try S.detect(samples)
            let level = S.metricalLevel(found, nominal: nominal)
            let score = S.score(found.beats, atLevel: level == 0 ? 1 : level, of: references, tolerance: 0.02, seconds: seconds)
            line(label, String(format: "%@ level %.1f  F %.2f  median %+.1f ms  %.1f BPM  %d beats",
                               found.source.map { "\($0)" } ?? "none", level, score.fMeasure, score.median * 1000,
                               found.beatsPerMinute ?? 0, found.beats.count))
        }

        print("\n== Rumble ==")
        let grid = S.beatTimes(seconds: seconds, first: 0.4) { _ in 120 }
        let kit = S.drums(.fourOnTheFloor, grid: grid, seconds: seconds)
        let rumble = S.rumble(seconds: seconds)
        try row("rumble alone", rumble, grid, nominal: 120)
        try row("kit", kit.samples, grid, nominal: 120)
        try row("kit + rumble at kit RMS -6 dB", S.mix([kit.samples, S.normalized(rumble, rmsDecibels: 20 * log10(S.rms(kit.samples)))], gains: [0, -6]), grid, nominal: 120)
        let sub = S.pad(chords: S.progression(grid: grid).map { ($0.time, [$0.frequencies[0] / 4]) }, seconds: seconds, attack: 0.02)
        try row("kit + sustained sub at -6 dB", S.mix([kit.samples, S.normalized(sub, rmsDecibels: 20 * log10(S.rms(kit.samples)))], gains: [0, -6]), grid, nominal: 120)

        print("\n== Kits with no kick, or one hit a bar ==")
        for bpm in [90.0, 120, 150] {
            let grid = S.beatTimes(seconds: seconds, first: 0.4) { _ in bpm }
            for pattern in [S.Pattern.snareOnly, .oneDrop] {
                let drums = S.drums(pattern, grid: grid, seconds: seconds)
                try row("\(pattern) \(Int(bpm))", drums.samples, drums.beats, nominal: bpm)
            }
        }

        print("\n== Halving: slow kits, missing snares, bass on every eighth ==")
        for bpm in [50.0, 55, 60] {
            let grid = S.beatTimes(seconds: seconds, first: 0.4) { _ in bpm }
            for pattern in [S.Pattern.fourOnTheFloor, .syncopated, .loudOffbeatHats] {
                let drums = S.drums(pattern, grid: grid, seconds: seconds)
                try row("\(pattern) \(Int(bpm))", drums.samples, drums.beats, nominal: bpm)
            }
        }
        for bpm in [120.0, 150, 180] {
            let grid = S.beatTimes(seconds: seconds, first: 0.4) { _ in bpm }
            for missing in [0.25, 0.4] {
                let drums = S.drums(.backbeat, grid: grid, seconds: seconds, missingSnares: missing)
                try row("backbeat \(Int(bpm)), \(Int(missing * 100))% snares missing", drums.samples, drums.beats, nominal: bpm)
            }
        }
        let slow = S.beatTimes(seconds: seconds, first: 0.4) { _ in 60 }
        let sparse = S.drums(.loudOffbeatHats, grid: slow, seconds: seconds)
        var bass = [Float](repeating: 0, count: S.samples(seconds))
        for time in slow {
            for eighth in [time, time + 0.5] { S.add(S.sine(55, attack: 0.01, length: 0.35, level: 0.6), at: eighth, into: &bass) }
        }
        try row("60 BPM kit + bass on every eighth", S.mix([sparse.samples, bass], gains: [0, 0]), slow, nominal: 60)

        print("\n== Width of the transient curve's peaks at the beats, ms ==")
        let notes = [(0.3, 246.9)]
        let cases: [(String, [Float])] = [
            ("kit", kit.samples),
            ("kit+pad+vocal, drums -20 dB, limited", S.limited(S.mix([
                S.normalized(kit.samples, rmsDecibels: -20),
                S.normalized(S.pad(chords: S.progression(grid: grid), seconds: seconds), rmsDecibels: -20),
                S.normalized(S.vocal(notes: grid.enumerated().filter { $0.offset % 2 == 0 }.map { ($0.element + 0.27, 246.9) }, seconds: seconds), rmsDecibels: -20),
            ], gains: [-20, 0, -3]))),
        ] + [4.0, 6, 8].map { ("held note, \(Int($0)) Hz sine vibrato", S.normalized(S.vocal(notes: notes, seconds: seconds, vibrato: $0), rmsDecibels: -20)) }
        for (name, samples) in cases {
            let both = curves(samples)
            for curve in Curve.allCases {
                guard let found = try BeatTracker.candidate(envelope: both[curve]!, framesPerSecond: OnsetAnalyzer.framesPerSecond) else { continue }
                line("\(name), \(curve)", String(format: "%.1f ms", peakWidth(both[curve]!, at: found.frames)))
            }
        }
    }
}
