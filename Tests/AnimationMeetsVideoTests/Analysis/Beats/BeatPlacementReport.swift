import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Prints how beats are placed on each family of `BeatSignals`, for
/// tuning; asserts nothing. Run with `BEAT_REPORT=1 swift test --filter BeatPlacementReport`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["BEAT_REPORT"] != nil))
struct BeatPlacementReport {
    typealias S = BeatSignals

    func line(_ label: String, _ text: String) {
        print(label.padding(toLength: 44, withPad: " ", startingAt: 0) + text)
    }

    func summary(_ errors: [Double]) -> String {
        let score = S.Score(precision: 1, recall: 1, errors: errors)
        return String(format: "median %+.1f ms, 5–95%% %+.1f…%+.1f, worst %.1f, n %d",
                      score.median * 1000, score.percentile(0.05) * 1000, score.percentile(0.95) * 1000, score.worst * 1000, errors.count)
    }

    @Test func clicksByLevelAndPhase() {
        print("\n== Clicks, refined at their peak (no tracker), every hop phase ==")
        for (name, make) in [("impulse", { (level: Float) in S.impulse(level: level) }), ("burst", { S.burst(level: $0) })] {
            for decibels in [-40.0, -20, -6, 0] {
                let level = Float(pow(10, decibels / 20))
                let errors = S.refinedErrors(of: make(level), phases: stride(from: 0, to: OnsetAnalyzer.hopSize, by: 8))
                line("\(name) \(Int(decibels)) dBFS", summary(errors))
            }
        }
    }

    @Test func beatMatchCurveLead() {
        print("\n== Beat match curve (hop \(BeatMatchAudio.onsetHop), prepared): click minus refined peak ==")
        for decibels in [-40.0, -20, -6, 0] {
            let level = Float(pow(10, decibels / 20))
            let leads = S.beatMatchLeads(of: S.burst(level: level), phases: stride(from: 0, to: OnsetAnalyzer.hopSize, by: 8))
            line("burst \(Int(decibels)) dBFS (onsetLead \(BeatFitting.onsetLead * 1000) ms)", summary(leads))
        }
    }

    @Test func clicksThroughTheTracker() throws {
        print("\n== Bursts through the tracker, by tempo ==")
        for bpm in stride(from: 60.0, through: 180, by: 20) {
            var errors: [Double] = []
            var tempo: [Double] = []
            for phase in [0, 64, 128, 192] {
                let seconds = 20.0
                let times = S.beatTimes(seconds: seconds, first: 0.3 + Double(phase) / S.rate) { _ in bpm }
                var track = [Float](repeating: 0, count: S.samples(seconds))
                for time in times { S.add(S.burst(), at: time, into: &track) }
                let found = try S.detect(track)
                tempo.append(found.beatsPerMinute ?? 0)
                errors += S.score(found.beats, against: times, tolerance: 0.07, seconds: seconds).errors
            }
            line("\(Int(bpm)) BPM (found \(tempo.map { String(format: "%.0f", $0) }.joined(separator: "/")))", summary(errors))
        }
    }

    @Test func attackSweep() throws {
        print("\n== Swells, 120 BPM: error vs onset start | vs half-energy point ==")
        for body in [S.Body.noise, .tone(220)] {
            for shape in [S.Rise.linear, .exponential] {
                for rise in [0.001, 0.005, 0.01, 0.02, 0.05, 0.1, 0.2] {
                    let seconds = 20.0
                    let times = S.beatTimes(seconds: seconds, first: 0.31) { _ in 100 }
                    var track = [Float](repeating: 0, count: S.samples(seconds))
                    let sound = S.swell(rise: rise, shape: shape, body: body)
                    for time in times { S.add(sound, at: time, into: &track) }
                    let found = try S.detect(track)
                    let start = S.score(found.beats, against: times, tolerance: 0.25, seconds: seconds)
                    let half = S.halfEnergyPoint(rise: rise, shape: shape)
                    let energy = S.score(found.beats, against: times.map { $0 + half }, tolerance: 0.25, seconds: seconds)
                    let bodyName = if case .tone = body { "tone" } else { "noise" }
                    line("\(bodyName) \(shape) rise \(Int(rise * 1000)) ms",
                         String(format: "start %+.1f | half-energy (%3.0f ms in) %+.1f ms, spread %.1f, bpm %.0f",
                                start.median * 1000, half * 1000, energy.median * 1000,
                                (start.percentile(0.95) - start.percentile(0.05)) * 1000, found.beatsPerMinute ?? 0))
                }
            }
        }
    }

    func drumLine(_ label: String, drums: S.Drums, samples: [Float]? = nil, seconds: Double, nominal: Double) throws {
        let found = try S.detect(samples ?? drums.samples)
        let tight = S.score(found.beats, against: drums.beats, tolerance: 0.02, seconds: seconds)
        let loose = S.score(found.beats, against: drums.beats, tolerance: 0.07, seconds: seconds)
        let bpm = found.beatsPerMinute ?? 0
        let ratio = bpm / nominal
        let octave = ratio > 1.4 ? " DOUBLE" : ratio < 0.7 && bpm > 0 ? " HALF" : bpm == 0 ? " NONE" : ""
        line(label, String(format: "F20 %.2f F70 %.2f  median %+.1f ms, 5–95%% %+.1f…%+.1f  bpm %.1f%@",
                           tight.fMeasure, loose.fMeasure, loose.median * 1000,
                           loose.percentile(0.05) * 1000, loose.percentile(0.95) * 1000, bpm, octave))
    }

    @Test func drumLoops() throws {
        print("\n== Drum kit ==")
        let seconds = 30.0
        for pattern in [S.Pattern.fourOnTheFloor, .syncopated, .loudOffbeatHats] {
            for bpm in [60.0, 90, 120, 150, 180] {
                let grid = S.beatTimes(seconds: seconds, first: 0.4) { _ in bpm }
                try drumLine("\(pattern) \(Int(bpm))", drums: S.drums(pattern, grid: grid, seconds: seconds), seconds: seconds, nominal: bpm)
            }
        }
        let grid = S.beatTimes(seconds: seconds, first: 0.4) { _ in 120 }
        let gappy = S.drums(.fourOnTheFloor, grid: grid, seconds: seconds, silentBars: [4, 5, 12, 13])
        try drumLine("dropouts (2 bars of 8), vs hits", drums: gappy, seconds: seconds, nominal: 120)
        try drumLine("dropouts (2 bars of 8), vs grid", drums: S.Drums(samples: gappy.samples, beats: grid, grid: grid), seconds: seconds, nominal: 120)
        try drumLine("swing 1.0", drums: S.drums(.syncopated, grid: grid, seconds: seconds, swing: 1), seconds: seconds, nominal: 120)
        let drift = S.beatTimes(seconds: seconds, first: 0.4) { 120 * (1 + 0.03 * sin(2 * .pi * $0 / seconds)) }
        try drumLine("drift ±3%", drums: S.drums(.fourOnTheFloor, grid: drift, seconds: seconds), seconds: seconds, nominal: 120)
    }

    @Test func bass() throws {
        print("\n== Bass ==")
        let seconds = 20.0
        let grid = S.beatTimes(seconds: seconds, first: 0.4) { _ in 120 }
        for frequency in [40.0, 60, 80] {
            for attack in [0.01, 0.03] {
                var track = [Float](repeating: 0, count: S.samples(seconds))
                let sound = S.sine(frequency, attack: attack, length: 0.3, level: 0.8)
                for time in grid { S.add(sound, at: time, into: &track) }
                let drums = S.Drums(samples: track, beats: grid, grid: grid)
                try drumLine("\(Int(frequency)) Hz, \(Int(attack * 1000)) ms attack", drums: drums, seconds: seconds, nominal: 120)
            }
        }
        var boom = [Float](repeating: 0, count: S.samples(seconds))
        for time in grid { S.add(S.eightOhEight(), at: time, into: &boom) }
        try drumLine("808, 800 ms decay", drums: S.Drums(samples: boom, beats: grid, grid: grid), seconds: seconds, nominal: 120)

        let kit = S.drums(.fourOnTheFloor, grid: grid, seconds: seconds)
        let sub = S.pad(chords: S.progression(grid: grid).map { ($0.time, [$0.frequencies[0] / 4]) }, seconds: seconds, attack: 0.02)
        let level = 20 * log10(S.rms(kit.samples))
        try drumLine("kit alone", drums: kit, seconds: seconds, nominal: 120)
        try drumLine("kit + sustained sub at -6 dB", drums: kit, samples: S.mix([kit.samples, S.normalized(sub, rmsDecibels: level)], gains: [0, -6]), seconds: seconds, nominal: 120)
    }

    @Test func mixes() throws {
        print("\n== Mixes: drums vs pad (+ vocal) by drum-to-pad RMS ==")
        let seconds = 30.0
        let grid = S.beatTimes(seconds: seconds, first: 0.4) { _ in 120 }
        let kit = S.drums(.fourOnTheFloor, grid: grid, seconds: seconds)
        let onBeat = S.normalized(S.pad(chords: S.progression(grid: grid), seconds: seconds), rmsDecibels: -20)
        let offBeat = S.normalized(S.pad(chords: S.progression(grid: grid, offset: 1.5), seconds: seconds), rmsDecibels: -20)
        let notes = stride(from: 0, to: grid.count, by: 2).map { (grid[$0] + 0.27, [220.0, 246.9, 261.6, 293.7, 329.6][($0 / 2) % 5]) }
        let voice = S.normalized(S.vocal(notes: notes, seconds: seconds), rmsDecibels: -20)
        let drums = S.normalized(kit.samples, rmsDecibels: -20)

        for (name, pad) in [("pad changes on the beat", onBeat), ("pad changes off the beat", offBeat)] {
            let alone = try S.detect(pad)
            line("\(name), alone", "\(alone.beats.count) beats, bpm \(String(format: "%.1f", alone.beatsPerMinute ?? 0))")
            for ratio in [0.0, -6, -12, -20] {
                try drumLine("\(name), drums \(Int(ratio)) dB", drums: kit, samples: S.mix([drums, pad], gains: [ratio, 0]), seconds: seconds, nominal: 120)
            }
        }
        let alone = try S.detect(voice)
        line("vocal alone", "\(alone.beats.count) beats, bpm \(String(format: "%.1f", alone.beatsPerMinute ?? 0))")
        for ratio in [0.0, -6, -12, -20] {
            let full = S.mix([drums, onBeat, voice], gains: [ratio, 0, -3])
            try drumLine("kit+pad+vocal, drums \(Int(ratio)) dB", drums: kit, samples: full, seconds: seconds, nominal: 120)
            try drumLine("  …limited", drums: kit, samples: S.limited(full), seconds: seconds, nominal: 120)
        }
    }
}
