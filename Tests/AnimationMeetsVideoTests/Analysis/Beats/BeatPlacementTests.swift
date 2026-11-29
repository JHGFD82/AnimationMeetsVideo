import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Where detected beats land against hits whose start is known to the
/// sample (`BeatSignals`): clicks at every level, tempo and phase against
/// the hop, swells of slow attack, a drum kit, sub bass, and drums under a
/// pad and a voice. A cut lands on the frame at or before a beat
/// (`SnapTargets`), so a beat must never be late by more than a few
/// milliseconds; early by a few is harmless. `BeatPlacementReport` prints
/// the same measurements in full.
@Suite struct BeatPlacementTests {
    typealias S = BeatSignals
    private static let ms = 0.001

    // MARK: The leads

    /// The constants that move a curve's peak onto the hit are what the
    /// analyzer measures now, so a change to the window, hop or flux can't
    /// leave a stale one: median over 64 phases across a hop of the bursts
    /// the beat tests use (0.8 peak, about -2 dBFS).
    @Test func detectionLeadIsWhatTheAnalyzerMeasures() {
        let errors = S.refinedErrors(of: S.burst(), phases: stride(from: 0, to: OnsetAnalyzer.hopSize, by: 4))
        let measured = Double(OnsetAnalyzer.detectionLead) - S.median(errors) * S.rate
        #expect(abs(measured - Double(OnsetAnalyzer.detectionLead)) <= 22,
                "detectionLead is \(OnsetAnalyzer.detectionLead) samples; the analyzer now measures \(Int(measured.rounded()))")
        // Every phase, not just the median: the parabola takes out the hop.
        #expect(errors.allSatisfy { abs($0) < 2.5 * Self.ms }, "from \(errors.min()! / Self.ms) to \(errors.max()! / Self.ms) ms")
    }

    @Test func beatMatchLeadIsWhatItsCurveMeasures() {
        let leads = S.beatMatchLeads(of: S.burst(), phases: stride(from: 0, to: OnsetAnalyzer.hopSize, by: 4))
        let measured = S.median(leads)
        #expect(abs(measured - BeatFitting.onsetLead) <= Self.ms,
                "onsetLead is \(BeatFitting.onsetLead * 1000) ms; the beat match curve now measures \(measured * 1000) ms")
    }

    /// Log compression makes the curve peak a little later for a quiet hit
    /// than a loud one (its rise is a difference of levels, not a ratio),
    /// so the lead measured on loud clicks leaves quiet ones up to about
    /// 5 ms late. Bounded here so a change that widens it is seen.
    @Test(arguments: [-40.0, -20, -6, 0])
    func quieterHitsLandAtMostAFewMillisecondsLate(decibels: Double) {
        let level = Float(pow(10, decibels / 20))
        for sound in [S.impulse(level: level), S.burst(level: level)] {
            let errors = S.refinedErrors(of: sound, phases: stride(from: 0, to: OnsetAnalyzer.hopSize, by: 16))
            let median = S.median(errors)
            #expect(median > -1 * Self.ms && median < 5 * Self.ms, "median \(median / Self.ms) ms at \(decibels) dBFS")
            #expect(errors.allSatisfy { $0 > -3 * Self.ms && $0 < 6.5 * Self.ms },
                    "from \(errors.min()! / Self.ms) to \(errors.max()! / Self.ms) ms at \(decibels) dBFS")
        }
    }

    // MARK: Through the tracker

    @Test(arguments: [60.0, 80, 100, 120, 140, 160, 180])
    func clicksAtEveryTempoLandOnTheirHits(bpm: Double) throws {
        let seconds = 16.0
        var errors: [Double] = []
        for phase in [0, 101, 202] {
            let times = S.beatTimes(seconds: seconds, first: 0.3 + Double(phase) / S.rate) { _ in bpm }
            var track = [Float](repeating: 0, count: S.samples(seconds))
            for time in times { S.add(S.burst(), at: time, into: &track) }
            let score = S.score(try S.detect(track).beats, against: times, tolerance: 0.07, seconds: seconds)
            // 180 is taken at half tempo, so half the clicks have a beat.
            #expect(score.recall >= (bpm > 170 ? 0.45 : 0.95))
            #expect(score.precision >= 0.95)
            errors += score.errors
        }
        let score = S.Score(precision: 1, recall: 1, errors: errors)
        #expect(abs(score.median) <= 2 * Self.ms, "\(score)")
        #expect(score.percentile(0.05) >= -4 * Self.ms && score.percentile(0.95) <= 4 * Self.ms, "\(score)")
    }

    /// A slow attack never pulls the beat late: it lands no earlier than
    /// 5 ms before the sound starts and no later than its energy reaching
    /// half its peak, give or take a tenth of the rise. A linear rise is
    /// found near its start, since log compression weighs its first,
    /// relatively fastest growth most; an exponential one at about half
    /// energy.
    @Test(arguments: [0.001, 0.005, 0.02, 0.05, 0.2])
    func slowAttacksNeverPullTheBeatLate(rise: Double) throws {
        let seconds = 12.0
        let times = S.beatTimes(seconds: seconds, first: 0.31) { _ in 100 }
        for body in [S.Body.noise, .tone(220)] {
            for shape in [S.Rise.linear, .exponential] {
                var track = [Float](repeating: 0, count: S.samples(seconds))
                let sound = S.swell(rise: rise, shape: shape, body: body)
                for time in times { S.add(sound, at: time, into: &track) }
                let score = S.score(try S.detect(track).beats, against: times, tolerance: 0.25, seconds: seconds)
                let half = S.halfEnergyPoint(rise: rise, shape: shape)
                // One beat in 14 may fall at the trimmed end.
                #expect(score.recall >= 0.9 && score.precision >= 0.95, "\(body) \(shape) \(rise): \(score)")
                #expect(score.percentile(0.05) >= -5 * Self.ms, "\(body) \(shape) \(rise): \(score)")
                #expect(score.percentile(0.95) <= half + max(5 * Self.ms, 0.1 * rise), "\(body) \(shape) \(rise), half energy at \(half): \(score)")
            }
        }
    }

    // MARK: Drums, bass and mixes

    enum Loop: String, CaseIterable {
        case fourOnTheFloor90, fourOnTheFloor120, syncopated120, swung, drifting, droppingOut

        func drums(seconds: Double) -> S.Drums {
            let steady = S.beatTimes(seconds: seconds, first: 0.4) { _ in 120 }
            switch self {
            case .fourOnTheFloor90: return S.drums(.fourOnTheFloor, grid: S.beatTimes(seconds: seconds, first: 0.4) { _ in 90 }, seconds: seconds)
            case .fourOnTheFloor120: return S.drums(.fourOnTheFloor, grid: steady, seconds: seconds)
            case .syncopated120: return S.drums(.syncopated, grid: steady, seconds: seconds)
            case .swung: return S.drums(.syncopated, grid: steady, seconds: seconds, swing: 1)
            case .drifting:
                let grid = S.beatTimes(seconds: seconds, first: 0.4) { 120 * (1 + 0.03 * sin(2 * .pi * $0 / seconds)) }
                return S.drums(.fourOnTheFloor, grid: grid, seconds: seconds)
            case .droppingOut:
                // Scored against every beat: the tracker carries the beat
                // through the two silent bars.
                var drums = S.drums(.fourOnTheFloor, grid: steady, seconds: seconds, silentBars: [4, 5])
                drums.beats = steady
                return drums
            }
        }
    }

    @Test(arguments: Loop.allCases)
    func drumLoopsAreFoundOnTheirBeats(loop: Loop) throws {
        let seconds = 20.0
        let drums = loop.drums(seconds: seconds)
        let found = try S.detect(drums.samples)
        let score = S.score(found.beats, against: drums.beats, tolerance: 0.02, seconds: seconds)
        #expect(score.fMeasure >= 0.95, "\(score)")
        // The kick's 5 ms attack puts it a few milliseconds in.
        #expect(score.median > -2 * Self.ms && score.median < 6 * Self.ms, "\(score)")
        let nominal = loop == .fourOnTheFloor90 ? 90.0 : 120
        #expect(abs((found.beatsPerMinute ?? 0) / nominal - 1) < 0.04, "\(found.beatsPerMinute ?? 0) BPM")
    }

    /// A kick, snare and offbeat hats 6 dB louder than the kick: the
    /// hats' broadband flux outweighs the kick's few low bins, so the
    /// beats land on the offbeats. Weighting the flux by band would fix it
    /// but changes the curve the confidence thresholds were set on (see
    /// docs/beat-detection.md).
    @Test func loudOffbeatHatsDontTakeTheBeat() throws {
        let seconds = 20.0
        let drums = S.drums(.loudOffbeatHats, grid: S.beatTimes(seconds: seconds, first: 0.4) { _ in 120 }, seconds: seconds)
        let score = S.score(try S.detect(drums.samples).beats, against: drums.beats, tolerance: 0.02, seconds: seconds)
        withKnownIssue("Offbeat hats louder than the kick take the beat") {
            #expect(score.fMeasure >= 0.95, "\(score)")
        }
    }

    @Test func bassNotesAndBoomsLandOnTheirHits() throws {
        let seconds = 16.0
        let grid = S.beatTimes(seconds: seconds, first: 0.4) { _ in 120 }
        var sounds = [40.0, 80].flatMap { frequency in [0.01, 0.03].map { S.sine(frequency, attack: $0, length: 0.3, level: 0.8) } }
        sounds.append(S.eightOhEight())
        for sound in sounds {
            var track = [Float](repeating: 0, count: S.samples(seconds))
            for time in grid { S.add(sound, at: time, into: &track) }
            let score = S.score(try S.detect(track).beats, against: grid, tolerance: 0.02, seconds: seconds)
            #expect(score.fMeasure >= 0.95, "\(score)")
            #expect(score.percentile(0.05) >= -5 * Self.ms && score.percentile(0.95) <= 15 * Self.ms, "\(score)")
        }
    }

    @Test func aSustainedSubUnderTheDrumsDoesntMoveTheBeats() throws {
        let seconds = 16.0
        let grid = S.beatTimes(seconds: seconds, first: 0.4) { _ in 120 }
        let kit = S.drums(.fourOnTheFloor, grid: grid, seconds: seconds)
        let sub = S.pad(chords: S.progression(grid: grid).map { ($0.time, [$0.frequencies[0] / 4]) }, seconds: seconds, attack: 0.02)
        let withSub = S.mix([kit.samples, S.normalized(sub, rmsDecibels: 20 * log10(S.rms(kit.samples)))], gains: [0, -6])
        let alone = S.score(try S.detect(kit.samples).beats, against: grid, tolerance: 0.02, seconds: seconds)
        let under = S.score(try S.detect(withSub).beats, against: grid, tolerance: 0.02, seconds: seconds)
        #expect(under.fMeasure >= 0.95, "\(under)")
        #expect(abs(under.median - alone.median) <= 5 * Self.ms, "alone \(alone), with sub \(under)")
    }

    struct Band {
        var grid: [Double]
        var drums: [Float]
        var padOnBeat: [Float]
        var padOffBeat: [Float]
        var voice: [Float]

        init(seconds: Double) {
            grid = S.beatTimes(seconds: seconds, first: 0.4) { _ in 120 }
            drums = S.normalized(S.drums(.fourOnTheFloor, grid: grid, seconds: seconds).samples, rmsDecibels: -20)
            padOnBeat = S.normalized(S.pad(chords: S.progression(grid: grid), seconds: seconds), rmsDecibels: -20)
            padOffBeat = S.normalized(S.pad(chords: S.progression(grid: grid, offset: 1.5), seconds: seconds), rmsDecibels: -20)
            let grid = grid
            let notes = stride(from: 0, to: grid.count, by: 2).map { (grid[$0] + 0.27, [220.0, 246.9, 261.6, 293.7, 329.6][($0 / 2) % 5]) }
            voice = S.normalized(S.vocal(notes: notes, seconds: seconds), rmsDecibels: -20)
        }
    }

    @Test func padsAndVoicesAloneHaveNoBeats() throws {
        let band = Band(seconds: 16)
        for sound in [band.padOnBeat, band.padOffBeat, band.voice] {
            #expect(try S.detect(sound).beats.isEmpty)
        }
    }

    /// Down to 12 dB under a pad that changes chord on the beat or between
    /// beats, and under a voice too, mastered or not, the drums set the
    /// beats: none on a chord change, each within 10 ms of its hit.
    @Test(arguments: [0.0, -12])
    func drumsUnderAPadAndVoiceStillSetTheBeats(decibels: Double) throws {
        let seconds = 20.0
        let band = Band(seconds: seconds)
        let mixes = [
            S.mix([band.drums, band.padOnBeat], gains: [decibels, 0]),
            S.mix([band.drums, band.padOffBeat], gains: [decibels, 0]),
            S.mix([band.drums, band.padOnBeat, band.voice], gains: [decibels, 0, -3]),
            S.limited(S.mix([band.drums, band.padOnBeat, band.voice], gains: [decibels, 0, -3])),
        ]
        for mix in mixes {
            let score = S.score(try S.detect(mix).beats, against: band.grid, tolerance: 0.02, seconds: seconds)
            #expect(score.precision >= 0.95 && score.recall >= 0.95, "\(score)")
            #expect(abs(score.median) <= 10 * Self.ms && score.worst <= 15 * Self.ms, "\(score)")
        }
    }

    // MARK: Compressed files

    /// AAC starts with priming samples the decoder must drop (2112 at
    /// 44.1 kHz, 48 ms); read through `BeatDetector.detect` as the app reads
    /// a song, an AAC file's beats are the PCM file's.
    @Test func anAACSongHasTheSameBeatsAsItsPCM() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-beat-aac-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let seconds = 12.0
        let times = S.beatTimes(seconds: seconds, first: 0.3137) { _ in 120 }
        var placed: [[Double]] = []
        for aac in [false, true] {
            let url = directory.appending(path: aac ? "bursts.m4a" : "bursts.wav")
            try S.writeBursts(at: times, seconds: seconds, aac: aac, to: url)
            let track = try await BeatDetector.detect(url: url)
            let beats = track.times.map { Double($0) / Double(track.timescale) }
            let score = S.score(beats, against: times, tolerance: 0.07, seconds: seconds)
            #expect(score.fMeasure >= 0.95 && abs(score.median) <= 3 * Self.ms, "\(aac ? "AAC" : "PCM"): \(score)")
            placed.append(beats)
        }
        #expect(placed[0].count == placed[1].count)
        for (pcm, aac) in zip(placed[0], placed[1]) {
            #expect(abs(pcm - aac) <= Self.ms, "PCM \(pcm), AAC \(aac)")
        }
    }
}
