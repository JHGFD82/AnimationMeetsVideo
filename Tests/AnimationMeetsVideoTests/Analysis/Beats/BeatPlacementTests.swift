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
@Suite(.serialized) struct BeatPlacementTests {
    typealias S = BeatSignals
    private static let ms = 0.001

    // MARK: The leads

    /// The constants that move a curve's peak onto the hit are what the
    /// analyzer measures now, so a change to the window, hop or flux can't
    /// leave a stale one: the median over 64 phases across a hop of
    /// full-scale (0 dBFS) bursts, which is where each lead is defined.
    @Test(arguments: [BeatTracker.Source.flux, .transients])
    func eachCurvesLeadIsWhatTheAnalyzerMeasures(source: BeatTracker.Source) {
        let lead = OnsetAnalyzer.lead(of: source)
        let errors = S.refinedErrors(of: S.burst(level: 1), phases: stride(from: 0, to: OnsetAnalyzer.hopSize, by: 8), source: source)
        let measured = Double(lead) - S.median(errors) * S.rate
        #expect(abs(measured - Double(lead)) <= 25, "the \(source) lead is \(lead) samples; the analyzer now measures \(Int(measured.rounded()))")
        // Every phase, not just the median: the parabola takes out the hop.
        #expect(errors.allSatisfy { abs($0) < 2.5 * Self.ms }, "from \(errors.min()! / Self.ms) to \(errors.max()! / Self.ms) ms")
    }

    @Test func beatMatchLeadIsWhatItsCurveMeasures() {
        let leads = S.beatMatchLeads(of: S.burst(level: 1), phases: stride(from: 0, to: OnsetAnalyzer.hopSize, by: 8))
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
        for source in [BeatTracker.Source.flux, .transients] {
            for sound in [S.impulse(level: level), S.burst(level: level)] {
                let errors = S.refinedErrors(of: sound, phases: stride(from: 0, to: OnsetAnalyzer.hopSize, by: 16), source: source)
                let median = S.median(errors)
                #expect(median > -1.5 * Self.ms && median < 5 * Self.ms, "\(source): median \(median / Self.ms) ms at \(decibels) dBFS")
                #expect(errors.allSatisfy { $0 > -3.5 * Self.ms && $0 < 6.5 * Self.ms },
                        "\(source): from \(errors.min()! / Self.ms) to \(errors.max()! / Self.ms) ms at \(decibels) dBFS")
            }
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
        case fourOnTheFloor90, fourOnTheFloor120, syncopated120, backbeat120, backbeat150, swung, drifting, droppingOut

        func drums(seconds: Double) -> S.Drums {
            let steady = S.beatTimes(seconds: seconds, first: 0.4) { _ in 120 }
            switch self {
            case .fourOnTheFloor90: return S.drums(.fourOnTheFloor, grid: S.beatTimes(seconds: seconds, first: 0.4) { _ in 90 }, seconds: seconds)
            case .fourOnTheFloor120: return S.drums(.fourOnTheFloor, grid: steady, seconds: seconds)
            case .syncopated120: return S.drums(.syncopated, grid: steady, seconds: seconds)
            case .backbeat120: return S.drums(.backbeat, grid: steady, seconds: seconds)
            case .backbeat150: return S.drums(.backbeat, grid: S.beatTimes(seconds: seconds, first: 0.4) { _ in 150 }, seconds: seconds)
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

    /// Scored at the level the beats came out at: half tempo is allowed
    /// above 140 BPM (a cut every other beat), double never.
    @Test(arguments: Loop.allCases)
    func drumLoopsAreFoundOnTheirBeats(loop: Loop) throws {
        let seconds = 20.0
        let drums = loop.drums(seconds: seconds)
        let found = try S.detect(drums.samples)
        let nominal = loop == .fourOnTheFloor90 ? 90.0 : loop == .backbeat150 ? 150 : 120
        let level = S.metricalLevel(found, nominal: nominal)
        #expect(level == 1 || (nominal > 140 && level == 0.5), "\(found.beatsPerMinute ?? 0) BPM")
        #expect(abs((found.beatsPerMinute ?? 0) / (nominal * level) - 1) < 0.04, "\(found.beatsPerMinute ?? 0) BPM")
        let score = S.score(found.beats, atLevel: level, of: drums.beats, tolerance: 0.02, seconds: seconds)
        #expect(score.fMeasure >= 0.95, "\(score)")
        // The kick's 5 ms attack puts it a few milliseconds in.
        #expect(score.median > -2 * Self.ms && score.median < 6 * Self.ms, "\(score)")
        // The beats keep on unbroken, rather than being right in patches.
        let references = level == 0.5 ? drums.beats.enumerated().filter { $0.offset % 2 == 0 }.map(\.element) : drums.beats
        let continuity = [references, drums.beats.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)]
            .prefix(level == 0.5 ? 2 : 1)
            .map { S.continuity(found.beats, against: $0, seconds: seconds) }
            .max { $0.total < $1.total }!
        #expect(continuity.total >= 0.9, "CMLt \(continuity.total), CMLc \(continuity.longest)")
    }

    /// A kick, snare and offbeat hats 6 dB louder than the kick. On the
    /// flux, the hats' hundreds of high bins outweighed the kick's few low
    /// ones and every beat landed on an offbeat (F = 0); the transient
    /// curve gives each octave the same say, so the beats are the kick's.
    /// Above 140 BPM they may come at half tempo, every other beat, which
    /// is a fine rhythm to cut to, but never between the hits.
    @Test(arguments: [90.0, 120, 150, 180])
    func loudOffbeatHatsDontTakeTheBeat(bpm: Double) throws {
        let seconds = 20.0
        let drums = S.drums(.loudOffbeatHats, grid: S.beatTimes(seconds: seconds, first: 0.4) { _ in bpm }, seconds: seconds)
        let found = try S.detect(drums.samples)
        #expect(found.source == .transients)
        let level = S.metricalLevel(found, nominal: bpm)
        #expect(level == 1 || (bpm > 140 && level == 0.5), "\(found.beatsPerMinute ?? 0) BPM for \(bpm)")
        let score = S.score(found.beats, atLevel: level, of: drums.beats, tolerance: 0.02, seconds: seconds)
        #expect(score.fMeasure >= 0.95, "\(score)")
    }

    /// No kit below 90 BPM comes out at double tempo, which would put every
    /// other cut on an offbeat, down to 50 BPM, below the 60 the tracker
    /// looks for (`BeatTracker.undoubledTempos`).
    @Test(arguments: [50.0, 55, 60, 70, 80])
    func slowKitsAreNotDoubled(bpm: Double) throws {
        let seconds = 30.0
        for pattern in [S.Pattern.fourOnTheFloor, .syncopated, .loudOffbeatHats] {
            let drums = S.drums(pattern, grid: S.beatTimes(seconds: seconds, first: 0.4) { _ in bpm }, seconds: seconds)
            let found = try S.detect(drums.samples)
            #expect(S.metricalLevel(found, nominal: bpm) == 1, "\(pattern): \(found.beatsPerMinute ?? 0) BPM for \(bpm)")
            let score = S.score(found.beats, against: drums.beats, tolerance: 0.02, seconds: seconds)
            #expect(score.fMeasure >= 0.95, "\(pattern) \(bpm): \(score)")
        }
    }

    /// The halving rule's edges: a backbeat missing a quarter or more of
    /// its snares at random still has body on most of its 2s and 4s, so it
    /// isn't halved; and a slow kit with bass on every eighth has body on
    /// every beat of its double, so it stays doubled. That second is the
    /// rule's boundary, not something it should catch.
    @Test func halvingNeedsTheOtherBeatsEmpty() throws {
        let seconds = 20.0
        for bpm in [120.0, 150] {
            for missing in [0.25, 0.4] {
                let drums = S.drums(.backbeat, grid: S.beatTimes(seconds: seconds, first: 0.4) { _ in bpm }, seconds: seconds, missingSnares: missing)
                let found = try S.detect(drums.samples)
                #expect(S.metricalLevel(found, nominal: bpm) == 1, "\(bpm), \(missing) missing: \(found.beatsPerMinute ?? 0) BPM")
            }
        }
        let slow = S.beatTimes(seconds: seconds, first: 0.4) { _ in 60 }
        var bass = [Float](repeating: 0, count: S.samples(seconds))
        for time in slow {
            for eighth in [time, time + 0.5] { S.add(S.sine(55, attack: 0.01, length: 0.35, level: 0.6), at: eighth, into: &bass) }
        }
        let found = try S.detect(S.mix([S.drums(.loudOffbeatHats, grid: slow, seconds: seconds).samples, bass], gains: [0, 0]))
        #expect(S.metricalLevel(found, nominal: 60) == 2, "\(found.beatsPerMinute ?? 0) BPM")
    }

    /// When halving, the beats kept are the strong ones in `body`, whether
    /// the chain starts on one of them or between them.
    @Test(arguments: [0, 1])
    func halvingKeepsTheBeatsWithBody(strongPhase: Int) {
        let frames = (0..<40).map { 20 + $0 * 43 }  // 120 BPM at 86 frames a second
        var body = [Float](repeating: 0, count: 20 + 40 * 43)
        for (index, frame) in frames.enumerated() { body[frame] = index % 2 == strongPhase ? 1 : 0.05 }
        let kept = BeatTracker.undoubled(frames, body: body, framesPerSecond: OnsetAnalyzer.framesPerSecond)
        #expect(kept == frames.enumerated().filter { $0.offset % 2 == strongPhase }.map(\.element))
        // Too short a chain is left alone.
        #expect(BeatTracker.undoubled(Array(frames.prefix(20)), body: body, framesPerSecond: OnsetAnalyzer.framesPerSecond).count == 20)
    }

    /// A kit with no kick (snare on 2 and 4), and a one drop (kick and
    /// snare on 3 alone), with hats on eighths, keep their phase on the
    /// hits: at full tempo, or at half with the beats on the snare.
    @Test(arguments: [S.Pattern.snareOnly, .oneDrop])
    func kitsWithOneHitABarStayOnTheHits(pattern: S.Pattern) throws {
        let seconds = 20.0
        for bpm in pattern == .snareOnly ? [90.0, 120, 150] : [90.0, 120] {
            let drums = S.drums(pattern, grid: S.beatTimes(seconds: seconds, first: 0.4) { _ in bpm }, seconds: seconds)
            let found = try S.detect(drums.samples)
            let level = S.metricalLevel(found, nominal: bpm)
            #expect(level == 1 || level == 0.5, "\(pattern) \(bpm): \(found.beatsPerMinute ?? 0) BPM")
            let score = S.score(found.beats, atLevel: level, of: drums.beats, tolerance: 0.02, seconds: seconds)
            #expect(score.fMeasure >= 0.95, "\(pattern) \(bpm): \(score)")
        }
    }

    /// A one drop at 150, its hats at 300 a minute and its one hit a bar at
    /// 37.5, is found at about 100 BPM: the hats support every multiple of
    /// 200 ms, and 600 ms scores best, though it doesn't divide the 1.6 s
    /// bar (docs/beat-detection.md).
    @Test func aFastOneDropIsFoundAtNeitherTempo() throws {
        let seconds = 20.0
        let drums = S.drums(.oneDrop, grid: S.beatTimes(seconds: seconds, first: 0.4) { _ in 150 }, seconds: seconds)
        let found = try S.detect(drums.samples)
        withKnownIssue("A one drop at 150 BPM is found at about 100") {
            #expect(S.metricalLevel(found, nominal: 150) != 0, "\(found.beatsPerMinute ?? 0) BPM")
        }
        // What a bar-divisibility tie-breaker would act on, as
        // `BeatDiagnostics` logs it: 100 BPM best, and close behind it a
        // tempo whose period divides the 1.6 s bar, which 100's doesn't.
        let analyzer = OnsetAnalyzer()
        drums.samples.withUnsafeBufferPointer { analyzer.append($0) }
        let tempos = BeatTracker.tempoCandidates(of: analyzer.transients, framesPerSecond: OnsetAnalyzer.framesPerSecond)
        let best = try #require(tempos.candidates.first)
        #expect(abs(best.beatsPerMinute / 100 - 1) < 0.04, "\(tempos.candidates)")
        let bar = try #require(tempos.barSeconds)
        #expect(abs(bar - 1.6) < 0.05, "bar \(bar) s")
        #expect(!BeatCorpusTests.divides(60 / best.beatsPerMinute, bar))
        let dividing = try #require(tempos.candidates.first { BeatCorpusTests.divides(60 / $0.beatsPerMinute, bar) }, "\(tempos.candidates)")
        #expect(dividing.score >= 0.9, "\(tempos.candidates)")
    }

    /// Brown-noise bursts at random times (rumble, handling noise) under a
    /// kit, 6 dB below it, move its beats less than a millisecond. Alone,
    /// their gaps drawn evenly from a range, some pass the pulse check: they
    /// have a mean period, as a sloppy player does, and are followed.
    @Test func rumbleDoesntMoveTheBeats() throws {
        let seconds = 20.0
        let grid = S.beatTimes(seconds: seconds, first: 0.4) { _ in 120 }
        let kit = S.drums(.fourOnTheFloor, grid: grid, seconds: seconds)
        let rumble = S.rumble(seconds: seconds)
        let alone = S.score(try S.detect(kit.samples).beats, against: grid, tolerance: 0.02, seconds: seconds)
        let under = S.score(
            try S.detect(S.mix([kit.samples, S.normalized(rumble, rmsDecibels: 20 * log10(S.rms(kit.samples)))], gains: [0, -6])).beats,
            against: grid, tolerance: 0.02, seconds: seconds
        )
        #expect(under.fMeasure >= 0.95, "\(under)")
        #expect(abs(under.median - alone.median) <= Self.ms, "alone \(alone), under rumble \(under)")
    }

    /// Kicks and snares at Poisson times, with no period at all, get no
    /// beats, at 10 seconds and at a minute.
    @Test(arguments: [10.0, 60.0])
    func hitsWithNoPeriodGetNoBeats(seconds: Double) throws {
        for seed in [1, 2, 3] as [UInt64] {
            for sound in [S.kick(), S.snare()] {
                let found = try S.detect(S.randomHits(sound, seconds: seconds, poisson: true, seed: seed))
                #expect(found.beats.isEmpty, "seed \(seed): \(found.beats.count) beats at \(found.beatsPerMinute ?? 0) BPM")
            }
        }
    }

    /// The lead is defined on a burst; a kick (5 ms attack) and a snare
    /// land within 4 ms of it, so it holds for what now anchors the beats.
    @Test func kicksAndSnaresLandWithinFourMillisecondsOfClicks() {
        let phases = stride(from: 0, to: OnsetAnalyzer.hopSize, by: 16)
        let click = S.median(S.refinedErrors(of: S.burst(level: 1), phases: phases, source: .transients))
        for (name, sound) in [("kick", S.kick()), ("808", S.eightOhEight()), ("snare", S.snare())] {
            let hit = S.median(S.refinedErrors(of: sound, phases: phases, source: .transients))
            #expect(abs(hit - click) <= 4 * Self.ms, "\(name) \(hit * 1000) ms, click \(click * 1000) ms")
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

    /// Pads, and a singing voice on its own, notes at irregular times or
    /// one held note, with a singer's vibrato (its rate wandering, its
    /// depth changing from note to note, setting in after the note starts)
    /// at 4 to 7 Hz, get no beats. Vibrato that is a perfectly regular sine
    /// is a pulse, and is found as one; a voice whose notes change on the
    /// beat is a rhythm, and is too.
    @Test func padsAndVoicesAloneHaveNoBeats() throws {
        let seconds = 16.0
        let band = Band(seconds: seconds)
        for sound in [band.padOnBeat, band.padOffBeat] {
            #expect(try S.detect(sound).beats.isEmpty)
        }
        var generator = SeededGenerator(state: 21)
        var notes: [(time: Double, frequency: Double)] = []
        var at = 0.3
        while at < seconds {
            notes.append((at, [220.0, 246.9, 261.6, 293.7, 329.6].randomElement(using: &generator)!))
            at += Double.random(in: 0.7...2.3, using: &generator)
        }
        for vibrato in [4.0, 5.5, 7] {
            for phrase in [notes, [(0.3, 246.9)]] {
                let voice = S.normalized(S.vocal(notes: phrase, seconds: seconds, vibrato: vibrato, wander: 0.15), rmsDecibels: -20)
                #expect(try S.detect(voice).beats.isEmpty, "\(phrase.count) notes, \(vibrato) Hz vibrato")
            }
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
